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

    static let delays = [0, 5, 10, 30, 60, 300]
    static let durations = [30, 60, 120, 240, 360, 480, 600, 720, 1440, 0]
    static let floors = [0, 10, 20, 30, 50]
    var canSleepWhenDone: Bool { duration > 0 }

    static func load(_ d: UserDefaults) -> Options {
        var o = Options()
        if let v = d.object(forKey: "delay") as? Int, delays.contains(v) { o.delay = v }
        if let v = d.object(forKey: "duration") as? Int, durations.contains(v) { o.duration = v }
        if let v = d.object(forKey: "lock") as? Bool { o.lock = v }
        if let v = d.object(forKey: "displayOff") as? Bool { o.displayOff = v }
        if let v = d.object(forKey: "sleepWhenDone") as? Bool { o.sleepWhenDone = v }
        if let v = d.object(forKey: "stopOnUnlock") as? Bool { o.stopOnUnlock = v }
        if let v = d.object(forKey: "batteryFloor") as? Int, floors.contains(v) { o.batteryFloor = v }
        return o
    }

    func save(_ d: UserDefaults) {
        d.set(delay, forKey: "delay"); d.set(duration, forKey: "duration")
        d.set(lock, forKey: "lock"); d.set(displayOff, forKey: "displayOff")
        d.set(sleepWhenDone, forKey: "sleepWhenDone"); d.set(batteryFloor, forKey: "batteryFloor")
        d.set(stopOnUnlock, forKey: "stopOnUnlock")
    }
}

enum BatteryReading: Equatable {
    case noBattery, unavailable
    case level(Int, onBattery: Bool)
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
    func battery() -> BatteryReading
}

@MainActor
final class MacSystem: System {
    private var assertion: IOPMAssertionID?
    private var hasInternalBattery = false

    func keepAwake() -> Bool {
        allowSleep()
        var id = IOPMAssertionID(0)
        guard IOPMAssertionCreateWithName(kIOPMAssertPreventUserIdleSystemSleep as CFString,
            IOPMAssertionLevel(kIOPMAssertionLevelOn), "Insomania is keeping your tasks running" as CFString,
            &id) == kIOReturnSuccess else { return false }
        assertion = id
        return true
    }

    func allowSleep() {
        if let assertion { IOPMAssertionRelease(assertion) }
        assertion = nil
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
        Self.runPowerCommand(URL(fileURLWithPath: "/usr/bin/pmset"), [action.rawValue], completion: completion)
    }

    static func runPowerCommand(_ executable: URL, _ arguments: [String], timeout: Duration = .seconds(10),
                                completion: @escaping PowerCompletion) {
        let process = Process()
        process.executableURL = executable
        process.arguments = arguments
        do { try process.run() }
        catch { completion(false); return }
        let deadline = ContinuousClock.now + timeout
        Task { @MainActor in
            while process.isRunning {
                if ContinuousClock.now >= deadline {
                    process.terminate()
                    completion(false)
                    return
                }
                try? await Task.sleep(for: .milliseconds(50))
            }
            completion(process.terminationReason == .exit && process.terminationStatus == 0)
        }
    }

    func battery() -> BatteryReading {
        guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let sources = IOPSCopyPowerSourcesList(info)?.takeRetainedValue() as? [CFTypeRef]
        else { return .unavailable }
        let descriptions = sources.compactMap {
            IOPSGetPowerSourceDescription(info, $0)?.takeUnretainedValue() as? [String: Any]
        }
        if !hasInternalBattery {
            let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSmartBattery"))
            if service != 0 { IOObjectRelease(service); hasInternalBattery = true }
        }
        if descriptions.contains(where: { $0[kIOPSTypeKey] as? String == kIOPSInternalBatteryType }) {
            hasInternalBattery = true
        }
        return Self.readBattery(descriptions, expected: hasInternalBattery || descriptions.count != sources.count)
    }

    static func readBattery(_ sources: [[String: Any]], expected: Bool) -> BatteryReading {
        guard let d = sources.first(where: { $0[kIOPSTypeKey] as? String == kIOPSInternalBatteryType }) else {
            return expected ? .unavailable : .noBattery
        }
        guard let now = d[kIOPSCurrentCapacityKey] as? Int, let max = d[kIOPSMaxCapacityKey] as? Int,
              max > 0, (0...max).contains(now),
              let state = d[kIOPSPowerSourceStateKey] as? String,
              state == kIOPSBatteryPowerValue || state == kIOPSACPowerValue else { return .unavailable }
        return .level(Int(Double(now) * 100 / Double(max)), onBattery: state == kIOPSBatteryPowerValue)
    }
}

@MainActor @Observable
final class Session {
    enum Phase: Equatable { case idle, starting, verifyingLock, running }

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
    private var nextBatteryCheck = ContinuousClock.now
    private var nextLockCheck = ContinuousClock.now
    private var observedLock = false
    private var suspended = false
    private var suppressSleepUntil: ContinuousClock.Instant?
    private var sessionID = UUID()
    private var timer: Timer?

    init(system: System, defaults: UserDefaults = .standard, now: @escaping () -> ContinuousClock.Instant = { .now }) {
        self.system = system
        self.defaults = defaults
        self.now = now
        options = Options.load(defaults)
    }

    private func checkBattery(at time: ContinuousClock.Instant) -> Bool {
        nextBatteryCheck = time + .seconds(30)
        guard options.batteryFloor > 0 else { return true }
        let reason: String
        switch system.battery() {
        case .unavailable:
            reason = "Can’t check the battery limit. Try again or turn the limit off."
        case .level(let percent, true) where percent <= options.batteryFloor:
            reason = "Battery is at \(percent)%. Plug in the charger first."
        default: return true
        }
        if phase == .idle { message = reason }
        else { stop(reason); onWarning?() }
        return false
    }

    func start() {
        guard phase == .idle, !suspended else { return }
        sessionID = UUID()
        message = nil
        let time = now()
        guard checkBattery(at: time) else { return }
        guard system.keepAwake() else { message = "macOS refused to keep the Mac awake."; return }
        phase = .starting
        observedLock = false
        nextLockCheck = time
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

    func willSleep() {
        suspended = true
        cancelPendingActions()
    }

    private func cancelPendingActions() {
        if phase == .starting || phase == .verifyingLock {
            stop("Cancelled because the Mac slept.")
        }
        displayOffAt = nil
    }

    func didWake() {
        suspended = false
        cancelPendingActions()
        let time = now()
        suppressSleepUntil = time + .seconds(5)
        nextBatteryCheck = time
        nextLockCheck = time
        tick()
    }

    func unlocked() {
        guard phase == .running || phase == .verifyingLock else { return }
        if options.stopOnUnlock { stop(message ?? "Stopped on unlock"); return }
        if phase == .verifyingLock { lockFailed(); return }
        observedLock = false
        displayOffAt = nil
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
        guard phase != .idle, !suspended else { return }
        let time = now()
        let expired = endAt.map { time >= $0 } ?? false

        // A delayed timer must never turn a missed lock deadline into a success.
        if phase == .verifyingLock, let deadline = lockDeadline, time >= deadline || expired {
            lockFailed()
            return
        }
        if expired, let endAt {
            let sleep = phase == .running && options.sleepWhenDone &&
                time - endAt <= .seconds(1) && time >= (suppressSleepUntil ?? time)
            if sleep {
                if options.stopOnUnlock && observedLock && !system.screenLocked { unlocked(); return }
                guard checkBattery(at: time) else { return }
            }
            stop("Finished")
            if sleep { perform(.sleep) }
            return
        }

        remaining = endAt.map { secondsLeft($0 - max(time, startAt)) }
        let startingNow = phase == .starting && time >= startAt
        if startingNow && time - startAt > .seconds(5) {
            stop("Cancelled because the countdown was interrupted.")
            return
        }
        let batteryDue = time >= nextBatteryCheck || (startingNow && options.delay > 0)
        if batteryDue && !checkBattery(at: time) { return }

        if phase == .starting {
            countdown = secondsLeft(startAt - time)
            guard startingNow else { return }
            if options.lock {
                phase = .verifyingLock
                lockDeadline = time + .seconds(5)
                guard system.lockScreen() else { lockFailed(); return }
            } else {
                phase = .running
            }
            if options.displayOff { displayOffAt = time + .seconds(options.lock ? 2 : 0) }
        }

        if phase == .verifyingLock {
            guard system.screenLocked else { return }
            observedLock = true
            nextLockCheck = time + .seconds(5)
            lockDeadline = nil
            phase = .running
        }

        if let at = displayOffAt, time >= at {
            displayOffAt = nil
            if time - at <= .seconds(3) {
                if options.lock && !system.screenLocked { unlocked(); return }
                if !startingNow && !batteryDue && !checkBattery(at: time) { return }
                perform(.displayOff)
            }
        }

        // Also catch manual locks when automatic locking is disabled.
        if options.stopOnUnlock && time >= nextLockCheck {
            nextLockCheck = time + .seconds(5)
            let locked = system.screenLocked
            if observedLock && !locked { unlocked(); return }
            observedLock = locked
        }
    }
}
