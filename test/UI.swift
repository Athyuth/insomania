import AppKit
import SwiftUI
import ServiceManagement

@MainActor @main
struct PanelTests {
    static func main() {
        let app = NSApplication.shared
        // Request a full accessibility tree for this test process only.
        app.accessibilitySetValue(true, forAttribute: .init(rawValue: "AXEnhancedUserInterface"))
        let suite = "insomania.ui." + UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let fake = Fake()
        fake.screenLocked = false
        var time = ContinuousClock.now
        let session = Session(system: fake, defaults: defaults, now: { time })
        var status = SMAppService.Status.notRegistered
        let login = LoginItem(status: { status }, setEnabled: { status = $0 ? .enabled : .notRegistered })
        let view = NSHostingView(rootView: WallpaperPanel(panel: Panel(session: session, login: login), wallpaper: nil))
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: view.fittingSize),
                              styleMask: .titled, backing: .buffered, defer: false)
        window.contentView = view
        window.center()
        window.orderFrontRegardless()
        defer { window.orderOut(nil) }
        func settle() { RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.15)) }
        func check(_ result: Bool, _ name: String) {
            guard result else { print("FAIL", name); exit(1) }
            print("PASS", name)
        }
        // SwiftUI returns attributed titles on some macOS versions.
        func field(_ node: NSObject, _ key: String) -> String? {
            let selector = NSSelectorFromString(key)
            guard node.responds(to: selector), let value = node.perform(selector)?.takeUnretainedValue() else { return nil }
            return (value as? NSAttributedString)?.string ?? (value as? String)
        }
        func control(_ label: String) -> NSObject? {
            (view.accessibilityChildren() as? [NSObject])?.first {
                field($0, "accessibilityLabel") == label || field($0, "accessibilityTitle") == label
            }
        }
        func press(_ label: String) {
            guard let node = control(label) else { print("Missing control", label); exit(1) }
            check((node as AnyObject).accessibilityPerformPress?() == true, "press " + label)
            settle()
        }
        settle()
        let popover = NSPopover()
        popover.hasFullSizeContent = true
        var root = view.rootView.panel
        root.usesPopoverGlass = true
        let host = NSHostingController(rootView: WallpaperPanel(panel: root, wallpaper: nil))
        popover.contentViewController = host
        popover.contentSize = view.fittingSize
        popover.show(relativeTo: view.bounds, of: view, preferredEdge: .minY)
        guard let panel = host.view.window else { exit(1) }
        PanelFocus.open(panel, event: .leftMouseUp)
        settle()
        check(panel.firstResponder === panel, "mouse opening leaves controls unfocused")
        panel.selectNextKeyView(nil)
        settle()
        let first = panel.firstResponder
        check(first != nil && first !== panel, "Tab enters panel controls after mouse opening")
        PanelFocus.open(panel, event: .keyDown)
        check(panel.firstResponder === first, "keyboard opening preserves focus")
        PanelFocus.open(panel, event: nil)
        check(panel.firstResponder === first, "accessibility activation preserves focus")
        popover.close()
        settle()
        app.activate()
        window.makeKeyAndOrderFront(nil)
        settle()
        final class MenuProbe: NSObject {
            var opened = false
            @MainActor @objc func tracked(_ notification: Notification) {
                guard let menu = notification.object as? NSMenu else { return }
                opened = true
                DispatchQueue.main.async { menu.cancelTracking() }
            }
        }
        let probe = MenuProbe()
        NotificationCenter.default.addObserver(probe, selector: #selector(MenuProbe.tracked(_:)),
                                              name: NSMenu.didBeginTrackingNotification, object: nil)
        for label in ["Run for: 10h", "Start after: 5s", "Battery limit: 20%"] {
            // Give each menu a fresh tracking context after cancelling its predecessor.
            let window = NSWindow(contentRect: NSRect(origin: .zero, size: view.fittingSize),
                                  styleMask: .titled, backing: .buffered, defer: false)
            let target = NSHostingView(rootView: view.rootView)
            window.contentView = target
            window.center()
            window.makeKeyAndOrderFront(nil)
            defer { window.orderOut(nil) }
            settle()
            let node = (target.accessibilityChildren() as? [NSObject])?.first {
                field($0, "accessibilityLabel") == label || field($0, "accessibilityTitle") == label
            }
            let frame = (node as AnyObject).accessibilityFrame?() ?? .zero
            check(frame.width >= 79 && frame.height >= 29, "full capsule target for " + label)
            // Click through AppKit near each edge, outside the icon and text.
            for x in [frame.minX + 5, frame.maxX - 5] {
                probe.opened = false
                let point = window.convertPoint(fromScreen: NSPoint(x: x, y: frame.midY))
                for type in [NSEvent.EventType.mouseMoved, .leftMouseUp, .leftMouseDown] {
                    let click = NSEvent.mouseEvent(with: type, location: point, modifierFlags: [],
                        timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                        context: nil, eventNumber: Int(x * 2), clickCount: 1, pressure: 1)!
                    if type == .leftMouseUp { app.postEvent(click, atStart: true) } else { window.sendEvent(click) }
                }
                RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.25))
                check(probe.opened, "padding opens " + label)
            }
            check(control(label).map { field($0, "accessibilityRole") == "AXMenuButton" } == true, label)
        }
        NotificationCenter.default.removeObserver(probe)
        window.makeKeyAndOrderFront(nil)
        settle()
        check(control("Quit Insomania") != nil && control("Sleep when done: off") != nil, "icon-only buttons have labels")
        press("Open at login: off")
        check(login.isOn && control("Open at login: on") != nil, "login label changes without registering a real login item")
        press("Lock the Mac: on")
        check(!session.options.lock && control("Lock the Mac: off") != nil, "toggle announces its new state")
        press("Start")
        check(session.phase == .starting, "start begins countdown")
        press("Stop")
        check(session.phase == .idle && fake.log == ["awake", "release"], "stop cancels pending actions")
        press("Lock the Mac: off")
        fake.lockWorks = false
        session.options.delay = 0
        settle()
        press("Start")
        check(session.canRetryManualLock && control("Dismiss warning") != nil, "lock failure presents accessible recovery")
        press("Retry with manual lock")
        check(session.phase == .verifyingLock && !fake.log.contains("displayOff"), "manual retry waits for confirmation")
        time += .seconds(3)
        fake.screenLocked = true
        session.tick()
        settle()
        check(session.phase == .running, "manual lock confirms")
        press("Stop")

        let item = MenuBar.makeItem(defaults: defaults)
        defer { NSStatusBar.system.removeStatusItem(item) }
        check(item.autosaveName == MenuBar.name && defaults.object(forKey: MenuBar.positionKey) as? Int == 0,
              "status item requests clock-side placement")
        defaults.set(240, forKey: MenuBar.positionKey)
        defaults.register(defaults: [MenuBar.positionKey: 0])
        check(defaults.integer(forKey: MenuBar.positionKey) == 240, "saved menu placement takes precedence")
        guard let button = item.button else { exit(1) }
        let menu = Session.MenuState(active: true, title: " 9:17")
        MenuBar.render(menu, on: button, compact: false)
        check(button.title == menu.title && button.image != nil, "normal menu bar keeps time and cat")
        MenuBar.render(menu, on: button, compact: true)
        check(button.title.isEmpty && button.image != nil && button.toolTip?.contains("9:17") == true &&
              button.accessibilityLabel()?.contains("9:17") == true, "compact mode preserves accessible countdown and cat")
        MenuBar.render(menu, on: button, compact: true, panelOpen: true)
        check(button.toolTip == nil && button.accessibilityLabel()?.contains("9:17") == true,
              "open panel suppresses overlapping tooltip and preserves accessible time")
        MenuBar.render(menu, on: button, compact: true)
        check(button.toolTip?.contains("9:17") == true, "closing panel restores timer tooltip")
        let screen = NSRect(x: 0, y: 0, width: 1440, height: 900)
        let area = NSRect(x: 800, y: 868, width: 640, height: 32)
        check(!MenuBar.fits(NSRect(x: 780, y: 870, width: 90, height: 24), screen: screen, rightOfNotch: area)
            && MenuBar.fits(NSRect(x: 840, y: 870, width: 30, height: 24), screen: screen, rightOfNotch: area),
            "detect a title crossing the notch and a cat that still fits")
    }
}
