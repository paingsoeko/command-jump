import Foundation
import Observation

/// User preferences, persisted in UserDefaults from each property's didSet and clamped on load.
/// With @Observable, assigning a property inside its own didSet runs didSet again, so these
/// never write to themselves; the UI limits ranges and `load()` clamps saved values.
@MainActor
@Observable
final class SessionSettings {
    enum Change { case components, power, movement, runLimit }

    enum Key {
        // Keys from 3.x: kept so existing preferences carry over.
        static let interval = "movementInterval"
        static let style = "movementStyle"
        static let resumeDelay = "resumeDelay"
        static let pauseForCamera = "pauseForCamera"
        static let pauseForMicrophone = "pauseForMicrophone"
        static let range = "movementRange"
        static let runLimit = "runLimitMinutes"
        // New in 4.0.
        static let keepAwake = "keepAwakeEnabled"
        static let movePointer = "movePointerEnabled"
        static let preventSystemSleep = "preventSystemSleep"
        static let preventDisplaySleep = "preventDisplaySleep"
        static let showTimeInMenuBar = "showTimeInMenuBar"

        static let legacy = [interval, style, resumeDelay, pauseForCamera, pauseForMicrophone, range, runLimit]
        static let all = legacy + [keepAwake, movePointer, preventSystemSleep, preventDisplaySleep, showTimeInMenuBar]
    }

    static let runLimitOptions = [0, 15, 30, 60, 120, 240, 480]
    static let intervalRange: ClosedRange<Double> = 1...120
    static let rangeRange: ClosedRange<Double> = 1...100
    static let resumeDelayRange = 1...60

    /// Called after a persisted value changes, so the session can react.
    @ObservationIgnored var onChange: ((Change) -> Void)?
    @ObservationIgnored private let defaults: UserDefaults

    // MARK: Session

    var keepAwakeEnabled = true {
        didSet { persist(keepAwakeEnabled, oldValue, Key.keepAwake, .components) }
    }
    var movePointerEnabled = false {
        didSet { persist(movePointerEnabled, oldValue, Key.movePointer, .components) }
    }
    /// Minutes to run before stopping automatically; 0 = never.
    var runLimitMinutes = 0 {
        didSet { persist(runLimitMinutes, oldValue, Key.runLimit, .runLimit) }
    }

    // MARK: Keep Awake

    var preventSystemSleep = true {
        didSet { persist(preventSystemSleep, oldValue, Key.preventSystemSleep, .power) }
    }
    var preventDisplaySleep = true {
        didSet { persist(preventDisplaySleep, oldValue, Key.preventDisplaySleep, .power) }
    }

    // MARK: Movement

    var interval: Double = 10 {
        didSet { persist(interval, oldValue, Key.interval, .movement) }
    }
    var style: MovementStyle = .horizontal {
        didSet { if style != oldValue { defaults.set(style.rawValue, forKey: Key.style); onChange?(.movement) } }
    }
    /// Base distance in pixels (Horizontal/Vertical step; Circle radius = 2×; Random = 1–4×).
    var range: Double = 4 {
        didSet { persist(range, oldValue, Key.range, .movement) }
    }

    // MARK: Activity detection

    /// Seconds without mouse/keyboard input before movement resumes.
    var resumeDelay = 5 {
        didSet { persist(resumeDelay, oldValue, Key.resumeDelay, nil) }
    }
    var pauseForCamera = true {
        didSet { persist(pauseForCamera, oldValue, Key.pauseForCamera, nil) }
    }
    var pauseForMicrophone = true {
        didSet { persist(pauseForMicrophone, oldValue, Key.pauseForMicrophone, nil) }
    }

    // MARK: General

    var showTimeInMenuBar = true {
        didSet { persist(showTimeInMenuBar, oldValue, Key.showTimeInMenuBar, nil) }
    }

    var components: SessionComponents {
        SessionComponents(keepAwake: keepAwakeEnabled, movePointer: movePointerEnabled)
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        load()
    }

    /// Puts every preference back to its default and removes the saved values.
    func resetToDefaults() {
        Key.all.forEach(defaults.removeObject(forKey:))
        // 3.x users are migrated to Move Pointer on; a reset means the new defaults.
        defaults.set(false, forKey: Key.movePointer)
        load()
        [Change.components, .power, .movement, .runLimit].forEach { onChange?($0) }
    }

    private func load() {
        // Upgrading from 3.x, where movement was the only mode: keep it on.
        // Written once either way, so a later change to a 3.x key can't look like an upgrade.
        if defaults.object(forKey: Key.movePointer) == nil {
            let upgrading = Key.legacy.contains { defaults.object(forKey: $0) != nil }
            defaults.set(upgrading, forKey: Key.movePointer)
        }
        // No `register(defaults:)`: its registration domain is shared by the whole process and
        // would make every key look saved. Each read names its own default instead.
        func read<T>(_ key: String, _ fallback: T) -> T { defaults.object(forKey: key) as? T ?? fallback }
        let savedInterval = read(Key.interval, 10.0)
        interval = Self.intervalRange.contains(savedInterval) ? savedInterval.rounded() : 10
        style = MovementStyle(rawValue: read(Key.style, 0)) ?? .horizontal
        range = min(Self.rangeRange.upperBound, max(Self.rangeRange.lowerBound, read(Key.range, 4.0).rounded()))
        resumeDelay = min(Self.resumeDelayRange.upperBound, max(Self.resumeDelayRange.lowerBound, read(Key.resumeDelay, 5)))
        pauseForCamera = read(Key.pauseForCamera, true)
        pauseForMicrophone = read(Key.pauseForMicrophone, true)
        let savedLimit = read(Key.runLimit, 0)
        runLimitMinutes = Self.runLimitOptions.contains(savedLimit) ? savedLimit : 0
        keepAwakeEnabled = read(Key.keepAwake, true)
        movePointerEnabled = read(Key.movePointer, false)
        // At least one mode is on, and Keep Awake prevents at least one kind of sleep.
        if !keepAwakeEnabled && !movePointerEnabled { keepAwakeEnabled = true }
        preventSystemSleep = read(Key.preventSystemSleep, true)
        preventDisplaySleep = read(Key.preventDisplaySleep, true)
        if !preventSystemSleep && !preventDisplaySleep { preventSystemSleep = true }
        showTimeInMenuBar = read(Key.showTimeInMenuBar, true)
    }

    private func persist<T: Equatable>(_ value: T, _ oldValue: T, _ key: String, _ change: Change?) {
        guard value != oldValue else { return }
        defaults.set(value, forKey: key)
        if let change { onChange?(change) }
    }
}
