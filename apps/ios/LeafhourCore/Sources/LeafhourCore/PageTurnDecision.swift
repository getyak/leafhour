import Foundation

/// One release decision for page turns on Web, iOS, and Mac.
/// Distance and velocity are signed toward the proposed direction in points and
/// points per second. Only an ended gesture may commit; a reversal at release
/// cancels even after a long drag.
public struct PageTurnDecision: Equatable, Sendable {
    public static let minimumCommitDistance: Double = 16
    public static let reversalVelocity: Double = 180
    public static let flickVelocity: Double = 500
    public static let minimumCommitRatio: Double = 0.28
    public static let minimumCommitPoints: Double = 40

    public static func commitDistance(for width: Double) -> Double {
        let safeWidth = width.isFinite ? max(0, width) : 0
        return max(minimumCommitPoints, safeWidth * minimumCommitRatio)
    }

    public static func shouldCommit(distance: Double, width: Double, velocity: Double, ended: Bool) -> Bool {
        guard ended, distance.isFinite, velocity.isFinite, width.isFinite else { return false }
        guard distance >= minimumCommitDistance, velocity > -reversalVelocity else { return false }
        return distance >= commitDistance(for: width) || velocity > flickVelocity
    }
}
