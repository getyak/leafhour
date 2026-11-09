import Foundation

/// Presentation only: distance is upward points, never a reading-position change.
public struct ReaderAIPullVisual: Equatable, Sendable {
    public let distance: Double
    public let isArmed: Bool
    public let isTracking: Bool
    /// Actual upward velocity in points/second, used only for release motion.
    public let velocity: Double
    public static let idle = Self(distance: 0, isArmed: false, isTracking: false)
    public init(distance: Double, isArmed: Bool, isTracking: Bool, velocity: Double = 0) {
        self.distance = distance; self.isArmed = isArmed; self.isTracking = isTracking
        self.velocity = velocity.isFinite ? velocity : 0
    }
}

/// One already-owned upward touch. No velocity can replace distance or release.
public struct ReaderAIPullState: Sendable {
    private var eligible = false
    private var peak = 0.0
    public private(set) var visual: ReaderAIPullVisual = .idle
    public init() {}
    public mutating func begin(eligible: Bool) {
        cancel(); self.eligible = eligible
        if eligible { visual = ReaderAIPullVisual(distance: 0, isArmed: false, isTracking: true) }
    }
    @discardableResult public mutating func change(up: Double, across: Double, velocity: Double = 0) -> ReaderAIPullVisual {
        guard eligible else { return .idle }
        guard up.isFinite, across.isFinite, up >= 0, peak - up <= 18,
              up < 12 || up > abs(across) * 1.6 else { cancel(); return .idle }
        peak = max(peak, up)
        let armed = up >= 72 || visual.isArmed && up >= 56
        visual = ReaderAIPullVisual(distance: up, isArmed: armed, isTracking: true, velocity: velocity)
        return visual
    }
    public mutating func end() -> Bool {
        let committed = eligible && visual.isArmed
        cancel(); return committed
    }
    public mutating func cancel() { eligible = false; peak = 0; visual = .idle }
}
