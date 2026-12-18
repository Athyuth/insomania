import AppKit

/// Prefer a spot near the clock. The ordering hint is an undocumented, app-local
/// AppKit preference. A saved position from a Command-drag always takes precedence.
@MainActor
enum MenuBar {
    static let name = "Insomania"
    static let positionKey = "NSStatusItem Preferred Position " + name

    static func makeItem(defaults: UserDefaults = .standard) -> NSStatusItem {
        defaults.register(defaults: [positionKey: 0])
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        item.autosaveName = name
        return item
    }

    static func canAnchor(_ button: NSStatusBarButton) -> Bool {
        guard let window = button.window, let screen = window.screen,
              window.occlusionState.contains(.visible), window.isVisible else { return false }
        let frame = window.convertToScreen(button.convert(button.bounds, to: nil))
        return fits(frame, screen: screen.frame, rightOfNotch: screen.auxiliaryTopRightArea)
    }

    static func fits(_ frame: NSRect, screen: NSRect, rightOfNotch: NSRect?) -> Bool {
        guard !frame.isEmpty, screen.contains(NSPoint(x: frame.midX, y: frame.midY)) else { return false }
        if let area = rightOfNotch, !area.isEmpty { return frame.minX >= area.minX }
        return frame.minX >= screen.minX
    }

    static func render(_ menu: Session.MenuState, on button: NSStatusBarButton, compact: Bool, panelOpen: Bool = false) {
        let description = "Insomania" + (menu.active ? (menu.title.isEmpty ? " — Active" : " —" + menu.title + " remaining") : "")
        button.toolTip = panelOpen ? nil : description
        button.setAccessibilityLabel(description)
        button.image = CatIcon.menuBar(active: menu.active)
        button.title = compact ? "" : menu.title
        button.imagePosition = button.title.isEmpty ? .imageOnly : .imageLeading
        button.font = .monospacedDigitSystemFont(ofSize: NSFont.systemFontSize, weight: .regular)
    }
}

@MainActor
enum PanelFocus {
    static func open(_ window: NSWindow, event: NSEvent.EventType?) {
        window.makeKey()
        switch event {
        case .leftMouseDown, .leftMouseUp, .rightMouseDown, .rightMouseUp, .otherMouseDown, .otherMouseUp:
            // Start at the window so Tab enters the normal key-view loop.
            window.makeFirstResponder(nil)
        default:
            break
        }
    }
}
