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
    case visualMock
    case localPrototype
    case metrics
    case chart
    case diagram
    case codeDiff

    public var title: String {
        switch self {
        case .visualMock: "Protótipo"
        case .localPrototype: "Protótipo ao vivo"
        case .metrics: "Números"
        case .chart: "Gráfico"
        case .diagram: "Diagrama"
        case .codeDiff: "Alterações"
        }
    }

    public var symbolName: String {
        switch self {
        case .visualMock: "rectangle.on.rectangle.angled"
        case .localPrototype: "globe"
        case .metrics: "number.square"
        case .chart: "chart.xyaxis.line"
        case .diagram: "point.3.connected.trianglepath.dotted"
        case .codeDiff: "chevron.left.forwardslash.chevron.right"
        }
    }

    public func preferredSize(scale: MiniBoxScaleMetrics) -> CGSize {
        let boost = min(1.16, 1 + max(0, scale.text - 1) * 0.36)
        let base: CGSize = switch self {
        case .visualMock: CGSize(width: 820, height: 580)
        case .localPrototype: CGSize(width: 780, height: 580)
        case .metrics: CGSize(width: 276, height: 184)
        case .chart: CGSize(width: 392, height: 248)
        case .diagram: CGSize(width: 416, height: 324)
        case .codeDiff: CGSize(width: 416, height: 300)
        }
        return CGSize(
            width: MiniBoxWindowLayout.grid(base.width * boost),
            height: MiniBoxWindowLayout.grid(base.height * boost)
        )
    }
}

/// Pure content-aware sizing descriptor so every Fluid window opens at the exact calm size for its data.
public struct FluidContentProfile: Equatable, Sendable {
    public enum Shape: String, Codable, Hashable, Sendable {
        /// Short 1–3 line update or binary call with zero heavy tables/mocks.
        case compactBrief
        /// Decision with facts/risks, metric tiles, or timeline steps.
        case standardDecision
        /// Comparison table, code diff, rich evidence, or expanded original prose.
        case wideData
        /// Visual mock canvas (HTML/SVG/PNG) with pin-comment review.
        case visualMock
    }

    public let shape: Shape
    public let estimatedBodyHeight: CGFloat
    public let hasActionBar: Bool
    public let isChatDrawerOpen: Bool
    public let isRawExpanded: Bool
    public let preferredViewport: CGSize?

    public init(
        shape: Shape,
        estimatedBodyHeight: CGFloat,
        hasActionBar: Bool = true,
        isChatDrawerOpen: Bool = false,
        isRawExpanded: Bool = false,
        preferredViewport: CGSize? = nil
    ) {
        self.shape = shape
        self.estimatedBodyHeight = estimatedBodyHeight
        self.hasActionBar = hasActionBar
        self.isChatDrawerOpen = isChatDrawerOpen
        self.isRawExpanded = isRawExpanded
        self.preferredViewport = preferredViewport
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

    /// Minimum manual resize dimensions per role.
    public static func minSize(for role: FluidSatelliteRole) -> CGSize {
        switch role {
        case .strip: CGSize(width: 344, height: 40)
        case .reading: CGSize(width: 360, height: 200)
        case .lens: CGSize(width: 248, height: 152)
        case .answer: CGSize(width: 304, height: 136)
        }
    }

    /// Maximum resize dimensions constrained to the active screen.
    public static func maxSize(for role: FluidSatelliteRole, in visible: CGRect) -> CGSize {
        let safe = visible.insetBy(dx: screenMargin, dy: screenMargin)
        return switch role {
        case .strip: CGSize(width: min(860, safe.width), height: 64)
        case .reading: CGSize(width: max(360, safe.width), height: max(240, safe.height))
        case .lens: CGSize(width: max(320, safe.width), height: max(220, safe.height))
        case .answer: CGSize(width: min(760, safe.width), height: min(640, safe.height))
        }
    }

    /// Clean maximized frame inside `visible` (94% × 92% with balanced screen breathing room).
    public static func maximizedFrame(in visible: CGRect) -> CGRect {
        let safe = visible.insetBy(dx: 24, dy: 20)
        guard safe.width > 360, safe.height > 260 else { return clamp(visible, to: visible) }
        return CGRect(
            x: safe.minX.rounded(),
            y: safe.minY.rounded(),
            width: safe.width.rounded(),
            height: safe.height.rounded()
        )
    }

    /// Dynamic content-aware preferred size for `Leitura` (never one rigid fixed box!).
    public static func preferredReadingSize(
        profile: FluidContentProfile,
        scale: MiniBoxScaleMetrics,
        in visible: CGRect
    ) -> CGSize {
        let safe = visible.insetBy(dx: screenMargin, dy: screenMargin)
        let widthBoost = min(1.16, 1 + max(0, scale.text - 1) * 0.36)
        let heightBoost = min(1.24, 1 + max(0, scale.text - 1) * 0.52)

        let baseWidth: CGFloat
        let minH: CGFloat
        let maxAutoH: CGFloat
        switch profile.shape {
        case .compactBrief:
            baseWidth = 424
            minH = 210
            maxAutoH = 340
        case .standardDecision:
            baseWidth = 480
            minH = 268
            maxAutoH = 480
        case .wideData:
            baseWidth = 600
            minH = 320
            maxAutoH = 620
        case .visualMock:
            let vpW = profile.preferredViewport?.width ?? 760
            baseWidth = min(900, max(640, vpW + 44))
            minH = 440
            maxAutoH = 740
        }

        let headerH: CGFloat = 40
        let footerH: CGFloat = profile.hasActionBar ? 56 : 44
        let drawerDelta: CGFloat = profile.isChatDrawerOpen ? 124 : 0
        let rawDelta: CGFloat = profile.isRawExpanded ? 190 : 0
        let rawHeight = (headerH + profile.estimatedBodyHeight + footerH + drawerDelta + rawDelta) * heightBoost
        let clampedH = min(min(safe.height * 0.84, maxAutoH * heightBoost + drawerDelta + rawDelta), max(minH * heightBoost, rawHeight))
        let clampedW = min(safe.width * 0.88, (baseWidth * widthBoost).rounded())
        return CGSize(width: MiniBoxWindowLayout.grid(clampedW), height: MiniBoxWindowLayout.grid(clampedH))
    }

    /// Dynamic content-aware size for `Resposta` (shrinks cleanly for 1-line answers, expands for richer ones).
    public static func preferredAnswerSize(characterCount: Int, scale: MiniBoxScaleMetrics, in visible: CGRect) -> CGSize {
        let safe = visible.insetBy(dx: screenMargin, dy: screenMargin)
        let widthBoost = min(1.14, 1 + max(0, scale.text - 1) * 0.32)
        let heightBoost = min(1.20, 1 + max(0, scale.text - 1) * 0.45)
        let lines = max(2, min(6, Int(ceil(Double(characterCount) / 56.0))))
        let baseH: CGFloat = 104 + CGFloat(lines) * 20
        return CGSize(
            width: min(safe.width * 0.6, MiniBoxWindowLayout.grid(388 * widthBoost)),
            height: min(safe.height * 0.45, MiniBoxWindowLayout.grid(baseH * heightBoost))
        )
    }

    /// Resizes a panel while keeping its top edge (`maxY` in AppKit +Y coords) anchored so buttons never jump under the cursor.
    public static func resizeAnchoredTop(current: CGRect, newSize: CGSize, in visible: CGRect) -> CGRect {
        let anchored = CGRect(
            x: current.midX - newSize.width / 2,
            y: current.maxY - newSize.height,
            width: newSize.width,
            height: newSize.height
        )
        return clamp(anchored, to: visible)
    }

    /// Preferred default dimensions scaled cleanly for `1.0x`, `1.25x`, and `1.44x XL` without crowding 1440px screens.
    public static func preferredSize(for role: FluidSatelliteRole, lensKind: FluidLensKind? = nil, scale: MiniBoxScaleMetrics) -> CGSize {
        let widthBoost = min(1.14, 1 + max(0, scale.text - 1) * 0.32)
        let heightBoost = min(1.22, 1 + max(0, scale.text - 1) * 0.50)
        switch role {
        case .strip:
            let height = min(64, max(48, ceil((scale.controlHeight(38) + 4) / 8) * 8))
            return CGSize(width: min(640, MiniBoxWindowLayout.grid(532 * widthBoost)), height: height)
        case .reading:
            return CGSize(width: MiniBoxWindowLayout.grid(496 * widthBoost), height: MiniBoxWindowLayout.grid(576 * heightBoost))
        case .lens:
            return (lensKind ?? .metrics).preferredSize(scale: scale)
        case .answer:
            return CGSize(width: MiniBoxWindowLayout.grid(384 * widthBoost), height: MiniBoxWindowLayout.grid(196 * heightBoost))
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

    /// Cohesive diptych solver: places `Leitura` and `Lente` TOGETHER directly below/above `strip` on the SAME screen,
    /// top-aligned with a crisp `gutter` (and matched heights for interactive visual stages) so they never drift apart.
    public static func solveReadingAndLensPair(
        anchor strip: CGRect,
        readingSize: CGSize,
        lensSize: CGSize,
        lensKind: FluidLensKind,
        occupied: [CGRect] = [],
        in visible: CGRect,
        gutter: CGFloat = defaultGutter
    ) -> (reading: CGRect, lens: CGRect?) {
        let safe = visible.insetBy(dx: screenMargin, dy: screenMargin)
        let isInteractiveStage = (lensKind == .visualMock || lensKind == .localPrototype)
        let minLensW: CGFloat = isInteractiveStage ? 540 : 310
        let fitReadingW = min(readingSize.width, max(360, safe.width * 0.42))
        let maxRemainingForLens = safe.width - fitReadingW - gutter

        guard maxRemainingForLens >= minLensW else {
            let solo = solveReadingFrame(anchor: strip, preferredSize: readingSize, in: visible, gutter: gutter)
            return (solo, nil)
        }

        let fitLensW = min(lensSize.width, maxRemainingForLens).rounded(.down)
        let totalW = fitReadingW + gutter + fitLensW

        let roomBelow = strip.minY - gutter - safe.minY
        let roomAbove = safe.maxY - (strip.maxY + gutter)
        let placeBelow = roomBelow >= roomAbove
        let verticalRoom = max(300, placeBelow ? roomBelow : roomAbove)

        let baseReadH = min(readingSize.height, verticalRoom)
        let baseLensH = min(lensSize.height, verticalRoom)
        let pairReadH: CGFloat
        let pairLensH: CGFloat
        if isInteractiveStage {
            // Equal-height cohesive diptych for prototype / visual mock stages so both windows form one calm surface.
            let matched = min(verticalRoom, max(baseReadH, baseLensH)).rounded()
            pairReadH = matched
            pairLensH = matched
        } else {
            pairReadH = baseReadH.rounded()
            pairLensH = min(pairReadH, baseLensH).rounded()
        }

        let rawLeft = (strip.midX - totalW / 2).rounded()
        let pairLeft = min(max(rawLeft, safe.minX), safe.maxX - totalW).rounded()
        let topY: CGFloat = placeBelow
            ? min(strip.minY - gutter, safe.maxY)
            : min(strip.maxY + gutter + max(pairReadH, pairLensH), safe.maxY)

        let readingRect = clamp(
            CGRect(x: pairLeft, y: (topY - pairReadH).rounded(), width: fitReadingW.rounded(), height: pairReadH),
            to: visible
        )
        let lensRect = clamp(
            CGRect(x: (readingRect.maxX + gutter).rounded(), y: (readingRect.maxY - pairLensH).rounded(), width: fitLensW, height: pairLensH),
            to: visible
        )

        let blockers = [strip] + occupied
        let readingClean = !intersectsWithGap(readingRect, strip, gap: gutter * 0.5)
        let lensClean = !intersectsWithGap(lensRect, readingRect, gap: gutter * 0.5)
            && blockers.allSatisfy({ !intersectsWithGap(lensRect, $0, gap: gutter * 0.5) })

        if readingClean && lensClean {
            return (readingRect, lensRect)
        }

        let solo = solveReadingFrame(anchor: strip, preferredSize: readingSize, in: visible, gutter: gutter)
        let fallbackLens = solveLensFrame(
            reading: solo,
            anchor: strip,
            preferredSize: lensSize,
            occupied: occupied,
            in: visible,
            gutter: gutter
        )
        return (solo, fallbackLens)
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
