import Foundation

// MARK: - Spatial Stage Layout Modes

/// The four spatial formations Prism Spatial Stage (`⌥⇧E`) can morph between live.
public enum PrismStageLayoutMode: String, CaseIterable, Identifiable, Codable, Sendable {
    case orbit
    case deck
    case rail
    case theater

    public var id: String { rawValue }

    /// Short segmented-control label.
    public var title: String {
        switch self {
        case .orbit: return "Orbit"
        case .deck: return "Deck"
        case .rail: return "Rail"
        case .theater: return "Theater"
        }
    }

    public var longTitle: String {
        switch self {
        case .orbit: return "Orbit"
        case .deck: return "3D Deck"
        case .rail: return "Focus Rail"
        case .theater: return "Theater"
        }
    }

    public var tagline: String {
        switch self {
        case .orbit: return "Constellation around your live screen — center stays clear"
        case .deck: return "Keynote-style fanned panorama in the lower center"
        case .rail: return "Peripheral cascade on the right edge for deep work"
        case .theater: return "Executive briefing stage for narrated walkthroughs"
        }
    }

    public var symbolName: String {
        switch self {
        case .orbit: return "circle.dashed"
        case .deck: return "rectangle.split.3x1"
        case .rail: return "sidebar.right"
        case .theater: return "theatermasks"
        }
    }

    /// Keyboard shortcut digit (`1`…`4`) when the Stage is key and no text field is focused.
    public var keyNumber: Int {
        switch self {
        case .orbit: return 1
        case .deck: return 2
        case .rail: return 3
        case .theater: return 4
        }
    }

    public init?(keyNumber: Int) {
        guard let match = Self.allCases.first(where: { $0.keyNumber == keyNumber }) else { return nil }
        self = match
    }

    /// Lenient decoding for persisted / MCP-provided values (`"3d deck"`, `"Focus Rail"`, `"2"`…).
    public init?(lenient raw: String?) {
        guard let raw else { return nil }
        let normalized = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !normalized.isEmpty else { return nil }
        if let exact = PrismStageLayoutMode(rawValue: normalized) {
            self = exact
            return
        }
        if let number = Int(normalized), let byKey = PrismStageLayoutMode(keyNumber: number) {
            self = byKey
            return
        }
        if normalized.contains("deck") || normalized.contains("keynote") || normalized.contains("panorama") {
            self = .deck
        } else if normalized.contains("rail") || normalized.contains("focus") || normalized.contains("sidebar") {
            self = .rail
        } else if normalized.contains("theater") || normalized.contains("theatre") || normalized.contains("brief") {
            self = .theater
        } else if normalized.contains("orbit") || normalized.contains("constellation") {
            self = .orbit
        } else {
            return nil
        }
    }

    public var next: PrismStageLayoutMode {
        let all = Self.allCases
        let idx = all.firstIndex(of: self) ?? 0
        return all[(idx + 1) % all.count]
    }

    /// Only immersive formations (`Theater` and `Deck`) support the subtle Zen backdrop dimmer.
    /// `Orbit` and `Rail` keep the live desktop completely untouched.
    public var supportsZenDimmer: Bool { self == .theater || self == .deck }
}

// MARK: - Panel Roles

public enum PrismStagePanelRole: String, CaseIterable, Identifiable, Sendable {
    /// Signal & Verdict — headline, core takeaway, what you can ignore.
    case signal
    /// Interactive Insight cards (decisions, facts, risks, actions) + Dive Deeper.
    case insights
    /// Context anchor — source, screenshot / YouTube / transcript, evidence quotes.
    case context
    /// Integrated Assistant Dock — mode switcher, voice, quick options, live assistant drawer.
    case dock

    public var id: String { rawValue }

    /// Choreographed entrance order (0ms · 55ms · 110ms · 165ms).
    public var entranceOrder: Int {
        switch self {
        case .signal: return 0
        case .insights: return 1
        case .context: return 2
        case .dock: return 3
        }
    }

    public var title: String {
        switch self {
        case .signal: return "Signal"
        case .insights: return "Insights & Actions"
        case .context: return "Context"
        case .dock: return "Assistant"
        }
    }

    public var symbolName: String {
        switch self {
        case .signal: return "scope"
        case .insights: return "square.stack.3d.up"
        case .context: return "doc.text.magnifyingglass"
        case .dock: return "sparkles"
        }
    }
}

// MARK: - Geometry Output

public struct PrismStagePanelPlacement: Equatable, Sendable {
    public let role: PrismStagePanelRole
    /// Visual card frame in AppKit screen coordinates (bottom-left origin), excluding the transparent bleed.
    public let frame: CGRect
    /// Resting 3D yaw. Positive = card turns to face the right (inward for left-side cards).
    public let yawDegrees: Double
    /// Resting 3D pitch. Positive = top edge recedes (card faces upward, e.g. a bottom dock).
    public let pitchDegrees: Double
    /// Starting yaw for the choreographed entrance.
    public let entranceYawDegrees: Double
    /// Starting pitch for the choreographed entrance.
    public let entrancePitchDegrees: Double

    public init(
        role: PrismStagePanelRole,
        frame: CGRect,
        yawDegrees: Double,
        pitchDegrees: Double,
        entranceYawDegrees: Double,
        entrancePitchDegrees: Double
    ) {
        self.role = role
        self.frame = frame
        self.yawDegrees = yawDegrees
        self.pitchDegrees = pitchDegrees
        self.entranceYawDegrees = entranceYawDegrees
        self.entrancePitchDegrees = entrancePitchDegrees
    }
}

public enum PrismStageConnectorStyle: String, Sendable {
    /// Auto-routes between the facing edges of both cards.
    case facing
    /// Facing route with an elegant upward bow (long spans across the live workspace).
    case arc
    /// Vertical luminous spine hugging the leading edges of stacked cards (Focus Rail).
    case spine
}

public struct PrismStageConnectorSpec: Identifiable, Equatable, Sendable {
    public let from: PrismStagePanelRole
    public let to: PrismStagePanelRole
    public let style: PrismStageConnectorStyle

    public init(from: PrismStagePanelRole, to: PrismStagePanelRole, style: PrismStageConnectorStyle = .facing) {
        self.from = from
        self.to = to
        self.style = style
    }

    public var id: String { "\(from.rawValue)->\(to.rawValue)" }

    public func involves(_ role: PrismStagePanelRole) -> Bool {
        from == role || to == role
    }
}

public struct PrismStageLayout: Equatable, Sendable {
    public let mode: PrismStageLayoutMode
    public let visibleFrame: CGRect
    /// The usable stage region after margins and ultrawide cropping.
    public let stageFrame: CGRect
    /// Placements ordered by `PrismStagePanelRole.entranceOrder`.
    public let placements: [PrismStagePanelPlacement]
    public let connectors: [PrismStageConnectorSpec]

    public init(
        mode: PrismStageLayoutMode,
        visibleFrame: CGRect,
        stageFrame: CGRect,
        placements: [PrismStagePanelPlacement],
        connectors: [PrismStageConnectorSpec]
    ) {
        self.mode = mode
        self.visibleFrame = visibleFrame
        self.stageFrame = stageFrame
        self.placements = placements.sorted { $0.role.entranceOrder < $1.role.entranceOrder }
        let present = Set(placements.map(\.role))
        self.connectors = connectors.filter { present.contains($0.from) && present.contains($0.to) }
    }

    public var roles: [PrismStagePanelRole] { placements.map(\.role) }

    public func placement(for role: PrismStagePanelRole) -> PrismStagePanelPlacement? {
        placements.first(where: { $0.role == role })
    }

    public func frame(for role: PrismStagePanelRole) -> CGRect? {
        placement(for: role)?.frame
    }

    public var frames: [PrismStagePanelRole: CGRect] {
        Dictionary(uniqueKeysWithValues: placements.map { ($0.role, $0.frame) })
    }
}

// MARK: - Metrics

public enum PrismStageMetrics {
    /// Transparent bleed around every card so 3D overshoot + soft ambient shadows never clip.
    public static let windowPadding: CGFloat = 30
    /// Perspective distance (`m34 = -1 / 900`).
    public static let perspectiveDistance: CGFloat = 900
    public static let cornerRadius: CGFloat = 16
    /// Docks narrower than this switch to the compact two-row control layout.
    public static let dockCompactWidthThreshold: CGFloat = 540
    public static let entranceStagger: Double = 0.055
    public static let morphDuration: Double = 0.34
    public static let entranceScale: Double = 0.88

    public static func isCompactDock(width: CGFloat) -> Bool {
        width < dockCompactWidthThreshold
    }

    /// Collapsed dock height — kept in lockstep with `PrismStageDockView`'s row layout.
    public static func dockCollapsedHeight(forWidth width: CGFloat) -> CGFloat {
        isCompactDock(width: width) ? 190 : 148
    }

    /// Minimum visual card dimensions when the user manually resizes a Stage panel.
    public static func minCardSize(for role: PrismStagePanelRole) -> CGSize {
        switch role {
        case .signal: return CGSize(width: 280, height: 220)
        case .insights: return CGSize(width: 280, height: 220)
        case .context: return CGSize(width: 240, height: 84)
        case .dock: return CGSize(width: 420, height: 144)
        }
    }

    /// Maximum visual card dimensions when the user manually resizes a Stage panel.
    public static func maxCardSize(for role: PrismStagePanelRole) -> CGSize {
        switch role {
        case .signal: return CGSize(width: 820, height: 860)
        case .insights: return CGSize(width: 780, height: 960)
        case .context: return CGSize(width: 720, height: 820)
        case .dock: return CGSize(width: 1020, height: 820)
        }
    }

    /// Preferred dock height when the Live Assistant Drawer is expanded.
    public static func dockExpandedHeight(stageHeight: CGFloat) -> CGFloat {
        min(max(stageHeight * 0.48, 340), 520)
    }

    /// Reserve room for the input and drawer header outside the canvas. Keep a dragged
    /// dock anchored to its own display and never shrink a larger user-selected frame.
    static func visualDockFrame(_ base: CGRect, in bounds: CGRect, theater: Bool,
                                manualSize: CGSize?, moved: Bool) -> CGRect {
        let width = min(bounds.width, max(base.width, theater ? 708 : 0))
        let chrome = dockCollapsedHeight(forWidth: width) + 52
        // A saved collapsed dock only describes the controls, not the user's canvas size.
        let manualHeight = manualSize?.height ?? 0
        let inline = manualHeight >= chrome + 180 ? manualHeight : chrome + 420
        let height = min(bounds.height, theater ? max(chrome + 520, inline) : inline)
        let x = moved ? base.minX : base.midX - width / 2
        return CGRect(x: min(max(bounds.minX, x), bounds.maxX - width),
                      y: min(max(bounds.minY, base.minY), bounds.maxY - height),
                      width: width, height: height)
    }

    /// Window frame for a card frame (card + transparent bleed on every side).
    public static func windowFrame(forCardFrame frame: CGRect) -> CGRect {
        frame.insetBy(dx: -windowPadding, dy: -windowPadding)
    }

    public static func cardFrame(forWindowFrame frame: CGRect) -> CGRect {
        frame.insetBy(dx: windowPadding, dy: windowPadding)
    }
}

// MARK: - Content-Aware Sizing Hints

/// Lightweight content-weight hints so Stage containers fit their actual brief instead of
/// leaving dead empty voids on short briefs or prematurely clipping rich 5–6 card briefs.
public struct PrismStageContentHints: Equatable, Sendable {
    public let idealSignalHeight: CGFloat?
    public let idealInsightsHeight: CGFloat?
    public let idealContextHeight: CGFloat?
    public let hasSuggestedReply: Bool

    public static let none = PrismStageContentHints()

    public init(
        idealSignalHeight: CGFloat? = nil,
        idealInsightsHeight: CGFloat? = nil,
        idealContextHeight: CGFloat? = nil,
        hasSuggestedReply: Bool = false
    ) {
        self.idealSignalHeight = idealSignalHeight
        self.idealInsightsHeight = idealInsightsHeight
        self.idealContextHeight = idealContextHeight
        self.hasSuggestedReply = hasSuggestedReply
    }

    /// Estimates natural card heights (in points) for a composed `PrismStagePlan`.
    public static func estimated(
        for plan: PrismStagePlan,
        hasImage: Bool = false,
        sourceTextLength: Int = 0
    ) -> PrismStageContentHints {
        let headlineLines = max(1, ceil(CGFloat(plan.headline.count) / 30.0))
        let takeawayLines = max(2, ceil(CGFloat(plan.coreTakeaway.count) / 44.0))
        let ignoreLines = max(1, ceil(CGFloat(plan.whatYouCanIgnore.count) / 40.0))
        let replyHeight: CGFloat
        if let reply = plan.suggestedReply, !reply.isEmpty {
            let replyLines = max(1, ceil(CGFloat(reply.count) / 42.0))
            replyHeight = 46 + replyLines * 17.5 + 12
        } else {
            replyHeight = 0
        }
        let signalRaw: CGFloat = 64
            + headlineLines * 26
            + takeawayLines * 20.5
            + max(62, 34 + ignoreLines * 17)
            + replyHeight
            + 38
        let idealSignal = min(max(signalRaw, 270), 660)

        var insightsSum: CGFloat = 68
        for card in plan.cards {
            let titleLines = max(1, ceil(CGFloat(card.title.count) / 34.0))
            let bodyLines = card.body.isEmpty ? 0 : max(1, ceil(CGFloat(card.body.count) / 42.0))
            insightsSum += 68 + titleLines * 18.5 + bodyLines * 17.0 + 10
        }
        let idealInsights = min(max(insightsSum, 260), 780)

        let quoteCount = CGFloat(plan.quoteCards.count)
        let excerptLines = min(10, ceil(CGFloat(min(sourceTextLength, 1600)) / 46.0))
        let contextRaw: CGFloat = 104
            + (hasImage ? 190 : 0)
            + quoteCount * 102
            + excerptLines * 17.5
        let idealContext = min(max(contextRaw, 165), 560)

        return PrismStageContentHints(
            idealSignalHeight: idealSignal,
            idealInsightsHeight: idealInsights,
            idealContextHeight: idealContext,
            hasSuggestedReply: plan.suggestedReply != nil
        )
    }
}

// MARK: - Deterministic Geometry Calculator

/// Pure, deterministic geometry for every Spatial Stage formation. Guarantees in-bounds,
/// non-overlapping card frames on any screen from a 1280×720 MacBook Air to 5K/6K ultrawides.
public enum PrismStageGeometryCalculator {
    public static let maxStageWidth: CGFloat = 2400
    public static let maxStageHeight: CGFloat = 1500

    public static func layout(
        mode: PrismStageLayoutMode,
        visibleFrame: CGRect,
        hasContextSatellite: Bool,
        isAssistantExpanded: Bool,
        contentHints: PrismStageContentHints = .none
    ) -> PrismStageLayout {
        let vf = visibleFrame.standardized
        let margin = clamp(min(vf.width, vf.height) * 0.035, 16, 52)
        var inner = vf.insetBy(dx: margin, dy: margin)
        if inner.width <= 0 || inner.height <= 0 || inner.isNull {
            inner = vf
        }
        let stageW = min(inner.width, maxStageWidth)
        let stageH = min(inner.height, maxStageHeight)
        let stage = CGRect(
            x: inner.midX - stageW / 2,
            y: inner.midY - stageH / 2,
            width: stageW,
            height: stageH
        )
        let gap = clamp(min(stageW, stageH) * 0.02, 12, 24)

        let raw: ([PrismStagePanelPlacement], [PrismStageConnectorSpec])
        switch mode {
        case .orbit:
            raw = orbit(stage: stage, gap: gap, hasContext: hasContextSatellite, expanded: isAssistantExpanded, hints: contentHints)
        case .deck:
            raw = deck(stage: stage, gap: gap, expanded: isAssistantExpanded, hints: contentHints)
        case .rail:
            raw = rail(stage: stage, inner: inner, gap: gap, hasContext: hasContextSatellite, expanded: isAssistantExpanded, hints: contentHints)
        case .theater:
            raw = theater(stage: stage, gap: gap, expanded: isAssistantExpanded, hints: contentHints)
        }

        let snapped = raw.0.map { placement in
            PrismStagePanelPlacement(
                role: placement.role,
                frame: snapInside(placement.frame, bounds: inner),
                yawDegrees: placement.yawDegrees,
                pitchDegrees: placement.pitchDegrees,
                entranceYawDegrees: placement.entranceYawDegrees,
                entrancePitchDegrees: placement.entrancePitchDegrees
            )
        }

        return PrismStageLayout(
            mode: mode,
            visibleFrame: vf,
            stageFrame: stage,
            placements: snapped,
            connectors: raw.1
        )
    }

    // MARK: Orbit — constellation around the live screen (center stays clear)

    private static func orbit(
        stage s: CGRect,
        gap: CGFloat,
        hasContext: Bool,
        expanded: Bool,
        hints: PrismStageContentHints
    ) -> ([PrismStagePanelPlacement], [PrismStageConnectorSpec]) {
        let w = s.width
        let h = s.height
        let wingW = max(160, min(clamp(w * 0.265, 320, 440), (w - 2 * gap) / 2 - gap))

        let between = w - 2 * wingW - 2 * gap
        let preferredDockW = min(clamp(w * 0.44, 580, 760), w)
        let dockW = between >= 580 ? min(preferredDockW, between) : preferredDockW
        let collapsed = PrismStageMetrics.dockCollapsedHeight(forWidth: dockW)
        let dockFloorX = s.midX - dockW / 2
        let dockCollides = dockFloorX < s.minX + wingW + gap
        // Keep the center of the live workspace clear even when the drawer is expanded.
        let dockCap = dockCollides ? h * 0.42 : h * 0.45
        let dockH = dockHeight(collapsed: collapsed, expanded: expanded, stageHeight: h, cap: dockCap)
        let dock = CGRect(x: dockFloorX, y: s.minY, width: dockW, height: dockH)

        let bandMinY = dockCollides ? dock.maxY + gap : s.minY
        let bandMaxY = s.maxY
        let band = max(0, bandMaxY - bandMinY)

        let defaultSignalH = clamp(h * 0.56, 300, 540)
        let desiredSignalH = hints.idealSignalHeight.map { clamp($0, 270, max(270, h * 0.78)) } ?? defaultSignalH
        let signalH = min(desiredSignalH, band)
        let signalY = clamp(s.midY + h * 0.03 - signalH / 2, bandMinY, bandMaxY - signalH)
        let signal = CGRect(x: s.minX, y: signalY, width: wingW, height: signalH)

        var placements: [PrismStagePanelPlacement] = []
        var rightBandMax = bandMaxY
        if hasContext {
            let ctxW = min(wingW, clamp(wingW * 0.94, 270, 400))
            let desiredCtxH = hints.idealContextHeight.map { clamp($0, 150, 230) } ?? clamp(h * 0.22, 150, 200)
            let ctxH = min(desiredCtxH, band * 0.34)
            let ctx = CGRect(x: s.maxX - ctxW, y: bandMaxY - ctxH, width: ctxW, height: ctxH)
            rightBandMax = ctx.minY - gap
            placements.append(
                PrismStagePanelPlacement(
                    role: .context,
                    frame: ctx,
                    yawDegrees: -4,
                    pitchDegrees: 0,
                    entranceYawDegrees: -14,
                    entrancePitchDegrees: -6
                )
            )
        }

        let rightBand = max(0, rightBandMax - bandMinY)
        let defaultInsightsH = clamp(h * 0.68, 340, 680)
        let desiredInsightsH = hints.idealInsightsHeight.map { clamp($0, 270, max(270, h * 0.86)) } ?? defaultInsightsH
        let insightsH = min(desiredInsightsH, rightBand)
        let insightsY = clamp(s.midY - insightsH / 2, bandMinY, rightBandMax - insightsH)
        let insights = CGRect(x: s.maxX - wingW, y: insightsY, width: wingW, height: insightsH)

        placements.append(contentsOf: [
            PrismStagePanelPlacement(role: .signal, frame: signal, yawDegrees: 5, pitchDegrees: 0, entranceYawDegrees: 14, entrancePitchDegrees: 0),
            PrismStagePanelPlacement(role: .insights, frame: insights, yawDegrees: -5, pitchDegrees: 0, entranceYawDegrees: -14, entrancePitchDegrees: 0),
            PrismStagePanelPlacement(role: .dock, frame: dock, yawDegrees: 0, pitchDegrees: 2.5, entranceYawDegrees: 0, entrancePitchDegrees: 14)
        ])

        let connectors: [PrismStageConnectorSpec] = [
            PrismStageConnectorSpec(from: .dock, to: .insights),
            PrismStageConnectorSpec(from: .dock, to: .signal),
            PrismStageConnectorSpec(from: .insights, to: .context)
        ]
        return (placements, connectors)
    }

    // MARK: Deck — Keynote fanned panorama

    private static func deck(
        stage s: CGRect,
        gap: CGFloat,
        expanded: Bool,
        hints: PrismStageContentHints
    ) -> ([PrismStagePanelPlacement], [PrismStageConnectorSpec]) {
        let w = s.width
        let h = s.height
        let dockW = min(clamp(w * 0.48, 580, 780), w)
        let collapsed = PrismStageMetrics.dockCollapsedHeight(forWidth: dockW)
        let dockH = dockHeight(collapsed: collapsed, expanded: expanded, stageHeight: h, cap: h * 0.5)
        let dock = CGRect(x: s.midX - dockW / 2, y: s.minY, width: dockW, height: dockH)

        let rowMinY = dock.maxY + gap
        let band = max(0, s.maxY - rowMinY)
        let wideGap = gap * 1.6

        var heroW = clamp(w * 0.29, 340, 480)
        var wingW = clamp(w * 0.25, 310, 440)
        let total = heroW + 2 * wingW + 2 * wideGap
        if total > w {
            let scale = max(0.1, (w - 2 * wideGap) / (heroW + 2 * wingW))
            heroW *= scale
            wingW *= scale
        }

        let defaultHeroH = clamp(h * 0.60, 320, 620)
        let desiredHeroH = hints.idealSignalHeight.map { clamp($0, 300, max(300, h * 0.72)) } ?? defaultHeroH
        let heroH = min(desiredHeroH, band)
        let desiredRightH = hints.idealInsightsHeight.map { clamp($0, 300, max(300, h * 0.76)) } ?? (heroH * 0.96)
        let desiredLeftH = hints.idealContextHeight.map { clamp($0, 280, max(280, h * 0.72)) } ?? (heroH * 0.92)
        let rightH = min(desiredRightH, band)
        let leftH = min(desiredLeftH, band)
        let lift = max(0, min(clamp(h * 0.03, 10, 32), band - heroH))

        let hero = CGRect(x: s.midX - heroW / 2, y: rowMinY + lift, width: heroW, height: heroH)
        let left = CGRect(x: hero.minX - wideGap - wingW, y: rowMinY, width: wingW, height: leftH)
        let right = CGRect(x: hero.maxX + wideGap, y: rowMinY, width: wingW, height: rightH)

        let placements = [
            PrismStagePanelPlacement(role: .signal, frame: hero, yawDegrees: 0, pitchDegrees: 0, entranceYawDegrees: 0, entrancePitchDegrees: -12),
            PrismStagePanelPlacement(role: .insights, frame: right, yawDegrees: -8, pitchDegrees: 0, entranceYawDegrees: -14, entrancePitchDegrees: 0),
            PrismStagePanelPlacement(role: .context, frame: left, yawDegrees: 8, pitchDegrees: 0, entranceYawDegrees: 14, entrancePitchDegrees: 0),
            PrismStagePanelPlacement(role: .dock, frame: dock, yawDegrees: 0, pitchDegrees: 2, entranceYawDegrees: 0, entrancePitchDegrees: 14)
        ]
        let connectors = [
            PrismStageConnectorSpec(from: .signal, to: .context),
            PrismStageConnectorSpec(from: .signal, to: .insights),
            PrismStageConnectorSpec(from: .dock, to: .signal)
        ]
        return (placements, connectors)
    }

    // MARK: Rail — peripheral cascade on the right edge

    private static func rail(
        stage s: CGRect,
        inner: CGRect,
        gap: CGFloat,
        hasContext: Bool,
        expanded: Bool,
        hints: PrismStageContentHints
    ) -> ([PrismStagePanelPlacement], [PrismStageConnectorSpec]) {
        let h = s.height
        let railW = min(clamp(inner.width * 0.26, 320, 460), inner.width)
        let x = inner.maxX - railW

        let collapsed = PrismStageMetrics.dockCollapsedHeight(forWidth: railW)
        let dockH = dockHeight(collapsed: collapsed, expanded: expanded, stageHeight: h, cap: h * 0.5)
        let dock = CGRect(x: x, y: s.minY, width: railW, height: dockH)

        var placements: [PrismStagePanelPlacement] = []
        var cursorTop = s.maxY
        if hasContext {
            let pillH: CGFloat = 64
            let ctx = CGRect(x: x, y: cursorTop - pillH, width: railW, height: pillH)
            cursorTop = ctx.minY - gap
            placements.append(
                PrismStagePanelPlacement(role: .context, frame: ctx, yawDegrees: -4, pitchDegrees: 0, entranceYawDegrees: -14, entrancePitchDegrees: 0)
            )
        }

        let remaining = max(0, cursorTop - (dock.maxY + gap) - gap)
        let signalShare: CGFloat
        if let idealSig = hints.idealSignalHeight, let idealIns = hints.idealInsightsHeight, (idealSig + idealIns) > 0 {
            signalShare = clamp(idealSig / (idealSig + idealIns), 0.34, 0.56)
        } else {
            signalShare = 0.44
        }
        let signalH = remaining * signalShare
        let insightsH = remaining - signalH
        let signal = CGRect(x: x, y: cursorTop - signalH, width: railW, height: signalH)
        let insights = CGRect(x: x, y: signal.minY - gap - insightsH, width: railW, height: insightsH)

        placements.append(contentsOf: [
            PrismStagePanelPlacement(role: .signal, frame: signal, yawDegrees: -4, pitchDegrees: 0, entranceYawDegrees: -14, entrancePitchDegrees: 0),
            PrismStagePanelPlacement(role: .insights, frame: insights, yawDegrees: -4, pitchDegrees: 0, entranceYawDegrees: -14, entrancePitchDegrees: 0),
            PrismStagePanelPlacement(role: .dock, frame: dock, yawDegrees: -2, pitchDegrees: 0, entranceYawDegrees: -14, entrancePitchDegrees: 0)
        ])

        let connectors = [
            PrismStageConnectorSpec(from: .context, to: .signal, style: .spine),
            PrismStageConnectorSpec(from: .signal, to: .insights, style: .spine),
            PrismStageConnectorSpec(from: .insights, to: .dock, style: .spine)
        ]
        return (placements, connectors)
    }

    // MARK: Theater — executive briefing stage

    private static func theater(
        stage s: CGRect,
        gap: CGFloat,
        expanded: Bool,
        hints: PrismStageContentHints
    ) -> ([PrismStagePanelPlacement], [PrismStageConnectorSpec]) {
        let w = s.width
        let h = s.height
        let dockW = min(clamp(w * 0.52, 580, 820), w)
        let bannerW = min(clamp(w * 0.56, 580, 940), w)
        let defaultBannerH = expanded ? clamp(h * 0.21, 150, 220) : clamp(h * 0.27, 185, 290)
        let bannerH = hints.hasSuggestedReply && !expanded
            ? min(clamp(h * 0.31, 220, 320), h * 0.34)
            : defaultBannerH
        let collapsed = PrismStageMetrics.dockCollapsedHeight(forWidth: dockW)
        let minRow: CGFloat = 200
        let dockCap = max(collapsed, h - bannerH - minRow - 2 * gap)
        let dockH = dockHeight(collapsed: collapsed, expanded: expanded, stageHeight: h, cap: dockCap)

        let dock = CGRect(x: s.midX - dockW / 2, y: s.minY, width: dockW, height: dockH)
        let banner = CGRect(x: s.midX - bannerW / 2, y: s.maxY - bannerH, width: bannerW, height: bannerH)

        let rowTop = banner.minY - gap
        let rowBottom = dock.maxY + gap
        let available = max(0, rowTop - rowBottom)
        let preferredRowH = max(
            clamp(h * 0.48, 250, 560),
            min(available, max(hints.idealInsightsHeight ?? 0, hints.idealContextHeight ?? 0))
        )
        let rowH = min(preferredRowH, available)
        let rowY = rowBottom + (available - rowH) * 0.5
        let pairGap = gap * 1.5
        let cardW = max(140, min(clamp(w * 0.29, 320, 480), (w - pairGap) / 2))

        let context = CGRect(x: s.midX - pairGap / 2 - cardW, y: rowY, width: cardW, height: rowH)
        let insights = CGRect(x: s.midX + pairGap / 2, y: rowY, width: cardW, height: rowH)

        let placements = [
            PrismStagePanelPlacement(role: .signal, frame: banner, yawDegrees: 0, pitchDegrees: 0, entranceYawDegrees: 0, entrancePitchDegrees: -4),
            PrismStagePanelPlacement(role: .insights, frame: insights, yawDegrees: -4, pitchDegrees: 0, entranceYawDegrees: -14, entrancePitchDegrees: 0),
            PrismStagePanelPlacement(role: .context, frame: context, yawDegrees: 4, pitchDegrees: 0, entranceYawDegrees: 14, entrancePitchDegrees: 0),
            PrismStagePanelPlacement(role: .dock, frame: dock, yawDegrees: 0, pitchDegrees: 2, entranceYawDegrees: 0, entrancePitchDegrees: 14)
        ]
        let connectors = [
            PrismStageConnectorSpec(from: .signal, to: .context),
            PrismStageConnectorSpec(from: .signal, to: .insights),
            PrismStageConnectorSpec(from: .dock, to: .context),
            PrismStageConnectorSpec(from: .dock, to: .insights)
        ]
        return (placements, connectors)
    }

    // MARK: Helpers

    private static func dockHeight(collapsed: CGFloat, expanded: Bool, stageHeight: CGFloat, cap: CGFloat) -> CGFloat {
        guard expanded else { return collapsed }
        let preferred = PrismStageMetrics.dockExpandedHeight(stageHeight: stageHeight)
        return max(collapsed, min(preferred, cap))
    }

    static func clamp(_ value: CGFloat, _ lower: CGFloat, _ upper: CGFloat) -> CGFloat {
        min(max(value, lower), upper)
    }

    /// Pixel-snaps a frame strictly inside its original extent (never grows → never introduces overlap),
    /// then clamps it into `bounds`.
    static func snapInside(_ rect: CGRect, bounds: CGRect) -> CGRect {
        let minX = max(ceil(rect.minX), ceil(bounds.minX))
        let minY = max(ceil(rect.minY), ceil(bounds.minY))
        let maxX = min(floor(rect.maxX), floor(bounds.maxX))
        let maxY = min(floor(rect.maxY), floor(bounds.maxY))
        return CGRect(x: minX, y: minY, width: max(0, maxX - minX), height: max(0, maxY - minY))
    }
}

// MARK: - Luminous Connector Routing (pure math)

public struct PrismStageConnectorCurve: Equatable, Sendable {
    public let start: CGPoint
    public let control1: CGPoint
    public let control2: CGPoint
    public let end: CGPoint

    public init(start: CGPoint, control1: CGPoint, control2: CGPoint, end: CGPoint) {
        self.start = start
        self.control1 = control1
        self.control2 = control2
        self.end = end
    }

    /// Point on the cubic Bézier at parameter `t ∈ [0, 1]`.
    public func point(at t: CGFloat) -> CGPoint {
        let t = min(max(t, 0), 1)
        let u = 1 - t
        let a = u * u * u
        let b = 3 * u * u * t
        let c = 3 * u * t * t
        let d = t * t * t
        return CGPoint(
            x: a * start.x + b * control1.x + c * control2.x + d * end.x,
            y: a * start.y + b * control1.y + c * control2.y + d * end.y
        )
    }

    public var approximateLength: CGFloat {
        var length: CGFloat = 0
        var previous = start
        for step in 1...16 {
            let p = point(at: CGFloat(step) / 16)
            length += hypot(p.x - previous.x, p.y - previous.y)
            previous = p
        }
        return length
    }
}

public enum PrismStageConnectorRouter {
    /// Routes a connector between two card frames. Coordinates use AppKit's y-up convention.
    public static func curve(
        from a: CGRect,
        to b: CGRect,
        style: PrismStageConnectorStyle
    ) -> PrismStageConnectorCurve {
        switch style {
        case .spine:
            let start = CGPoint(x: a.minX, y: a.midY)
            let end = CGPoint(x: b.minX, y: b.midY)
            let offset = clampOffset(abs(end.y - start.y) * 0.12, 18, 34)
            let dy = end.y - start.y
            return PrismStageConnectorCurve(
                start: start,
                control1: CGPoint(x: start.x - offset, y: start.y + dy * 0.3),
                control2: CGPoint(x: end.x - offset, y: end.y - dy * 0.3),
                end: end
            )

        case .facing, .arc:
            let dx = b.midX - a.midX
            let dy = b.midY - a.midY
            let xOverlap = min(a.maxX, b.maxX) - max(a.minX, b.minX)
            let yOverlap = min(a.maxY, b.maxY) - max(a.minY, b.minY)
            // Side-by-side cards connect edge-to-edge horizontally; stacked cards connect top/bottom.
            let horizontal: Bool
            if yOverlap > 0 {
                horizontal = true
            } else if xOverlap > 0 {
                horizontal = false
            } else {
                horizontal = abs(dx) >= abs(dy) * 0.8
            }
            if horizontal {
                let dir: CGFloat = dx >= 0 ? 1 : -1
                let start = CGPoint(x: dir > 0 ? a.maxX : a.minX, y: a.midY)
                let end = CGPoint(x: dir > 0 ? b.minX : b.maxX, y: b.midY)
                let span = abs(end.x - start.x)
                let pull = max(40, span * 0.42)
                let bow: CGFloat = style == .arc ? min(140, span * 0.10) : 0
                return PrismStageConnectorCurve(
                    start: start,
                    control1: CGPoint(x: start.x + dir * pull, y: start.y + bow),
                    control2: CGPoint(x: end.x - dir * pull, y: end.y + bow),
                    end: end
                )
            } else {
                let dir: CGFloat = dy >= 0 ? 1 : -1
                // Lean each anchor toward the other card for a gentle S-curve that stays on the glass edges.
                let startX = clampOffset(a.midX + (b.midX - a.midX) * 0.6, a.minX + 24, a.maxX - 24)
                let endX = clampOffset(b.midX + (a.midX - b.midX) * 0.25, b.minX + 24, b.maxX - 24)
                let start = CGPoint(x: startX, y: dir > 0 ? a.maxY : a.minY)
                let end = CGPoint(x: endX, y: dir > 0 ? b.minY : b.maxY)
                let span = abs(end.y - start.y)
                let pull = max(30, span * 0.5)
                return PrismStageConnectorCurve(
                    start: start,
                    control1: CGPoint(x: start.x, y: start.y + dir * pull),
                    control2: CGPoint(x: end.x, y: end.y - dir * pull),
                    end: end
                )
            }
        }
    }

    private static func clampOffset(_ value: CGFloat, _ lower: CGFloat, _ upper: CGFloat) -> CGFloat {
        guard lower <= upper else { return (lower + upper) / 2 }
        return min(max(value, lower), upper)
    }
}

// MARK: - Structured Stage Plan

public enum PrismStageCardKind: String, CaseIterable, Codable, Sendable {
    case decision
    case fact
    case risk
    case action
    case quote

    public var symbolName: String {
        switch self {
        case .decision: return "arrow.triangle.branch"
        case .fact: return "number"
        case .risk: return "exclamationmark.triangle.fill"
        case .action: return "checkmark.circle"
        case .quote: return "quote.opening"
        }
    }

    public func label(portuguese: Bool) -> String {
        switch self {
        case .decision: return portuguese ? "Decisão" : "Decision"
        case .fact: return portuguese ? "Fato" : "Fact"
        case .risk: return portuguese ? "Risco" : "Risk"
        case .action: return portuguese ? "Ação" : "Action"
        case .quote: return portuguese ? "Citação" : "Quote"
        }
    }

    /// Lenient normalization of LLM-provided kinds (EN + PT-BR synonyms). Unknown → `.fact`.
    public static func normalized(_ raw: String?) -> PrismStageCardKind {
        let value = (raw ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
            .folding(options: .diacriticInsensitive, locale: nil)
        if let exact = PrismStageCardKind(rawValue: value) { return exact }
        if value.hasPrefix("decis") || value.contains("choice") || value.contains("escolha") { return .decision }
        if value.hasPrefix("risk") || value.hasPrefix("risc") || value.contains("warning") || value.contains("alerta") || value.contains("caveat") { return .risk }
        if value.hasPrefix("action") || value.hasPrefix("aca") || value.contains("todo") || value.contains("task") || value.contains("tarefa") || value.contains("next") || value.contains("passo") { return .action }
        if value.hasPrefix("quot") || value.hasPrefix("cita") || value.contains("evidence") || value.contains("evidencia") { return .quote }
        return .fact
    }
}

public struct PrismStageInsightCard: Identifiable, Equatable, Codable, Sendable {
    public let id: String
    public let kind: PrismStageCardKind
    public let title: String
    public let body: String
    public let badge: String?
    public let followUpPrompt: String

    public init(
        id: String,
        kind: PrismStageCardKind,
        title: String,
        body: String,
        badge: String? = nil,
        followUpPrompt: String
    ) {
        self.id = id
        self.kind = kind
        self.title = title
        self.body = body
        self.badge = badge
        self.followUpPrompt = followUpPrompt
    }

    /// Clean spoken form for per-card narration.
    public var spokenText: String {
        let t = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let b = body.trimmingCharacters(in: .whitespacesAndNewlines)
        if t.isEmpty { return b }
        if b.isEmpty { return t }
        let terminal = t.last.map { ".!?".contains($0) } ?? false
        return terminal ? "\(t) \(b)" : "\(t). \(b)"
    }
}

public struct PrismStageQuickOption: Identifiable, Equatable, Codable, Sendable {
    public let id: String
    public let label: String
    public let symbolName: String
    public let prompt: String
    public let tier: PrismTier

    public init(id: String, label: String, symbolName: String, prompt: String, tier: PrismTier) {
        self.id = id
        self.label = label
        self.symbolName = symbolName
        self.prompt = prompt
        self.tier = tier
    }
}

public struct PrismStagePlan: Equatable, Codable, Sendable {
    public var needsYou: Bool
    public var statusLabel: String
    public var headline: String
    public var coreTakeaway: String
    public var whatYouCanIgnore: String
    public var ignoredPercent: Int?
    public var suggestedReply: String?
    public var spokenBrief: String
    public var cards: [PrismStageInsightCard]
    public var quickOptions: [PrismStageQuickOption]
    public var isPortuguese: Bool
    /// True when the model didn't return valid JSON and the plan was synthesized from Markdown.
    public var synthesizedFromMarkdown: Bool

    public init(
        needsYou: Bool,
        statusLabel: String,
        headline: String,
        coreTakeaway: String,
        whatYouCanIgnore: String,
        ignoredPercent: Int? = nil,
        suggestedReply: String? = nil,
        spokenBrief: String,
        cards: [PrismStageInsightCard],
        quickOptions: [PrismStageQuickOption],
        isPortuguese: Bool,
        synthesizedFromMarkdown: Bool = false
    ) {
        self.needsYou = needsYou
        self.statusLabel = statusLabel
        self.headline = headline
        self.coreTakeaway = coreTakeaway
        self.whatYouCanIgnore = whatYouCanIgnore
        self.ignoredPercent = ignoredPercent
        self.suggestedReply = suggestedReply
        self.spokenBrief = spokenBrief
        self.cards = cards
        self.quickOptions = quickOptions
        self.isPortuguese = isPortuguese
        self.synthesizedFromMarkdown = synthesizedFromMarkdown
    }

    /// Decisions, facts, risks & actions (everything except evidence quotes).
    public var insightCards: [PrismStageInsightCard] {
        cards.filter { $0.kind != .quote }
    }

    public var quoteCards: [PrismStageInsightCard] {
        cards.filter { $0.kind == .quote }
    }

    /// Clean Markdown persisted as the Prism history turn so Full Card, Copy, Digest and follow-up
    /// multi-turn context all see a beautiful, human-readable brief.
    public var formattedMarkdown: String {
        // Headline first so Prism history derives a clean session title from it.
        var parts: [String] = ["### \(headline)"]
        if !coreTakeaway.isEmpty {
            parts.append("**\(statusLabel)** — \(coreTakeaway)")
        } else {
            parts.append("**\(statusLabel)**")
        }
        let insights = insightCards
        if !insights.isEmpty {
            let lines = insights.map { card -> String in
                var line = "- **\(card.kind.label(portuguese: isPortuguese)) · \(card.title)**"
                if !card.body.isEmpty { line += " — \(card.body)" }
                if let badge = card.badge, !badge.isEmpty { line += " `\(badge)`" }
                return line
            }
            parts.append(lines.joined(separator: "\n"))
        }
        for quote in quoteCards {
            let text = quote.body.isEmpty ? quote.title : quote.body
            parts.append("> \(text)")
        }
        if let reply = suggestedReply, !reply.isEmpty {
            parts.append("**\(isPortuguese ? "Resposta sugerida" : "Suggested reply"):** \(reply)")
        }
        if !whatYouCanIgnore.isEmpty {
            let pct = ignoredPercent.map { " (\($0)%)" } ?? ""
            parts.append("> *\(isPortuguese ? "Pode ignorar" : "Safe to ignore")\(pct):* \(whatYouCanIgnore)")
        }
        return parts.joined(separator: "\n\n")
    }

    /// Bullet details for the Ticker HUD popover.
    public var tickerDetails: String {
        var lines: [String] = []
        if !coreTakeaway.isEmpty { lines.append(coreTakeaway) }
        for card in insightCards.prefix(4) {
            lines.append("• \(card.title)\(card.body.isEmpty ? "" : " — \(card.body)")")
        }
        return lines.joined(separator: "\n")
    }

    /// The full narration script (always non-empty when the plan has any content).
    public var narrationScript: String {
        let brief = spokenBrief.trimmingCharacters(in: .whitespacesAndNewlines)
        if !brief.isEmpty { return brief }
        return [headline, coreTakeaway]
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .joined(separator: ". ")
    }
}

// MARK: - Language Heuristic & SF Symbol Safety

public enum PrismStageLanguageHeuristic {
    private static let portugueseMarkers = [
        " não ", " que ", " para ", " com ", " uma ", " você ", " está ", " são ", " também ",
        " mais ", " pelo ", " pela ", " isso ", " precisa ", " da ", " dos ", " das ",
        " em ", " na ", " os ", " é ", " ao ", " seu ", " sua ", " foi ", " de "
    ]
    private static let englishMarkers = [
        " the ", " and ", " you ", " is ", " are ", " with ", " that ", " this ", " for ",
        " of ", " to ", " in ", " it ", " be ", " your ", " will ", " was ", " on "
    ]

    /// Deterministic PT-BR vs EN detector (used for localized fallbacks and UI micro-copy).
    public static func isPortuguese(_ text: String) -> Bool {
        let sample = String(text.prefix(4000)).lowercased()
        guard !sample.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return false }
        let padded = " " + sample
            .replacingOccurrences(of: "\n", with: " ")
            .replacingOccurrences(of: ",", with: " ")
            .replacingOccurrences(of: ".", with: " ") + " "
        var pt = 0
        var en = 0
        for marker in portugueseMarkers { pt += occurrences(of: marker, in: padded) }
        for marker in englishMarkers { en += occurrences(of: marker, in: padded) }
        for ch in ["ç", "ã", "õ", "ê", "â", "á", "é", "í", "ó", "ú"] where sample.contains(ch) {
            pt += 2
        }
        return pt > en
    }

    private static func occurrences(of needle: String, in haystack: String) -> Int {
        max(0, haystack.components(separatedBy: needle).count - 1)
    }
}

public enum PrismStageSymbolSanitizer {
    /// SF Symbols an LLM may request for quick options (all verified on macOS 14).
    public static let allowlist: Set<String> = [
        "sparkles", "checklist", "arrow.triangle.branch", "bubble.left", "bubble.left.and.bubble.right",
        "exclamationmark.triangle", "doc.text", "lightbulb", "wand.and.stars",
        "point.3.connected.trianglepath.dotted", "list.bullet", "list.number", "text.quote", "globe",
        "chart.bar", "chart.line.uptrend.xyaxis", "calendar", "envelope", "arrowshape.turn.up.left",
        "magnifyingglass", "person.2", "clock", "target", "bolt", "flag", "shield", "hammer",
        "dollarsign.circle", "questionmark.circle", "quote.opening", "square.and.pencil",
        "scissors", "brain", "graduationcap", "map", "link", "tablecells"
    ]

    public static func sanitize(_ raw: String?, tier: PrismTier) -> String {
        let fallback = defaultSymbol(for: tier)
        guard let raw else { return fallback }
        let normalized = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !normalized.isEmpty else { return fallback }
        if allowlist.contains(normalized) { return normalized }
        return fallback
    }

    public static func defaultSymbol(for tier: PrismTier) -> String {
        switch tier {
        case .quickSummary: return "sparkles"
        case .visualCanvas: return "wand.and.stars"
        case .agentAction: return "bolt"
        }
    }

    public static func tier(from raw: String?) -> PrismTier {
        let value = (raw ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        switch value {
        case "visual", "l2", "diagram", "visualcanvas", "visual_canvas", "canvas", "chart":
            return .visualCanvas
        case "agent", "l3", "agentaction", "agent_action", "action", "tool", "mcp":
            return .agentAction
        default:
            return .quickSummary
        }
    }
}

// MARK: - Prompt Builder

public enum PrismStagePromptBuilder {
    public static let displayPrompt = "Spatial Stage · 3D Brief"

    public static func instruction(
        hasImage: Bool,
        languageMode: AudioBriefLanguageMode = .auto
    ) -> String {
        let subject = hasImage
            ? "The input is a screenshot. Read everything visible on it and brief the user on what actually matters."
            : "Brief the user on the selected content."
        let languageDirective: String
        let statusExample: String
        switch languageMode {
        case .portugueseBR:
            languageDirective = "Write EVERY string field (status_label, headline, core_takeaway, what_you_can_ignore, cards, quick_options, spoken_brief) strictly in natural Brazilian Portuguese (PT-BR), translating from the source when needed. Never mix languages."
            statusExample = "Precisa de você · 1 decisão"
        case .englishUS:
            languageDirective = "Write EVERY string field (status_label, headline, core_takeaway, what_you_can_ignore, cards, quick_options, spoken_brief) strictly in natural English (EN-US), translating from the source when needed. Never mix languages."
            statusExample = "Needs you · 1 decision"
        case .auto:
            languageDirective = "Respond strictly in the SAME language as the input for EVERY string field (status_label, headline, core_takeaway, what_you_can_ignore, cards, quick_options, spoken_brief) — Portuguese input → natural Brazilian Portuguese; English input → English. Never mix languages."
            statusExample = "Needs you · 1 decision"
        }
        return """
        \(subject)
        You are composing the structured payload for Prism Spatial Stage — floating 3D glass cards around the user's live screen.
        \(languageDirective)
        Return ONLY one raw JSON object — no prose before or after, no markdown fences — with exactly this schema:
        {
          "needs_you": true,
          "status_label": "\(statusExample)",
          "headline": "Short crisp headline (max 12 words)",
          "core_takeaway": "1-2 ultra-clear sentences of what actually matters",
          "what_you_can_ignore": "What can safely be skipped guilt-free",
          "ignored_percent": 75,
          "suggested_reply": "Optional ready-to-send reply, or null",
          "spoken_brief": "Natural 20-30 second spoken briefing script",
          "cards": [
            {"kind": "decision|fact|risk|action|quote", "title": "Short card title", "body": "Crisp 1-2 sentence insight", "badge": "Optional metric/tag or null", "follow_up_prompt": "Tailored 1-click question to send to the assistant about this item"}
          ],
          "quick_options": [
            {"label": "2-4 word button label", "symbol": "sparkles|checklist|arrow.triangle.branch|bubble.left|exclamationmark.triangle|doc.text", "prompt": "Concrete assistant prompt tailored to this exact content", "tier": "summary|visual|agent"}
          ]
        }
        Rules:
        - needs_you is true ONLY when the reader must decide, reply, or act; status_label summarizes that (e.g. "Só ciência" / "FYI only" when nothing is required).
        - 3 to 6 cards mixing kinds; use "quote" only for short verbatim evidence from the source. Never invent numbers.
        - 3 or 4 quick_options tailored to THIS content; include exactly one with tier "visual" (diagram, timeline, or comparison).
        - symbol MUST be one of: sparkles, checklist, arrow.triangle.branch, bubble.left, exclamationmark.triangle, doc.text, lightbulb, wand.and.stars, chart.bar, calendar.
        - spoken_brief: 55-80 words of natural speech, no markdown, no emoji, no lists.
        - ignored_percent: integer 0-95 estimating how much of the input is safe to skip.
        - suggested_reply only when a reply is genuinely expected; otherwise null.
        """
    }
}

// MARK: - Bulletproof Parser

public enum PrismStageParser {
    public static let maxCards = 8
    public static let maxQuickOptions = 6

    /// Parses an LLM response into a `PrismStagePlan`. Never fails: when JSON is missing or broken
    /// it salvages fields from truncated JSON, or synthesizes a stunning plan from Markdown/bullets,
    /// or (last resort) from the original source text.
    public static func parse(
        from rawMarkdown: String,
        fallbackSource: String,
        preferredLanguageMode: AudioBriefLanguageMode = .auto
    ) -> PrismStagePlan {
        let cleaned = stripCodeFences(stripThinkBlocks(rawMarkdown))
        let languageSample = cleaned.isEmpty ? fallbackSource : cleaned
        let isPT: Bool
        switch preferredLanguageMode {
        case .portugueseBR:
            isPT = true
        case .englishUS:
            isPT = false
        case .auto:
            isPT = PrismStageLanguageHeuristic.isPortuguese(languageSample)
        }

        if let object = extractJSONObject(from: cleaned),
           let plan = plan(fromJSON: object, isPortuguese: isPT, fallbackSource: fallbackSource) {
            return plan
        }
        if looksLikeJSON(cleaned), let salvaged = salvage(cleaned, isPortuguese: isPT, fallbackSource: fallbackSource) {
            return salvaged
        }
        return synthesizeFromMarkdown(cleaned, isPortuguese: isPT, fallbackSource: fallbackSource)
    }

    // MARK: Cleaning

    public static func stripThinkBlocks(_ input: String) -> String {
        var result = input
        while let start = result.range(of: "<think>", options: .caseInsensitive),
              let end = result.range(of: "</think>", options: .caseInsensitive, range: start.upperBound..<result.endIndex) {
            result.removeSubrange(start.lowerBound..<end.upperBound)
        }
        if let open = result.range(of: "<think>", options: .caseInsensitive) {
            result = String(result[..<open.lowerBound])
        }
        return result.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    public static func stripCodeFences(_ input: String) -> String {
        let lines = input.components(separatedBy: .newlines)
        let kept = lines.filter { !$0.trimmingCharacters(in: .whitespaces).hasPrefix("```") }
        return kept.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Finds the first balanced top-level `{…}` object (string/escape aware) that parses as JSON.
    static func extractJSONObject(from text: String) -> [String: Any]? {
        let chars = Array(text)
        var searchStart = 0
        while searchStart < chars.count {
            guard let open = chars[searchStart...].firstIndex(of: "{") else { return nil }
            var depth = 0
            var inString = false
            var escaped = false
            var closeIndex: Int?
            var i = open
            while i < chars.count {
                let c = chars[i]
                if inString {
                    if escaped {
                        escaped = false
                    } else if c == "\\" {
                        escaped = true
                    } else if c == "\"" {
                        inString = false
                    }
                } else {
                    if c == "\"" {
                        inString = true
                    } else if c == "{" {
                        depth += 1
                    } else if c == "}" {
                        depth -= 1
                        if depth == 0 {
                            closeIndex = i
                            break
                        }
                    }
                }
                i += 1
            }
            guard let close = closeIndex else { return nil }
            let candidate = String(chars[open...close])
            if let parsed = decodeObject(candidate) {
                return parsed
            }
            searchStart = open + 1
        }
        return nil
    }

    private static func decodeObject(_ candidate: String) -> [String: Any]? {
        let attempts = [candidate, removeTrailingCommas(candidate), normalizeQuotes(removeTrailingCommas(candidate))]
        for attempt in attempts {
            if let data = attempt.data(using: .utf8),
               let object = try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed]) as? [String: Any] {
                return object
            }
        }
        return nil
    }

    private static func removeTrailingCommas(_ text: String) -> String {
        text.replacingOccurrences(of: #",\s*([}\]])"#, with: "$1", options: .regularExpression)
    }

    private static func normalizeQuotes(_ text: String) -> String {
        text
            .replacingOccurrences(of: "\u{201C}", with: "\"")
            .replacingOccurrences(of: "\u{201D}", with: "\"")
    }

    private static func looksLikeJSON(_ text: String) -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.hasPrefix("{") || trimmed.contains("\"headline\"") || trimmed.contains("\"core_takeaway\"")
    }

    // MARK: JSON → Plan

    private static func plan(fromJSON json: [String: Any], isPortuguese: Bool, fallbackSource: String) -> PrismStagePlan? {
        let headlineRaw = string(json, "headline", "title")
        let takeawayRaw = string(json, "core_takeaway", "coreTakeaway", "takeaway", "only_thing_that_matters", "summary", "tldr")
        guard !(headlineRaw ?? "").isEmpty || !(takeawayRaw ?? "").isEmpty else { return nil }

        let cardDicts = (json["cards"] as? [[String: Any]]) ?? (json["insights"] as? [[String: Any]]) ?? []
        var cards: [PrismStageInsightCard] = []
        for dict in cardDicts {
            let title = (string(dict, "title", "label", "heading") ?? "")
            let body = (string(dict, "body", "text", "detail", "description", "content") ?? "")
            guard !title.isEmpty || !body.isEmpty else { continue }
            let kind = PrismStageCardKind.normalized(string(dict, "kind", "type", "category"))
            let resolvedTitle = title.isEmpty ? shortTitle(from: body) : title
            let followUp = string(dict, "follow_up_prompt", "followUpPrompt", "follow_up", "prompt", "question")
                ?? defaultFollowUp(for: resolvedTitle, isPortuguese: isPortuguese)
            cards.append(
                PrismStageInsightCard(
                    id: "card-\(cards.count)",
                    kind: kind,
                    title: clampText(resolvedTitle, maxCharacters: 90),
                    body: clampText(body, maxCharacters: 360),
                    badge: nonEmpty(string(dict, "badge", "tag", "metric")).map { clampText($0, maxCharacters: 24) },
                    followUpPrompt: followUp
                )
            )
            if cards.count >= maxCards { break }
        }

        let optionDicts = (json["quick_options"] as? [[String: Any]]) ?? (json["quickOptions"] as? [[String: Any]]) ?? (json["options"] as? [[String: Any]]) ?? []
        var options: [PrismStageQuickOption] = []
        for dict in optionDicts {
            let label = string(dict, "label", "title", "name") ?? ""
            let prompt = string(dict, "prompt", "instruction", "question") ?? ""
            guard !label.isEmpty, !prompt.isEmpty else { continue }
            // Restrict LLM-authored 1-click quick chips to L1/L2 (never silently dispatch L3 agent tools from model output).
            let parsedTier = PrismStageSymbolSanitizer.tier(from: string(dict, "tier", "level"))
            let tier: PrismTier = parsedTier == .agentAction ? .quickSummary : parsedTier
            options.append(
                PrismStageQuickOption(
                    id: "option-\(options.count)",
                    label: clampText(label, maxCharacters: 28),
                    symbolName: PrismStageSymbolSanitizer.sanitize(string(dict, "symbol", "icon", "sf_symbol"), tier: tier),
                    prompt: prompt,
                    tier: tier
                )
            )
            if options.count >= maxQuickOptions { break }
        }
        if options.isEmpty {
            options = defaultQuickOptions(isPortuguese: isPortuguese)
        }

        let takeaway = takeawayRaw ?? ""
        let headline = clampWords(
            (headlineRaw?.isEmpty == false ? headlineRaw! : shortTitle(from: takeaway)),
            maxWords: 16
        )
        let needsYou = bool(json, "needs_you", "needsYou")
            ?? cards.contains(where: { $0.kind == .decision || $0.kind == .action })
        let rawStatusLabel = nonEmpty(string(json, "status_label", "statusLabel", "status"))
        let sanitizedStatusLabel: String? = rawStatusLabel.flatMap { candidate in
            let lower = candidate.lowercased()
            if !isPortuguese && (lower.contains("precisa de você") || lower.contains("precisa de voce") || lower.contains("só ciência") || lower.contains("so ciencia")) {
                return nil
            }
            return candidate
        }
        let statusLabel = sanitizedStatusLabel
            ?? defaultStatus(needsYou: needsYou, cards: cards, isPortuguese: isPortuguese)
        let ignore = nonEmpty(string(json, "what_you_can_ignore", "whatYouCanIgnore", "ignore"))
            ?? defaultIgnore(isPortuguese: isPortuguese)
        let percent = percentage(json, "ignored_percent", "ignoredPercent")
        let reply = nonEmpty(string(json, "suggested_reply", "suggestedReply", "reply"))
        let spoken = nonEmpty(string(json, "spoken_brief", "spokenBrief", "narration", "script"))
            ?? composeSpokenBrief(headline: headline, takeaway: takeaway, ignore: ignore)

        return PrismStagePlan(
            needsYou: needsYou,
            statusLabel: clampText(statusLabel, maxCharacters: 48),
            headline: headline,
            coreTakeaway: takeaway.isEmpty ? headline : takeaway,
            whatYouCanIgnore: ignore,
            ignoredPercent: percent,
            suggestedReply: reply,
            spokenBrief: spoken,
            cards: cards,
            quickOptions: options,
            isPortuguese: isPortuguese,
            synthesizedFromMarkdown: false
        )
    }

    // MARK: Truncated JSON salvage

    private static func salvage(_ text: String, isPortuguese: Bool, fallbackSource: String) -> PrismStagePlan? {
        func decodeJSONString(_ raw: String) -> String {
            if let data = "\"\(raw)\"".data(using: .utf8),
               let decoded = try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed]) as? String {
                return decoded.trimmingCharacters(in: .whitespacesAndNewlines)
            }
            return raw.replacingOccurrences(of: "\\n", with: "\n").replacingOccurrences(of: "\\\"", with: "\"")
        }

        func field(_ key: String) -> String? {
            let pattern = "\"\(key)\"\\s*:\\s*\"((?:[^\"\\\\]|\\\\.)*)\""
            guard let regex = try? NSRegularExpression(pattern: pattern),
                  let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
                  let range = Range(match.range(at: 1), in: text) else { return nil }
            return decodeJSONString(String(text[range]))
        }

        let headline = field("headline")
        let takeaway = field("core_takeaway") ?? field("coreTakeaway")
        guard nonEmpty(headline) != nil || nonEmpty(takeaway) != nil else { return nil }

        // Salvage any complete card titles/bodies that streamed before truncation.
        var cards: [PrismStageInsightCard] = []
        if let regex = try? NSRegularExpression(pattern: #"\{\s*"kind"\s*:\s*"([^"]*)"\s*,\s*"title"\s*:\s*"((?:[^"\\]|\\.)*)"\s*,\s*"body"\s*:\s*"((?:[^"\\]|\\.)*)""#) {
            let matches = regex.matches(in: text, range: NSRange(text.startIndex..., in: text))
            for match in matches.prefix(maxCards) {
                guard let k = Range(match.range(at: 1), in: text),
                      let t = Range(match.range(at: 2), in: text),
                      let b = Range(match.range(at: 3), in: text) else { continue }
                let title = decodeJSONString(String(text[t]))
                let body = decodeJSONString(String(text[b]))
                cards.append(
                    PrismStageInsightCard(
                        id: "card-\(cards.count)",
                        kind: PrismStageCardKind.normalized(decodeJSONString(String(text[k]))),
                        title: clampText(title, maxCharacters: 90),
                        body: clampText(body, maxCharacters: 360),
                        badge: nil,
                        followUpPrompt: defaultFollowUp(for: title, isPortuguese: isPortuguese)
                    )
                )
            }
        }

        let resolvedTakeaway = takeaway ?? ""
        let resolvedHeadline = clampWords(nonEmpty(headline) ?? shortTitle(from: resolvedTakeaway), maxWords: 16)
        let explicitNeedsTrue = text.range(of: #""(?:needs_you|needsYou)"\s*:\s*true\b"#, options: .regularExpression) != nil
        let explicitNeedsFalse = text.range(of: #""(?:needs_you|needsYou)"\s*:\s*false\b"#, options: .regularExpression) != nil
        let inferredActionNeeded = cards.contains(where: { $0.kind == .decision || $0.kind == .action })
        let needs = explicitNeedsTrue || (!explicitNeedsFalse && inferredActionNeeded)
        let status: String = {
            if let explicit = nonEmpty(field("status_label")) ?? nonEmpty(field("statusLabel")) {
                return explicit
            }
            if explicitNeedsTrue || explicitNeedsFalse || inferredActionNeeded {
                return defaultStatus(needsYou: needs, cards: cards, isPortuguese: isPortuguese)
            }
            return isPortuguese ? "Resumo parcial" : "Brief incomplete"
        }()
        let ignore = nonEmpty(field("what_you_can_ignore")) ?? nonEmpty(field("whatYouCanIgnore")) ?? incompleteIgnore(isPortuguese: isPortuguese)
        return PrismStagePlan(
            needsYou: needs,
            statusLabel: clampText(status, maxCharacters: 48),
            headline: resolvedHeadline,
            coreTakeaway: resolvedTakeaway.isEmpty ? resolvedHeadline : resolvedTakeaway,
            whatYouCanIgnore: ignore,
            ignoredPercent: nil,
            suggestedReply: nonEmpty(field("suggested_reply")),
            spokenBrief: nonEmpty(field("spoken_brief")) ?? composeSpokenBrief(headline: resolvedHeadline, takeaway: resolvedTakeaway, ignore: ""),
            cards: cards,
            quickOptions: defaultQuickOptions(isPortuguese: isPortuguese),
            isPortuguese: isPortuguese,
            synthesizedFromMarkdown: true
        )
    }

    // MARK: Markdown → Plan synthesis

    static func synthesizeFromMarkdown(_ markdown: String, isPortuguese: Bool, fallbackSource: String) -> PrismStagePlan {
        var headline: String?
        var paragraphs: [String] = []
        var bullets: [String] = []
        var quotes: [String] = []

        for rawLine in markdown.components(separatedBy: .newlines) {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            if line.isEmpty { continue }
            if line.hasPrefix("#") {
                let heading = cleanInline(line.trimmingCharacters(in: CharacterSet(charactersIn: "# ")))
                if headline == nil, !heading.isEmpty { headline = heading }
                continue
            }
            if line.hasPrefix(">") {
                let quote = cleanInline(String(line.dropFirst()))
                if !quote.isEmpty { quotes.append(quote) }
                continue
            }
            if let bullet = bulletContent(line) {
                let cleanedBullet = bullet.trimmingCharacters(in: .whitespaces)
                if !cleanedBullet.isEmpty { bullets.append(cleanedBullet) }
                continue
            }
            paragraphs.append(line)
        }

        var takeaway = ""
        if let tldr = paragraphs.first(where: { $0.lowercased().contains("tl;dr") }) {
            takeaway = cleanInline(
                tldr.replacingOccurrences(of: #"(?i)\**\s*tl;dr\s*:?\s*\**\s*:?"#, with: "", options: .regularExpression)
            )
        } else if let first = paragraphs.first {
            takeaway = cleanInline(first)
        } else if let firstBullet = bullets.first {
            takeaway = cleanInline(firstBullet)
        }

        var cards: [PrismStageInsightCard] = []
        for bullet in bullets.prefix(maxCards) {
            let (title, body) = splitTitleBody(bullet)
            cards.append(
                PrismStageInsightCard(
                    id: "card-\(cards.count)",
                    kind: inferKind(from: bullet),
                    title: title,
                    body: body,
                    badge: nil,
                    followUpPrompt: defaultFollowUp(for: title, isPortuguese: isPortuguese)
                )
            )
        }
        for quote in quotes.prefix(max(0, maxCards - cards.count)) {
            cards.append(
                PrismStageInsightCard(
                    id: "card-\(cards.count)",
                    kind: .quote,
                    title: shortTitle(from: quote),
                    body: quote,
                    badge: nil,
                    followUpPrompt: defaultFollowUp(for: shortTitle(from: quote), isPortuguese: isPortuguese)
                )
            )
        }

        let fellBackToRawSource = takeaway.isEmpty
        if fellBackToRawSource {
            let source = fallbackSource.trimmingCharacters(in: .whitespacesAndNewlines)
            takeaway = firstSentence(of: source)
            if takeaway.isEmpty {
                takeaway = isPortuguese ? "Nada para resumir ainda." : "Nothing to summarize yet."
            }
        }
        let resolvedHeadline = clampWords(headline ?? shortTitle(from: takeaway), maxWords: 16)
        let needs = cards.contains(where: { $0.kind == .decision || $0.kind == .action })
        let status = needs
            ? defaultStatus(needsYou: true, cards: cards, isPortuguese: isPortuguese)
            : (isPortuguese ? "Resumo parcial" : "Brief incomplete")
        let ignore = incompleteIgnore(isPortuguese: isPortuguese)

        return PrismStagePlan(
            needsYou: needs,
            statusLabel: status,
            headline: resolvedHeadline,
            coreTakeaway: clampText(takeaway, maxCharacters: 420),
            whatYouCanIgnore: ignore,
            ignoredPercent: nil,
            suggestedReply: nil,
            spokenBrief: composeSpokenBrief(headline: resolvedHeadline, takeaway: takeaway, ignore: ""),
            cards: cards,
            quickOptions: defaultQuickOptions(isPortuguese: isPortuguese),
            isPortuguese: isPortuguese,
            synthesizedFromMarkdown: true
        )
    }

    // MARK: Defaults

    public static func defaultQuickOptions(isPortuguese: Bool) -> [PrismStageQuickOption] {
        if isPortuguese {
            return [
                PrismStageQuickOption(id: "option-0", label: "Plano de ação", symbolName: "checklist", prompt: "Transforme este conteúdo em um plano de ação concreto, com próximos passos, responsáveis e prazos quando houver.", tier: .quickSummary),
                PrismStageQuickOption(id: "option-1", label: "Diagrama", symbolName: "point.3.connected.trianglepath.dotted", prompt: "Crie um diagrama Mermaid claro mostrando a estrutura, o fluxo ou as relações deste conteúdo.", tier: .visualCanvas),
                PrismStageQuickOption(id: "option-2", label: "Riscos ocultos", symbolName: "exclamationmark.triangle", prompt: "Quais riscos, ressalvas ou pontos cegos estão escondidos neste conteúdo? Seja específico.", tier: .quickSummary),
                PrismStageQuickOption(id: "option-3", label: "Rascunhar resposta", symbolName: "bubble.left", prompt: "Escreva uma resposta curta, clara e pronta para enviar sobre este conteúdo.", tier: .quickSummary)
            ]
        }
        return [
            PrismStageQuickOption(id: "option-0", label: "Action plan", symbolName: "checklist", prompt: "Turn this content into a concrete action plan with next steps, owners, and deadlines where available.", tier: .quickSummary),
            PrismStageQuickOption(id: "option-1", label: "Diagram", symbolName: "point.3.connected.trianglepath.dotted", prompt: "Create a clear Mermaid diagram showing the structure, flow, or relationships in this content.", tier: .visualCanvas),
            PrismStageQuickOption(id: "option-2", label: "Hidden risks", symbolName: "exclamationmark.triangle", prompt: "What risks, caveats, or blind spots are hidden in this content? Be specific.", tier: .quickSummary),
            PrismStageQuickOption(id: "option-3", label: "Draft reply", symbolName: "bubble.left", prompt: "Write a short, clear, ready-to-send reply about this content.", tier: .quickSummary)
        ]
    }

    static func defaultFollowUp(for title: String, isPortuguese: Bool) -> String {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        if isPortuguese {
            return "Aprofunde este ponto com detalhes concretos e implicações práticas: \(trimmed)"
        }
        return "Go deeper on this point with concrete details and practical implications: \(trimmed)"
    }

    private static func defaultStatus(needsYou: Bool, cards: [PrismStageInsightCard], isPortuguese: Bool) -> String {
        let decisions = cards.filter { $0.kind == .decision }.count
        let actions = cards.filter { $0.kind == .action }.count
        if needsYou {
            if decisions > 0 {
                return isPortuguese
                    ? "Precisa de você · \(decisions) \(decisions == 1 ? "decisão" : "decisões")"
                    : "Needs you · \(decisions) \(decisions == 1 ? "decision" : "decisions")"
            }
            if actions > 0 {
                return isPortuguese
                    ? "Precisa de você · \(actions) \(actions == 1 ? "ação" : "ações")"
                    : "Needs you · \(actions) \(actions == 1 ? "action" : "actions")"
            }
            return isPortuguese ? "Precisa de você" : "Needs you"
        }
        return isPortuguese ? "Só ciência" : "FYI only"
    }

    private static func defaultIgnore(isPortuguese: Bool) -> String {
        isPortuguese
            ? "O restante é contexto secundário — nada mais exige atenção agora."
            : "The rest is secondary context — nothing else needs your attention right now."
    }

    private static func incompleteIgnore(isPortuguese: Bool) -> String {
        isPortuguese
            ? "Resposta estruturada incompleta — revise a fonte ou pergunte no Assistente abaixo."
            : "Structured brief was incomplete — review the source or ask the Assistant below."
    }

    private static func composeSpokenBrief(headline: String, takeaway: String, ignore: String) -> String {
        [headline, takeaway, ignore]
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .map { piece -> String in
                guard let last = piece.last else { return piece }
                return ".!?".contains(last) ? piece : piece + "."
            }
            .joined(separator: " ")
    }

    // MARK: Value helpers

    private static func string(_ dict: [String: Any], _ keys: String...) -> String? {
        for key in keys {
            if let value = dict[key] as? String {
                let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
                if trimmed.lowercased() == "null" { return nil }
                return trimmed
            }
            if let number = dict[key] as? NSNumber, !(dict[key] is Bool) {
                return number.stringValue
            }
        }
        return nil
    }

    private static func bool(_ dict: [String: Any], _ keys: String...) -> Bool? {
        for key in keys {
            guard let value = dict[key] else { continue }
            if let b = value as? Bool { return b }
            if let n = value as? NSNumber { return n.intValue != 0 }
            if let s = value as? String {
                switch s.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
                case "true", "yes", "sim", "1": return true
                case "false", "no", "não", "nao", "0": return false
                default: continue
                }
            }
        }
        return nil
    }

    /// Safely parses a percentage into `0...98` without ever trapping on overflow, NaN, or infinity.
    private static func percentage(_ dict: [String: Any], _ keys: String...) -> Int? {
        for key in keys {
            guard let value = dict[key] else { continue }
            let rawDouble: Double?
            if let n = value as? NSNumber, !(value is Bool) {
                rawDouble = n.doubleValue
            } else if let s = value as? String {
                let cleaned = s.trimmingCharacters(in: .whitespacesAndNewlines)
                    .replacingOccurrences(of: "%", with: "")
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                rawDouble = Double(cleaned)
            } else {
                rawDouble = nil
            }
            guard let d = rawDouble, d.isFinite else { continue }
            let clamped = min(98.0, max(0.0, d.rounded()))
            return Int(clamped)
        }
        return nil
    }

    private static func nonEmpty(_ value: String?) -> String? {
        guard let value else { return nil }
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    static func clampWords(_ text: String, maxWords: Int) -> String {
        let words = text.split(whereSeparator: { $0.isWhitespace })
        guard words.count > maxWords else { return text.trimmingCharacters(in: .whitespacesAndNewlines) }
        return words.prefix(maxWords).joined(separator: " ") + "…"
    }

    static func clampText(_ text: String, maxCharacters: Int) -> String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count > maxCharacters else { return trimmed }
        return String(trimmed.prefix(maxCharacters - 1)).trimmingCharacters(in: .whitespaces) + "…"
    }

    private static func shortTitle(from text: String) -> String {
        let sentence = firstSentence(of: text)
        return clampWords(sentence.isEmpty ? text : sentence, maxWords: 8)
            .trimmingCharacters(in: CharacterSet(charactersIn: ".:;, "))
    }

    private static func firstSentence(of text: String) -> String {
        let trimmed = cleanInline(text.trimmingCharacters(in: .whitespacesAndNewlines))
        guard !trimmed.isEmpty else { return "" }
        let firstLine = trimmed.components(separatedBy: .newlines).first ?? trimmed
        for terminator in [". ", "! ", "? "] {
            if let range = firstLine.range(of: terminator) {
                return String(firstLine[..<range.lowerBound]) + String(terminator.prefix(1))
            }
        }
        return clampText(firstLine, maxCharacters: 220)
    }

    private static func cleanInline(_ text: String) -> String {
        text
            .replacingOccurrences(of: "**", with: "")
            .replacingOccurrences(of: "__", with: "")
            .replacingOccurrences(of: "`", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func bulletContent(_ line: String) -> String? {
        for prefix in ["- ", "* ", "• ", "– ", "+ "] where line.hasPrefix(prefix) {
            return String(line.dropFirst(prefix.count))
        }
        if let range = line.range(of: #"^\d{1,2}[\.\)]\s+"#, options: .regularExpression) {
            return String(line[range.upperBound...])
        }
        if line.hasPrefix("- [ ] ") || line.hasPrefix("- [x] ") {
            return String(line.dropFirst(6))
        }
        return nil
    }

    private static func splitTitleBody(_ bullet: String) -> (String, String) {
        // **Title:** body  /  **Title** — body  /  Title: body
        if let match = bullet.range(of: #"^\*\*(.+?)\*\*\s*[:—–-]?\s*"#, options: .regularExpression) {
            let titlePart = String(bullet[match])
                .replacingOccurrences(of: "**", with: "")
                .trimmingCharacters(in: CharacterSet(charactersIn: ":—–- ").union(.whitespaces))
            let body = cleanInline(String(bullet[match.upperBound...]))
            if !titlePart.isEmpty {
                return (clampText(titlePart, maxCharacters: 90), body)
            }
        }
        let cleaned = cleanInline(bullet)
        if let colon = cleaned.firstIndex(of: ":"),
           cleaned.distance(from: cleaned.startIndex, to: colon) <= 48 {
            let title = String(cleaned[..<colon]).trimmingCharacters(in: .whitespaces)
            let body = String(cleaned[cleaned.index(after: colon)...]).trimmingCharacters(in: .whitespaces)
            if !title.isEmpty, !body.isEmpty {
                return (title, body)
            }
        }
        let title = shortTitle(from: cleaned)
        return (title, title == cleaned ? "" : cleaned)
    }

    private static func inferKind(from text: String) -> PrismStageCardKind {
        let lower = text.lowercased().folding(options: .diacriticInsensitive, locale: nil)
        if lower.contains("risk") || lower.contains("risco") || lower.contains("caveat") || lower.contains("atencao") || lower.contains("warning") || lower.contains("cuidado") {
            return .risk
        }
        if lower.contains("decid") || lower.contains("decision") || lower.contains("decisao") || lower.contains("escolher") || lower.contains("choose") {
            return .decision
        }
        if lower.contains("todo") || lower.contains("action") || lower.contains("acao") || lower.contains("next step") || lower.contains("proximo passo") || lower.contains("[ ]") {
            return .action
        }
        if lower.hasPrefix("\"") || lower.hasPrefix("“") {
            return .quote
        }
        return .fact
    }
}

// MARK: - Preferences (Rule R06: every key is `minibox.prism.*`)

public enum PrismStagePreferences {
    public static let layoutModeKey = "minibox.prism.stageLayoutMode"
    public static let soundEnabledKey = "minibox.prism.stageSoundEnabled"
    public static let autoNarrateKey = "minibox.prism.stageAutoNarrate"
    public static let showConnectorsKey = "minibox.prism.stageShowConnectors"
    public static let lockedKey = "minibox.prism.stageLocked"
    public static let savedFramesKey = "minibox.prism.stageSavedFrames"
    public static let zenDimmerKey = "minibox.prism.stageZenDimmer"

    public static let allKeys = [
        layoutModeKey,
        soundEnabledKey,
        autoNarrateKey,
        showConnectorsKey,
        lockedKey,
        savedFramesKey,
        zenDimmerKey
    ]

    private struct PersistedRect: Codable, Sendable {
        let x: Double
        let y: Double
        let width: Double
        let height: Double

        init?(_ rect: CGRect) {
            let s = rect.standardized
            guard s.origin.x.isFinite, s.origin.y.isFinite,
                  s.size.width.isFinite, s.size.height.isFinite,
                  s.size.width > 0, s.size.height > 0 else { return nil }
            self.x = Double(s.origin.x)
            self.y = Double(s.origin.y)
            self.width = Double(s.size.width)
            self.height = Double(s.size.height)
        }

        var cgRect: CGRect? {
            guard x.isFinite, y.isFinite, width.isFinite, height.isFinite, width > 0, height > 0 else { return nil }
            return CGRect(x: x, y: y, width: width, height: height)
        }
    }

    private static func frameBucketKey(mode: PrismStageLayoutMode, displayKey: String) -> String {
        "\(mode.rawValue)|\(displayKey)"
    }

    private static func loadFrameStore(defaults: UserDefaults) -> [String: [String: PersistedRect]] {
        guard let data = defaults.data(forKey: savedFramesKey),
              let decoded = try? JSONDecoder().decode([String: [String: PersistedRect]].self, from: data) else {
            return [:]
        }
        return decoded
    }

    private static func saveFrameStore(_ store: [String: [String: PersistedRect]], defaults: UserDefaults) {
        if store.isEmpty {
            defaults.removeObject(forKey: savedFramesKey)
            return
        }
        if let data = try? JSONEncoder().encode(store) {
            defaults.set(data, forKey: savedFramesKey)
        }
    }

    public static func layoutMode(defaults: UserDefaults = .standard) -> PrismStageLayoutMode {
        PrismStageLayoutMode(lenient: defaults.string(forKey: layoutModeKey)) ?? .orbit
    }

    public static func setLayoutMode(_ mode: PrismStageLayoutMode, defaults: UserDefaults = .standard) {
        defaults.set(mode.rawValue, forKey: layoutModeKey)
    }

    public static func soundEnabled(defaults: UserDefaults = .standard) -> Bool {
        defaults.object(forKey: soundEnabledKey) as? Bool ?? true
    }

    public static func autoNarrate(defaults: UserDefaults = .standard) -> Bool {
        defaults.object(forKey: autoNarrateKey) as? Bool ?? false
    }

    public static func showConnectors(defaults: UserDefaults = .standard) -> Bool {
        defaults.object(forKey: showConnectorsKey) as? Bool ?? true
    }

    public static func locked(defaults: UserDefaults = .standard) -> Bool {
        defaults.object(forKey: lockedKey) as? Bool ?? false
    }

    public static func zenDimmerEnabled(defaults: UserDefaults = .standard) -> Bool {
        defaults.object(forKey: zenDimmerKey) as? Bool ?? true
    }

    public static func savedFrames(
        for mode: PrismStageLayoutMode,
        displayKey: String,
        defaults: UserDefaults = .standard
    ) -> [PrismStagePanelRole: CGRect] {
        let store = loadFrameStore(defaults: defaults)
        guard let bucket = store[frameBucketKey(mode: mode, displayKey: displayKey)] else { return [:] }
        var result: [PrismStagePanelRole: CGRect] = [:]
        for (rawRole, persisted) in bucket {
            guard let role = PrismStagePanelRole(rawValue: rawRole), let rect = persisted.cgRect else { continue }
            result[role] = rect
        }
        return result
    }

    public static func saveFrame(
        _ frame: CGRect,
        for role: PrismStagePanelRole,
        mode: PrismStageLayoutMode,
        displayKey: String,
        defaults: UserDefaults = .standard
    ) {
        guard let persisted = PersistedRect(frame) else { return }
        var store = loadFrameStore(defaults: defaults)
        let key = frameBucketKey(mode: mode, displayKey: displayKey)
        var bucket = store[key] ?? [:]
        bucket[role.rawValue] = persisted
        store[key] = bucket
        saveFrameStore(store, defaults: defaults)
    }

    public static func clearSavedFrames(
        for mode: PrismStageLayoutMode,
        displayKey: String,
        defaults: UserDefaults = .standard
    ) {
        var store = loadFrameStore(defaults: defaults)
        let key = frameBucketKey(mode: mode, displayKey: displayKey)
        guard store.removeValue(forKey: key) != nil else { return }
        saveFrameStore(store, defaults: defaults)
    }
}

// MARK: - Context Satellite Heuristic

public enum PrismStageContextPolicy {
    /// Word count above which a text source earns its own Context anchor in Orbit / Rail.
    public static let longSourceWordThreshold = 450

    /// Whether the session deserves the optional Context satellite (screenshot, YouTube, transcript, long source).
    public static func hasContextSatellite(
        hasImage: Bool,
        captureMethod: String,
        sourceAppName: String,
        wordCount: Int
    ) -> Bool {
        if hasImage { return true }
        let method = captureMethod.lowercased()
        let source = sourceAppName.lowercased()
        if method.contains("youtube") || source.hasPrefix("youtube") { return true }
        if method.contains("transcript") || method.contains("file") || method.contains("subtitle") { return true }
        return wordCount >= longSourceWordThreshold
    }
}
