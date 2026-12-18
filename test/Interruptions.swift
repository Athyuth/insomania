import Foundation
import Observation

/// Exercise ordering that cannot be represented by a matrix of static panel choices.
@MainActor
func checkInterruptions(_ check: (Bool, String) -> Void) {
    let suite = "insomania.events." + UUID().uuidString
    let prefs = UserDefaults(suiteName: suite)!
    defer { prefs.removePersistentDomain(forName: suite) }

    var time = ContinuousClock.now
    let fake = Fake()
    let session = Session(system: fake, defaults: prefs, now: { time })
    func step(_ seconds: Double) {
        time += .seconds(seconds)
        session.tick()
    }
    func start(_ options: Options = Options(delay: 0, duration: 30, sleepWhenDone: true)) {
        session.stop()
        while !session.warnings.isEmpty { session.acknowledgeWarning() }
        fake.log = []
        fake.screenLocked = true
        fake.power = .level(80, onBattery: false)
        session.options = options
        session.start()
    }

    start()
    step(2)
    session.willSleep()
    time += .seconds(1793.5)
    session.didWake()
    step(5)
    check(session.phase == .idle && !fake.log.contains("sleep"), "wake protection uses expiry even if the callback crosses the boundary")

    start()
    step(2)
    step(1799.1)
    check(fake.log.last == "sleep", "ordinary 1.1-second timer delay honors sleep when done")
    start()
    step(2)
    session.willSleep()
    step(90)
    check(session.remaining == 1708 && session.phase == .running, "resumed timer recovers without wake notification")
    step(1708)
    check(fake.log.last == "sleep", "recovered session still ends normally")
    start()
    session.willSleep()
    step(2000)
    check(session.phase == .idle && !fake.log.contains("sleep"), "missing wake does not replay expired sleep")

    fake.onLock = { time += .seconds(7) }
    start()
    check(session.phase == .idle && !fake.log.contains("displayOff") && session.warnings.count == 1,
          "blocking lock call cannot bypass five-second timeout")
    fake.onLock = nil
    session.stop()
    check(session.warnings.count == 1, "stop preserves unseen warning")
    session.acknowledgeWarning()
    check(session.warnings.isEmpty, "explicit acknowledgement clears warning")

    fake.onLock = { fake.screenLocked = false }
    start(Options(delay: 0, stopOnUnlock: false))
    check(session.phase == .verifyingLock, "verification still pending before fast unlock")
    session.unlocked()
    step(6)
    check(session.phase == .running && !fake.log.contains("displayOff") && session.warnings.isEmpty,
          "fast return with stop disabled keeps the job awake")
    fake.onLock = nil
    start()
    session.unlocked()
    step(2)
    check(session.phase == .running && fake.log.last == "displayOff", "old unlock while currently locked is ignored")
    fake.screenLocked = nil
    step(3)
    check(session.phase == .running, "unknown lock reading does not end a job")
    fake.screenLocked = true
    step(5)
    fake.screenLocked = false
    step(5)
    check(session.phase == .idle, "confirmed unlock after unknown state stops normally")
    start()
    fake.screenLocked = nil
    step(2)
    check(!fake.log.contains("displayOff"), "unknown lock prevents display command")
    fake.screenLocked = true
    step(0.5)
    check(fake.log.last == "displayOff", "display command resumes after timely confirmation")
    fake.screenLocked = nil
    step(1797.5)
    check(!fake.log.contains("sleep") && session.phase == .idle, "unknown lock at expiry does not force sleep")

    start()
    fake.power = .unavailable
    step(2)
    let reads = fake.batteryReads
    step(0.5)
    check(fake.batteryReads == reads && !fake.log.contains("release"), "transient battery outage retains assertion between retries")
    fake.power = .level(70, onBattery: true)
    step(0.5)
    check(fake.log.last == "displayOff" && session.phase == .running, "valid battery retry resumes pending action")
    fake.power = .unavailable
    step(30)
    fake.power = .level(10, onBattery: true)
    step(1)
    check(session.phase == .idle, "low battery during retry stops immediately")
    check(!MacSystem.batteryExpected(previouslySeen: false, hasLid: false, complete: true),
          "batteryless desktops and virtual machines need no model list")
    check(MacSystem.batteryExpected(previouslySeen: false, hasLid: true, complete: true) &&
          MacSystem.batteryExpected(previouslySeen: false, hasLid: nil, complete: true) &&
          MacSystem.batteryExpected(previouslySeen: true, hasLid: false, complete: true) &&
          MacSystem.batteryExpected(previouslySeen: false, hasLid: false, complete: false),
          "lid, unknown hardware, prior battery or incomplete data retains battery protection")

    start()
    fake.releaseWorks = false
    session.stop()
    check(session.warnings.count == 1 && fake.log.last == "release", "failed release retains diagnostics")
    fake.releaseWorks = true
    step(1)
    check(Array(fake.log.suffix(2)) == ["release", "release"], "failed idle assertion release is retried")
    start()
    step(2)
    let before = fake.cancelled
    session.stop()
    check(fake.cancelled == before + 1, "stop cancels in-flight display command")
    start()
    step(2)
    step(1798)
    let afterSleep = fake.cancelled
    session.start()
    check(fake.cancelled == afterSleep + 1, "restart cancels pending sleep command")
    session.stop()

    // A real unlock can precede the change in the session dictionary.
    start()
    step(2)
    session.unlocked()
    fake.screenLocked = nil
    step(0.5)
    check(session.phase == .idle && session.message == "Stopped on unlock",
          "early unlock is reconciled when the locked flag disappears")

    fake.onLock = { fake.screenLocked = nil }
    start(Options(delay: 0, stopOnUnlock: false))
    session.unlocked()
    step(1)
    check(session.phase == .verifyingLock, "unknown notification cannot bypass verification")
    step(4)
    check(session.phase == .idle && session.warnings.first?.contains("lock") == true,
          "unconfirmed lock still times out with stop on unlock disabled")
    fake.onLock = nil

    start()
    session.willSleep()
    step(90)
    session.stop()
    session.options.delay = 5
    session.start()
    session.didWake()
    check(session.phase == .starting, "old wake cannot cancel a new countdown")
    step(5)
    check(session.phase == .running, "new session starts normally after old wake")
    start()
    step(2)
    session.willSleep()
    time += .seconds(1788)
    session.didWake()
    step(7)
    session.didWake()
    step(3)
    check(fake.log.last == "sleep", "duplicate wake does not extend sleep suppression")

    start()
    fake.screenLocked = nil
    step(2)
    step(4)
    check(session.phase == .running && !fake.log.contains("displayOff") &&
          session.warnings.first?.contains("display") == true, "expired display request is reported")
    check(!session.canPresentWarning, "known lock defers warning activation even if the flag is missing")
    session.unlocked()
    check(session.canPresentWarning && !session.warnings.isEmpty, "unlock makes the warning available")
    fake.lockWorks = false
    session.start()
    check(session.warnings.count == 2 && session.warnings.first?.contains("lock") == true,
          "lock failure outranks an older display warning")
    session.acknowledgeWarning()
    check(session.warnings.first?.contains("display") == true, "older warning remains available")
    fake.lockWorks = true

    fake.onLock = { fake.screenLocked = nil }
    start()
    step(4)
    fake.screenLocked = true
    fake.power = .unavailable
    step(0.5)
    fake.power = .level(70, onBattery: true)
    step(1)
    check(session.phase == .running && !fake.log.contains("displayOff") && !session.warnings.isEmpty,
          "combined lock and battery delays cannot silently discard display off")
    fake.onLock = nil
    start()
    step(2)
    fake.releaseWorks = false
    step(1798)
    check(session.phase == .releasing && session.menu.active && !fake.log.contains("sleep"),
          "failed release keeps active status until the assertion is gone")
    step(0.5)
    check(fake.log.filter { $0 == "release" }.count == 1, "release does not retry every timer tick")
    step(0.5)
    step(1)
    check(fake.log.filter { $0 == "release" }.count == 2, "release retry backs off after another failure")
    fake.releaseWorks = true
    step(1)
    check(session.phase == .idle && !session.menu.active && session.warnings.isEmpty &&
          Array(fake.log.suffix(2)) == ["release", "sleep"], "successful recovery clears warning and sleeps once")
    step(1)
    check(fake.log.filter { $0 == "sleep" }.count == 1, "recovered sleep cannot replay")

    for interruption in ["wake", "unlock", "stale", "battery"] {
        start()
        step(2)
        fake.releaseWorks = false
        step(1798)
        switch interruption {
        case "wake": session.willSleep(); session.didWake()
        case "unlock": fake.screenLocked = nil; session.unlocked()
        case "battery": fake.power = .level(10, onBattery: true)
        default: break
        }
        fake.releaseWorks = true
        step(interruption == "stale" ? 6 : 1)
        check(session.phase == .idle && !fake.log.contains("sleep"), "release recovery skips unsafe sleep after \(interruption)")
    }

    fake.commandRunning = true
    start(Options(delay: 0, lock: false))
    check(session.phase == .starting && fake.log == ["awake"], "restart waits for the cancelled child while holding idle prevention")
    fake.commandRunning = false
    step(0.5)
    check(fake.log == ["awake", "displayOff"], "new display action runs only after previous process exit")
    fake.commandRunning = true
    start()
    step(5)
    check(session.phase == .idle && !fake.log.contains("lock") && !session.warnings.isEmpty,
          "stalled previous command prevents overlapping power actions")
    fake.commandRunning = false

    prefs.removePersistentDomain(forName: suite)
    for key in ["duration", "delay", "batteryFloor"] { prefs.set(false, forKey: key) }
    prefs.set(0, forKey: "lock")
    check(Options.load(prefs) == Options(), "Boolean and numeric settings cannot masquerade as one another")

    start()
    @MainActor final class Counter { var count = 0 }
    let changes = Counter()
    withObservationTracking {
        _ = session.menu
    } onChange: {
        MainActor.assumeIsolated { changes.count += 1 }
    }
    step(1)
    step(20)
    check(changes.count == 0 && session.menu.title == " 0:30", "no menu invalidation within a displayed minute")
    step(39)
    check(changes.count == 1 && session.menu.title == " 0:29", "minute boundary invalidates the menu once")
    session.stop()
    check(!session.menu.active && session.menu.title.isEmpty, "menu resets on stop")

    let hint = Hint()
    hint.hover("session", label: "Start", inside: true)
    hint.update("session", label: "Stop")
    check(hint.text == "Stop", "hover updates without moving the mouse")
    hint.hover("login", label: "Login", inside: true)
    hint.hover("session", label: "Stop", inside: false)
    hint.update("session", label: "Start")
    check(hint.text == "Login", "stale hover events cannot replace the current control")
}

@MainActor
func checkPowerProcesses(_ check: (Bool, String) -> Void) {
    var cleanup: Bool?
    Task { @MainActor in
        cleanup = await PowerCommand.waitForExit(maxWait: .milliseconds(60), running: { true })
    }
    var outcomes: [Bool] = []
    let sleeper = MacSystem.runPowerCommand(URL(fileURLWithPath: "/bin/sleep"), ["5"]) { outcomes.append($0) }
    sleeper.cancel()
    let stubborn = MacSystem.runPowerCommand(URL(fileURLWithPath: "/bin/sh"),
        ["-c", "trap '' TERM; exec /bin/sleep 5"], timeout: .milliseconds(150)) { outcomes.append($0) }
    let limit = ContinuousClock.now + .seconds(2)
    while (sleeper.isRunning || stubborn.isRunning || outcomes.isEmpty) && ContinuousClock.now < limit {
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.02))
    }
    check(cleanup == false, "unresponsive child cannot block cleanup indefinitely")
    check(!sleeper.isRunning, "cancelled process actually exits")
    check(!stubborn.isRunning && outcomes == [false], "timeout confirms child exit and reports failure once")
}
