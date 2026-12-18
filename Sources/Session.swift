import AppKit
import IOKit.ps
import IOKit.pwr_mgt
import Observation

/// What the person chose. Saved between launches.
struct Options: Equatable {
    var delay = 5                 // seconds before locking / turning the display off
    var duration = 600            // minutes to stay awake; 0 means until stopped
    var lock = true
    var displayOff = true
    var sleepWhenDone = false
    var stopOnUnlock = true
    var batteryFloor = 20         // percent; 0 means never stop for battery

    static func load(_ d: UserDefaults) -> Options {
        var o = Options()
        if let v = d.object(forKey: "delay") as? Int { o.delay = v }
        if let v = d.object(forKey: "duration") as? Int { o.duration = v }
        if let v = d.object(forKey: "lock") as? Bool { o.lock = v }
        if let v = d.object(forKey: "displayOff") as? Bool { o.displayOff = v }
        if let v = d.object(forKey: "sleepWhenDone") as? Bool { o.sleepWhenDone = v }
        if let v = d.object(forKey: "stopOnUnlock") as? Bool { o.stopOnUnlock = v }
        if let v = d.object(forKey: "batteryFloor") as? Int { o.batteryFloor = v }
        return o
    }

    func save(_ d: UserDefaults) {
        d.set(delay, forKey: "delay"); d.set(duration, forKey: "duration")
        d.set(lock, forKey: "lock"); d.set(displayOff, forKey: "displayOff")
        d.set(sleepWhenDone, forKey: "sleepWhenDone"); d.set(batteryFloor, forKey: "batteryFloor")
        d.set(stopOnUnlock, forKey: "stopOnUnlock")
    }
}

/// The things that touch the Mac, kept separate so a test can replace them.
@MainActor
protocol System {
    func keepAwake() -> Bool
    func allowSleep()
    func lockScreen() -> Bool
    func turnDisplayOff()
    func sleepNow()
    func battery() -> (percent: Int, onBattery: Bool)?
}

@MainActor
final class MacSystem: System {
    private var assertions: [IOPMAssertionID] = []

    /// The same requests `caffeinate -is` makes. macOS drops them if the app quits or crashes.
    func keepAwake() -> Bool {
        allowSleep()
        for type in ["PreventUserIdleSystemSleep", "PreventSystemSleep"] {
            var id = IOPMAssertionID(0)
            let ok = IOPMAssertionCreateWithName(type as CFString, IOPMAssertionLevel(kIOPMAssertionLevelOn),
                                                 "Insomania is keeping your tasks running" as CFString, &id)
            if ok == kIOReturnSuccess { assertions.append(id) }
        }
        return !assertions.isEmpty
    }

    func allowSleep() {
        assertions.forEach { IOPMAssertionRelease($0) }
        assertions.removeAll()
    }

    /// Not a public macOS function, so a future update could remove it.
    static let lockFunction: (@convention(c) () -> Void)? = {
        guard let handle = dlopen("/System/Library/PrivateFrameworks/login.framework/Versions/Current/login", RTLD_NOW),
              let symbol = dlsym(handle, "SACLockScreenImmediate") else { return nil }
        return unsafeBitCast(symbol, to: (@convention(c) () -> Void).self)
    }()

    func lockScreen() -> Bool {
        guard let lock = Self.lockFunction else { return false }
        lock()
        return true
    }

    func turnDisplayOff() { pmset("displaysleepnow") }
    func sleepNow() { pmset("sleepnow") }

    private func pmset(_ argument: String) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/pmset")
        process.arguments = [argument]
        try? process.run()
    }

    func battery() -> (percent: Int, onBattery: Bool)? {
        let info = IOPSCopyPowerSourcesInfo().takeRetainedValue()
        for source in IOPSCopyPowerSourcesList(info).takeRetainedValue() as [CFTypeRef] {
            guard let d = IOPSGetPowerSourceDescription(info, source)?.takeUnretainedValue() as? [String: Any],
                  let now = d[kIOPSCurrentCapacityKey] as? Int, let max = d[kIOPSMaxCapacityKey] as? Int, max > 0
            else { continue }
            return (now * 100 / max, d[kIOPSPowerSourceStateKey] as? String == kIOPSBatteryPowerValue)
        }
        return nil
    }
}

@MainActor @Observable
final class Session {
    enum Phase: Equatable { case idle, starting, running }

    var options: Options { didSet { options.save(defaults) } }
    private(set) var phase = Phase.idle
    /// Seconds until the screen locks or turns off.
    private(set) var countdown = 0
    /// Seconds left; nil when running until stopped.
    private(set) var remaining: Int?
    /// Why the last session ended or what went wrong.
    private(set) var message: String?

    var onLockFailure: (() -> Void)?

    static func menuBarTime(_ seconds: Int) -> String {
        let minutes = (seconds + 59) / 60
        return String(format: " %d:%02d", minutes / 60, minutes % 60)
    }

    private let system: System
    private let defaults: UserDefaults
    private let now: () -> Date
    private var startAt = Date.distantPast
    private var endAt: Date?
    private var displayOffAt: Date?
    private var timer: Timer?

    init(system: System, defaults: UserDefaults = .standard, now: @escaping () -> Date = Date.init) {
        self.system = system
        self.defaults = defaults
        self.now = now
        options = Options.load(defaults)
    }

    private var batteryTooLow: Int? {
        guard options.batteryFloor > 0, let b = system.battery(), b.onBattery, b.percent <= options.batteryFloor
        else { return nil }
        return b.percent
    }

    func start() {
        guard phase == .idle else { return }
        message = nil
        if let percent = batteryTooLow {
            message = "Battery is at \(percent)%. Plug in the charger first."
            return
        }
        guard system.keepAwake() else { message = "macOS refused to keep the Mac awake."; return }
        phase = .starting
        startAt = now().addingTimeInterval(TimeInterval(options.delay))
        endAt = options.duration > 0 ? startAt.addingTimeInterval(TimeInterval(options.duration * 60)) : nil
        displayOffAt = nil
        tick()
        guard phase != .idle else { return }
        let timer = Timer(timeInterval: 0.5, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    func stop(_ reason: String? = nil) {
        timer?.invalidate(); timer = nil
        system.allowSleep()
        phase = .idle; countdown = 0; remaining = nil; endAt = nil; displayOffAt = nil
        message = reason
    }

    /// The person is back, so the Mac no longer needs to be kept awake.
    func unlocked() {
        guard phase == .running, options.stopOnUnlock else { return }
        stop("Stopped on unlock")
    }

    func tick() {
        guard phase != .idle else { return }
        if let percent = batteryTooLow {
            stop("Stopped at \(percent)% battery")
            return
        }
        let time = now()
        if phase == .starting {
            countdown = max(0, Int(startAt.timeIntervalSince(time).rounded(.up)))
            if time >= startAt {
                phase = .running
                if options.lock && !system.lockScreen() {
                    stop("Couldn’t lock the screen. Press Control-Command-Q.")
                    onLockFailure?()
                    return
                }
                // A short gap, so the lock screen is up before the display goes dark.
                if options.displayOff { displayOffAt = time.addingTimeInterval(options.lock ? 2 : 0) }
            }
        }
        if let at = displayOffAt, time >= at { displayOffAt = nil; system.turnDisplayOff() }
        remaining = endAt.map { max(0, Int($0.timeIntervalSince(max(time, startAt)).rounded(.up))) }
        if let endAt, time >= endAt {
            let sleep = options.sleepWhenDone
            stop("Finished")
            if sleep { system.sleepNow() }
        }
    }
}
