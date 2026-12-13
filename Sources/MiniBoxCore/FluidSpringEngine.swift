import CoreGraphics
import Foundation

/// Tuned spring parameters for fluid window choreography (mass = 1, natural angular frequency + damping ratio).
public struct FluidSpringProfile: Equatable, Hashable, Sendable {
    public let frequency: CGFloat
    public let damping: CGFloat

    public init(frequency: CGFloat, damping: CGFloat) {
        self.frequency = max(1, frequency)
        self.damping = max(0.2, damping)
    }

    /// Organic bloom when a satellite unfolds from its anchor.
    public static let bloom = FluidSpringProfile(frequency: 20, damping: 0.86)
    /// Crisp velocity-preserving glide when retargeting or re-slotting.
    public static let reposition = FluidSpringProfile(frequency: 24, damping: 0.94)
    /// Calm zero-bounce yield when a dragged sibling approaches.
    public static let ripple = FluidSpringProfile(frequency: 18, damping: 0.92)
    /// Fast, critically damped retract when collapsing back to anchor.
    public static let retract = FluidSpringProfile(frequency: 27, damping: 1.0)
}

/// Pure value-type 2D spring state for one independent satellite panel origin.
public struct FluidSpringBody: Equatable, Sendable {
    public var position: CGPoint
    public var velocity: CGVector
    public var target: CGPoint
    public var profile: FluidSpringProfile
    public var isResting: Bool

    public init(
        position: CGPoint,
        velocity: CGVector = .zero,
        target: CGPoint? = nil,
        profile: FluidSpringProfile = .reposition
    ) {
        self.position = position
        self.velocity = velocity
        self.target = target ?? position
        self.profile = profile
        self.isResting = (target == nil || target == position) && velocity == .zero
    }
}

/// Deterministic, headless 2D semi-implicit Euler spring engine for Split-Plane 120Hz window motion.
/// Keeps simulation coordinates unrounded; pixel-snapping happens only at AppKit presentation.
public struct FluidSpringEngine: Equatable, Sendable {
    public static let maxFrameDT: Double = 1.0 / 20.0
    public static let maxSubstepDT: Double = 1.0 / 240.0
    public static let restDistanceEpsilon: CGFloat = 0.25
    public static let restSpeedEpsilon: CGFloat = 2.0

    public private(set) var bodies: [String: FluidSpringBody] = [:]

    public init() {}

    public var isMoving: Bool {
        bodies.values.contains { !$0.isResting }
    }

    public func position(for id: String) -> CGPoint? {
        bodies[id]?.position
    }

    /// Retargets an existing body preserving its instantaneous velocity, or creates one at `startOrigin`.
    public mutating func setTarget(
        _ target: CGPoint,
        for id: String,
        startOrigin: CGPoint? = nil,
        profile: FluidSpringProfile = .reposition
    ) {
        if var existing = bodies[id] {
            existing.target = target
            existing.profile = profile
            let dist = hypot(target.x - existing.position.x, target.y - existing.position.y)
            let speed = hypot(existing.velocity.dx, existing.velocity.dy)
            existing.isResting = dist < Self.restDistanceEpsilon && speed < Self.restSpeedEpsilon
            if existing.isResting {
                existing.position = target
                existing.velocity = .zero
            }
            bodies[id] = existing
        } else {
            let initial = startOrigin ?? target
            var body = FluidSpringBody(position: initial, target: target, profile: profile)
            let dist = hypot(target.x - initial.x, target.y - initial.y)
            body.isResting = dist < Self.restDistanceEpsilon
            if body.isResting {
                body.position = target
                body.velocity = .zero
            }
            bodies[id] = body
        }
    }

    /// Commits an exact position immediately with zero velocity (used for 1:1 user drag, Reduce Motion, or occlusion).
    public mutating func snap(_ point: CGPoint, for id: String) {
        let profile = bodies[id]?.profile ?? .reposition
        var body = FluidSpringBody(position: point, velocity: .zero, target: point, profile: profile)
        body.isResting = true
        bodies[id] = body
    }

    public mutating func remove(_ id: String) {
        bodies.removeValue(forKey: id)
    }

    public mutating func removeAll() {
        bodies.removeAll()
    }

    /// Advances all active springs by `rawDT`. Returns `true` while any body is still moving.
    @discardableResult
    public mutating func step(dt rawDT: Double, isCalm: Bool = false) -> Bool {
        guard !bodies.isEmpty else { return false }
        let dt = min(max(rawDT, 0), Self.maxFrameDT)
        var anyMoving = false

        for key in bodies.keys {
            guard var body = bodies[key] else { continue }
            if body.isResting { continue }

            if isCalm {
                body.position = body.target
                body.velocity = .zero
                body.isResting = true
                bodies[key] = body
                continue
            }

            if dt > 0 {
                let steps = max(1, Int(ceil(dt / Self.maxSubstepDT)))
                let h = CGFloat(dt / Double(steps))
                let w = body.profile.frequency
                let k = w * w
                let c = 2 * body.profile.damping * w

                for _ in 0..<steps {
                    let ax = k * (body.target.x - body.position.x) - c * body.velocity.dx
                    let ay = k * (body.target.y - body.position.y) - c * body.velocity.dy
                    body.velocity.dx += ax * h
                    body.velocity.dy += ay * h
                    body.position.x += body.velocity.dx * h
                    body.position.y += body.velocity.dy * h
                }
            }

            let dist = hypot(body.target.x - body.position.x, body.target.y - body.position.y)
            let speed = hypot(body.velocity.dx, body.velocity.dy)
            if dist < Self.restDistanceEpsilon && speed < Self.restSpeedEpsilon {
                body.position = body.target
                body.velocity = .zero
                body.isResting = true
            } else {
                anyMoving = true
            }
            bodies[key] = body
        }

        return anyMoving
    }

    /// Snaps an unrounded simulation origin to the display's backing pixel grid to prevent subpixel text shimmer.
    public static func snapToPixel(_ point: CGPoint, backingScale: CGFloat) -> CGPoint {
        let scale = max(1, backingScale)
        return CGPoint(
            x: (point.x * scale).rounded() / scale,
            y: (point.y * scale).rounded() / scale
        )
    }
}
