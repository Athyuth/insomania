import AppKit
import SwiftUI

/// The menu bar item and its popover.
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSPopoverDelegate {
    private let session = Session(system: MacSystem())
    private var item: NSStatusItem!
    private let popover = NSPopover()
    private var detached: NSPanel?
    private var compact = false

    func applicationDidFinishLaunching(_ notification: Notification) {
        item = MenuBar.makeItem()
        item.button?.target = self
        item.button?.action = #selector(toggle)
        NotificationCenter.default.addObserver(self, selector: #selector(checkSpace(_:)),
            name: NSWindow.didChangeOcclusionStateNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(checkSpace(_:)),
            name: NSWindow.didMoveNotification, object: nil)
        popover.hasFullSizeContent = true
        popover.behavior = .transient
        popover.delegate = self
        session.onWarning = { [weak self] in
            guard let self, self.session.canPresentWarning, !self.popover.isShown, self.detached?.isVisible != true else { return }
            self.show()
        }
        // Delivered immediately: a menu bar app is rarely the active one, and macOS would otherwise hold it back.
        DistributedNotificationCenter.default().addObserver(
            self, selector: #selector(screenUnlocked(_:)), name: Notification.Name("com.apple.screenIsUnlocked"),
            object: nil, suspensionBehavior: .deliverImmediately)
        let workspace = NSWorkspace.shared.notificationCenter
        workspace.addObserver(self, selector: #selector(willSleep(_:)), name: NSWorkspace.willSleepNotification, object: nil)
        workspace.addObserver(self, selector: #selector(didWake(_:)), name: NSWorkspace.didWakeNotification, object: nil)
        follow()
    }

    @objc private func willSleep(_ note: Notification) { session.willSleep() }
    @objc private func didWake(_ note: Notification) { session.didWake() }
    @objc private func screenUnlocked(_ note: Notification) {
        session.unlocked()
    }

    func applicationWillTerminate(_ notification: Notification) { session.stop() }

    /// Opening the app again from Finder or Spotlight shows the panel.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        show()
        return false
    }

    @objc private func checkSpace(_ note: Notification) {
        guard let window = note.object as? NSWindow, window === item.button?.window else { return }
        compactIfNeeded()
    }

    private func compactIfNeeded() {
        guard !compact, let button = item.button, !button.title.isEmpty,
              !MenuBar.canAnchor(button) else { return }
        // Stay compact through this session to avoid oscillating as the item resizes.
        compact = true
        MenuBar.render(session.menu, on: button, compact: true, panelOpen: popover.isShown)
    }

    private func dismiss() {
        detached?.orderOut(nil)
        popover.performClose(nil)
    }

    @objc private func toggle() {
        if detached?.isVisible == true { dismiss(); return }
        if popover.isShown { dismiss() } else { show(fromButton: true, event: NSApp.currentEvent?.type) }
    }

    private func show(fromButton: Bool = false, event: NSEvent.EventType? = nil) {
        if let detached, detached.isVisible { detached.makeKeyAndOrderFront(nil); return }
        guard !popover.isShown else { return }
        guard let button = item.button else { return }
        let anchored = fromButton || MenuBar.canAnchor(button)
        let panel = Panel(session: session, close: { [weak self] in self?.dismiss() }, login: LoginItem(), usesPopoverGlass: anchored)
        let screen = button.window?.screen ?? NSScreen.main
        let wallpaper = screen.flatMap { NSWorkspace.shared.desktopImageURL(for: $0) }
        let content = NSHostingController(rootView: WallpaperPanel(panel: panel, wallpaper: wallpaper))
        content.sizingOptions = .preferredContentSize
        content.view.layoutSubtreeIfNeeded()
        NSApp.activate()
        // Spotlight and Finder must still work if macOS has hidden the status item.
        if !anchored {
            let window = NSPanel(contentRect: NSRect(origin: .zero, size: content.view.fittingSize),
                styleMask: [.titled, .closable], backing: .buffered, defer: false)
            window.title = "Insomania"
            window.isReleasedWhenClosed = false
            window.contentViewController = content
            window.center()
            detached = window
            window.makeKeyAndOrderFront(nil)
            return
        }
        popover.contentSize = content.view.fittingSize
        popover.contentViewController = content
        button.toolTip = nil
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        if let window = content.view.window { PanelFocus.open(window, event: event) }
    }

    func popoverDidClose(_ notification: Notification) {
        popover.contentViewController = nil
        if let button = item.button { MenuBar.render(session.menu, on: button, compact: compact) }
    }

    /// Redraws the icon whenever the state it reads changes.
    private func follow() {
        withObservationTracking {
            guard let button = item.button else { return }
            let menu = session.menu
            if !menu.active { compact = false }
            MenuBar.render(menu, on: button, compact: compact, panelOpen: popover.isShown)
            if !button.title.isEmpty {
                Task { @MainActor [weak self] in self?.compactIfNeeded() }
            }
        } onChange: { [weak self] in
            Task { @MainActor in self?.follow() }
        }
    }
}

@main
enum Main {
    @MainActor static func main() {
        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.delegate = delegate
        app.setActivationPolicy(.accessory)
        app.run()
    }
}
