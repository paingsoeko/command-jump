import SwiftUI

// Building blocks shared by the main window and the menu bar panel. Each is its own view, so
// the once-a-second changes (next move, hold reasons) only redraw the view that reads them.

/// Animation that turns off with Reduce Motion.
struct MotionSafeAnimation<Value: Equatable>: ViewModifier {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let animation: Animation
    let value: Value

    func body(content: Content) -> some View {
        content.animation(reduceMotion ? nil : animation, value: value)
    }
}

extension View {
    func motionSafeAnimation<Value: Equatable>(_ animation: Animation = .smooth, value: Value) -> some View {
        modifier(MotionSafeAnimation(animation: animation, value: value))
    }
}

extension SessionState {
    var tint: Color {
        switch self {
        case .stopped: .secondary
        case .running: .accentColor
        case .paused: .orange
        }
    }
}

/// Symbol, state, countdown and one line of detail.
struct SessionStatusHeader: View {
    @Environment(SessionController.self) private var controller
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            Image(systemName: controller.menuBarSymbol)
                .font(.title)
                .foregroundStyle(controller.state.tint)
                .contentTransition(reduceMotion ? .identity : .symbolEffect(.replace))
                .frame(width: 32)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                HStack(alignment: .firstTextBaseline) {
                    Text(controller.state.title)
                        .font(.headline)
                        .contentTransition(reduceMotion ? .identity : .interpolate)
                    Spacer(minLength: 8)
                    CountdownText()
                }
                DetailLine()
            }
        }
        .accessibilityElement(children: .combine)
        .motionSafeAnimation(value: controller.state)
    }
}

/// The run timer. While running the system draws the countdown, so the app doesn't tick for it.
struct CountdownText: View {
    @Environment(SessionController.self) private var controller

    var body: some View {
        Group {
            if controller.state == .running, let endsAt = controller.endsAt, endsAt > .now {
                Text(timerInterval: Date.now...endsAt, countsDown: true)
            } else if controller.state == .paused, let remaining = controller.remainingSeconds {
                Text(Formatting.clock(remaining))
            }
        }
        .font(.callout)
        .monospacedDigit()
        .foregroundStyle(.secondary)
        .accessibilityLabel(controller.remainingSeconds.map { "\(Formatting.shortRemaining($0)) left" } ?? "")
    }
}

private struct DetailLine: View {
    @Environment(SessionController.self) private var controller
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        let next = controller.secondsUntilMove.map { " · next move in \($0)s" } ?? ""
        Text(controller.detailText + next)
            .font(.callout)
            .foregroundStyle(contrast == .increased ? .primary : .secondary)
            .monospacedDigit()
            .fixedSize(horizontal: false, vertical: true)
            .contentTransition(.numericText(countsDown: true))
    }
}

/// Start/Stop and Pause/Resume.
struct SessionControls: View {
    @Environment(SessionController.self) private var controller
    var isDefaultAction = false

    var body: some View {
        GlassEffectContainer(spacing: 8) {
            HStack(spacing: 8) {
                Button {
                    controller.toggle()
                } label: {
                    Label(controller.isActive ? "Stop" : "Start", systemImage: controller.isActive ? "stop.fill" : "play.fill")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.glassProminent)
                .tint(controller.isActive ? .red : .accentColor)
                .keyboardShortcut(isDefaultAction ? .defaultAction : nil)
                .accessibilityHint(controller.isActive ? "Ends the session" : "Starts a session with the modes below")

                if controller.isActive {
                    Button {
                        controller.togglePause()
                    } label: {
                        Label(controller.state == .paused ? "Resume" : "Pause",
                              systemImage: controller.state == .paused ? "play.fill" : "pause.fill")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.glass)
                    .keyboardShortcut("p", modifiers: .command)
                    .transition(.opacity)
                }
            }
        }
        .controlSize(.large)
        .labelStyle(.titleAndIcon)
        .motionSafeAnimation(value: controller.isActive)
    }
}

/// Keep Awake and Move Pointer. The last mode left on can't be switched off.
struct ModeToggles: View {
    @Environment(SessionController.self) private var controller

    var body: some View {
        let modes = controller.displayedComponents
        ModeToggleRow(title: "Keep Awake", symbol: "sun.max", isOn: modes.keepAwake,
                      isLocked: modes.keepAwake && !modes.movePointer, set: controller.setKeepAwake)
        ModeToggleRow(title: "Move Pointer", symbol: "cursorarrow.motionlines", isOn: modes.movePointer,
                      isLocked: modes.movePointer && !modes.keepAwake, set: controller.setMovePointer)
    }
}

private struct ModeToggleRow: View {
    let title: String
    let symbol: String
    let isOn: Bool
    let isLocked: Bool
    let set: @MainActor @Sendable (Bool) -> Void

    var body: some View {
        // `set: set` crashes the Swift 6.3 compiler (isolated function conversion); a closure avoids it.
        Toggle(isOn: Binding(get: { isOn }, set: { set($0) })) {
            Label(title, systemImage: symbol)
        }
        .toggleStyle(.switch)
        .disabled(isLocked)
        .help(isLocked ? "At least one mode stays on." : "")
    }
}

struct RunLimitPicker: View {
    @Environment(SessionController.self) private var controller

    var body: some View {
        @Bindable var settings = controller.settings
        Picker(selection: $settings.runLimitMinutes) {
            ForEach(SessionSettings.runLimitOptions, id: \.self) { minutes in
                Text(Formatting.minutesTitle(minutes)).tag(minutes)
            }
        } label: {
            Label("Stop after", systemImage: "timer")
        }
        .pickerStyle(.menu)
    }
}

/// Why movement is waiting, as small glass capsules.
struct HoldBadges: View {
    @Environment(SessionController.self) private var controller
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        if controller.isMovementWaiting {
            GlassEffectContainer(spacing: 6) {
                HStack(spacing: 6) {
                    ForEach(controller.holdReasons) { reason in
                        badge(reason)
                    }
                }
            }
            .accessibilityElement(children: .combine)
            .accessibilityLabel("Movement waiting: " + controller.holdReasons.map(\.title).formatted(.list(type: .and)))
            .motionSafeAnimation(value: controller.holdReasons)
        }
    }

    @ViewBuilder
    private func badge(_ reason: PauseReason) -> some View {
        let label = Label(reason.title, systemImage: reason.symbol)
            .font(.caption)
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .overlay {
                if contrast == .increased { Capsule().strokeBorder(.primary.opacity(0.6)) }
            }
        if reduceTransparency {
            label.background(.orange.opacity(0.25), in: .capsule)
        } else {
            label.glassEffect(.regular.tint(.orange.opacity(0.35)), in: .capsule)
        }
    }
}
