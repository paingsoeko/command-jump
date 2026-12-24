import AppKit
import CoreGraphics

/// One synthetic pointer event: wait `delay`, then move to `point`.
struct MoveStep {
    var point: CGPoint
    var delay: Duration
}

@MainActor
protocol PointerMoving: AnyObject {
    /// Starts one glide from the current pointer position. Does nothing while a glide is running.
    func move(style: MovementStyle, range: Double)
    /// Stops the glide in progress, if any.
    func cancel()
    /// When this service last posted a pointer event, so it isn't mistaken for the user.
    var lastSyntheticMove: ContinuousClock.Instant? { get }
}

/// Posts pointer-move events (needs Accessibility access). Used only by the optional Move Pointer mode.
@MainActor
final class MovementService: PointerMoving {
    nonisolated static let edgeMargin: CGFloat = 6

    private(set) var lastSyntheticMove: ContinuousClock.Instant?
    private var animationTask: Task<Void, Never>?
    private var direction: CGFloat = 1

    func move(style: MovementStyle, range: Double) {
        guard animationTask == nil, let pointer = CGEvent(source: nil)?.location,
              let display = Self.displayBounds(near: pointer) else { return }
        // Stay a few pixels inside the screen edges (also keeps clear of hot corners).
        let bounds = display.insetBy(dx: Self.edgeMargin, dy: Self.edgeMargin)
        // A pointer resting on an edge starts from just inside it instead of being skipped.
        let current = Self.clamp(pointer, to: bounds)
        animate(path(style: style, range: range, from: current, in: bounds), from: pointer)
    }

    func cancel() {
        animationTask?.cancel()
        animationTask = nil
    }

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
    private func nextDirection(position: CGFloat, range: Double, low: CGFloat, high: CGFloat) -> CGFloat {
        direction *= -1
        if position + range * direction > high { direction = -1 }
        if position + range * direction < low { direction = 1 }
        return direction
    }

    private func path(style: MovementStyle, range: Double, from current: CGPoint, in bounds: CGRect) -> [MoveStep] {
        let clamp: (CGPoint) -> CGPoint = { Self.clamp($0, to: bounds) }
        switch style {
        case .horizontal:
            let dir = nextDirection(position: current.x, range: range, low: bounds.minX, high: bounds.maxX)
            return HumanMotion.glide(from: current, to: clamp(CGPoint(x: current.x + range * dir, y: current.y)))
        case .vertical:
            let dir = nextDirection(position: current.y, range: range, low: bounds.minY, high: bounds.maxY)
            return HumanMotion.glide(from: current, to: clamp(CGPoint(x: current.x, y: current.y + range * dir)))
        case .circle:
            return HumanMotion.circle(from: current, radius: range * 2, in: bounds)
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
                guard AXIsProcessTrusted() else { break }
                // Stop if the user grabbed the mouse or started typing.
                guard NSEvent.pressedMouseButtons == 0,
                      CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: .keyDown) > 0.15,
                      let actual = CGEvent(source: nil)?.location,
                      hypot(actual.x - expected.x, actual.y - expected.y) < 3 else { break }
                CGEvent(mouseEventSource: nil, mouseType: .mouseMoved,
                        mouseCursorPosition: step.point, mouseButton: .left)?.post(tap: .cghidEventTap)
                self.lastSyntheticMove = .now
                expected = step.point
            }
            guard !Task.isCancelled else { return }
            self?.animationTask = nil
        }
    }
}

// MARK: - Paths

/// Pointer paths: a gently curved route (cubic Bézier with a random bend), a minimum-jerk
/// speed profile (slow start, fast middle, slow finish), ~125 Hz events with slightly uneven
/// timing, sub-pixel tremor that fades as the pointer settles, a duration that grows with
/// distance (Fitts' law), and an occasional overshoot followed by a short correction.
/// Every point is pure geometry and stays inside `bounds`, so these are unit-tested.
enum HumanMotion {
    static func path(from start: CGPoint, distance: Double, in bounds: CGRect) -> [MoveStep] {
        let clamp: (CGPoint) -> CGPoint = { MovementService.clamp($0, to: bounds) }
        // People move sideways more than up and down: bias the direction toward horizontal.
        var angle = Double.random(in: 0..<(2 * .pi))
        angle += sin(2 * angle) * -0.25
        // Near an edge, mirror the direction so the move heads back into the screen.
        let rawX = start.x + cos(angle) * distance, rawY = start.y + sin(angle) * distance
        if rawX < bounds.minX || rawX > bounds.maxX { angle = .pi - angle }
        if rawY < bounds.minY || rawY > bounds.maxY { angle = -angle }
        let target = clamp(CGPoint(x: start.x + cos(angle) * distance, y: start.y + sin(angle) * distance))

        // Keep every point of the curve (bend, tremor, overshoot) on screen: a point past the
        // edge would be held back by macOS and look like the user moving the mouse.
        let steps = route(from: start, to: target, distance: distance, clamp: clamp)
        return steps.map { MoveStep(point: clamp($0.point), delay: $0.delay) }
    }

    /// Start at the pointer, trace a circle, return to the start.
    static func circle(from current: CGPoint, radius: Double, in bounds: CGRect) -> [MoveStep] {
        let clamp: (CGPoint) -> CGPoint = { MovementService.clamp($0, to: bounds) }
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

    /// A calm straight glide (Horizontal and Vertical): eases in and out over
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
            let s = t * t * t * (10 - 15 * t + 6 * t * t)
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
