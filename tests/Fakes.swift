import Foundation
import Testing

@main
struct TestRunner {
    static func main() async {
        await Testing.__swiftPMEntryPoint() as Never
    }
}

@MainActor
final class ManualClock: SessionClock {
    private let base = ContinuousClock.now
    private let baseDate: Date
    private(set) var offset: Duration = .zero

    init(date: Date = Date(timeIntervalSinceReferenceDate: 800_000_000)) { baseDate = date }

    var now: ContinuousClock.Instant { base.advanced(by: offset) }
    var date: Date { baseDate.addingTimeInterval(offset.seconds) }

    func advance(_ seconds: Double) { offset += .milliseconds(Int(seconds * 1000)) }
}

@MainActor
final class FakePower: PowerAsserting {
    private(set) var isPreventingSystemSleep = false
    private(set) var isPreventingDisplaySleep = false
    private(set) var updates = 0

    func update(preventSystemSleep: Bool, preventDisplaySleep: Bool) {
        updates += 1
        isPreventingSystemSleep = preventSystemSleep
        isPreventingDisplaySleep = preventDisplaySleep
    }

    func releaseAll() { update(preventSystemSleep: false, preventDisplaySleep: false) }
}

@MainActor
final class FakeMover: PointerMoving {
    private(set) var moves = 0
    private(set) var cancels = 0
    var lastSyntheticMove: ContinuousClock.Instant?

    func move(style: MovementStyle, range: Double) { moves += 1 }
    func cancel() { cancels += 1 }
}

@MainActor
final class FakeActivity: ActivityDetecting {
    var reasons: [PauseReason] = []
    var isScreenLocked = false
    private(set) var askedCamera: Bool?

    func reasonsInUse(resumeDelay: Double, camera: Bool, microphone: Bool,
                      ignoringSyntheticMoveAt lastSyntheticMove: ContinuousClock.Instant?) async -> [PauseReason] {
        askedCamera = camera
        return reasons
    }
}

@MainActor
final class FakePermissions: PermissionChecking {
    var isAccessibilityTrusted = true
    private(set) var requests = 0
    func requestAccessibility() { requests += 1 }
}

/// A controller wired to fakes, with its own empty UserDefaults suite and in-memory history.
@MainActor
struct Harness {
    let defaults: UserDefaults
    let settings: SessionSettings
    let history = SessionHistoryStore(fileURL: nil)
    let power = FakePower()
    let mover = FakeMover()
    let activity = FakeActivity()
    let permissions = FakePermissions()
    let clock = ManualClock()
    let controller: SessionController

    init(configure: (UserDefaults) -> Void = { _ in }) {
        defaults = Harness.freshDefaults()
        configure(defaults)
        settings = SessionSettings(defaults: defaults)
        controller = SessionController(settings: settings, history: history, power: power, mover: mover,
                                       activity: activity, permissions: permissions, clock: clock, runsLoop: false)
    }

    static func freshDefaults() -> UserDefaults {
        let name = "CommandJumpTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defaults.removePersistentDomain(forName: name)
        return defaults
    }
}
