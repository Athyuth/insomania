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
        func choice(_ key: String, _ allowed: [Int]) -> Int? {
            guard let number = d.object(forKey: key) as? NSNumber,
                  CFGetTypeID(number) != CFBooleanGetTypeID(),
                  let value = number as? Int, allowed.contains(value) else { return nil }
            return value
        }
        func flag(_ key: String) -> Bool? {
            guard let number = d.object(forKey: key) as? NSNumber,
                  CFGetTypeID(number) == CFBooleanGetTypeID() else { return nil }
            return number.boolValue
        }
        var o = Options()
        o.delay = choice("delay", delays) ?? o.delay
        o.duration = choice("duration", durations) ?? o.duration
        o.batteryFloor = choice("batteryFloor", floors) ?? o.batteryFloor
        o.lock = flag("lock") ?? o.lock
        o.displayOff = flag("displayOff") ?? o.displayOff
        o.sleepWhenDone = flag("sleepWhenDone") ?? o.sleepWhenDone
        o.stopOnUnlock = flag("stopOnUnlock") ?? o.stopOnUnlock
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

/// Keep ownership until the child exits, including after cancellation or timeout.
@MainActor
final class PowerCommand {
    private let process = Process()
    private var cancelled = false
    var isRunning: Bool { process.isRunning }

    static func waitForExit(maxWait: Duration, running: () -> Bool) async -> Bool {
        let end = ContinuousClock.now + maxWait
        while running() {
            guard ContinuousClock.now < end, !Task.isCancelled else { return false }
            try? await Task.sleep(for: .milliseconds(25))
        }
        return true
    }

    init(_ executable: URL, _ arguments: [String], timeout: Duration, completion: @escaping PowerCompletion) {
        process.executableURL = executable
        process.arguments = arguments
        do { try process.run() }
        catch { completion(false); return }
        let deadline = ContinuousClock.now + timeout
        Task {
            while isRunning && !cancelled && ContinuousClock.now < deadline {
                try? await Task.sleep(for: .milliseconds(25))
            }
            let timedOut = isRunning
            if timedOut {
                if !cancelled { process.terminate() }
                let grace = ContinuousClock.now + .milliseconds(150)
                while isRunning && ContinuousClock.now < grace {
                    try? await Task.sleep(for: .milliseconds(10))
                }
                if isRunning { kill(process.processIdentifier, SIGKILL) }
                if !(await Self.waitForExit(maxWait: .seconds(1), running: { self.isRunning })) {
                    NSLog("Insomania: power command %d did not exit after cancellation", process.processIdentifier)
                }
            }
            if !cancelled {
                completion(!timedOut && process.terminationReason == .exit && process.terminationStatus == 0)
            }
        }
    }

    func cancel() {
        cancelled = true
        if isRunning { process.terminate() }
    }
}

/// The things that touch the Mac, kept separate so a test can replace them.
@MainActor
protocol System {
    func keepAwake() -> Bool
    func allowSleep() -> Bool
    func cancelPowerCommand()
    var commandRunning: Bool { get }
    func lockScreen() -> Bool
    var screenLocked: Bool? { get }
    func perform(_ action: PowerAction, completion: @escaping PowerCompletion)
    func battery() -> BatteryReading
}

@MainActor
final class MacSystem: System {
    private var assertion: IOPMAssertionID?
    private var hasInternalBattery = false
    private var command: PowerCommand?
    var commandRunning: Bool { command?.isRunning == true }

    // IOPM defines a present clamshell-state property (even false) as a lid.
    // An inaccessible registry is different from a successful snapshot without a lid.
    private static func hasLid() -> Bool? {
        let root = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("IOPMrootDomain"))
        guard root != 0 else { return nil }
        defer { IOObjectRelease(root) }
        var snapshot: Unmanaged<CFMutableDictionary>?
        guard IORegistryEntryCreateCFProperties(root, &snapshot, nil, 0) == KERN_SUCCESS,
              let properties = snapshot?.takeRetainedValue() as? [String: Any] else { return nil }
        return properties[kAppleClamshellStateKey] != nil
    }

    static func batteryExpected(previouslySeen: Bool, hasLid: Bool?, complete: Bool) -> Bool {
        previouslySeen || hasLid != false || !complete
    }

    func keepAwake() -> Bool {
        guard allowSleep() else { return false }
        var id = IOPMAssertionID(0)
        guard IOPMAssertionCreateWithName(kIOPMAssertPreventUserIdleSystemSleep as CFString,
            IOPMAssertionLevel(kIOPMAssertionLevelOn), "Insomania is keeping your tasks running" as CFString,
            &id) == kIOReturnSuccess else { return false }
        assertion = id
        return true
    }

    @discardableResult func allowSleep() -> Bool {
        guard let assertion else { return true }
        let result = IOPMAssertionRelease(assertion)
        guard result == kIOReturnSuccess else {
            NSLog("Insomania could not release assertion %u (IOKit %d)", assertion, result)
            return false
        }
        self.assertion = nil
        return true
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
    var screenLocked: Bool? {
        let session = CGSessionCopyCurrentDictionary() as? [String: Any]
        return session?["CGSSessionScreenIsLocked"] as? Bool
    }

    func cancelPowerCommand() {
        command?.cancel()
        if !commandRunning { command = nil }
    }

    func perform(_ action: PowerAction, completion: @escaping PowerCompletion) {
        guard !commandRunning else { completion(false); return }
        cancelPowerCommand()
        command = Self.runPowerCommand(URL(fileURLWithPath: "/usr/bin/pmset"), [action.rawValue], completion: completion)
    }

    @discardableResult
    static func runPowerCommand(_ executable: URL, _ arguments: [String], timeout: Duration = .seconds(10),
                                completion: @escaping PowerCompletion) -> PowerCommand {
        PowerCommand(executable, arguments, timeout: timeout, completion: completion)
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
        let expected = Self.batteryExpected(previouslySeen: hasInternalBattery,
            hasLid: hasInternalBattery ? nil : Self.hasLid(), complete: descriptions.count == sources.count)
        return Self.readBattery(descriptions, expected: expected)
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
    enum Phase: Equatable { case idle, starting, verifyingLock, running, releasing }

    var options: Options { didSet { options.save(defaults) } }
    struct MenuState: Equatable {
        let active: Bool
        let title: String
    }
    private(set) var menu = MenuState(active: false, title: "")
    private func updateMenu() {
        let active = phase != .idle
        let value = MenuState(active: active, title: active ? remaining.map(Self.menuBarTime) ?? "" : "")
        if value != menu { menu = value }
    }

    private(set) var phase = Phase.idle { didSet { updateMenu() } }
    /// Seconds until the screen locks or turns off.
    private(set) var countdown = 0
    /// Seconds left; nil when running until stopped.
    private(set) var remaining: Int? { didSet { updateMenu() } }
    /// Why the last session ended or what went wrong.
    private(set) var message: String?

    var onWarning: (() -> Void)?
    private(set) var warnings: [String] = []

    private static let lockWarning = "Couldn’t confirm the screen lock. Retry with Control-Command-Q."
    private var manualLock = false
    var canRetryManualLock: Bool {
        phase == .idle && options.lock && warnings.first == Self.lockWarning
    }

    func retryManualLock() {
        guard canRetryManualLock else { return }
        acknowledgeWarning()
        start(manually: true)
    }
    private static let releaseWarning = "Couldn’t release the keep-awake request. Retrying."
    private var awaitingUnlock = false
    var canPresentWarning: Bool {
        !awaitingUnlock && suspendedAt == nil && system.screenLocked != true
    }

    private func warn(_ text: String) {
        message = text
        warnings.removeAll { $0 == text }
        let index = warnings.first == Self.lockWarning ? 1 : 0
        warnings.insert(text, at: index)
        onWarning?()
    }

    func acknowledgeWarning() {
        guard !warnings.isEmpty else { return }
        if message == warnings.removeFirst() { message = nil }
    }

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
    private var suspendedAt: ContinuousClock.Instant?
    private var batteryRetryUntil: ContinuousClock.Instant?
    private var unlockCheckUntil: ContinuousClock.Instant?
    private var releaseRetryAt: ContinuousClock.Instant?
    private var releaseDelay = 1
    private var pendingSleep: ContinuousClock.Instant?
    private var commandDeadline: ContinuousClock.Instant?
    private var suppressSleepUntil: ContinuousClock.Instant?
    // ContinuousClock includes system sleep. SuspendingClock excludes it.
    // Sample the difference to recover when willSleep or didWake is missing.
    private let sleepOffset: () -> Duration
    private var lastSleepOffset: Duration = .zero
    private func sleptSinceLastSample() -> Bool {
        let offset = sleepOffset()
        guard offset - lastSleepOffset > .milliseconds(100) else { return false }
        lastSleepOffset = offset
        return true
    }

    private var sessionID = UUID()
    private var timer: Timer?

    init(system: System, defaults: UserDefaults = .standard, now: @escaping () -> ContinuousClock.Instant = { .now },
         sleepOffset: (() -> Duration)? = nil) {
        let origin = ContinuousClock.now
        let awakeOrigin = SuspendingClock.now
        self.sleepOffset = sleepOffset ?? {
            (ContinuousClock.now - origin) - (SuspendingClock.now - awakeOrigin)
        }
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
            if phase != .idle {
                let deadline = batteryRetryUntil ?? time + .seconds(3)
                if time < deadline {
                    batteryRetryUntil = deadline
                    nextBatteryCheck = time + .seconds(1)
                    return false
                }
            }
            reason = "Can’t check the battery limit. Try again or turn the limit off."
        case .level(let percent, true) where percent <= options.batteryFloor:
            reason = "Battery is at \(percent)%. Plug in the charger first."
        default: batteryRetryUntil = nil; return true
        }
        if phase == .idle { message = reason }
        else if phase == .releasing { endRelease(); warn(reason) }
        else { stop(reason); warn(reason) }
        return false
    }

    func start() { start(manually: false) }

    private func start(manually: Bool) {
        guard phase == .idle else { return }
        manualLock = manually
        lastSleepOffset = sleepOffset()
        // A user-initiated start also proves the machine is awake.
        suspendedAt = nil
        suppressSleepUntil = nil
        unlockCheckUntil = nil
        awaitingUnlock = false
        system.cancelPowerCommand()
        batteryRetryUntil = nil
        sessionID = UUID()
        message = nil
        let time = now()
        guard checkBattery(at: time) else { return }
        guard system.keepAwake() else { message = "macOS refused to keep the Mac awake."; return }
        commandDeadline = system.commandRunning ? time + .seconds(5) : nil
        phase = .starting
        observedLock = false
        nextLockCheck = time
        startAt = time + .seconds(manually ? 0 : options.delay)
        endAt = options.duration > 0 ? startAt + .seconds(options.duration * 60) : nil
        displayOffAt = nil
        tick()
        guard phase != .idle else { return }
        timer?.invalidate()
        let timer = Timer(timeInterval: 0.5, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    func stop(_ reason: String? = nil) {
        if phase == .releasing {
            pendingSleep = nil
            if releaseRetryAt == nil { endRelease() }
            return
        }
        beginRelease(reason: reason, sleepDeadline: nil)
    }

    private func beginRelease(reason: String?, sleepDeadline: ContinuousClock.Instant?) {
        sessionID = UUID()
        system.cancelPowerCommand()
        pendingSleep = sleepDeadline
        countdown = 0; remaining = nil; endAt = nil; displayOffAt = nil
        lockDeadline = nil
        batteryRetryUntil = nil
        commandDeadline = nil
        unlockCheckUntil = nil
        message = reason
        releaseDelay = 1
        phase = .releasing
        attemptRelease(at: now())
    }

    private func attemptRelease(at time: ContinuousClock.Instant) {
        guard system.allowSleep() else {
            releaseRetryAt = time + .seconds(releaseDelay)
            timer?.fireDate = Date(timeIntervalSinceNow: Double(releaseDelay))
            releaseDelay = min(60, releaseDelay * 2)
            if !warnings.contains(Self.releaseWarning) { warn(Self.releaseWarning) }
            return
        }
        releaseRetryAt = nil
        warnings.removeAll { $0 == Self.releaseWarning }
        if message == Self.releaseWarning { message = "Released the keep-awake request." }
        completeRelease(at: now())
    }

    private func endRelease(_ reason: String? = nil) {
        timer?.invalidate(); timer = nil
        pendingSleep = nil
        batteryRetryUntil = nil
        phase = .idle
        if let reason { message = reason }
    }

    private func completeRelease(at time: ContinuousClock.Instant) {
        guard let deadline = pendingSleep else { endRelease(); return }
        guard suspendedAt == nil, !sleptSinceLastSample(), time - deadline <= .seconds(5) else {
            endRelease("Finished. Skipped a delayed sleep request.")
            return
        }
        if system.commandRunning || (options.stopOnUnlock && unlockCheckUntil != nil) { return }
        if batteryRetryUntil != nil && time < nextBatteryCheck { return }
        guard checkBattery(at: time) else { return }
        if options.stopOnUnlock && observedLock && system.screenLocked != true {
            endRelease("Finished. Skipped sleep because the lock could no longer be confirmed.")
            return
        }
        guard now() - deadline <= .seconds(5), !sleptSinceLastSample() else {
            endRelease("Finished. Skipped a delayed sleep request.")
            return
        }
        endRelease()
        perform(.sleep)
    }

    func willSleep() {
        guard suspendedAt == nil else { return }
        pendingSleep = nil
        suspendedAt = now()
        cancelPendingActions()
    }

    private func cancelPendingActions() {
        if phase == .starting || phase == .verifyingLock {
            stop("Cancelled because the Mac slept.")
        } else if phase == .running {
            system.cancelPowerCommand()
        }
        displayOffAt = nil
    }

    func didWake() {
        guard suspendedAt != nil || sleptSinceLastSample() else { return }
        resume(at: now())
        tick()
    }

    private func resume(at time: ContinuousClock.Instant) {
        lastSleepOffset = sleepOffset()
        pendingSleep = nil
        suspendedAt = nil
        cancelPendingActions()
        suppressSleepUntil = time + .seconds(5)
        nextBatteryCheck = time
        nextLockCheck = time
    }

    func unlocked() {
        let locked = system.screenLocked
        if locked == nil && !observedLock && !awaitingUnlock && phase != .verifyingLock { return }
        if locked == true || (phase == .verifyingLock && locked == nil) {
            guard unlockCheckUntil == nil else { return }
            // The notification can precede the dictionary change. Only use a
            // missing flag as corroboration after a previously confirmed lock.
            unlockCheckUntil = now() + .seconds(2)
            // An idle session with a queued warning has no repeating timer.
            if phase == .idle && !warnings.isEmpty {
                let id = sessionID
                Task { [weak self] in
                    for _ in 0..<8 {
                        try? await Task.sleep(for: .milliseconds(250))
                        guard let self, self.sessionID == id, self.unlockCheckUntil != nil else { return }
                        self.reconcileUnlock(at: self.now())
                    }
                }
            }
            return
        }
        handleUnlock()
    }

    private func reconcileUnlock(at time: ContinuousClock.Instant) {
        guard let until = unlockCheckUntil else { return }
        let locked = system.screenLocked
        if locked == false || (locked == nil && (observedLock || awaitingUnlock)) {
            handleUnlock()
        } else if time >= until {
            unlockCheckUntil = nil
        }
    }

    private func handleUnlock() {
        unlockCheckUntil = nil
        awaitingUnlock = false
        if phase == .releasing && options.stopOnUnlock { pendingSleep = nil }
        if phase == .idle && options.stopOnUnlock && system.commandRunning { system.cancelPowerCommand() }
        if phase == .running || phase == .verifyingLock {
            if options.stopOnUnlock {
                stop(message ?? "Stopped on unlock")
            } else {
                system.cancelPowerCommand()
                lockDeadline = nil
                phase = .running
                observedLock = false
                displayOffAt = nil
            }
        }
        if !warnings.isEmpty { onWarning?() }
    }

    private func perform(_ action: PowerAction) {
        let id = sessionID
        system.perform(action) { [weak self] success in
            guard let self, !success, self.sessionID == id else { return }
            if action == .displayOff && self.phase != .running { return }
            self.warn(action == .sleep ? "Couldn’t put the Mac to sleep." : "Couldn’t turn off the display.")
        }
    }

    private func lockFailed() {
        stop()
        warn(Self.lockWarning)
    }

    private func secondsLeft(_ duration: Duration) -> Int {
        let parts = duration.components
        return max(0, Int(parts.seconds) + (parts.attoseconds > 0 ? 1 : 0))
    }

    private func finish(at time: ContinuousClock.Instant, deadline: ContinuousClock.Instant) {
        guard phase == .running, options.sleepWhenDone else { stop("Finished"); return }
        // Compare the scheduled end, independent of when the run loop delivers this tick.
        if let until = suppressSleepUntil, deadline <= until {
            stop("Finished. Skipped sleep after waking.")
            return
        }
        guard time - deadline <= .seconds(5) else {
            stop("Finished. Skipped a delayed sleep request.")
            return
        }
        if options.stopOnUnlock && observedLock {
            switch system.screenLocked {
            case false: handleUnlock(); return
            case nil: stop("Finished. Couldn’t confirm the lock, so sleep was skipped."); return
            case true: break
            }
        }
        guard checkBattery(at: time) else { return }
        beginRelease(reason: "Finished", sleepDeadline: deadline)
    }

    func tick() {
        let time = now()
        if sleptSinceLastSample() { resume(at: time) }
        reconcileUnlock(at: time)
        if phase == .releasing {
            if let retry = releaseRetryAt {
                if time >= retry { attemptRelease(at: time) }
            } else {
                completeRelease(at: time)
            }
            return
        }
        guard phase != .idle else { return }
        if let suspendedAt {
            // No timer callbacks execute during sleep. Recover on a resumed run loop
            // even if the workspace did not deliver its matching wake notification.
            guard time - suspendedAt >= .seconds(5) else { return }
            resume(at: time)
        }
        if phase == .verifyingLock, let deadline = lockDeadline, time >= deadline {
            lockFailed()
            return
        }
        if batteryRetryUntil != nil && time < nextBatteryCheck { return }
        if let endAt, time >= endAt {
            if unlockCheckUntil != nil && options.stopOnUnlock { return }
            finish(at: time, deadline: endAt)
            return
        }

        remaining = endAt.map { secondsLeft($0 - max(time, startAt)) }
        let startingNow = phase == .starting && time >= startAt
        if startingNow && time - startAt > .seconds(5) {
            stop("Cancelled because the countdown was interrupted.")
            return
        }
        let batteryDue = time >= nextBatteryCheck ||
            (startingNow && (options.delay > 0 || (commandDeadline != nil && !system.commandRunning)))
        if batteryDue && !checkBattery(at: time) { return }

        if phase == .starting {
            if let deadline = commandDeadline {
                if system.commandRunning {
                    if time >= deadline {
                        stop()
                        warn("The previous power command is still running. Try again.")
                    }
                    return
                }
                commandDeadline = nil
            }
            countdown = secondsLeft(startAt - time)
            guard startingNow else { return }
            if options.lock {
                phase = .verifyingLock
                lockDeadline = time + .seconds(manualLock ? 30 : 5)
                if manualLock {
                    message = "Press Control-Command-Q within 30 seconds to lock your Mac."
                } else if !system.lockScreen() {
                    lockFailed()
                    return
                }
                guard phase == .verifyingLock else { return }
            } else {
                phase = .running
            }
            if options.displayOff && !manualLock { displayOffAt = time + .seconds(options.lock ? 2 : 0) }
        }

        if phase == .verifyingLock, let deadline = lockDeadline {
            let locked = system.screenLocked
            guard now() < deadline else { lockFailed(); return }
            guard locked == true else { return }
            observedLock = true
            awaitingUnlock = true
            if manualLock {
                message = nil
                if options.displayOff { displayOffAt = now() + .seconds(2) }
            }
            nextLockCheck = time + .seconds(5)
            lockDeadline = nil
            phase = .running
        }

        if let at = displayOffAt, time >= at {
            if time - at > .seconds(3) {
                displayOffAt = nil
                warn("Skipped a delayed display-off request. The Mac is still awake.")
            } else {
                if unlockCheckUntil != nil { return }
                if options.lock {
                    guard let locked = system.screenLocked else { return }
                    if !locked { handleUnlock(); return }
                }
                if !startingNow && !batteryDue && !checkBattery(at: time) { return }
                displayOffAt = nil
                let dispatchTime = now()
                if sleptSinceLastSample() { resume(at: dispatchTime); return }
                guard dispatchTime - at <= .seconds(3), endAt.map({ dispatchTime < $0 }) ?? true,
                      !system.commandRunning, !options.lock || system.screenLocked == true else {
                    warn("Skipped display off because the session or lock state changed.")
                    return
                }
                perform(.displayOff)
            }
        }

        if options.stopOnUnlock && time >= nextLockCheck {
            nextLockCheck = time + .seconds(5)
            guard let locked = system.screenLocked else { return }
            if observedLock && !locked { handleUnlock(); return }
            observedLock = locked
            awaitingUnlock = locked
        }
    }
}
