import Foundation

@MainActor final class Fake: System {
    var log: [String] = []; var lockWorks = true; var power = BatteryReading.level(80, onBattery: false)
    var acceptsAssertion = true
    func keepAwake() -> Bool { log.append("awake"); return acceptsAssertion }
    var releaseWorks = true
    var cancelled = 0
    var commandRunning = false
    var onLock: (() -> Void)?
    var onRelease: (() -> Void)?
    func allowSleep() -> Bool { onRelease?(); log.append("release"); return releaseWorks }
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
