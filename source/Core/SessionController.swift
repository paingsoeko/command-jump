import AppKit
import Observation

@MainActor
protocol SessionClock: AnyObject {
    /// Monotonic time for the run timer and move scheduling.
    var now: ContinuousClock.Instant { get }
    /// Wall-clock time for history and countdown display.
    var date: Date { get }
}

@MainActor
final class SystemClock: SessionClock {
    var now: ContinuousClock.Instant { .now }
    var date: Date { .now }
}

/// The single source of truth for the session. The window, menu bar and App Intents all
/// read and command this one object; every command runs on the main actor, so commands
/// can't race, and each one checks the current state first (no duplicate sessions).
@MainActor
@Observable
final class SessionController {
    let settings: SessionSettings
    let history: SessionHistoryStore

    @ObservationIgnored private let power: any PowerAsserting
    @ObservationIgnored private let mover: any PointerMoving
    @ObservationIgnored private let activity: any ActivityDetecting
    @ObservationIgnored private let permissions: any PermissionChecking
    @ObservationIgnored private let clock: any SessionClock
    /// False in tests, which call `tick()` themselves.
    @ObservationIgnored private let runsLoop: Bool

    // MARK: State

    private(set) var state: SessionState = .stopped
    /// What the current session does. Meaningful only while not stopped.
    private(set) var components = SessionComponents(keepAwake: false, movePointer: false)
    /// Why pointer movement is waiting; empty when it's free to move (or movement is off).
    private(set) var holdReasons: [PauseReason] = []
    private(set) var secondsUntilMove: Int?
    /// Run limit of the current session; 0 = none.
    private(set) var limitMinutes = 0
    /// Run-timer seconds left; nil without a limit. Refreshed at least once a minute while running.
    private(set) var remainingSeconds: Int?
    /// When the run timer ends, while running. Views count down to it without the app ticking.
    private(set) var endsAt: Date?
    private(set) var message: String?

    @ObservationIgnored private var activeElapsed: Duration = .zero
    @ObservationIgnored private var segmentStart: ContinuousClock.Instant?
    @ObservationIgnored private var startDate: Date?
    @ObservationIgnored private var usedKeepAwake = false
    @ObservationIgnored private var usedMovement = false
    @ObservationIgnored private var nextMoveAt: ContinuousClock.Instant?
    @ObservationIgnored private var loopTask: Task<Void, Never>?
    @ObservationIgnored private var observers: [Task<Void, Never>] = []

    init(settings: SessionSettings,
         history: SessionHistoryStore,
         power: any PowerAsserting,
         mover: any PointerMoving,
         activity: any ActivityDetecting,
         permissions: any PermissionChecking,
         clock: any SessionClock = SystemClock(),
         runsLoop: Bool = true) {
        self.settings = settings
        self.history = history
        self.power = power
        self.mover = mover
        self.activity = activity
        self.permissions = permissions
        self.clock = clock
        self.runsLoop = runsLoop
        settings.onChange = { [weak self] change in self?.settingsChanged(change) }
    }

    static func live() -> SessionController {
        let controller = SessionController(settings: SessionSettings(), history: SessionHistoryStore(),
                                           power: PowerManagementService(), mover: MovementService(),
                                           activity: ActivityDetectionService(), permissions: PermissionService())
        controller.observeSystemEvents()
        return controller
    }

    // MARK: Derived

    var isActive: Bool { state != .stopped }

    /// What the mode toggles show: the live session, or the defaults for the next one.
    var displayedComponents: SessionComponents { isActive ? components : settings.components }

    var isMovementWaiting: Bool { state == .running && components.movePointer && !holdReasons.isEmpty }

    var menuBarSymbol: String {
        switch state {
        case .stopped: "command"
        case .paused: "pause.circle"
        case .running: isMovementWaiting ? "command.circle" : "command.circle.fill"
        }
    }

    var accessibilityStatus: String {
        var text = "Command Jump \(state.title.lowercased())"
        if let remainingSeconds { text += ", \(Formatting.minutesTitle(Int((Double(remainingSeconds) / 60).rounded(.up)))) left" }
        return text
    }

    /// One line describing what's happening, for the status area and the Status intent.
    var detailText: String {
        if let message, state == .stopped { return message }
        switch state {
        case .stopped:
            return "Ready"
        case .paused:
            return "Paused by you. Resume to continue."
        case .running:
            var parts: [String] = []
            if components.keepAwake {
                parts.append(settings.preventDisplaySleep ? "Keeping Mac and display awake" : "Keeping Mac awake")
            }
            if components.movePointer {
                if holdReasons.isEmpty {
                    parts.append("moving pointer every \(Int(settings.interval))s")
                } else {
                    let inUse = holdReasons.filter(\.isInUse).map(\.title)
                    let other = holdReasons.filter { !$0.isInUse }.map(\.title)
                    let wait = inUse.isEmpty ? "" : "\(inUse.formatted(.list(type: .and))) in use"
                    parts.append("movement waiting: " + ([wait] + other).filter { !$0.isEmpty }.joined(separator: ", "))
                }
            }
            let text = parts.joined(separator: " · ")
            return text.prefix(1).uppercased() + text.dropFirst()
        }
    }

    // MARK: Commands

    /// Starts a session. Unspecified parts come from settings. Returns false if nothing started
    /// (already active, nothing to do, or Move Pointer alone without Accessibility access).
    @discardableResult
    func start(keepAwake: Bool? = nil, movePointer: Bool? = nil, limitMinutes: Int? = nil) -> Bool {
        guard state == .stopped else { return false }
        let wanted = SessionComponents(keepAwake: keepAwake ?? settings.keepAwakeEnabled,
                                       movePointer: movePointer ?? settings.movePointerEnabled)
        guard wanted.any else {
            message = "Turn on Keep Awake or Move Pointer first."
            return false
        }
        if wanted.movePointer && !permissions.isAccessibilityTrusted {
            permissions.requestAccessibility()
            if !wanted.keepAwake {
                message = "Allow Accessibility access, then press Start."
                return false
            }
        }
        message = nil
        components = wanted
        self.limitMinutes = min(24 * 60, max(0, limitMinutes ?? settings.runLimitMinutes))
        activeElapsed = .zero
        segmentStart = clock.now
        startDate = clock.date
        usedKeepAwake = wanted.keepAwake
        usedMovement = wanted.movePointer
        nextMoveAt = nil
        state = .running
        applyPower()
        refreshTimer()
        scheduleLoop()
        return true
    }

    func stop(_ reason: EndReason = .userStopped) {
        guard state != .stopped else { return }
        loopTask?.cancel()
        loopTask = nil
        mover.cancel()
        power.releaseAll()
        let active = activeDuration
        if let startDate {
            history.record(SessionRecord(start: startDate, end: clock.date, activeSeconds: active.seconds,
                                         kind: SessionKind(keepAwake: usedKeepAwake, movement: usedMovement),
                                         endReason: reason))
        }
        state = .stopped
        components = SessionComponents(keepAwake: false, movePointer: false)
        holdReasons = []
        secondsUntilMove = nil
        nextMoveAt = nil
        limitMinutes = 0
        remainingSeconds = nil
        endsAt = nil
        activeElapsed = .zero
        segmentStart = nil
        startDate = nil
        message = reason.stopMessage
    }

    func pause() {
        guard state == .running else { return }
        activeElapsed = activeDuration
        segmentStart = nil
        state = .paused
        loopTask?.cancel()
        loopTask = nil
        mover.cancel()
        power.releaseAll()
        holdReasons = []
        secondsUntilMove = nil
        nextMoveAt = nil
        refreshTimer()
    }

    func resume() {
        guard state == .paused else { return }
        segmentStart = clock.now
        state = .running
        applyPower()
        refreshTimer()
        scheduleLoop()
    }

    /// Start/Stop button.
    func toggle() {
        if isActive { stop() } else { start() }
    }

    /// Pause/Resume button.
    func togglePause() {
        state == .paused ? resume() : pause()
    }

    /// Starts Keep Awake, or adds it to a session that only moves the pointer.
    @discardableResult
    func startKeepAwake(limitMinutes: Int? = nil) -> Bool {
        switch state {
        case .stopped:
            return start(keepAwake: true, movePointer: false, limitMinutes: limitMinutes)
        case .running, .paused:
            if !components.keepAwake { updateComponents(SessionComponents(keepAwake: true, movePointer: components.movePointer)) }
            if state == .paused { resume() }
            return true
        }
    }

    /// Stops Keep Awake; the session ends if nothing else is left.
    func stopKeepAwake() {
        guard isActive, components.keepAwake else { return }
        updateComponents(SessionComponents(keepAwake: false, movePointer: components.movePointer))
    }

    /// Mode toggles in the window and menu bar: change the default and, during a session, the session too.
    /// (The toggles in Settings change only the defaults for the next session.)
    func setKeepAwake(_ on: Bool) {
        settings.keepAwakeEnabled = on
        if isActive { updateComponents(SessionComponents(keepAwake: on, movePointer: components.movePointer)) }
    }

    func setMovePointer(_ on: Bool) {
        settings.movePointerEnabled = on
        if isActive { updateComponents(SessionComponents(keepAwake: components.keepAwake, movePointer: on)) }
    }

    // MARK: Loop

    /// One check: run timer, then (with Move Pointer) what's in use and whether a move is due.
    func tick() async {
        guard state == .running else { return }
        refreshTimer()
        if limitMinutes > 0, remainingSeconds == 0 {
            stop(.timerFinished)
            return
        }
        guard components.movePointer else { return }

        var reasons: [PauseReason]
        if !permissions.isAccessibilityTrusted {
            guard components.keepAwake else { stop(.accessibilityRevoked); return }
            reasons = [.accessibility]
        } else if activity.isScreenLocked {
            reasons = [.screenLocked]
        } else {
            reasons = await activity.reasonsInUse(resumeDelay: Double(settings.resumeDelay),
                                                  camera: settings.pauseForCamera,
                                                  microphone: settings.pauseForMicrophone,
                                                  ignoringSyntheticMoveAt: mover.lastSyntheticMove)
            // A command may have run while the checks were away from the main actor.
            guard state == .running, components.movePointer else { return }
        }
        if reasons != holdReasons { holdReasons = reasons }

        guard reasons.isEmpty else {
            // Something is in use: hold, and count the full interval again once it's idle.
            nextMoveAt = nil
            if secondsUntilMove != nil { secondsUntilMove = nil }
            return
        }
        let now = clock.now
        var due = nextMoveAt ?? now.advanced(by: .seconds(settings.interval))
        if now >= due {
            due = now.advanced(by: .seconds(settings.interval))
            mover.move(style: settings.style, range: settings.range)
        }
        nextMoveAt = due
        let remaining = Int(now.duration(to: due).seconds.rounded(.up))
        if remaining != secondsUntilMove { secondsUntilMove = remaining }
    }

    /// How long to sleep before the next tick, or nil when no tick is needed at all
    /// (Keep Awake with no run limit holds its assertions and does nothing else).
    func nextTickDelay() -> Duration? {
        guard state == .running else { return nil }
        if components.movePointer { return .seconds(1) }
        guard let remainingSeconds else { return nil }
        // The menu bar shows whole minutes: wake when that number changes, or at the end.
        let toNextMinute = remainingSeconds % 60 == 0 ? 60 : remainingSeconds % 60
        return .seconds(max(1, min(remainingSeconds, toNextMinute)))
    }

    private func scheduleLoop() {
        loopTask?.cancel()
        loopTask = nil
        guard runsLoop, state == .running, components.movePointer || limitMinutes > 0 else { return }
        loopTask = Task { [weak self] in
            while !Task.isCancelled {
                guard let self, self.state == .running else { return }
                await self.tick()
                guard !Task.isCancelled, let delay = self.nextTickDelay() else { return }
                try? await Task.sleep(for: delay)
            }
        }
    }

    // MARK: Internals

    private var activeDuration: Duration {
        activeElapsed + (segmentStart.map { $0.duration(to: clock.now) } ?? .zero)
    }

    private func refreshTimer() {
        guard isActive, limitMinutes > 0 else {
            if remainingSeconds != nil { remainingSeconds = nil }
            if endsAt != nil { endsAt = nil }
            return
        }
        let left = max(.zero, .seconds(limitMinutes * 60) - activeDuration)
        let seconds = Int(left.seconds.rounded(.up))
        if seconds != remainingSeconds { remainingSeconds = seconds }
        // Only move the deadline when it really changed, so countdown views don't redraw each tick.
        let deadline: Date? = state == .running ? clock.date.addingTimeInterval(left.seconds) : nil
        if let deadline, let endsAt, abs(deadline.timeIntervalSince(endsAt)) < 1 { return }
        endsAt = deadline
    }

    private func applyPower() {
        if state == .running && components.keepAwake {
            power.update(preventSystemSleep: settings.preventSystemSleep, preventDisplaySleep: settings.preventDisplaySleep)
        } else {
            power.releaseAll()
        }
    }

    private func updateComponents(_ new: SessionComponents) {
        guard isActive, new != components else { return }
        guard new.any else { stop(); return }
        if new.movePointer && !components.movePointer && !permissions.isAccessibilityTrusted {
            permissions.requestAccessibility()
        }
        components = new
        usedKeepAwake = usedKeepAwake || new.keepAwake
        usedMovement = usedMovement || new.movePointer
        if !new.movePointer {
            mover.cancel()
            holdReasons = []
            secondsUntilMove = nil
            nextMoveAt = nil
        }
        applyPower()
        if state == .running { scheduleLoop() }
    }

    private func settingsChanged(_ change: SessionSettings.Change) {
        switch change {
        case .components:
            break   // Defaults for the next session; the live session changes through setKeepAwake/setMovePointer.
        case .power:
            applyPower()
        case .movement:
            // Cancel the current glide and count the full interval again.
            mover.cancel()
            nextMoveAt = nil
            if secondsUntilMove != nil { secondsUntilMove = nil }
        case .runLimit:
            guard isActive else { return }
            limitMinutes = settings.runLimitMinutes
            refreshTimer()
            if state == .running { scheduleLoop() }
        }
    }

    // MARK: System events

    /// Sleep ends the session (an assertion can't stop a lid close or a chosen Sleep).
    /// Switching to another user ends it too. A locked screen only holds pointer movement;
    /// Keep Awake continues, and movement picks up again after unlock.
    private func observeSystemEvents() {
        let workspace = NSWorkspace.shared.notificationCenter
        observers.append(Task { [weak self] in
            for await _ in workspace.notifications(named: NSWorkspace.willSleepNotification) {
                self?.stop(.systemSleep)
            }
        })
        observers.append(Task { [weak self] in
            for await _ in workspace.notifications(named: NSWorkspace.sessionDidResignActiveNotification) {
                self?.stop(.sessionEnded)
            }
        })
        observers.append(Task { [weak self] in
            for await _ in DistributedNotificationCenter.default().notifications(named: .init("com.apple.screenIsLocked")) {
                guard let self, self.state == .running, self.components.movePointer else { continue }
                self.mover.cancel()
                await self.tick()
            }
        })
    }
}
