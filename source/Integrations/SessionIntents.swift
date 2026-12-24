import AppIntents

// App Intents for Shortcuts and Spotlight. They run inside the app and go through the same
// SessionController as the window and menu bar, so state never diverges.
//
// Not yet discoverable: Shortcuts and Spotlight find intents through a Metadata.appintents
// bundle that Xcode's App Intents metadata processor writes at build time. build.sh uses
// plain swiftc (no Xcode here), so the code compiles but the system doesn't list these yet.

private func durationParameterMinutes(_ minutes: Int?) -> Int? {
    minutes.map { min(24 * 60, max(1, $0)) }
}

struct StartSessionIntent: AppIntent {
    static let title: LocalizedStringResource = "Start Session"
    static let description = IntentDescription("Starts a Command Jump session with the modes chosen in the app.")
    static let supportedModes: IntentModes = .background

    @Parameter(title: "Duration (minutes)", description: "Leave empty to use the app's Stop after setting.",
               inclusiveRange: (1, 1440))
    var minutes: Int?

    @Dependency private var controller: SessionController

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        guard !controller.isActive else { return .result(dialog: "A session is already \(controller.state.title.lowercased()).") }
        let started = controller.start(limitMinutes: durationParameterMinutes(minutes))
        return .result(dialog: started ? "Session started." : "\(controller.message ?? "Couldn't start the session.")")
    }
}

struct StopSessionIntent: AppIntent {
    static let title: LocalizedStringResource = "Stop Session"
    static let supportedModes: IntentModes = .background
    @Dependency private var controller: SessionController

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        guard controller.isActive else { return .result(dialog: "No session is running.") }
        controller.stop()
        return .result(dialog: "Session stopped.")
    }
}

struct PauseSessionIntent: AppIntent {
    static let title: LocalizedStringResource = "Pause Session"
    static let supportedModes: IntentModes = .background
    @Dependency private var controller: SessionController

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        guard controller.state == .running else { return .result(dialog: "No running session to pause.") }
        controller.pause()
        return .result(dialog: "Session paused.")
    }
}

struct ResumeSessionIntent: AppIntent {
    static let title: LocalizedStringResource = "Resume Session"
    static let supportedModes: IntentModes = .background
    @Dependency private var controller: SessionController

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        guard controller.state == .paused else { return .result(dialog: "No paused session to resume.") }
        controller.resume()
        return .result(dialog: "Session resumed.")
    }
}

struct StartKeepAwakeIntent: AppIntent {
    static let title: LocalizedStringResource = "Start Keep Awake"
    static let description = IntentDescription("Keeps the Mac awake. Adds Keep Awake to a session that is already running.")
    static let supportedModes: IntentModes = .background

    @Parameter(title: "Duration (minutes)", description: "Leave empty to use the app's Stop after setting.",
               inclusiveRange: (1, 1440))
    var minutes: Int?

    @Dependency private var controller: SessionController

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let ok = controller.startKeepAwake(limitMinutes: durationParameterMinutes(minutes))
        return .result(dialog: ok ? "Keep Awake is on." : "\(controller.message ?? "Couldn't start Keep Awake.")")
    }
}

struct StopKeepAwakeIntent: AppIntent {
    static let title: LocalizedStringResource = "Stop Keep Awake"
    static let description = IntentDescription("Turns Keep Awake off. The session ends if nothing else is running.")
    static let supportedModes: IntentModes = .background
    @Dependency private var controller: SessionController

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        guard controller.isActive, controller.components.keepAwake else { return .result(dialog: "Keep Awake isn't on.") }
        controller.stopKeepAwake()
        return .result(dialog: "Keep Awake is off.")
    }
}

struct GetSessionStatusIntent: AppIntent {
    static let title: LocalizedStringResource = "Get Session Status"
    static let supportedModes: IntentModes = .background
    @Dependency private var controller: SessionController

    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<String> & ProvidesDialog {
        let status = "\(controller.state.title). \(controller.detailText)."
        return .result(value: controller.state.title, dialog: "\(status)")
    }
}

struct GetRemainingTimeIntent: AppIntent {
    static let title: LocalizedStringResource = "Get Remaining Time"
    static let description = IntentDescription("Seconds left on the run timer; 0 when no timer is set.")
    static let supportedModes: IntentModes = .background
    @Dependency private var controller: SessionController

    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<Int> & ProvidesDialog {
        guard let remaining = controller.remainingSeconds else {
            return .result(value: 0, dialog: controller.isActive ? "This session has no timer." : "No session is running.")
        }
        return .result(value: remaining, dialog: "\(Formatting.shortRemaining(remaining)) left.")
    }
}

struct CommandJumpShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: StartKeepAwakeIntent(), phrases: ["Keep my Mac awake with \(.applicationName)",
                                                              "Start Keep Awake in \(.applicationName)"],
                    shortTitle: "Keep Awake", systemImageName: "sun.max")
        AppShortcut(intent: StartSessionIntent(), phrases: ["Start a \(.applicationName) session"],
                    shortTitle: "Start Session", systemImageName: "play.fill")
        AppShortcut(intent: StopSessionIntent(), phrases: ["Stop \(.applicationName)"],
                    shortTitle: "Stop Session", systemImageName: "stop.fill")
        AppShortcut(intent: PauseSessionIntent(), phrases: ["Pause \(.applicationName)"],
                    shortTitle: "Pause", systemImageName: "pause.fill")
        AppShortcut(intent: ResumeSessionIntent(), phrases: ["Resume \(.applicationName)"],
                    shortTitle: "Resume", systemImageName: "play.fill")
        AppShortcut(intent: GetSessionStatusIntent(), phrases: ["Is \(.applicationName) running"],
                    shortTitle: "Status", systemImageName: "info.circle")
    }
}
