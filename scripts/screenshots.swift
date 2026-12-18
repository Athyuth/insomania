import AppKit
import SwiftUI
import ScreenCaptureKit

// Renders the pictures in docs/ from the real panel, without locking or sleeping anything.
@MainActor final class Pretend: System {
    func keepAwake() -> Bool { true }
    func allowSleep() -> Bool { true }
    let commandRunning = false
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

// Capture just this process's preview window. Bitmap caching omits compositor glass.
@MainActor func preview(_ running: Bool) -> some View {
    let suite = UUID().uuidString
    let defaults = UserDefaults(suiteName: suite)!
    var time = ContinuousClock.now
    let session = Session(system: Pretend(), defaults: defaults, now: { time })
    if running {
        session.start()
        time += .seconds(5); session.tick()
        time += .seconds(2); session.tick()
        time += .seconds(2536); session.tick()
    }
    return Panel(session: session, login: LoginItem(status: { .notRegistered }, setEnabled: { _ in }))
        .shadow(color: .black.opacity(0.22), radius: 12, y: 8)
}

@MainActor func renderPanel() async throws {
    let background = LinearGradient(colors: [Color(red: 0.10, green: 0.27, blue: 0.56),
        Color(red: 0.26, green: 0.18, blue: 0.54), Color(red: 0.75, green: 0.28, blue: 0.46)],
        startPoint: .topLeading, endPoint: .bottomTrailing)
    let root = HStack(spacing: 26) { preview(false); preview(true) }
        .padding(32)
        .background {
            ZStack {
                background
                Ellipse().fill(LinearGradient(colors: [.cyan, .blue, .indigo], startPoint: .top, endPoint: .bottom))
                    .frame(width: 680, height: 340).rotationEffect(.degrees(-36)).offset(x: -205, y: -112)
                Ellipse().fill(LinearGradient(colors: [Color(red: 0.99, green: 0.47, blue: 0.32), .pink, .purple], startPoint: .top, endPoint: .bottom))
                    .frame(width: 690, height: 310).rotationEffect(.degrees(-28)).offset(x: 182, y: 198)
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 26, style: .continuous))
        .environment(\.colorScheme, .dark)
        .environment(\.controlActiveState, .key)
    let view = NSHostingView(rootView: root)
    let window = NSWindow(contentRect: NSRect(origin: .zero, size: view.fittingSize),
                          styleMask: .borderless, backing: .buffered, defer: false)
    window.appearance = NSAppearance(named: .darkAqua)
    window.isOpaque = false
    window.hasShadow = false
    window.backgroundColor = .clear
    window.contentView = view
    window.center()
    window.orderFrontRegardless()
    defer { window.orderOut(nil) }
    try await Task.sleep(for: .milliseconds(900))
    let content = try await SCShareableContent.currentProcess
    guard let target = content.windows.first(where: { $0.windowID == window.windowNumber }) else {
        throw CocoaError(.fileReadNoPermission)
    }
    let config = SCStreamConfiguration()
    config.width = Int(window.frame.width * 2)
    config.height = Int(window.frame.height * 2)
    config.showsCursor = false
    config.ignoreShadowsSingleWindow = true
    config.shouldBeOpaque = false
    let shot = try await SCScreenshotManager.captureImage(contentFilter: SCContentFilter(desktopIndependentWindow: target),
                                                         configuration: config)
    save(NSBitmapImageRep(cgImage: shot), "docs/panel.png")
}

_ = NSApplication.shared
do { try await renderPanel() }
catch {
    FileHandle.standardError.write(Data("Preview capture failed: \(error)\n".utf8))
    exit(1)
}
do {
    save(bitmap(520, 140) {
        NSColor(white: 0.96, alpha: 1).setFill()
        NSBezierPath(roundedRect: NSRect(x: 0, y: 0, width: 520, height: 140), xRadius: 32, yRadius: 32).fill()
        for (i, active) in [false, true].enumerated() {
            CatIcon.menuBar(active: active).draw(in: NSRect(x: 60 + Double(i) * 256, y: 22, width: 144, height: 96))
        }
    }, "docs/menubar.png")
}
