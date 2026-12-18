import AppKit

@MainActor
func checkBoundaries(_ check: (Bool, String) -> Void) {
    let ctx = CGContext(data: nil, width: 4, height: 4, bitsPerComponent: 8, bytesPerRow: 16,
                        space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    func swatch(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat) -> CGImage {
        ctx.setFillColor(red: r, green: g, blue: b, alpha: 1)
        ctx.fill(CGRect(x: 0, y: 0, width: 4, height: 4))
        return ctx.makeImage()!
    }
    let warm = Aurora.sample(swatch(1, 0, 0))
    let cool = Aurora.sample(swatch(0, 0, 1))
    check(warm.hue == 0 && cool.hue == 2.0 / 3 && warm.start != cool.start &&
          warm.toggle != cool.toggle && warm.coral == cool.coral, "wallpaper changes accents and preserves Stop")
    check(Aurora.sample(swatch(1, 1, 1)) == .standard && Aurora.sample(nil) == .standard &&
          Aurora.sample(URL(string: "https://example.com")) == .standard, "neutral and unavailable wallpapers use Aurora defaults")
    let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".png")
    do {
        let png = NSBitmapImageRep(cgImage: swatch(0, 1, 0)).representation(using: .png, properties: [:])!
        try png.write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }
        check(Aurora.sample(url).hue == 1.0 / 3, "sample a local wallpaper thumbnail")
    } catch { check(false, "create wallpaper fixture") }

    let suite = UUID().uuidString
    let prefs = UserDefaults(suiteName: suite)!
    defer { prefs.removePersistentDomain(forName: suite) }
    var time = ContinuousClock.now
    var sleep = Duration.zero
    let f = Fake()
    let s = Session(system: f, defaults: prefs, now: { time }, sleepOffset: { sleep })
    func advance(_ seconds: Double) { time += .seconds(seconds); s.tick() }
    func start(delay: Int = 0, lock: Bool = true, state: Bool? = true, busy: Bool = false) {
        s.stop()
        while !s.warnings.isEmpty { s.acknowledgeWarning() }
        f.onRelease = nil
        f.power = .level(90, onBattery: true)
        f.log = []
        f.commandRunning = busy
        f.screenLocked = state
        s.options = Options(delay: delay, duration: 30, lock: lock, sleepWhenDone: true)
        s.start()
    }

    for busy in [true, false] {
        start()
        advance(2)
        f.commandRunning = busy
        f.releaseWorks = busy
        advance(1798)
        s.unlocked()
        f.releaseWorks = true
        f.commandRunning = false
        advance(1)
        check(!f.log.contains("sleep"), "defer sleep during unlock and release recovery (busy=\(busy))")
        f.screenLocked = nil
        advance(0.5)
        check(s.phase == .idle && !f.log.contains("sleep"), "resolved return cancels recovered sleep")
    }

    start(delay: 5)
    sleep += .seconds(6); time += .seconds(6)
    s.didWake()
    advance(0.5)
    check(s.phase == .idle && !f.log.contains("lock"), "unpaired real wake cancels stale countdown")
    start()
    sleep += .seconds(2); advance(2)
    check(s.phase == .running && !f.log.contains("displayOff"), "clock gap alone discards stale display action")
    start()
    advance(2)
    time += .seconds(1797); sleep += .seconds(1797)
    s.didWake(); advance(1)
    check(!f.log.contains("sleep") && s.phase == .idle, "wake without willSleep protects the deadline")

    start(state: nil)
    f.screenLocked = true
    s.unlocked(); advance(0.5)
    f.screenLocked = nil; advance(0.5)
    check(s.phase == .idle && !f.log.contains("displayOff"), "verification retains an early unlock")
    start(lock: false, state: nil)
    s.unlocked()
    check(s.phase == .running, "unknown stale unlock before first lock is ignored")
    f.screenLocked = true; advance(5)
    f.screenLocked = nil; s.unlocked()
    check(s.phase == .idle, "manual lock followed by a real unlock still stops")
    start()
    advance(1799)
    for _ in 0..<5 { s.unlocked(); advance(0.5) }
    check(f.log.filter { $0 == "sleep" }.count == 1, "duplicate notifications cannot keep extending the decision")

    for seconds in [0.1, 4.9, 5.1, 8.0] {
        start()
        advance(2)
        f.onRelease = { time += .seconds(seconds) }
        advance(1798)
        check(f.log.contains("sleep") == (seconds <= 5), "release duration \(seconds)s counts toward sleep deadline")
        f.onRelease = nil
    }

    for lock in [true, false] {
        start(lock: lock, busy: true)
        f.power = .level(5, onBattery: true)
        f.commandRunning = false
        advance(0.5)
        check(s.phase == .idle && f.log == ["awake", "release"], "restart checks battery after waiting, lock=\(lock)")
    }
    start()
    f.releaseWorks = false
    s.stop(); s.stop(); s.stop()
    check(f.log.filter { $0 == "release" }.count == 1, "repeated stops preserve retry backoff")
    f.releaseWorks = true; advance(1)

    for recover in [false, true] {
        start()
        advance(2)
        f.releaseWorks = false; advance(1798)
        f.releaseWorks = true; f.power = .unavailable; advance(1)
        check(s.phase == .releasing && !f.log.contains("sleep"), "unavailable final battery check waits")
        if recover { f.power = .level(65, onBattery: true) }
        advance(recover ? 1 : 3)
        check(s.phase == .idle && f.log.contains("sleep") == recover, "final battery retry respects result, recovered=\(recover)")
        check(!recover ? !s.warnings.isEmpty : s.warnings.isEmpty, "persistent final read failure remains visible")
    }
    start()
    advance(2)
    f.onRelease = { f.screenLocked = false }
    advance(1798)
    check(!f.log.contains("sleep"), "unlock during synchronous release vetoes sleep")
    f.onRelease = nil

    f.lockWorks = false
    start(state: nil)
    s.retryManualLock()
    advance(30)
    check(s.phase == .idle && s.canRetryManualLock && !f.log.contains("displayOff"), "manual fallback fails safely without lock evidence")
    f.lockWorks = true
    start()
    advance(2); advance(1798)
    f.commandRunning = true
    let prior = f.cancelled
    f.screenLocked = nil; s.unlocked()
    check(f.cancelled == prior + 1, "late unlock cancels a still-running sleep command")
    f.commandRunning = false
    s.stop()
}
