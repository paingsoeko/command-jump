import Foundation

/// The one session state the whole app (window, menu bar, intents) shows.
enum SessionState: String, Sendable {
    /// No session.
    case stopped
    /// Session active. Pointer movement may still be waiting (see `SessionController.holdReasons`).
    case running
    /// Paused by the user: power assertions released, movement off, run timer frozen.
    case paused

    var title: String {
        switch self {
        case .stopped: "Stopped"
        case .running: "Running"
        case .paused: "Paused"
        }
    }
}

/// What a session does. Keep Awake and Move Pointer are independent; at least one is on.
struct SessionComponents: Equatable, Sendable {
    var keepAwake: Bool
    var movePointer: Bool

    var any: Bool { keepAwake || movePointer }
}

enum MovementStyle: Int, CaseIterable, Identifiable, Sendable {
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
        case .random: "Glides \(px)–\(px * 4) px along a curved path with natural speed, slight tremor and an occasional overshoot and correction."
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

/// Why pointer movement is waiting right now (the session itself keeps running).
enum PauseReason: String, CaseIterable, Identifiable, Sendable {
    case mouse, keyboard, camera, microphone, screenLocked, accessibility

    var id: String { rawValue }

    var title: String {
        switch self {
        case .mouse: "Mouse"
        case .keyboard: "Keyboard"
        case .camera: "Camera"
        case .microphone: "Microphone"
        case .screenLocked: "Screen locked"
        case .accessibility: "Accessibility access needed"
        }
    }

    var symbol: String {
        switch self {
        case .mouse: "computermouse"
        case .keyboard: "keyboard"
        case .camera: "video"
        case .microphone: "mic"
        case .screenLocked: "lock"
        case .accessibility: "hand.raised"
        }
    }

    /// Input and devices are "in use"; the other reasons are conditions.
    var isInUse: Bool { [.mouse, .keyboard, .camera, .microphone].contains(self) }
}

enum SessionKind: String, Codable, Sendable {
    case keepAwake, movement, keepAwakeAndMovement

    init(keepAwake: Bool, movement: Bool) {
        self = keepAwake && movement ? .keepAwakeAndMovement : movement ? .movement : .keepAwake
    }

    var title: String {
        switch self {
        case .keepAwake: "Keep Awake"
        case .movement: "Move Pointer"
        case .keepAwakeAndMovement: "Keep Awake + Move Pointer"
        }
    }

    var symbol: String {
        switch self {
        case .keepAwake: "sun.max"
        case .movement: "cursorarrow.motionlines"
        case .keepAwakeAndMovement: "sun.max.circle"
        }
    }
}

enum EndReason: String, Codable, Sendable {
    case userStopped, timerFinished, systemSleep, sessionEnded, accessibilityRevoked, appQuit

    var title: String {
        switch self {
        case .userStopped: "Stopped"
        case .timerFinished: "Timer finished"
        case .systemSleep: "Mac went to sleep"
        case .sessionEnded: "User session ended"
        case .accessibilityRevoked: "Accessibility access removed"
        case .appQuit: "App quit"
        }
    }

    /// The status line shown after the session ends; nil for a plain user stop.
    var stopMessage: String? {
        self == .userStopped ? nil : "Stopped · \(title.lowercased())"
    }
}
