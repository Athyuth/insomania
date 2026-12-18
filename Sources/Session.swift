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

enum PowerAction: String {
    case displayOff = "displaysleepnow"
    case sleep = "sleepnow"
}

typealias PowerCompletion = @MainActor @Sendable (Bool) -> Void

/// The things that touch the Mac, kept separate so a test can replace them.
@MainActor
protocol System {
    func keepAwake() -> Bool
    func allowSleep()
    func lockScreen() -> Bool
    var screenLocked: Bool { get }
    func perform(_ action: PowerAction, completion: @escaping PowerCompletion)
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

    // This session key is undocumented. Missing data cannot confirm a lock.
    var screenLocked: Bool {
        let session = CGSessionCopyCurrentDictionary() as? [String: Any]
        return session?["CGSSessionScreenIsLocked"] as? Bool == true
    }

    func perform(_ action: PowerAction, completion: @escaping PowerCompletion) {
        Self.runPowerCommand(URL(fileURLWithPath: "/usr/bin/pmset"), action, completion: completion)
    }

    static func runPowerCommand(_ executable: URL, _ action: PowerAction, completion: @escaping PowerCompletion) {
        let process = Process()
        process.executableURL = executable
        process.arguments = [action.rawValue]
        process.terminationHandler = { task in
            let success = task.terminationReason == .exit && task.terminationStatus == 0
            Task { @MainActor in completion(success) }
        }
        do { try process.run() }
        catch { completion(false) }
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

    var onWarning: (() -> Void)?

    static func menuBarTime(_ seconds: Int) -> String {
        let minutes = (seconds + 59) / 60
        return String(format: " %d:%02d", minutes / 60, minutes % 60)
    }

    private let system: System
    private let defaults: UserDefaults
    private let now: () -> ContinuousClock.Instant
    private var startAt = ContinuousClock.now
    private var endAt: ContinuousClock.Instant?
    private var displayOffAt: ContinuousClock.Instant?
    private var lockDeadline: ContinuousClock.Instant?
    private var nextBatteryCheck: ContinuousClock.Instant?
    private var sessionID = UUID()
    private var timer: Timer?

    init(system: System, defaults: UserDefaults = .standard, now: @escaping () -> ContinuousClock.Instant = { .now }) {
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
        sessionID = UUID()
        message = nil
        if let percent = batteryTooLow {
            message = "Battery is at \(percent)%. Plug in the charger first."
            return
        }
        guard system.keepAwake() else { message = "macOS refused to keep the Mac awake."; return }
        phase = .starting
        let time = now()
        nextBatteryCheck = time + .seconds(30)
        startAt = time + .seconds(options.delay)
        endAt = options.duration > 0 ? startAt + .seconds(options.duration * 60) : nil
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
        lockDeadline = nil
        message = reason
    }

    /// The person is back, so the Mac no longer needs to be kept awake.
    func unlocked() {
        guard phase == .running else { return }
        lockDeadline = nil
        displayOffAt = nil
        guard options.stopOnUnlock else { return }
        stop(message ?? "Stopped on unlock")
    }

    private func perform(_ action: PowerAction) {
        let id = sessionID
        system.perform(action) { [weak self] success in
            guard let self, !success, self.sessionID == id else { return }
            if action == .displayOff && self.phase != .running { return }
            self.message = action == .sleep ? "Couldn’t put the Mac to sleep." : "Couldn’t turn off the display."
            self.onWarning?()
        }
    }

    private func lockFailed() {
        stop("Couldn’t confirm the screen lock. Press Control-Command-Q.")
        onWarning?()
    }

    private func secondsLeft(_ duration: Duration) -> Int {
        let parts = duration.components
        return max(0, Int(parts.seconds) + (parts.attoseconds > 0 ? 1 : 0))
    }

    func tick() {
        guard phase != .idle else { return }
        let time = now()
        // Never replay missed actions on wake. Allow a little timer jitter at completion.
        if let endAt, time >= endAt {
            let sleep = phase == .running && options.sleepWhenDone &&
                time - endAt <= .seconds(5) && batteryTooLow == nil
            stop("Finished")
            if sleep { perform(.sleep) }
            return
        }

        let startingNow = phase == .starting && time >= startAt
        let displayDue = displayOffAt.map { time >= $0 } ?? false
        if (startingNow && options.delay > 0) || displayDue || time >= (nextBatteryCheck ?? time) {
            nextBatteryCheck = time + .seconds(30)
            if let percent = batteryTooLow {
                stop("Stopped at \(percent)% battery")
                return
            }
        }
        if phase == .starting {
            countdown = secondsLeft(startAt - time)
            if startingNow {
                phase = .running
                if options.lock {
                    guard system.lockScreen() else { lockFailed(); return }
                    lockDeadline = time + .seconds(5)
                }
                if options.displayOff { displayOffAt = time + .seconds(options.lock ? 2 : 0) }
            }
        }
        if let deadline = lockDeadline {
            if system.screenLocked {
                lockDeadline = nil
            } else if time >= deadline {
                lockFailed()
                return
            }
        }
        if let at = displayOffAt, time >= at, lockDeadline == nil {
            displayOffAt = nil
            guard !options.lock || system.screenLocked else { lockFailed(); return }
            perform(.displayOff)
        }
        remaining = endAt.map { secondsLeft($0 - max(time, startAt)) }
    }
}
