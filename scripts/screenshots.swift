import AppKit
import SwiftUI

// Renders the pictures in docs/ from the real panel, without locking or sleeping anything.
@MainActor final class Pretend: System {
    func keepAwake() -> Bool { true }
    func allowSleep() -> Bool { true }
    func cancelPowerCommand() {}
    func lockScreen() -> Bool { true }
    let screenLocked: Bool? = true
    func perform(_ action: PowerAction, completion: @escaping PowerCompletion) { completion(true) }
    func battery() -> BatteryReading { .noBattery }
}

@MainActor func bitmap(_ width: Int, _ height: Int, _ draw: () -> Void) -> NSBitmapImageRep {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: width, pixelsHigh: height, bitsPerSample: 8, samplesPerPixel: 4,
                               hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    draw()
    NSGraphicsContext.restoreGraphicsState()
    return rep
}

@MainActor func save(_ rep: NSBitmapImageRep, _ path: String) {
    try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: path))
}

@MainActor func panel(running: Bool) -> NSImage {
    let suite = "insomania.screenshots"
    UserDefaults().removePersistentDomain(forName: suite)
    var time = ContinuousClock.now
    let session = Session(system: Pretend(), defaults: UserDefaults(suiteName: suite)!, now: { time })
    if running { session.start(); time += .seconds(5); session.tick(); time += .seconds(2538); session.tick() }
    let root = Panel(session: session, login: LoginItem())
        .background(Color(red: 0.12, green: 0.12, blue: 0.13), in: RoundedRectangle(cornerRadius: 18))
    let view = NSHostingView(rootView: root)
    view.appearance = NSAppearance(named: .darkAqua)
    view.frame = NSRect(origin: .zero, size: view.fittingSize)
    let window = NSWindow(contentRect: view.frame, styleMask: .borderless, backing: .buffered, defer: false)
    window.isOpaque = false
    window.backgroundColor = .clear
    window.contentView = view
    RunLoop.main.run(until: Date().addingTimeInterval(1))
    let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds)!
    view.cacheDisplay(in: view.bounds, to: rep)
    let image = NSImage(size: view.bounds.size)
    image.addRepresentation(rep)
    return image
}

MainActor.assumeIsolated {
    _ = NSApplication.shared
    let shots = [panel(running: false), panel(running: true)]
    let gap = 28.0, scale = 2.0
    let width = shots.reduce(gap) { $0 + $1.size.width + gap }
    let height = shots.map(\.size.height).max()! + gap * 2
    save(bitmap(Int(width * scale), Int(height * scale)) {
        let t = NSAffineTransform(); t.scale(by: scale); t.concat()
        NSGradient(starting: NSColor(srgbRed: 0.98, green: 0.62, blue: 0.14, alpha: 1),
                   ending: NSColor(srgbRed: 1, green: 0.8, blue: 0.3, alpha: 1))!
            .draw(in: NSBezierPath(roundedRect: NSRect(x: 0, y: 0, width: width, height: height), xRadius: 24, yRadius: 24), angle: 90)
        var x = gap
        for shot in shots { shot.draw(in: NSRect(x: x, y: height - gap - shot.size.height, width: shot.size.width, height: shot.size.height)); x += shot.size.width + gap }
    }, "docs/panel.png")

    save(bitmap(520, 140) {
        NSColor(white: 0.96, alpha: 1).setFill()
        NSBezierPath(roundedRect: NSRect(x: 0, y: 0, width: 520, height: 140), xRadius: 32, yRadius: 32).fill()
        for (i, active) in [false, true].enumerated() {
            CatIcon.menuBar(active: active).draw(in: NSRect(x: 60 + Double(i) * 256, y: 22, width: 144, height: 96))
        }
    }, "docs/menubar.png")
}
