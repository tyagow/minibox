import CoreGraphics
import Foundation

/// Bounded set of 4 typed floating silhouettes in Modo Livre.
public enum FluidSatelliteRole: String, CaseIterable, Hashable, Codable, Sendable {
    /// Compact ambient Radar pill (`Faixa`).
    case strip
    /// Editorial reading & bound decision sheet (`Leitura`).
    case reading
    /// Adaptive structured visual companion (`Lente`: metrics, chart, diagram, diff).
    case lens
    /// Concise floating Chat / Center reply (`Resposta`).
    case answer
}

/// Real structured evidence shapes that earn a detached `Lente` companion panel.
public enum FluidLensKind: String, Equatable, Hashable, Codable, Sendable {
    case metrics
    case chart
    case diagram
    case codeDiff

    public var title: String {
        switch self {
        case .metrics: "Números"
        case .chart: "Gráfico"
        case .diagram: "Diagrama"
        case .codeDiff: "Alterações"
        }
    }

    public var symbolName: String {
        switch self {
        case .metrics: "number.square"
        case .chart: "chart.xyaxis.line"
        case .diagram: "point.3.connected.trianglepath.dotted"
        case .codeDiff: "chevron.left.forwardslash.chevron.right"
        }
    }

    public func preferredSize(scale: MiniBoxScaleMetrics) -> CGSize {
        let boost = min(1.16, 1 + max(0, scale.text - 1) * 0.36)
        let base: CGSize = switch self {
        case .metrics: CGSize(width: 276, height: 184)
        case .chart: CGSize(width: 392, height: 248)
        case .diagram: CGSize(width: 416, height: 324)
        case .codeDiff: CGSize(width: 416, height: 300)
        }
        return CGSize(
            width: (base.width * boost).rounded(),
            height: (base.height * boost).rounded()
        )
    }
}

/// Pure, deterministic AppKit-coordinate (+Y up) spatial layout & 3-phase drag physics solver.
public enum FluidSpatialLayout {
    public static let defaultGutter: CGFloat = 12
    public static let screenMargin: CGFloat = 14
    public static let rippleTriggerDistance: CGFloat = 72
    public static let rippleMaxShift: CGFloat = 12
    public static let magneticSnapDistance: CGFloat = 14
    public static let dropDisplaceOverlapThreshold: CGFloat = 0.15

    /// Preferred default dimensions scaled cleanly for `1.0x`, `1.25x`, and `1.44x XL` without crowding 1440px screens.
    public static func preferredSize(for role: FluidSatelliteRole, lensKind: FluidLensKind? = nil, scale: MiniBoxScaleMetrics) -> CGSize {
        let widthBoost = min(1.14, 1 + max(0, scale.text - 1) * 0.32)
        let heightBoost = min(1.22, 1 + max(0, scale.text - 1) * 0.50)
        switch role {
        case .strip:
            let height = min(62, max(50, ceil(scale.controlHeight(44) + 6)))
            return CGSize(width: min(640, (532 * widthBoost).rounded()), height: height)
        case .reading:
            return CGSize(width: (496 * widthBoost).rounded(), height: (576 * heightBoost).rounded())
        case .lens:
            return (lensKind ?? .metrics).preferredSize(scale: scale)
        case .answer:
            return CGSize(width: (384 * widthBoost).rounded(), height: (196 * heightBoost).rounded())
        }
    }

    /// Clamps any panel rectangle strictly inside `visible.insetBy(dx: margin, dy: margin)` supporting negative multi-monitor origins.
    public static func clamp(_ rect: CGRect, to visible: CGRect, margin: CGFloat = screenMargin) -> CGRect {
        let safe = visible.insetBy(dx: margin, dy: margin)
        guard safe.width > 60, safe.height > 60 else { return rect }
        let width = min(rect.width, safe.width)
        let height = min(rect.height, safe.height)
        let x = min(max(rect.minX, safe.minX), safe.maxX - width)
        let y = min(max(rect.minY, safe.minY), safe.maxY - height)
        return CGRect(x: x.rounded(), y: y.rounded(), width: width.rounded(), height: height.rounded())
    }

    /// Computes a collision-free frame for `Leitura` unfolding smoothly from `strip`.
    public static func solveReadingFrame(
        anchor strip: CGRect,
        preferredSize: CGSize,
        in visible: CGRect,
        gutter: CGFloat = defaultGutter
    ) -> CGRect {
        let safe = visible.insetBy(dx: screenMargin, dy: screenMargin)
        let size = CGSize(
            width: min(preferredSize.width, max(320, safe.width)),
            height: min(preferredSize.height, max(300, safe.height))
        )

        // Candidate order: directly below strip (natural macOS flow), directly above strip, right, left.
        let candidates: [CGRect] = [
            CGRect(x: strip.midX - size.width / 2, y: strip.minY - gutter - size.height, width: size.width, height: size.height),
            CGRect(x: strip.midX - size.width / 2, y: strip.maxY + gutter, width: size.width, height: size.height),
            CGRect(x: strip.maxX + gutter, y: strip.maxY - size.height, width: size.width, height: size.height),
            CGRect(x: strip.minX - gutter - size.width, y: strip.maxY - size.height, width: size.width, height: size.height)
        ]

        for candidate in candidates {
            let clamped = clamp(candidate, to: visible)
            if !intersectsWithGap(clamped, strip, gap: gutter * 0.5) {
                return clamped
            }
        }

        // Tight-screen fallback: fit cleanly below or above by shrinking height to avoid overlapping `strip`.
        let roomBelow = strip.minY - gutter - safe.minY
        let roomAbove = safe.maxY - (strip.maxY + gutter)
        if roomBelow >= roomAbove, roomBelow >= 280 {
            let h = min(size.height, roomBelow)
            return clamp(CGRect(x: strip.midX - size.width / 2, y: strip.minY - gutter - h, width: size.width, height: h), to: visible)
        } else if roomAbove >= 280 {
            let h = min(size.height, roomAbove)
            return clamp(CGRect(x: strip.midX - size.width / 2, y: strip.maxY + gutter, width: size.width, height: h), to: visible)
        }
        return clamp(candidates[0], to: visible)
    }

    /// Computes a collision-free sidecar frame for `Lente`. Returns `nil` if the screen cannot fit `Lente` without overlap,
    /// signaling `Leitura` to keep the visual evidence inline gracefully.
    public static func solveLensFrame(
        reading: CGRect,
        anchor strip: CGRect?,
        preferredSize: CGSize,
        occupied: [CGRect] = [],
        in visible: CGRect,
        gutter: CGFloat = defaultGutter
    ) -> CGRect? {
        let safe = visible.insetBy(dx: screenMargin, dy: screenMargin)
        let blockers = [reading] + (strip.map { [$0] } ?? []) + occupied
        let spaceRight = safe.maxX - (reading.maxX + gutter)
        let spaceLeft = reading.minX - gutter - safe.minX
        let maxSideRoom = max(spaceRight, spaceLeft)
        // Adapt width gently if a side lane is slightly narrower than preferred, down to 310pt minimum; otherwise fold inline.
        let fitWidth: CGFloat
        if preferredSize.width <= maxSideRoom {
            fitWidth = preferredSize.width
        } else if maxSideRoom >= 310 {
            fitWidth = maxSideRoom.rounded(.down)
        } else {
            fitWidth = min(preferredSize.width, safe.width)
        }
        let size = CGSize(
            width: fitWidth,
            height: min(preferredSize.height, safe.height)
        )

        let rightCandidate = CGRect(x: reading.maxX + gutter, y: reading.maxY - size.height, width: size.width, height: size.height)
        let leftCandidate = CGRect(x: reading.minX - gutter - size.width, y: reading.maxY - size.height, width: size.width, height: size.height)
        let belowCandidate = CGRect(x: reading.minX, y: reading.minY - gutter - size.height, width: size.width, height: size.height)
        let aboveCandidate = CGRect(x: reading.minX, y: reading.maxY + gutter, width: size.width, height: size.height)

        let ordered = (spaceRight >= spaceLeft ? [rightCandidate, leftCandidate] : [leftCandidate, rightCandidate])
            + [belowCandidate, aboveCandidate]

        for candidate in ordered {
            let clamped = clamp(candidate, to: visible)
            if blockers.allSatisfy({ !intersectsWithGap(clamped, $0, gap: gutter * 0.5) }) {
                return clamped
            }
        }
        return nil
    }

    /// Computes a clean, non-overlapping frame for a floating `Resposta` Chat/Center card, shrinking gracefully to fit open side lanes before ever overlapping.
    public static func solveAnswerFrame(
        anchor: CGRect?,
        occupied: [CGRect],
        preferredSize: CGSize,
        in visible: CGRect,
        gutter: CGFloat = defaultGutter
    ) -> CGRect {
        let safe = visible.insetBy(dx: screenMargin, dy: screenMargin)
        let minWidth: CGFloat = 300
        let height = min(preferredSize.height, safe.height)

        func candidates(for width: CGFloat) -> [CGRect] {
            var list: [CGRect] = []
            if let anchor {
                list.append(contentsOf: [
                    CGRect(x: anchor.minX - gutter - width, y: anchor.maxY - height, width: width, height: height),
                    CGRect(x: anchor.maxX + gutter, y: anchor.maxY - height, width: width, height: height),
                    CGRect(x: anchor.midX - width / 2, y: anchor.minY - gutter - height, width: width, height: height),
                    CGRect(x: anchor.midX - width / 2, y: anchor.maxY + gutter, width: width, height: height)
                ])
            }
            list.append(contentsOf: [
                CGRect(x: safe.minX, y: safe.maxY - height, width: width, height: height),
                CGRect(x: safe.maxX - width, y: safe.maxY - height, width: width, height: height),
                CGRect(x: safe.maxX - width, y: safe.minY, width: width, height: height),
                CGRect(x: safe.minX, y: safe.minY, width: width, height: height)
            ])
            return list
        }

        // Pass 1: try preferred width cleanly.
        let preferredWidth = min(preferredSize.width, safe.width)
        for candidate in candidates(for: preferredWidth) {
            let clamped = clamp(candidate, to: visible)
            if occupied.allSatisfy({ !intersectsWithGap(clamped, $0, gap: gutter * 0.5) }) {
                return clamped
            }
        }

        // Pass 2: adapt width to the widest free horizontal lane beside `anchor` (down to 300pt) so Resposta never overlaps Leitura.
        if let anchor {
            let leftLane = anchor.minX - gutter - safe.minX
            let rightLane = safe.maxX - (anchor.maxX + gutter)
            let laneCandidates: [(width: CGFloat, rect: CGRect)] = [
                (leftLane, CGRect(x: safe.minX, y: anchor.maxY - height, width: min(preferredWidth, leftLane).rounded(.down), height: height)),
                (rightLane, CGRect(x: anchor.maxX + gutter, y: anchor.maxY - height, width: min(preferredWidth, rightLane).rounded(.down), height: height))
            ]
            .filter { $0.width >= minWidth }
            .sorted { $0.width > $1.width }

            for entry in laneCandidates {
                let clamped = clamp(entry.rect, to: visible)
                if occupied.allSatisfy({ !intersectsWithGap(clamped, $0, gap: gutter * 0.5) }) {
                    return clamped
                }
            }
        }

        // Pass 3: try below any lens/sidebar at preferred or fitted width.
        for other in occupied {
            let below = clamp(CGRect(x: other.minX, y: other.minY - gutter - height, width: min(preferredWidth, other.width), height: height), to: visible)
            if below.width >= minWidth, occupied.allSatisfy({ !intersectsWithGap(below, $0, gap: gutter * 0.5) }) {
                return below
            }
        }

        return clamp(candidates(for: preferredWidth)[0], to: visible)
    }

    /// Starting origin shifted gently toward the anchor so bloom motion reveals spatial origin without jumping.
    public static func bloomStartOrigin(for target: CGRect, from anchor: CGRect, distance: CGFloat = 14) -> CGPoint {
        let dx = anchor.midX - target.midX
        let dy = anchor.midY - target.midY
        let len = max(1, hypot(dx, dy))
        return CGPoint(
            x: target.origin.x + (dx / len) * distance,
            y: target.origin.y + (dy / len) * distance
        )
    }

    /// Phase 2 (During Drag): Calm bounded magnetic ripple (`12pt * max(0, 1 - d/72)^2`) for an unpinned sibling.
    public static func dragRippleOffset(
        dragged: CGRect,
        sibling: CGRect,
        isProtected: Bool,
        maxShift: CGFloat = rippleMaxShift,
        triggerDistance: CGFloat = rippleTriggerDistance
    ) -> CGVector {
        guard !isProtected, triggerDistance > 0 else { return .zero }
        let gap = edgeDistance(dragged, sibling)
        guard gap < triggerDistance else { return .zero }
        let ratio = max(0, 1 - gap / triggerDistance)
        let magnitude = maxShift * ratio * ratio

        let dx = sibling.midX - dragged.midX
        let dy = sibling.midY - dragged.midY
        let len = hypot(dx, dy)
        guard len > 0.001 else { return CGVector(dx: magnitude, dy: 0) }
        return CGVector(dx: (dx / len) * magnitude, dy: (dy / len) * magnitude)
    }

    /// Phase 3a (On Drop): Gentle magnetic edge alignment within `engageDistance` keeping a clean `gutter`.
    public static func magneticSnapOrigin(
        for dropped: CGRect,
        near siblings: [CGRect],
        in visible: CGRect,
        engageDistance: CGFloat = magneticSnapDistance,
        gutter: CGFloat = defaultGutter
    ) -> CGPoint {
        var bestX = dropped.origin.x
        var bestXDist = engageDistance + 0.01
        var bestY = dropped.origin.y
        var bestYDist = engageDistance + 0.01

        for other in siblings {
            let xTargets = [
                other.maxX + gutter,
                other.minX - gutter - dropped.width,
                other.minX,
                other.maxX - dropped.width
            ]
            for candidateX in xTargets {
                let d = abs(candidateX - dropped.origin.x)
                if d < bestXDist {
                    bestXDist = d
                    bestX = candidateX
                }
            }

            let yTargets = [
                other.minY - gutter - dropped.height,
                other.maxY + gutter,
                other.maxY - dropped.height,
                other.minY
            ]
            for candidateY in yTargets {
                let d = abs(candidateY - dropped.origin.y)
                if d < bestYDist {
                    bestYDist = d
                    bestY = candidateY
                }
            }
        }

        let snapped = CGRect(x: bestX, y: bestY, width: dropped.width, height: dropped.height)
        return clamp(snapped, to: visible).origin
    }

    /// Fraction of the smaller rectangle's area covered by overlap between `a` and `b`.
    public static func overlapRatio(_ a: CGRect, _ b: CGRect) -> CGFloat {
        let intersection = a.intersection(b)
        guard !intersection.isNull, !intersection.isEmpty else { return 0 }
        let minArea = min(a.width * a.height, b.width * b.height)
        guard minArea > 0 else { return 0 }
        return (intersection.width * intersection.height) / minArea
    }

    /// Phase 3b (On Drop): If `dropped` covers >= 15% of an unpinned `sibling`, computes the nearest non-overlapping slot for `sibling`.
    public static func resolveDropDisplacedSibling(
        dropped: CGRect,
        sibling: CGRect,
        isProtected: Bool,
        protectedRects: [CGRect],
        in visible: CGRect,
        gutter: CGFloat = defaultGutter
    ) -> CGRect? {
        guard !isProtected, overlapRatio(dropped, sibling) >= dropDisplaceOverlapThreshold else { return nil }
        let blockers = [dropped] + protectedRects
        let candidates: [CGRect] = [
            CGRect(x: dropped.maxX + gutter, y: sibling.origin.y, width: sibling.width, height: sibling.height),
            CGRect(x: dropped.minX - gutter - sibling.width, y: sibling.origin.y, width: sibling.width, height: sibling.height),
            CGRect(x: sibling.origin.x, y: dropped.minY - gutter - sibling.height, width: sibling.width, height: sibling.height),
            CGRect(x: sibling.origin.x, y: dropped.maxY + gutter, width: sibling.width, height: sibling.height)
        ]

        var best: (rect: CGRect, dist: CGFloat)?
        for candidate in candidates {
            let clamped = clamp(candidate, to: visible)
            guard blockers.allSatisfy({ !intersectsWithGap(clamped, $0, gap: gutter * 0.5) }) else { continue }
            let dist = hypot(clamped.midX - sibling.midX, clamped.midY - sibling.midY)
            if best == nil || dist < best!.dist {
                best = (clamped, dist)
            }
        }
        return best?.rect
    }

    // MARK: - Helpers

    public static func edgeDistance(_ a: CGRect, _ b: CGRect) -> CGFloat {
        let dx = max(0, max(a.minX - b.maxX, b.minX - a.maxX))
        let dy = max(0, max(a.minY - b.maxY, b.minY - a.maxY))
        return hypot(dx, dy)
    }

    public static func intersectsWithGap(_ a: CGRect, _ b: CGRect, gap: CGFloat) -> Bool {
        a.insetBy(dx: -gap, dy: -gap).intersects(b)
    }
}
