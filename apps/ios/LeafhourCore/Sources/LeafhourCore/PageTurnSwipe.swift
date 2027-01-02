import Foundation

/// Platform-neutral trackpad/touch swipe state for Mac page turns. The
/// decision happens once on release so a pullback still cancels after a long
/// drag, and the threshold scales with the page width.
public struct PageTurnSwipeState: Equatable, Sendable {
    public enum Phase: Equatable, Sendable { case began, changed, ended, cancelled }

    private var x: Double = 0
    private var y: Double = 0
    private var finished = false
    private var lastTimestamp: Double?
    private var velocityX: Double = 0
    private var width: Double = 390
    private var direction: Int?

    public init() {}

    public var pull: Double {
        guard !finished, abs(x) > max(5, 1.6 * y) else { return 0 }
        let limit = max(45, PageTurnDecision.commitDistance(for: width))
        return max(-1, min(1, -x / limit))
    }

    public mutating func consume(deltaX dx: Double, deltaY dy: Double, phase: Phase,
                                 momentum: Bool = false, timestamp: Double = 0,
                                 width: Double = 390) -> Int? {
        if momentum { finished = true; return nil }
        if phase == .began { self = Self() }
        self.width = width.isFinite ? max(1, width) : 390
        if phase == .cancelled { finished = true; return nil }
        if phase == .ended {
            guard !finished, let direction else { finished = true; return nil }
            finished = true
            let sign = direction == 1 ? -1.0 : 1.0
            let distance = x * sign
            let speed = velocityX * sign
            return PageTurnDecision.shouldCommit(distance: distance, width: self.width,
                                                 velocity: speed, ended: true) ? direction : nil
        }
        guard !finished, phase == .began || phase == .changed else { return nil }
        let dt: Double
        if timestamp > 0, let lastTimestamp, timestamp > lastTimestamp {
            dt = max(1.0 / 240.0, min(0.2, timestamp - lastTimestamp))
        } else {
            dt = 1.0 / 60.0
        }
        if timestamp > 0 { lastTimestamp = timestamp }
        velocityX = dx / dt
        x += dx
        y += abs(dy)
        if direction == nil, abs(x) >= 5 { direction = x < 0 ? 1 : -1 }
        if y > 12 && y > abs(x) { finished = true }
        return nil
    }
}
