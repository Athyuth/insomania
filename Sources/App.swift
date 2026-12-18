import AppKit
import SwiftUI

/// The menu bar item and its popover.
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSPopoverDelegate {
    private let session = Session(system: MacSystem())
    private var item: NSStatusItem!
    private let popover = NSPopover()

    func applicationDidFinishLaunching(_ notification: Notification) {
        item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        item.button?.target = self
        item.button?.action = #selector(toggle)
        popover.behavior = .transient
        popover.delegate = self
        session.onWarning = { [weak self] in
            guard let self, !self.popover.isShown else { return }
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
    @objc private func screenUnlocked(_ note: Notification) { session.unlocked() }

    func applicationWillTerminate(_ notification: Notification) { session.stop() }

    /// Opening the app again from Finder or Spotlight shows the panel.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        show()
        return false
    }

    @objc private func toggle() {
        if popover.isShown { popover.performClose(nil) } else { show() }
    }

    private func show() {
        guard let button = item.button else { return }
        let panel = Panel(session: session, close: { [weak self] in self?.popover.performClose(nil) }, login: LoginItem())
        let content = NSHostingController(rootView: panel)
        content.sizingOptions = .preferredContentSize
        content.view.layoutSubtreeIfNeeded()
        popover.contentSize = content.view.fittingSize
        popover.contentViewController = content
        NSApp.activate()
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        content.view.window?.makeKey()
    }

    func popoverDidClose(_ notification: Notification) { popover.contentViewController = nil }

    /// Redraws the icon whenever the state it reads changes.
    private func follow() {
        withObservationTracking {
            guard let button = item.button else { return }
            let active = session.phase != .idle
            button.image = CatIcon.menuBar(active: active)
            let title = session.remaining.map { Session.menuBarTime($0) } ?? ""
            button.title = active ? title : ""
            button.imagePosition = button.title.isEmpty ? .imageOnly : .imageLeading
            button.font = .monospacedDigitSystemFont(ofSize: NSFont.systemFontSize, weight: .regular)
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
