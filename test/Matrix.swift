import Foundation

/// Exercise the full set of panel choices with a simulated clock and no real power actions.
@MainActor
func checkSettingsMatrix() -> Bool {
    let suite = "insomania.matrix." + UUID().uuidString
    let defaults = UserDefaults(suiteName: suite)!
    defer { defaults.removePersistentDomain(forName: suite) }

    func exercise(_ options: Options) -> Bool {
        let fake = Fake()
        fake.screenLocked = options.lock
        var time = ContinuousClock.now
        let session = Session(system: fake, defaults: defaults, now: { time })
        session.options = options
        session.start()
        defer { if session.phase != .idle { session.stop() } }
        time += .seconds(options.delay)
        session.tick()
        time += .seconds(2)
        session.tick()

        var expected = ["awake"]
        if options.lock { expected.append("lock") }
        if options.displayOff { expected.append("displayOff") }
        guard session.phase == .running, fake.log == expected, Options.load(defaults) == options else {
            return false
        }

        if options.duration == 0 {
            time += .seconds(86400)
            session.tick()
            guard session.phase == .running, session.remaining == nil else { return false }
            fake.screenLocked = false
            session.unlocked()
            if options.stopOnUnlock { expected.append("release") }
        } else {
            time += .seconds(options.duration * 60 - 2)
            session.tick()
            expected.append("release")
            if options.sleepWhenDone { expected.append("sleep") }
        }
        return fake.log == expected && (session.phase == .idle) == (options.duration > 0 || options.stopOnUnlock)
    }

    var count = 0
    for delay in Options.delays {
        for duration in Options.durations {
            for floor in Options.floors {
                for flags in 0..<16 {
                    let options = Options(delay: delay, duration: duration, lock: flags & 1 != 0,
                                          displayOff: flags & 2 != 0, sleepWhenDone: flags & 4 != 0,
                                          stopOnUnlock: flags & 8 != 0, batteryFloor: floor)
                    guard exercise(options) else { print("Unexpected behavior for", options); return false }
                    count += 1
                }
            }
        }
    }
    print("Exercised", count, "settings combinations")
    return count == 4800
}
