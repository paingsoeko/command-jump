import ApplicationServices
import SwiftUI

/// Settings (⌘,): General, Session, Movement, Activity Detection, Advanced.
struct PreferencesView: View {
    var body: some View {
        TabView {
            Tab("General", systemImage: "gearshape") { GeneralPane() }
            Tab("Session", systemImage: "timer") { SessionPane() }
            Tab("Movement", systemImage: "cursorarrow.motionlines") { MovementPane() }
            Tab("Activity", systemImage: "waveform") { ActivityPane() }
            Tab("Advanced", systemImage: "wrench.and.screwdriver") { AdvancedPane() }
        }
        .frame(width: 480)
        .scenePadding(.bottom)
    }
}

// MARK: - General

private struct GeneralPane: View {
    @Environment(SessionController.self) private var controller
    // `@State` is a macro in SDK 27 whose plugin ships only with Xcode; the State struct works with swiftc.
    private let loginStatus = State(initialValue: LoginItemService.status)
    private let loginError = State<String?>(initialValue: nil)

    var body: some View {
        @Bindable var settings = controller.settings
        Form {
            Section {
                Toggle("Launch at login", isOn: Binding(
                    get: { [.enabled, .requiresApproval].contains(loginStatus.wrappedValue) },
                    set: { on in
                        loginError.wrappedValue = LoginItemService.setEnabled(on)
                        loginStatus.wrappedValue = LoginItemService.status
                    }))
                .disabled(loginStatus.wrappedValue == .unavailable)
                if let guidance = loginError.wrappedValue ?? loginStatus.wrappedValue.guidance {
                    LabeledContent {
                        Button("Open Login Items…") { LoginItemService.openSystemSettings() }
                    } label: {
                        Text(guidance).foregroundStyle(.secondary)
                    }
                }
            } footer: {
                Text("Command Jump opens in the menu bar when you log in. It doesn't start a session by itself.")
            }
            Section {
                Toggle("Show time left in the menu bar", isOn: $settings.showTimeInMenuBar)
            }
        }
        .formStyle(.grouped)
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            loginStatus.wrappedValue = LoginItemService.status
        }
    }
}

// MARK: - Session

private struct SessionPane: View {
    @Environment(SessionController.self) private var controller

    var body: some View {
        @Bindable var settings = controller.settings
        Form {
            Section {
                Toggle("Keep Awake", isOn: $settings.keepAwakeEnabled)
                    .disabled(settings.keepAwakeEnabled && !settings.movePointerEnabled)
                Toggle("Move Pointer", isOn: $settings.movePointerEnabled)
                    .disabled(settings.movePointerEnabled && !settings.keepAwakeEnabled)
                RunLimitPicker()
            } header: {
                Text("New sessions")
            } footer: {
                Text("What Start does. The switches in the window and menu bar also change the session in progress.")
            }
            Section {
                Toggle("Prevent idle sleep", isOn: $settings.preventSystemSleep)
                    .disabled(settings.preventSystemSleep && !settings.preventDisplaySleep)
                Toggle("Keep the display on", isOn: $settings.preventDisplaySleep)
                    .disabled(settings.preventDisplaySleep && !settings.preventSystemSleep)
            } header: {
                Text("Keep Awake")
            } footer: {
                Text("Uses macOS power assertions. Closing the lid or choosing Sleep still puts the Mac to sleep and ends the session.")
            }
        }
        .formStyle(.grouped)
    }
}

// MARK: - Movement

private struct MovementPane: View {
    @Environment(SessionController.self) private var controller

    var body: some View {
        @Bindable var settings = controller.settings
        Form {
            Section {
                LabeledContent("Interval") {
                    Text("\(Int(settings.interval)) seconds")
                        .monospacedDigit()
                        .contentTransition(.numericText(value: settings.interval))
                }
                // No `step:`: on macOS it draws tick marks under the slider. Round in the binding instead.
                Slider(value: Binding(get: { settings.interval }, set: { settings.interval = $0.rounded() }),
                       in: SessionSettings.intervalRange) {
                    Text("Interval")
                } minimumValueLabel: {
                    Text("1s")
                } maximumValueLabel: {
                    Text("120s")
                }
                .accessibilityValue("\(Int(settings.interval)) seconds")

                Picker("Style", selection: $settings.style) {
                    ForEach(MovementStyle.allCases) { style in
                        Label(style.title, systemImage: style.symbol).tag(style)
                    }
                }
                .pickerStyle(.menu)

                LabeledContent("Range") {
                    Text("\(Int(settings.range)) px")
                        .monospacedDigit()
                        .contentTransition(.numericText(value: settings.range))
                }
                Slider(value: Binding(get: { settings.range }, set: { settings.range = $0.rounded() }),
                       in: SessionSettings.rangeRange) {
                    Text("Range")
                } minimumValueLabel: {
                    Text("1px")
                } maximumValueLabel: {
                    Text("100px")
                }
                .accessibilityValue("\(Int(settings.range)) pixels")
            } footer: {
                Text("\(settings.style.rangeHint(Int(settings.range))) Move Pointer needs Accessibility access and pauses while you use the Mac.")
            }
        }
        .formStyle(.grouped)
        .motionSafeAnimation(.snappy(duration: 0.2), value: settings.interval)
        .motionSafeAnimation(.snappy(duration: 0.2), value: settings.range)
    }
}

// MARK: - Activity detection

private struct ActivityPane: View {
    @Environment(SessionController.self) private var controller

    var body: some View {
        @Bindable var settings = controller.settings
        Form {
            Section {
                LabeledContent {
                    Text("Always").foregroundStyle(.secondary)
                } label: {
                    Label("Mouse & keyboard", systemImage: "keyboard")
                }
                Toggle(isOn: $settings.pauseForCamera) {
                    Label("Camera", systemImage: "video")
                }
                Toggle(isOn: $settings.pauseForMicrophone) {
                    Label("Microphone", systemImage: "mic")
                }
                Stepper(value: $settings.resumeDelay, in: SessionSettings.resumeDelayRange) {
                    LabeledContent("Resume after idle") {
                        Text("\(settings.resumeDelay) seconds").monospacedDigit()
                    }
                }
            } header: {
                Text("Pointer movement waits while in use")
            } footer: {
                Text("Movement waits while any of these are in use and starts the full interval again once everything is idle. Camera and microphone are only checked for activity; nothing is recorded and no permission is needed. Keep Awake isn't affected.")
            }
        }
        .formStyle(.grouped)
    }
}

// MARK: - Advanced

private struct AdvancedPane: View {
    @Environment(SessionController.self) private var controller
    @Environment(\.openURL) private var openURL
    private let accessibilityTrusted = State(initialValue: AXIsProcessTrusted())
    private let confirmingReset = State(initialValue: false)

    var body: some View {
        Form {
            Section("Permissions") {
                LabeledContent {
                    if accessibilityTrusted.wrappedValue {
                        Label("Allowed", systemImage: "checkmark.circle.fill")
                            .foregroundStyle(.green)
                    } else {
                        Button("Open Settings…") { openURL(PermissionService.accessibilitySettingsURL) }
                    }
                } label: {
                    Text("Accessibility")
                    Text(accessibilityTrusted.wrappedValue
                         ? "Needed for Move Pointer."
                         : "Needed for Move Pointer. Turn on Command Jump in Privacy & Security › Accessibility. Keep Awake works without it.")
                }
                LabeledContent("Camera & Microphone") {
                    Text("Not needed").foregroundStyle(.secondary)
                }
            }
            Section("History") {
                LabeledContent("Recorded sessions", value: "\(controller.history.records.count)")
                if !controller.history.records.isEmpty { ClearHistoryButton() }
            }
            Section {
                Button("Reset to Defaults…", role: .destructive) { confirmingReset.wrappedValue = true }
                    .confirmationDialog("Reset all settings to their defaults?", isPresented: confirmingReset.projectedValue) {
                        Button("Reset", role: .destructive) { controller.settings.resetToDefaults() }
                    } message: {
                        Text("Session history and launch at login are kept.")
                    }
            }
        }
        .formStyle(.grouped)
        // macOS posts this when any app's Accessibility access changes; re-check then.
        .task {
            for await _ in DistributedNotificationCenter.default().notifications(named: .init("com.apple.accessibility.api")) {
                try? await Task.sleep(for: .milliseconds(300))
                accessibilityTrusted.wrappedValue = AXIsProcessTrusted()
            }
        }
        .onAppear { accessibilityTrusted.wrappedValue = AXIsProcessTrusted() }
    }
}
