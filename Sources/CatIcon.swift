import AppKit

/// The menu bar cat, lying down with half-closed eyes: outlined while idle, filled while a session runs.
enum CatIcon {
    @MainActor private static let idleImage = draw(active: false)
    @MainActor private static let activeImage = draw(active: true)

    @MainActor static func menuBar(active: Bool) -> NSImage {
        active ? activeImage : idleImage
    }

    private static func draw(active: Bool) -> NSImage {
        let image = NSImage(size: NSSize(width: 24, height: 16), flipped: false) { _ in
            NSColor.black.set()
            func paint(_ path: NSBezierPath) {
                path.lineWidth = 1.2
                path.lineJoinStyle = .round
                if active { path.fill() }
                path.stroke()
            }
            func clear(_ path: NSBezierPath) {
                NSGraphicsContext.saveGraphicsState()
                NSGraphicsContext.current?.compositingOperation = .clear
                path.fill()
                NSGraphicsContext.restoreGraphicsState()
            }

            // Body and tail
            let body = NSBezierPath()
            body.move(to: NSPoint(x: 10, y: 1.5))
            body.line(to: NSPoint(x: 21, y: 1.5))
            body.curve(to: NSPoint(x: 10, y: 10), controlPoint1: NSPoint(x: 24, y: 9), controlPoint2: NSPoint(x: 16, y: 12.5))
            paint(body)

            // Head with ears, drawn over the body
            let head = NSBezierPath()
            head.move(to: NSPoint(x: 1.5, y: 13.5))
            head.line(to: NSPoint(x: 4.8, y: 10.8))
            head.line(to: NSPoint(x: 8.2, y: 10.8))
            head.line(to: NSPoint(x: 11.5, y: 13.5))
            head.line(to: NSPoint(x: 11.8, y: 6))
            head.curve(to: NSPoint(x: 6.5, y: 1.2), controlPoint1: NSPoint(x: 12.3, y: 3), controlPoint2: NSPoint(x: 9.5, y: 1.2))
            head.curve(to: NSPoint(x: 1.2, y: 6), controlPoint1: NSPoint(x: 3.5, y: 1.2), controlPoint2: NSPoint(x: 0.7, y: 3))
            head.close()
            clear(head)
            paint(head)

            // Half-open eyes: a flat lid with the lower half of an eye under it
            for x in [4.3, 8.7] {
                let eye = NSBezierPath()
                eye.appendArc(withCenter: NSPoint(x: x, y: 6.3), radius: 1.6, startAngle: 180, endAngle: 360)
                eye.close()
                if active { clear(eye) } else { eye.fill() }
            }
            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = "Insomania"
        return image
    }
}
