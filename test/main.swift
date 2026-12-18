import Foundation

@MainActor final class Fake: System {
    var log: [String] = []; var lockWorks = true; var power: (percent: Int, onBattery: Bool)? = (80, false)
    func keepAwake() -> Bool { log.append("awake"); return true }
    func allowSleep() { log.append("release") }
    func lockScreen() -> Bool { log.append("lock"); return lockWorks }
    func turnDisplayOff() { log.append("displayOff") }
    func sleepNow() { log.append("sleep") }
    func battery() -> (percent: Int, onBattery: Bool)? { power }
}

@MainActor func run() {
    var failed = 0
    func check(_ ok: Bool, _ name: String) { print(ok ? "PASS" : "FAIL", name); if !ok { failed += 1 } }
    if CommandLine.arguments.contains("--simulate-failure") {
        check(false, "intentional runner failure")
    }
    for (seconds, expected) in [(3600, "1:00"), (3599, "1:00"), (3540, "0:59"), (7199, "2:00"), (1, "0:01")] {
        check(Session.menuBarTime(seconds) == " " + expected, "menu bar rounds \(seconds)s to \(expected)")
    }
    let suite = "insomania.test"
    func make(_ change: (inout Options) -> Void) -> (Session, Fake, (TimeInterval) -> Void) {
        UserDefaults().removePersistentDomain(forName: suite)
        let fake = Fake(); var time = Date(timeIntervalSince1970: 0)
        let s = Session(system: fake, defaults: UserDefaults(suiteName: suite)!, now: { time })
        var o = s.options; change(&o); s.options = o
        return (s, fake, { seconds in time += seconds; s.tick() })
    }
    var (s, f, pass) = make { $0.delay = 5; $0.duration = 1 }
    s.start(); check(f.log == ["awake"] && s.phase == .starting && s.countdown == 5, "waits before doing anything")
    pass(4); check(!f.log.contains("lock"), "no lock before the delay ends")
    pass(1); check(f.log.last == "lock" && s.phase == .running && s.remaining == 60, "locks after the delay")
    pass(1); check(!f.log.contains("displayOff"), "short gap after locking")
    pass(1); check(f.log.last == "displayOff", "then turns the display off")
    pass(58); check(s.phase == .idle && f.log.last == "release", "releases when time is up")
    (s, f, pass) = make { $0.delay = 0; $0.lock = false; $0.displayOff = false; $0.duration = 0 }
    s.start(); pass(999_999); check(s.phase == .running && s.remaining == nil && f.log == ["awake"], "until stopped, lock and display off disabled")
    s.stop(); check(s.phase == .idle && f.log.last == "release", "Stop releases")
    (s, f, pass) = make { $0.delay = 0; $0.lock = false; $0.duration = 1 ; $0.sleepWhenDone = true }
    s.start(); check(f.log.last == "displayOff", "display off at once without lock")
    pass(60); check(Array(f.log.suffix(2)) == ["release", "sleep"], "sleeps the Mac after releasing")
    (s, f, pass) = make { $0.delay = 10 }
    s.start(); s.stop(); pass(20); check(!f.log.contains("lock"), "Stop during countdown cancels the lock")
    (s, f, pass) = make { _ in }
    f.power = (15, true); s.start(); check(s.phase == .idle && f.log.isEmpty && s.message != nil, "refuses to start on low battery")
    f.power = (80, true); s.start(); f.power = (20, true); pass(10); check(s.phase == .idle && f.log.last == "release", "stops at the battery floor")
    check(f.log == ["awake", "release"], "low battery cancels before locking")
    (s, f, pass) = make { $0.delay = 0 }
    s.start(); f.power = (20, true); pass(2)
    check(f.log == ["awake", "lock", "release"], "battery cutoff cancels pending display off")
    for delay in [0, 5] {
        (s, f, pass) = make { $0.delay = delay; $0.duration = 1; $0.sleepWhenDone = true }
        var warnings = 0
        s.onLockFailure = { warnings += 1 }
        f.lockWorks = false
        s.start(); pass(Double(delay)); pass(61)
        check(s.message != nil && warnings == 1 && s.phase == .idle, "reports lock failure after \(delay)s")
        check(f.log == ["awake", "lock", "release"], "lock failure cancels display off and sleep")
    }
    (s, f, pass) = make { $0.delay = 5; $0.sleepWhenDone = true }
    s.start(); s.unlocked(); check(s.phase == .starting, "an unlock during the countdown is ignored")
    pass(5); s.unlocked(); check(s.phase == .idle && f.log.last == "release" && !f.log.contains("sleep"), "unlocking stops it without sleeping the Mac")
    pass(10); check(!f.log.contains("displayOff"), "no display off after unlocking")
    (s, f, pass) = make { $0.delay = 0; $0.stopOnUnlock = false }
    s.start(); s.unlocked(); check(s.phase == .running, "keeps running if the switch is off")
    (s, f, pass) = make { $0.duration = 240; $0.lock = false }
    let again = Session(system: f, defaults: UserDefaults(suiteName: suite)!)
    check(again.options.duration == 240 && !again.options.lock, "options are remembered")
    UserDefaults().removePersistentDomain(forName: suite)
    print(failed == 0 ? "all passed" : "\(failed) failed")

    if failed > 0 { exit(EXIT_FAILURE) }

    let mac = MacSystem()
    print("real keep-awake accepted:", mac.keepAwake(), "| lock function found:", MacSystem.lockFunction != nil, "| battery:", mac.battery().map { "\($0.percent)% onBattery=\($0.onBattery)" } ?? "unknown")
    let p = Process(); p.executableURL = URL(fileURLWithPath: "/usr/bin/pmset"); p.arguments = ["-g", "assertions"]; let pipe = Pipe(); p.standardOutput = pipe; try! p.run()
    let out = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
    print("held by macOS:", out.split(separator: "\n").filter { $0.contains("Insomania") }.count)
    mac.allowSleep()
}
MainActor.assumeIsolated { run() }
