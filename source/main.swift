import SwiftUI
import AppKit
import ApplicationServices
import Observation

// MARK: - Model

enum MovementStyle: Int, CaseIterable, Identifiable {
    case horizontal, vertical, circle, random

    var id: Int { rawValue }

    var title: String {
        switch self {
        case .horizontal: "Horizontal"
        case .vertical: "Vertical"
        case .circle: "Circle"
        case .random: "Random (human-like)"
        }
    }

    func rangeHint(_ px: Int) -> String {
        switch self {
        case .horizontal: "Glides left and right by \(px) px, easing in and out."
        case .vertical: "Glides up and down by \(px) px, easing in and out."
        case .circle: "Traces a circle with a \(px * 2) px radius."
        case .random: "Glides \(px)–\(px * 4) px along a curved path with natural speed, slight hand tremor and an occasional overshoot and correction."
        }
    }

    var symbol: String {
        switch self {
        case .horizontal: "arrow.left.and.right"
        case .vertical: "arrow.up.and.down"
        case .circle: "arrow.clockwise.circle"
        case .random: "hand.point.up.left"
        }
    }
}

/// One synthetic pointer event: wait `delay`, then move to `point`.
struct MoveStep {
    var point: CGPoint
    var delay: Duration
}

@MainActor
@Observable
final class JumpController {
    private enum Key {
        static let interval = "movementInterval"
        static let style = "movementStyle"
        static let resumeDelay = "resumeDelay"
        static let pauseForCamera = "pauseForCamera"
        static let pauseForMicrophone = "pauseForMicrophone"
        static let range = "movementRange"
        static let runLimit = "runLimitMinutes"
    }

    // Settings. With @Observable, assigning a property inside its own didSet calls didSet
    // again (endless recursion), so these never write to themselves. The UI controls
    // already limit their ranges, and init clamps saved values.

    var interval: Double {
        didSet {
            guard interval != oldValue else { return }
            UserDefaults.standard.set(interval, forKey: Key.interval)
            restartCountdown()
        }
    }

    var style: MovementStyle {
        didSet {
            guard style != oldValue else { return }
            UserDefaults.standard.set(style.rawValue, forKey: Key.style)
            restartCountdown()
        }
    }

    /// Base movement distance in pixels (Horizontal/Vertical step; Circle radius = 2×; Random = 1–4×).
    var range: Double {
        didSet {
            guard range != oldValue else { return }
            UserDefaults.standard.set(range, forKey: Key.range)
            restartCountdown()
        }
    }

    /// Seconds without mouse/keyboard input before movement resumes.
    var resumeDelay: Int {
        didSet { if resumeDelay != oldValue { UserDefaults.standard.set(resumeDelay, forKey: Key.resumeDelay) } }
    }

    var pauseForCamera: Bool {
        didSet { if pauseForCamera != oldValue { UserDefaults.standard.set(pauseForCamera, forKey: Key.pauseForCamera) } }
    }

    var pauseForMicrophone: Bool {
        didSet { if pauseForMicrophone != oldValue { UserDefaults.standard.set(pauseForMicrophone, forKey: Key.pauseForMicrophone) } }
    }

    /// Minutes to run before stopping automatically; 0 = never.
    var runLimitMinutes: Int {
        didSet {
            guard runLimitMinutes != oldValue else { return }
            UserDefaults.standard.set(runLimitMinutes, forKey: Key.runLimit)
            updateRunRemaining()
        }
    }

    static let runLimitOptions = [0, 15, 30, 60, 120, 240, 480]

    static func runLimitTitle(_ minutes: Int) -> String {
        minutes == 0 ? "Never" : Duration.seconds(minutes * 60).formatted(.units(allowed: [.hours, .minutes], width: .wide))
    }

    // State

    private(set) var isRunning = false
    /// Non-empty while running but paused because something is in use.
    private(set) var pauseReasons: [PauseReason] = []
    private(set) var secondsUntilMove: Int?
    private(set) var runSecondsRemaining: Int?
    private var message: String?

    var isPaused: Bool { isRunning && !pauseReasons.isEmpty }

    var menuBarSymbol: String {
        isPaused ? "pause.circle" : isRunning ? "command.circle.fill" : "command"
    }

    var statusText: String {
        if let message { return message }
        guard isRunning else { return "Stopped" }
        let stopsIn = runSecondsRemaining.map {
            " · stops in " + Duration.seconds($0).formatted(.units(allowed: [.hours, .minutes, .seconds], width: .narrow, maximumUnitCount: 2))
        } ?? ""
        if isPaused {
            let inUse = pauseReasons.map(\.title).formatted(.list(type: .and))
            return "Paused · \(inUse) in use. Resumes when idle.\(stopsIn)"
        }
        let next = secondsUntilMove.map { " · next move in \($0)s" } ?? ""
        return "Running · every \(Int(interval))s\(next)\(stopsIn)"
    }

    @ObservationIgnored private var loopTask: Task<Void, Never>?
    @ObservationIgnored private var animationTask: Task<Void, Never>?
    @ObservationIgnored private var activity: NSObjectProtocol?
    @ObservationIgnored private var direction: CGFloat = 1
    @ObservationIgnored private var nextMoveAt: ContinuousClock.Instant?
    @ObservationIgnored private var lastSyntheticMove: ContinuousClock.Instant?
    @ObservationIgnored private var startedAt: ContinuousClock.Instant?

    init() {
        let defaults = UserDefaults.standard
        defaults.register(defaults: [Key.pauseForCamera: true, Key.pauseForMicrophone: true, Key.resumeDelay: 5,
                                      Key.range: 4.0, Key.runLimit: 0])
        let saved = defaults.double(forKey: Key.interval)
        interval = (1...120).contains(saved) ? saved.rounded() : 10
        style = MovementStyle(rawValue: defaults.integer(forKey: Key.style)) ?? .horizontal
        resumeDelay = min(60, max(1, defaults.integer(forKey: Key.resumeDelay)))
        pauseForCamera = defaults.bool(forKey: Key.pauseForCamera)
        pauseForMicrophone = defaults.bool(forKey: Key.pauseForMicrophone)
        range = min(100, max(1, defaults.double(forKey: Key.range).rounded()))
        let savedLimit = defaults.integer(forKey: Key.runLimit)
        runLimitMinutes = Self.runLimitOptions.contains(savedLimit) ? savedLimit : 0
        observeSystemEvents()
    }

    // MARK: Start / stop

    func toggle() {
        isRunning ? stop() : start()
    }

    func start() {
        guard !isRunning else { return }
        guard AXIsProcessTrusted() else {
            // "AXTrustedCheckOptionPrompt" is the value of kAXTrustedCheckOptionPrompt (a C global Swift 6 rejects).
            let options = ["AXTrustedCheckOptionPrompt": true] as CFDictionary
            _ = AXIsProcessTrustedWithOptions(options)
            message = "Allow Accessibility access, then press Start."
            return
        }
        activity = ProcessInfo.processInfo.beginActivity(
            options: [.idleSystemSleepDisabled, .idleDisplaySleepDisabled],
            reason: "User started Command Jump")
        message = nil
        isRunning = true
        nextMoveAt = nil
        startedAt = .now
        updateRunRemaining()
        startLoop()
    }

    func stop(message: String? = nil) {
        animationTask?.cancel()
        animationTask = nil
        loopTask?.cancel()
        loopTask = nil
        if let activity { ProcessInfo.processInfo.endActivity(activity) }
        activity = nil
        isRunning = false
        pauseReasons = []
        secondsUntilMove = nil
        nextMoveAt = nil
        startedAt = nil
        runSecondsRemaining = nil
        self.message = message
    }

    /// A movement setting changed: cancel the current glide and count the full interval again.
    private func restartCountdown() {
        animationTask?.cancel()
        animationTask = nil
        nextMoveAt = nil
        if secondsUntilMove != nil { secondsUntilMove = nil }
    }

    /// Checks once a second; moves only after `interval` seconds of nothing being in use.
    private func startLoop() {
        loopTask?.cancel()
        loopTask = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                // Camera/microphone queries go through CoreMediaIO/CoreAudio and can take a moment,
                // so they run off the main thread to keep the UI smooth.
                let media = await Self.mediaInUse(camera: self.pauseForCamera, microphone: self.pauseForMicrophone)
                guard !Task.isCancelled else { return }
                self.poll(cameraInUse: media.camera, microphoneInUse: media.microphone)
                try? await Task.sleep(for: .seconds(1))
            }
        }
    }

    @concurrent
    nonisolated private static func mediaInUse(camera: Bool, microphone: Bool) async -> (camera: Bool, microphone: Bool) {
        (camera && InputMonitor.isCameraInUse(), microphone && InputMonitor.isMicrophoneInUse())
    }

    private func poll(cameraInUse: Bool, microphoneInUse: Bool) {
        guard isRunning else { return }
        guard AXIsProcessTrusted() else { stop(message: "Accessibility access is required."); return }
        guard sessionAvailable else { stop(); return }
        updateRunRemaining()
        if runSecondsRemaining == 0 {
            stop(message: "Stopped · run timer (\(Self.runLimitTitle(runLimitMinutes))) finished")
            return
        }

        let delay = Double(resumeDelay)
        var reasons: [PauseReason] = []
        if InputMonitor.secondsSinceMouse(ignoringSyntheticMoveAt: lastSyntheticMove) < delay { reasons.append(.mouse) }
        if InputMonitor.secondsSinceKeyboard() < delay { reasons.append(.keyboard) }
        if cameraInUse && pauseForCamera { reasons.append(.camera) }
        if microphoneInUse && pauseForMicrophone { reasons.append(.microphone) }
        if reasons != pauseReasons { pauseReasons = reasons }

        guard reasons.isEmpty else {
            // Something is in use: hold, and restart the full countdown once it's idle again.
            nextMoveAt = nil
            if secondsUntilMove != nil { secondsUntilMove = nil }
            return
        }

        let now = ContinuousClock.now
        var due = nextMoveAt ?? now.advanced(by: .seconds(interval))
        if now >= due {
            due = now.advanced(by: .seconds(interval))
            move()
        }
        nextMoveAt = due
        let remaining = Int(now.duration(to: due).seconds.rounded(.up))
        if remaining != secondsUntilMove { secondsUntilMove = remaining }
    }

    /// Time left on the run timer, counted from Start (pauses included).
    private func updateRunRemaining() {
        guard isRunning, let startedAt, runLimitMinutes > 0 else {
            if runSecondsRemaining != nil { runSecondsRemaining = nil }
            return
        }
        let elapsed = startedAt.duration(to: .now).seconds
        let remaining = max(0, Int((Double(runLimitMinutes * 60) - elapsed).rounded(.up)))
        if remaining != runSecondsRemaining { runSecondsRemaining = remaining }
    }

    // MARK: System events

    private func observeSystemEvents() {
        let center = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.willSleepNotification, NSWorkspace.sessionDidResignActiveNotification] {
            Task { [weak self] in
                for await _ in center.notifications(named: name) {
                    self?.stop()
                }
            }
        }
        // Stop as soon as the screen locks, not only at the next check.
        Task { [weak self] in
            for await _ in DistributedNotificationCenter.default().notifications(named: .init("com.apple.screenIsLocked")) {
                self?.stop()
            }
        }
    }

    private var sessionAvailable: Bool {
        guard let session = CGSessionCopyCurrentDictionary() as? [String: Any] else { return false }
        return session["CGSSessionScreenIsLocked"] as? Bool != true
    }

    // MARK: Movement

    private func move() {
        guard animationTask == nil, let pointer = CGEvent(source: nil)?.location,
              let display = Self.displayBounds(near: pointer) else { return }
        // Stay a few pixels inside the screen edges (also keeps clear of hot corners).
        let bounds = display.insetBy(dx: Self.edgeMargin, dy: Self.edgeMargin)
        // A pointer resting on an edge starts from just inside it instead of being skipped.
        let current = Self.clamp(pointer, to: bounds)

        let steps = path(from: current, in: bounds)
        animate(steps, from: pointer)
    }

    nonisolated static let edgeMargin: CGFloat = 6

    nonisolated static func clamp(_ p: CGPoint, to bounds: CGRect) -> CGPoint {
        CGPoint(x: min(max(p.x, bounds.minX), bounds.maxX), y: min(max(p.y, bounds.minY), bounds.maxY))
    }

    /// Bounds of the display the pointer is on; at an outer edge, the nearest display.
    static func displayBounds(near p: CGPoint) -> CGRect? {
        var ids = [CGDirectDisplayID](repeating: 0, count: 16)
        var count: UInt32 = 0
        guard CGGetActiveDisplayList(UInt32(ids.count), &ids, &count) == .success, count > 0 else { return nil }
        let displays = ids.prefix(Int(count)).map { CGDisplayBounds($0) }
        if let containing = displays.first(where: { $0.contains(p) }) { return containing }
        return displays.min { hypot($0.midX - p.x, $0.midY - p.y) < hypot($1.midX - p.x, $1.midY - p.y) }
    }

    /// Next ±1 direction for a back-and-forth move: alternate, but always head inward
    /// when the step would leave the usable area.
    private func nextDirection(position: CGFloat, low: CGFloat, high: CGFloat) -> CGFloat {
        direction *= -1
        if position + range * direction > high { direction = -1 }
        if position + range * direction < low { direction = 1 }
        return direction
    }

    private func path(from current: CGPoint, in bounds: CGRect) -> [MoveStep] {
        let clamp: (CGPoint) -> CGPoint = { Self.clamp($0, to: bounds) }
        switch style {
        case .horizontal:
            let dir = nextDirection(position: current.x, low: bounds.minX, high: bounds.maxX)
            return HumanMotion.glide(from: current, to: clamp(CGPoint(x: current.x + range * dir, y: current.y)))
        case .vertical:
            let dir = nextDirection(position: current.y, low: bounds.minY, high: bounds.maxY)
            return HumanMotion.glide(from: current, to: clamp(CGPoint(x: current.x, y: current.y + range * dir)))
        case .circle:
            // Start at the pointer, trace a circle (radius 2 × range), return to the start.
            let radius = range * 2
            let center = CGPoint(x: min(max(current.x - radius, bounds.minX + radius), bounds.maxX - radius),
                                 y: min(max(current.y, bounds.minY + radius), bounds.maxY - radius))
            let startAngle = atan2(current.y - center.y, current.x - center.x)
            var steps = (1...24).map { step in
                let angle = startAngle + Double(step) * 2 * .pi / 24
                return MoveStep(point: clamp(CGPoint(x: center.x + radius * cos(angle), y: center.y + radius * sin(angle))),
                                delay: step == 1 ? .zero : .milliseconds(25))
            }
            steps.append(MoveStep(point: current, delay: .milliseconds(25)))
            return steps
        case .random:
            return HumanMotion.path(from: current, distance: Double.random(in: range...(range * 4)), in: bounds)
        }
    }

    private func animate(_ steps: [MoveStep], from start: CGPoint) {
        animationTask = Task { [weak self] in
            var expected = start
            for step in steps {
                if step.delay > .zero { try? await Task.sleep(for: step.delay) }
                guard let self, !Task.isCancelled else { return }
                guard self.sessionAvailable, AXIsProcessTrusted() else { self.stop(); return }
                // Cancel if the user grabbed the mouse or started typing.
                guard NSEvent.pressedMouseButtons == 0,
                      CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: .keyDown) > 0.15,
                      let actual = CGEvent(source: nil)?.location,
                      hypot(actual.x - expected.x, actual.y - expected.y) < 3 else { break }
                CGEvent(mouseEventSource: nil, mouseType: .mouseMoved,
                        mouseCursorPosition: step.point, mouseButton: .left)?.post(tap: .cghidEventTap)
                self.lastSyntheticMove = .now
                expected = step.point
            }
            self?.animationTask = nil
        }
    }
}

// MARK: - Human-like motion

/// Generates pointer paths that look like a hand moving a mouse:
/// a gently curved route (cubic Bézier with a random bend), a minimum-jerk speed profile
/// (slow start, fast middle, slow finish), ~125 Hz events with slightly uneven timing,
/// sub-pixel tremor that fades as the pointer settles, a duration that grows with distance
/// (Fitts' law), and an occasional overshoot followed by a short correction.
enum HumanMotion {
    static func path(from start: CGPoint, distance: Double, in bounds: CGRect) -> [MoveStep] {
        let clamp: (CGPoint) -> CGPoint = { JumpController.clamp($0, to: bounds) }
        // People move sideways more than up and down: bias the direction toward horizontal.
        var angle = Double.random(in: 0..<(2 * .pi))
        angle += sin(2 * angle) * -0.25
        // Near an edge, mirror the direction so the move heads back into the screen
        // instead of being squashed against the edge.
        let rawX = start.x + cos(angle) * distance, rawY = start.y + sin(angle) * distance
        if rawX < bounds.minX || rawX > bounds.maxX { angle = .pi - angle }
        if rawY < bounds.minY || rawY > bounds.maxY { angle = -angle }
        let target = clamp(CGPoint(x: start.x + cos(angle) * distance, y: start.y + sin(angle) * distance))

        // Keep every point of the curve (bend, tremor, overshoot) on screen: a point past the
        // edge would be held back by macOS and look like the user moving the mouse.
        let steps = route(from: start, to: target, distance: distance, clamp: clamp)
        return steps.map { MoveStep(point: clamp($0.point), delay: $0.delay) }
    }

    private static func route(from start: CGPoint, to target: CGPoint, distance: Double,
                              clamp: (CGPoint) -> CGPoint) -> [MoveStep] {
        guard distance > 6, Double.random(in: 0..<1) < 0.35 else {
            return segment(from: start, to: target)
        }
        // Overshoot by 4–10 %, pause briefly, then correct back onto the target.
        let d = hypot(target.x - start.x, target.y - start.y)
        guard d > 0 else { return segment(from: start, to: target) }
        let extra = max(1, d * Double.random(in: 0.04...0.10))
        let overshoot = clamp(CGPoint(x: target.x + (target.x - start.x) / d * extra,
                                      y: target.y + (target.y - start.y) / d * extra))
        var steps = segment(from: start, to: overshoot)
        var correction = segment(from: overshoot, to: target, speed: 0.6)
        if !correction.isEmpty {
            correction[0].delay += .milliseconds(Int.random(in: 40...120))
        }
        steps += correction
        return steps
    }

    /// A calm straight glide (used by Horizontal and Vertical): eases in and out over
    /// 0.45–1.2 s depending on distance, at ~125 Hz, with no bend or tremor.
    static func glide(from a: CGPoint, to b: CGPoint) -> [MoveStep] {
        let d = hypot(b.x - a.x, b.y - a.y)
        guard d >= 0.5 else { return [] }
        let ms = min(1200, max(450, 400 + d * 8))
        let count = max(6, Int(ms / 8))
        return (1...count).map { i in
            let t = Double(i) / Double(count)
            let s = t * t * t * (10 - 15 * t + 6 * t * t)   // minimum-jerk easing
            let p = i == count ? b : CGPoint(x: a.x + (b.x - a.x) * s, y: a.y + (b.y - a.y) * s)
            return MoveStep(point: p, delay: i == 1 ? .zero : .milliseconds(8))
        }
    }

    private static func segment(from a: CGPoint, to b: CGPoint, speed: Double = 1) -> [MoveStep] {
        let dx = b.x - a.x, dy = b.y - a.y
        let d = hypot(dx, dy)
        guard d >= 0.5 else { return [] }

        // Fitts-like duration: longer for longer moves, with natural variation.
        let ms = min(650, max(120, (110 + 95 * log2(1 + d / 4) + Double.random(in: -15...35)) * speed))
        let count = max(4, Int(ms / 8))

        // Bend the path to one side; the second control point bends less, like a wrist arc.
        let perp = CGPoint(x: -dy / d, y: dx / d)
        let bend = d * Double.random(in: 0.08...0.28) * (Bool.random() ? 1 : -1)
        let c1 = CGPoint(x: a.x + dx * 0.3 + perp.x * bend, y: a.y + dy * 0.3 + perp.y * bend)
        let bend2 = bend * Double.random(in: 0.3...0.9)
        let c2 = CGPoint(x: a.x + dx * 0.7 + perp.x * bend2, y: a.y + dy * 0.7 + perp.y * bend2)

        return (1...count).map { i in
            let t = Double(i) / Double(count)
            let s = t * t * t * (10 - 15 * t + 6 * t * t)   // minimum-jerk easing
            var p = bezier(a, c1, c2, b, s)
            if i < count {
                let tremor = 0.35 * (1 - s)
                p.x += Double.random(in: -tremor...tremor)
                p.y += Double.random(in: -tremor...tremor)
            } else {
                p = b
            }
            let jitter = Double.random(in: -1.5...2.5)
            return MoveStep(point: p, delay: i == 1 ? .zero : .microseconds(Int((8 + jitter) * 1000)))
        }
    }

    private static func bezier(_ p0: CGPoint, _ p1: CGPoint, _ p2: CGPoint, _ p3: CGPoint, _ t: Double) -> CGPoint {
        let u = 1 - t
        let a = u * u * u, b = 3 * u * u * t, c = 3 * u * t * t, d = t * t * t
        return CGPoint(x: a * p0.x + b * p1.x + c * p2.x + d * p3.x,
                       y: a * p0.y + b * p1.y + c * p2.y + d * p3.y)
    }
}

// MARK: - App

/// Keeps Command Jump alive in the menu bar: ⌘Q, the app menu's Quit, the Dock's Quit and
/// closing the window only hide it. Only the menu bar panel's Quit (or logout/shutdown) exits.
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    static var reallyQuit = false
    /// Set by the menu bar icon (which always exists) so the window can be reopened from AppKit.
    static var openMainWindow: (() -> Void)?

    static func showMainWindow() {
        setWindowVisible(true)
        openMainWindow?()
    }

    static func quitForReal() {
        reallyQuit = true
        NSApp.terminate(nil)
    }

    /// Show the Dock icon while the window is open, hide it while only the menu bar item is left.
    static func setWindowVisible(_ visible: Bool) {
        NSApp.setActivationPolicy(visible ? .regular : .accessory)
        if visible { NSApp.activate() }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Logging out, restarting or shutting down must not be blocked.
        Task {
            for await _ in NSWorkspace.shared.notificationCenter.notifications(named: NSWorkspace.willPowerOffNotification) {
                Self.reallyQuit = true
            }
        }
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        if Self.reallyQuit { return .terminateNow }
        for window in NSApp.windows where window.isVisible && !(window is NSPanel) {
            window.close()
        }
        Self.setWindowVisible(false)
        return .terminateCancel
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    /// Opening the app again (Finder, Spotlight, Launchpad, Dock) brings the window back.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        Self.showMainWindow()
        return false
    }
}

/// The menu bar icon. It lives as long as the app, so it hands the delegate a way to open the window.
struct MenuBarLabel: View {
    @Environment(JumpController.self) private var controller
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Image(systemName: controller.menuBarSymbol)
            .accessibilityLabel(controller.isPaused ? "Command Jump paused"
                                : controller.isRunning ? "Command Jump running" : "Command Jump stopped")
            .onAppear {
                let open = openWindow
                AppDelegate.openMainWindow = { open(id: "main") }
            }
    }
}

@main
struct CommandJumpApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    // The App value lives for the whole process, so a plain constant holds the single controller.
    private let controller = JumpController()

    var body: some Scene {
        Window("Command Jump", id: "main") {
            SettingsView()
                .environment(controller)
                .frame(minWidth: 440, idealWidth: 460, minHeight: 420, idealHeight: 720)
                .onAppear { AppDelegate.setWindowVisible(true) }
                .onDisappear { AppDelegate.setWindowVisible(false) }
        }
        .windowResizability(.contentMinSize)
        .defaultLaunchBehavior(.presented)

        MenuBarExtra {
            MenuBarPanel()
                .environment(controller)
        } label: {
            MenuBarLabel()
                .environment(controller)
        }
        .menuBarExtraStyle(.window)
    }
}

/// The panel that opens from the menu bar icon: the same controls as the main window.
struct MenuBarPanel: View {
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        VStack(spacing: 0) {
            Form {
                StatusSection()
                MovementSection()
                RunTimerSection()
                PauseSection(compact: true)
            }
            .formStyle(.grouped)
            .scrollBounceBehavior(.basedOnSize)

            HStack {
                Button("Open Window", systemImage: "macwindow") {
                    AppDelegate.setWindowVisible(true)
                    openWindow(id: "main")
                }
                Spacer()
                Button("Quit Command Jump", systemImage: "power") {
                    AppDelegate.quitForReal()
                }
                .keyboardShortcut("q")
            }
            .buttonStyle(.glass)
            .controlSize(.regular)
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
        }
        .frame(width: 360, height: 600)
    }
}

// MARK: - Settings window
// Each section is its own view, so the once-a-second status updates only redraw
// the views that read those values instead of the whole form.

struct SettingsView: View {
    var body: some View {
        Form {
            StatusSection()
            MovementSection()
            RunTimerSection()
            PauseSection()
            AboutSection()
        }
        .formStyle(.grouped)
    }
}

private struct StatusSection: View {
    @Environment(JumpController.self) private var controller

    var body: some View {
        Section {
            LabeledContent {
                Text(controller.isPaused ? "Paused" : controller.isRunning ? "Running" : "Stopped")
                    .foregroundStyle(controller.isPaused ? .orange : .secondary)
                    .contentTransition(.interpolate)
            } label: {
                Label("Command Jump", systemImage: controller.menuBarSymbol)
                    .contentTransition(.symbolEffect(.replace.magic(fallback: .downUp)))
                    .symbolEffect(.bounce, value: controller.isRunning)
            }
            LabeledContent("Movement") {
                Button(controller.isRunning ? "Stop" : "Start") {
                    controller.toggle()
                }
                .buttonStyle(.glassProminent)
                .tint(controller.isRunning ? .red : .accentColor)
                .keyboardShortcut(.defaultAction)
                .contentTransition(.interpolate)
            }
        } footer: {
            StatusLine()
        }
        .animation(.smooth, value: controller.isRunning)
        .animation(.smooth, value: controller.isPaused)
    }
}

/// The only view that changes every second while running.
private struct StatusLine: View {
    @Environment(JumpController.self) private var controller

    var body: some View {
        Text(controller.statusText)
            .monospacedDigit()
            .contentTransition(.numericText(countsDown: true))
            .animation(.smooth(duration: 0.3), value: controller.statusText)
    }
}

private struct MovementSection: View {
    @Environment(JumpController.self) private var controller

    var body: some View {
        @Bindable var controller = controller

        Section {
            LabeledContent("Interval") {
                Text("\(Int(controller.interval)) seconds")
                    .monospacedDigit()
                    .contentTransition(.numericText(value: controller.interval))
            }
            // No `step:` here: on macOS it draws tick marks under the slider. Round in the binding instead.
            Slider(value: Binding(get: { controller.interval }, set: { controller.interval = $0.rounded() }), in: 1...120) {
                Text("Interval")
            } minimumValueLabel: {
                Text("1s")
            } maximumValueLabel: {
                Text("120s")
            }
            .accessibilityValue("\(Int(controller.interval)) seconds")

            Picker("Style", selection: $controller.style) {
                ForEach(MovementStyle.allCases) { style in
                    Label(style.title, systemImage: style.symbol).tag(style)
                }
            }
            .pickerStyle(.menu)

            LabeledContent("Range") {
                Text("\(Int(controller.range)) px")
                    .monospacedDigit()
                    .contentTransition(.numericText(value: controller.range))
            }
            Slider(value: Binding(get: { controller.range }, set: { controller.range = $0.rounded() }), in: 1...100) {
                Text("Range")
            } minimumValueLabel: {
                Text("1px")
            } maximumValueLabel: {
                Text("100px")
            }
            .accessibilityValue("\(Int(controller.range)) pixels")
        } header: {
            Text("Movement settings")
        } footer: {
            Text(controller.style.rangeHint(Int(controller.range)))
                .contentTransition(.interpolate)
        }
        .animation(.snappy(duration: 0.2), value: controller.interval)
        .animation(.snappy(duration: 0.2), value: controller.range)
        .animation(.smooth, value: controller.style)
    }
}

private struct RunTimerSection: View {
    @Environment(JumpController.self) private var controller

    var body: some View {
        @Bindable var controller = controller

        Section("Run timer") {
            Picker("Stop after", selection: $controller.runLimitMinutes) {
                ForEach(JumpController.runLimitOptions, id: \.self) { minutes in
                    Text(JumpController.runLimitTitle(minutes)).tag(minutes)
                }
            }
            .pickerStyle(.menu)
            if let remaining = controller.runSecondsRemaining {
                LabeledContent("Time left") {
                    Text(Duration.seconds(remaining).formatted(.time(pattern: .hourMinuteSecond)))
                        .monospacedDigit()
                        .contentTransition(.numericText(countsDown: true))
                }
                .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
        .animation(.smooth, value: controller.runSecondsRemaining == nil)
        .animation(.smooth(duration: 0.3), value: controller.runSecondsRemaining)
    }
}

private struct PauseSection: View {
    @Environment(JumpController.self) private var controller
    var compact = false

    var body: some View {
        @Bindable var controller = controller

        Section {
            LabeledContent {
                Text("Always").foregroundStyle(.secondary)
            } label: {
                Label("Mouse & keyboard", systemImage: "keyboard")
            }
            Toggle(isOn: $controller.pauseForCamera) {
                Label("Camera", systemImage: "video")
            }
            Toggle(isOn: $controller.pauseForMicrophone) {
                Label("Microphone", systemImage: "mic")
            }
            Stepper(value: $controller.resumeDelay, in: 1...60) {
                LabeledContent("Resume after idle") {
                    Text("\(controller.resumeDelay) seconds")
                        .monospacedDigit()
                        .contentTransition(.numericText(value: Double(controller.resumeDelay)))
                }
            }
            if controller.isPaused {
                GlassEffectContainer(spacing: 8) {
                    HStack(spacing: 8) {
                        ForEach(controller.pauseReasons) { reason in
                            Label(reason.title, systemImage: reason.symbol)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 4)
                                .glassEffect(.regular.tint(.orange.opacity(0.35)), in: .capsule)
                                .transition(.scale(scale: 0.8).combined(with: .opacity))
                        }
                    }
                }
                .transition(.opacity)
            }
        } header: {
            Text("Pause while in use")
        } footer: {
            Text(compact
                 ? "Pauses while any of these are in use; resumes after everything is idle."
                 : "Movement pauses while any of these are in use, and resumes after everything has been idle. The full interval starts again after a pause. Camera and microphone are only checked for activity; nothing is recorded.")
        }
        .animation(.smooth, value: controller.pauseReasons)
        .animation(.snappy(duration: 0.2), value: controller.resumeDelay)
    }
}

private struct AboutSection: View {
    @Environment(\.openURL) private var openURL

    var body: some View {
        Section {
            Button("Open Accessibility Settings…", systemImage: "hand.raised") {
                openURL(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!)
            }
        } footer: {
            Text("Keep your Mac open and unlocked. Closing this window or pressing ⌘Q keeps Command Jump in the menu bar; use Quit in the menu bar panel to exit. Teams availability is not guaranteed.")
        }
    }
}
