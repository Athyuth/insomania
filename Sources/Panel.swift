import ServiceManagement
import SwiftUI

// Standard macOS controls shown as icons. Each one's name appears at the bottom while the pointer is over it.

/// A bright cat's-eye amber, used instead of the system accent colour.
let amber = Color(red: 1.0, green: 0.72, blue: 0.11)

/// On: solid amber with a dark symbol. Off: dim, with a faded, struck-through symbol.
struct LitToggle: ToggleStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        let on = configuration.isOn
        Button { configuration.isOn.toggle() } label: {
            configuration.label
                .foregroundStyle(on ? Color.black.opacity(0.85) : Color.secondary)
                .frame(maxWidth: .infinity).frame(height: 34)
                .background(on ? amber : Color.primary.opacity(0.07), in: Capsule())
                .overlay {
                    if !on { Rectangle().fill(Color.secondary).frame(width: 1.5, height: 24).rotationEffect(.degrees(45)) }
                }
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .opacity(isEnabled ? 1 : 0.5)
    }
}

/// The name of the control under the pointer.
@MainActor @Observable
final class Hint {
    private var hovered: String?
    private(set) var text: String?

    func hover(_ id: String, label: String, inside: Bool) {
        if inside { hovered = id; text = label }
        else if hovered == id { hovered = nil; text = nil }
    }

    func update(_ id: String, label: String) {
        if hovered == id { text = label }
    }
}

extension View {
    func named(_ name: String, in hint: Hint, id: String? = nil) -> some View {
        let control = id ?? name
        return help(name).accessibilityLabel(name).onHover { inside in
            hint.hover(control, label: name, inside: inside)
        }.onChange(of: name) { _, label in
            hint.update(control, label: label)
        }
    }
}

/// An icon and its current value; clicking it lists the other values.
struct ValueMenu: View {
    let name: String
    let symbol: String
    @Binding var value: Int
    let choices: [Int]
    let label: (Int) -> String
    let hint: Hint

    var body: some View {
        Menu {
            Picker(name, selection: $value) {
                ForEach(choices, id: \.self) { Text(label($0)).tag($0) }
            }
            .pickerStyle(.inline)
        } label: {
            Label(label(value), systemImage: symbol).labelStyle(.titleAndIcon).monospacedDigit()
        }
        .menuStyle(.button)
        .buttonStyle(.bordered)
        .menuIndicator(.hidden)
        .fixedSize()
        .frame(maxWidth: .infinity)
        .named("\(name): \(label(value))", in: hint, id: name)
    }
}

/// An on/off button.
struct IconToggle: View {
    let name: String
    let symbol: String
    @Binding var isOn: Bool
    let hint: Hint

    var body: some View {
        Toggle(isOn: $isOn) {
            Image(systemName: symbol).font(.system(size: 15, weight: .medium))
        }
        .toggleStyle(LitToggle())
        .frame(maxWidth: .infinity)
        .named("\(name): \(isOn ? "on" : "off")", in: hint, id: name)
    }
}

/// Whether macOS opens the app at login.
@MainActor @Observable
final class LoginItem {
    private(set) var isOn: Bool
    private(set) var message: String?
    private let status: () -> SMAppService.Status
    private let setEnabled: (Bool) throws -> Void

    init(status: @escaping () -> SMAppService.Status = { SMAppService.mainApp.status },
         setEnabled: @escaping (Bool) throws -> Void = { enabled in
             if enabled { try SMAppService.mainApp.register() }
             else { try SMAppService.mainApp.unregister() }
         }) {
        self.status = status
        self.setEnabled = setEnabled
        isOn = status() == .enabled
        refresh()
    }

    func refresh() {
        let state = status()
        isOn = state == .enabled
        message = state == .requiresApproval ? "Allow Insomania in System Settings → General → Login Items." : nil
    }

    func toggle() {
        let requested = !isOn
        do {
            try setEnabled(requested)
            refresh()
            if isOn != requested && message == nil {
                message = "Open at login didn’t change. Check Login Items in System Settings."
            }
        } catch {
            refresh()
            if message == nil { message = "Couldn’t change Open at login. \(error.localizedDescription)" }
        }
    }
}

struct Panel: View {
    @Bindable var session: Session
    var close: () -> Void = {}
    let login: LoginItem
    var hint = Hint()

    private var active: Bool { session.phase != .idle }

    var body: some View {
        VStack(spacing: 12) {
            VStack(spacing: 0) {
                Text(bigClock).font(.system(size: 30, weight: .medium).monospacedDigit())
                    .foregroundStyle(active ? .primary : .secondary)
                if let warning = session.warnings.first {
                    HStack {
                        Text(warning).font(.caption).fixedSize(horizontal: false, vertical: true)
                        Button { session.acknowledgeWarning() } label: { Image(systemName: "xmark.circle") }
                            .buttonStyle(.plain).accessibilityLabel("Dismiss warning")
                    }
                }
                if let message = session.message, !session.warnings.contains(message) {
                    Text(message).font(.system(size: 11)).foregroundStyle(.secondary)
                        .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
                }
            }

            HStack(spacing: 4) {
                ValueMenu(name: "Start after", symbol: "timer", value: $session.options.delay,
                          choices: Options.delays, label: Self.delayName, hint: hint)
                ValueMenu(name: "Run for", symbol: "hourglass", value: $session.options.duration,
                          choices: Options.durations, label: Self.durationName, hint: hint)
                ValueMenu(name: "Battery limit", symbol: "battery.25percent", value: $session.options.batteryFloor,
                          choices: Options.floors, label: { $0 == 0 ? "Off" : "\($0)%" }, hint: hint)
            }
            .disabled(active)

            HStack(spacing: 4) {
                IconToggle(name: "Lock the Mac", symbol: "lock.fill", isOn: $session.options.lock, hint: hint)
                IconToggle(name: "Display off", symbol: "display", isOn: $session.options.displayOff, hint: hint)
                IconToggle(name: "Stop on unlock", symbol: "lock.open.fill", isOn: $session.options.stopOnUnlock, hint: hint)
                IconToggle(name: "Sleep when done", symbol: "powersleep", isOn: Binding(
                    get: { session.options.canSleepWhenDone && session.options.sleepWhenDone },
                    set: { session.options.sleepWhenDone = $0 }
                ), hint: hint)
                .disabled(!session.options.canSleepWhenDone)
            }
            .disabled(active)

            Button { if active { session.stop() } else { session.start(); if session.phase != .idle && session.message == nil { close() } } } label: {
                Image(systemName: active ? "stop.fill" : "play.fill")
                    .foregroundStyle(active ? Color.white : Color.black.opacity(0.85))
                    .frame(maxWidth: .infinity).frame(height: 36)
                    .background(active ? Color.red : amber, in: Capsule())
                    .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .keyboardShortcut(.defaultAction)
            .named(active ? "Stop" : "Start", in: hint, id: "session")

            if let message = login.message {
                Text(message).font(.caption).multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack {
                Button { login.toggle() } label: {
                    Image(systemName: login.isOn ? "arrow.up.circle.fill" : "arrow.up.circle")
                        .foregroundStyle(login.isOn ? amber : Color.secondary)
                }
                .named("Open at login: \(login.isOn ? "on" : "off")", in: hint, id: "login")
                Spacer()
                Text(hint.text ?? "").font(.system(size: 11)).lineLimit(1)
                Spacer()
                Button { session.stop(); NSApp.terminate(nil) } label: { Image(systemName: "power") }
                    .named("Quit Insomania", in: hint)
            }
            .buttonStyle(.plain).font(.system(size: 14)).foregroundStyle(.secondary)
        }
        .tint(amber)
        .padding(14)
        .frame(width: 260)
        .focusEffectDisabled()
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            login.refresh()
        }
    }

    private var bigClock: String {
        switch session.phase {
        case .idle: session.options.duration == 0 ? "∞" : Self.clock(session.options.duration * 60)
        case .starting: "\(session.countdown)"
        case .verifyingLock, .running: session.remaining.map(Self.clock) ?? "∞"
        }
    }

    static func clock(_ seconds: Int) -> String {
        String(format: "%02d:%02d:%02d", seconds / 3600, seconds / 60 % 60, seconds % 60)
    }
    static func delayName(_ s: Int) -> String { s == 0 ? "Now" : s < 60 ? "\(s)s" : "\(s / 60)m" }
    static func durationName(_ m: Int) -> String { m == 0 ? "∞" : m < 60 ? "\(m)m" : "\(m / 60)h" }
}
