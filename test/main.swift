import Foundation
import IOKit.ps
import ServiceManagement

@MainActor final class Fake: System {
    var log: [String] = []; var lockWorks = true; var power = BatteryReading.level(80, onBattery: false)
    var acceptsAssertion = true
    func keepAwake() -> Bool { log.append("awake"); return acceptsAssertion }
    var releaseWorks = true
    var cancelled = 0
    var commandRunning = false
    var onLock: (() -> Void)?
    func allowSleep() -> Bool { log.append("release"); return releaseWorks }
    func cancelPowerCommand() { cancelled += 1 }
    func lockScreen() -> Bool { log.append("lock"); onLock?(); return lockWorks }
    var screenLocked: Bool? = true
    var powerSuccess = true
    var batteryReads = 0
    func perform(_ action: PowerAction, completion: @escaping PowerCompletion) {
        log.append(action == .sleep ? "sleep" : "displayOff")
        completion(powerSuccess)
    }
    func battery() -> BatteryReading { batteryReads += 1; return power }
}

@MainActor func run() {
    var failed = 0
    func check(_ ok: Bool, _ name: String) { print(ok ? "PASS" : "FAIL", name); if !ok { failed += 1 } }
    if CommandLine.arguments.contains("--simulate-failure") {
        check(false, "intentional runner failure")
    } else {
        check(checkSettingsMatrix(), "all panel settings preserve session behavior")
        checkPowerProcesses(check)
        checkInterruptions(check)
    }
    for (seconds, expected) in [(3600, "1:00"), (3599, "1:00"), (3540, "0:59"), (7199, "2:00"), (1, "0:01")] {
        check(Session.menuBarTime(seconds) == " " + expected, "menu bar rounds \(seconds)s to \(expected)")
    }
    for (path, expected) in [("/usr/bin/true", true), ("/usr/bin/false", false), ("/dev/null/missing", false)] {
        var result: Bool?
        MacSystem.runPowerCommand(URL(fileURLWithPath: path), ["displaysleepnow"]) { result = $0 }
        let timeout = ContinuousClock.now + .seconds(3)
        while result == nil && ContinuousClock.now < timeout {
            RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.01))
        }
        check(result == expected, "power command reports outcome for \(path)")
    }
    var results: [Bool] = []
    MacSystem.runPowerCommand(URL(fileURLWithPath: "/bin/sleep"), ["3"], timeout: .milliseconds(100)) {
        results.append($0)
    }
    RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.5))
    check(results == [false], "a stalled command fails once before normal exit")

    let suite = "insomania.test." + UUID().uuidString
    func make(_ change: (inout Options) -> Void) -> (Session, Fake, (TimeInterval) -> Void) {
        UserDefaults().removePersistentDomain(forName: suite)
        let fake = Fake(); var time = ContinuousClock.now
        let s = Session(system: fake, defaults: UserDefaults(suiteName: suite)!, now: { time })
        var o = s.options; change(&o); s.options = o
        return (s, fake, { seconds in time += .seconds(seconds); s.tick() })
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
    f.power = .level(15, onBattery: true); s.start(); check(s.phase == .idle && f.log.isEmpty && s.message != nil, "refuses to start on low battery")
    f.power = .level(80, onBattery: true); s.start(); f.power = .level(20, onBattery: true); pass(10); check(s.phase == .idle && f.log.last == "release", "stops at the battery floor")
    check(f.log == ["awake", "release"], "low battery cancels before locking")
    (s, f, pass) = make { $0.delay = 0 }
    s.start(); f.power = .level(20, onBattery: true); pass(2)
    check(f.log == ["awake", "lock", "release"], "battery cutoff cancels pending display off")
    for delay in [0, 5] {
        (s, f, pass) = make { $0.delay = delay; $0.duration = 1; $0.sleepWhenDone = true }
        var warnings = 0
        s.onWarning = { warnings += 1 }
        f.lockWorks = false
        s.start(); pass(Double(delay)); pass(61)
        check(s.message != nil && warnings == 1 && s.phase == .idle, "reports lock failure after \(delay)s")
        check(f.log == ["awake", "lock", "release"], "lock failure cancels display off and sleep")
    }
    (s, f, pass) = make { $0.delay = 5; $0.sleepWhenDone = true }
    s.start(); s.unlocked(); check(s.phase == .starting, "an unlock during the countdown is ignored")
    pass(5); f.screenLocked = false; s.unlocked(); check(s.phase == .idle && f.log.last == "release" && !f.log.contains("sleep"), "unlocking stops it without sleeping the Mac")
    pass(10); check(!f.log.contains("displayOff"), "no display off after unlocking")
    (s, f, pass) = make { $0.delay = 0; $0.stopOnUnlock = false }
    s.start(); f.screenLocked = false; s.unlocked(); check(s.phase == .running, "keeps running if the switch is off")
    (s, f, pass) = make { $0.delay = 5; $0.duration = 30; $0.sleepWhenDone = true }
    s.start(); pass(1900)
    check(s.phase == .idle && f.log == ["awake", "release"], "missed session never locks or sleeps on wake")
    (s, f, pass) = make { $0.delay = 0; $0.duration = 1; $0.sleepWhenDone = true }
    s.start(); pass(90)
    check(f.log == ["awake", "lock", "release"], "late wake skips stale display and sleep requests")
    (s, f, pass) = make { $0.delay = 0; $0.duration = 1; $0.lock = false; $0.displayOff = false }
    s.start(); pass(0.5)
    check(s.remaining == 60, "fractional elapsed seconds round up")
    for _ in 1...58 { pass(0.5) }
    check(f.batteryReads == 1 && s.remaining == 31, "monotonic countdown advances independently of battery checks")
    f.power = .level(10, onBattery: true); pass(0.5)
    check(f.batteryReads == 2 && s.phase == .idle, "periodic battery check stops at 30 seconds")
    (s, f, pass) = make { $0.delay = 0; $0.batteryFloor = 0 }
    s.start(); pass(2); pass(60)
    check(f.batteryReads == 0, "disabled battery floor skips power queries")
    s.stop()
    (s, f, pass) = make { $0.delay = 0 }
    f.screenLocked = false
    s.start(); pass(2)
    check(f.log == ["awake", "lock"], "display waits for lock confirmation")
    f.screenLocked = true; pass(1)
    check(f.log.last == "displayOff", "late lock confirmation allows display off")
    s.stop()
    for display in [true, false] {
        (s, f, pass) = make { $0.delay = 0; $0.displayOff = display }
        f.screenLocked = false
        s.start(); pass(5)
        check(s.phase == .idle && s.message != nil && f.log == ["awake", "lock", "release"],
              "unconfirmed lock times out with display option \(display)")
    }
    (s, f, pass) = make { $0.delay = 0 }
    s.start(); f.screenLocked = false; pass(2)
    check(s.phase == .idle && !f.log.contains("displayOff"), "rechecks lock immediately before display off")
    (s, f, pass) = make { $0.delay = 0; $0.stopOnUnlock = false }
    s.start(); f.screenLocked = false; s.unlocked(); pass(2)
    check(s.phase == .running && !f.log.contains("displayOff"), "returning user cancels pending display off")
    s.stop()
    (s, f, pass) = make { $0.delay = 0; $0.lock = false; $0.duration = 1; $0.sleepWhenDone = true }
    var alerts = 0
    s.onWarning = { alerts += 1 }
    f.powerSuccess = false
    s.start()
    check(s.phase == .running && alerts == 1 && s.message?.contains("display") == true, "display failure warns and keeps session active")
    pass(60)
    check(s.phase == .idle && alerts == 2 && s.message?.contains("sleep") == true, "sleep failure replaces finished message")

    // Sleep and wake can occur between any two timer callbacks.
    for delay in [0, 5] {
        (s, f, pass) = make { $0.delay = delay; $0.duration = 0 }
        f.screenLocked = false
        s.start()
        check(s.phase == (delay == 0 ? .verifyingLock : .starting), "pending phase for delay \(delay)")
        s.willSleep(); pass(3600); s.didWake()
        check(s.phase == .idle && f.log.last == "release" && !f.log.contains("displayOff"),
              "sleep cancels pending actions for delay \(delay)")
    }
    (s, f, pass) = make { $0.delay = 5; $0.duration = 0 }
    s.start(); pass(3600)
    check(f.log == ["awake", "release"], "missed countdown is cancelled even without a sleep event")
    (s, f, pass) = make { $0.delay = 0; $0.duration = 0 }
    s.start(); s.willSleep(); pass(600); s.didWake()
    check(s.phase == .running && f.log == ["awake", "lock"], "running unlimited session resumes without stale display action")
    s.stop()
    (s, f, pass) = make { $0.delay = 0 }
    s.start(); pass(600)
    check(s.phase == .running && !f.log.contains("displayOff"), "late display timer is discarded")
    s.stop()
    for wakeAt in [59, 60, 61] {
        (s, f, pass) = make { $0.delay = 0; $0.duration = 1; $0.sleepWhenDone = true }
        s.start(); pass(2); pass(55); s.willSleep(); pass(Double(wakeAt - 57))
        check(s.phase == .running, "timer suspended until wake at \(wakeAt)")
        s.didWake(); pass(1)
        check(s.phase == .idle && !f.log.contains("sleep"), "wake near deadline never immediately sleeps at \(wakeAt)")
    }
    (s, f, pass) = make { $0.delay = 0; $0.duration = 1; $0.sleepWhenDone = true }
    s.start(); pass(2); s.willSleep(); pass(20); s.didWake()
    check(s.remaining == 38, "sleep counts toward the original duration")
    pass(38)
    check(f.log.last == "sleep", "normal sleep when done still works after an earlier wake")
    for delay in [5, 600, 1801] {
        (s, f, pass) = make { $0.delay = 0; $0.duration = 30; $0.sleepWhenDone = true }
        f.screenLocked = false
        s.start(); f.screenLocked = true; pass(Double(delay))
        check(s.phase == .idle && s.message?.contains("lock") == true && f.log == ["awake", "lock", "release"],
              "confirmation at \(delay)s cannot override timeout or trigger sleep")
    }
    (s, f, pass) = make { $0.delay = 0 }
    f.screenLocked = false; s.start()
    for _ in 1...8 { pass(0.5) }
    check(f.batteryReads == 1, "no extra battery polling while lock is pending")
    f.screenLocked = true; f.power = .level(10, onBattery: true); pass(0.5)
    check(f.batteryReads == 2 && s.phase == .idle && !f.log.contains("displayOff"), "battery rechecked when display action becomes possible")

    for elapsed in [5, 60] {
        (s, f, pass) = make { $0.delay = 0; $0.duration = 1; $0.sleepWhenDone = true }
        s.start(); pass(2); f.screenLocked = false; pass(Double(elapsed - 2))
        check(s.phase == .idle && s.message == "Stopped on unlock" && !f.log.contains("sleep"),
              "missed unlock detected at \(elapsed)s")
    }
    (s, f, pass) = make { $0.delay = 0; $0.lock = false; $0.displayOff = false }
    f.screenLocked = false; s.start(); pass(5)
    check(s.phase == .running, "unlocked start is not mistaken for a return")
    f.screenLocked = true; pass(5); f.screenLocked = false; pass(5)
    check(s.phase == .idle, "manual lock and return are reconciled")
    (s, f, pass) = make { $0.delay = 0; $0.stopOnUnlock = false }
    s.start(); pass(2); f.screenLocked = false; pass(30)
    check(s.phase == .running, "polling respects disabled stop on unlock")
    s.stop()

    (s, f, pass) = make { $0.delay = 0 }
    f.acceptsAssertion = false; s.start()
    check(s.phase == .idle && s.message != nil && f.log == ["awake"], "failed idle assertion prevents lock and display actions")
    let ups: [String: Any] = [kIOPSTypeKey: kIOPSUPSType, kIOPSCurrentCapacityKey: 100,
                              kIOPSMaxCapacityKey: 100, kIOPSPowerSourceStateKey: kIOPSACPowerValue]
    let internalSource: [String: Any] = [kIOPSTypeKey: kIOPSInternalBatteryType, kIOPSCurrentCapacityKey: 10,
                                        kIOPSMaxCapacityKey: 50, kIOPSPowerSourceStateKey: kIOPSBatteryPowerValue]
    check(MacSystem.readBattery([ups, internalSource], expected: true) == .level(20, onBattery: true), "internal battery wins over UPS")
    check(MacSystem.readBattery([ups], expected: false) == .noBattery, "desktop UPS is not a laptop battery")
    check(MacSystem.readBattery([], expected: true) == .unavailable, "missing expected battery is reported")
    check(MacSystem.readBattery([[kIOPSTypeKey: kIOPSInternalBatteryType]], expected: true) == .unavailable, "malformed battery data is reported")
    (s, f, pass) = make { $0.delay = 0 }
    f.power = .unavailable; s.start()
    check(s.phase == .idle && s.message != nil && f.log.isEmpty, "unavailable battery blocks a protected start")
    f.power = .noBattery; s.start()
    check(s.phase == .running, "Mac without internal battery can start")
    f.power = .unavailable; pass(2)
    check(s.phase == .running && !f.log.contains("displayOff"), "retry before giving up on battery reading")
    pass(3)
    check(s.phase == .idle && !f.log.contains("displayOff"), "unreadable battery stops protected session before display action")
    (s, f, pass) = make { $0.delay = 0; $0.batteryFloor = 0 }
    f.power = .unavailable; s.start()
    check(s.phase == .running && f.batteryReads == 0, "battery limit off still permits unattended work")
    s.stop()

    let prefs = UserDefaults(suiteName: suite)!
    prefs.removePersistentDomain(forName: suite)
    prefs.set(Int.max, forKey: "duration")
    prefs.set(-1, forKey: "delay")
    prefs.set(101, forKey: "batteryFloor")
    check(Options.load(prefs) == Options(), "invalid saved choices fall back to defaults")
    check(!Options(duration: 0, sleepWhenDone: true).canSleepWhenDone && Options().canSleepWhenDone,
          "only timed sessions offer sleep when done")
    for active in [false, true] {
        check(CatIcon.menuBar(active: active) === CatIcon.menuBar(active: active), "reuses menu image for active=\(active)")
    }
    check(CatIcon.menuBar(active: false) !== CatIcon.menuBar(active: true), "idle and active images remain distinct")

    var status = SMAppService.Status.notRegistered
    var reject = true
    let login = LoginItem(status: { status }, setEnabled: { enabled in
        if reject { throw CocoaError(.fileWriteNoPermission) }
        status = enabled ? .enabled : .notRegistered
    })
    login.toggle()
    check(!login.isOn && login.message != nil, "registration failure is visible")
    reject = false; login.toggle()
    check(login.isOn && login.message == nil, "successful retry clears login error")
    reject = true; login.toggle()
    check(login.isOn && login.message != nil, "failed removal preserves login state")
    status = .requiresApproval
    let pending = LoginItem(status: { status }, setEnabled: { _ in })
    check(!pending.isOn && pending.message?.contains("System Settings") == true, "pending approval explains where to enable login")
    status = .enabled
    pending.refresh()
    check(pending.isOn && pending.message == nil, "activation refresh observes approval in System Settings")
    (s, f, pass) = make { $0.duration = 240; $0.lock = false }
    let again = Session(system: f, defaults: UserDefaults(suiteName: suite)!)
    check(again.options.duration == 240 && !again.options.lock, "options are remembered")
    UserDefaults().removePersistentDomain(forName: suite)
    if failed == 0 {
        let mac = MacSystem()
        check(mac.battery() != .unavailable, "local battery status can be determined")
        check(mac.keepAwake(), "macOS accepts idle-sleep assertion")
        let pid = "pid \(ProcessInfo.processInfo.processIdentifier)("
        func held() -> Bool? {
            let p = Process()
            p.executableURL = URL(fileURLWithPath: "/usr/bin/pmset")
            p.arguments = ["-g", "assertions"]
            let pipe = Pipe()
            p.standardOutput = pipe
            do { try p.run() } catch { return nil }
            let out = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
            p.waitUntilExit()
            guard p.terminationStatus == 0 else { return nil }
            return out.split(separator: "\n").contains {
                $0.contains(pid) && $0.contains("PreventUserIdleSystemSleep") && $0.contains("Insomania")
            }
        }
        check(held() == true, "pmset confirms our idle-sleep assertion")
        mac.allowSleep()
        check(held() == false, "pmset confirms release")
    }
    print(failed == 0 ? "all passed" : "\(failed) failed")
    if failed > 0 { exit(EXIT_FAILURE) }
}
MainActor.assumeIsolated { run() }
