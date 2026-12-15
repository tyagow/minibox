import AppKit
import SwiftUI

private typealias P = MiniBoxVisualCanvasPalette

// MARK: - Palette

/// Obsidian surfaces and inks of the visual canvas. Every ink is checked against every surface in
/// `VisualCanvasRenderTests` (R18: >= 4.5:1 for text, >= 5.3:1 for actions).
enum MiniBoxVisualCanvasPalette {
    typealias SRGB = MiniBoxTheme.SRGB
    static let canvas = SRGB(r: 0.043, g: 0.051, b: 0.071)      // #0B0D12
    static let card = SRGB(r: 0.075, g: 0.086, b: 0.118)        // #13161E
    static let inset = SRGB(r: 0.102, g: 0.118, b: 0.157)       // #1A1E28
    static let raised = SRGB(r: 0.141, g: 0.165, b: 0.212)      // #242A36
    static let ink = SRGB(r: 0.929, g: 0.945, b: 0.969)         // #EDF1F7
    static let muted = SRGB(r: 0.604, g: 0.639, b: 0.698)       // #9AA3B2
    static let coral = SRGB(r: 1.0, g: 0.541, b: 0.576)         // #FF8A93
    static let amber = SRGB(r: 0.988, g: 0.827, b: 0.302)       // #FCD34D
    static let emerald = SRGB(r: 0.431, g: 0.906, b: 0.718)     // #6EE7B7
    static let derivedInk = SRGB(r: 0.612, g: 0.765, b: 1.0)    // #9CC3FF
    static let derivedFill = SRGB(r: 0.075, g: 0.125, b: 0.227) // #13203A
    static let hairline = Color.white.opacity(0.09)
    static let hairlineStrong = Color.white.opacity(0.16)

    static let surfaces: [SRGB] = [canvas, card, inset, raised,
                                   MiniBoxTheme.actionToken(for: .warning).background,
                                   MiniBoxTheme.actionToken(for: .destructive).background]
    static let inks: [SRGB] = [ink, muted, coral, amber, emerald, derivedInk]

    struct Badge: Equatable {
        let label: String
        let foreground: SRGB
        let background: SRGB
        let border: Color
    }

    static func badge(for tag: EpistemicTag) -> Badge {
        switch tag {
        case .observed:
            let t = MiniBoxTheme.actionToken(for: .positive)
            return .init(label: "Observado", foreground: t.foreground, background: t.background, border: t.borderColor)
        case .derived:
            return .init(label: "Derivado", foreground: derivedInk, background: derivedFill, border: derivedInk.color.opacity(0.35))
        case .inferred:
            let t = MiniBoxTheme.actionToken(for: .warning)
            return .init(label: "Inferido", foreground: t.foreground, background: t.background, border: t.borderColor)
        }
    }
}

// MARK: - Theater glass

/// The Radar glass, opaque, so the stage reads the same over any desktop and from 1 m away.
/// Cards are deep navy glass; every Obsidian ink keeps its contrast on them (`VisualCanvasRenderTests`).
public enum MiniBoxTheaterGlass {
    public typealias SRGB = MiniBoxTheme.SRGB
    /// The three stops of the Radar pane, without the desktop behind them.
    public static let stageTop = SRGB(r: 0.118, g: 0.161, b: 0.298)     // #1E294C
    public static let stageMiddle = SRGB(r: 0.098, g: 0.102, b: 0.212)  // #191A36
    public static let stageBottom = SRGB(r: 0.055, g: 0.090, b: 0.153)  // #0E1727
    /// Readable glass panels on the stage.
    public static let cardSRGB = SRGB(r: 0.047, g: 0.078, b: 0.137)     // #0C1423
    public static let cardOpacity = 0.72
    /// Top bar and dock: a darker band so the controls stay calm.
    public static let bandSRGB = SRGB(r: 0.039, g: 0.059, b: 0.106)     // #0A0F1B
    public static let bandOpacity = 0.82
    /// Secondary text placed straight on the stage gradient.
    public static let stageMuted = SRGB(r: 0.81, g: 0.85, b: 0.92)      // #CFD9EB
    public static let ink = SRGB(r: 1, g: 1, b: 1)

    public static var stage: LinearGradient {
        LinearGradient(colors: [stageTop.color, stageMiddle.color, stageBottom.color], startPoint: .top, endPoint: .bottom)
    }
    public static var card: Color { cardSRGB.color.opacity(cardOpacity) }
    public static var band: Color { bandSRGB.color.opacity(bandOpacity) }
    public static var rim: LinearGradient {
        LinearGradient(colors: [.white.opacity(0.22), .white.opacity(0.05)], startPoint: .top, endPoint: .bottom)
    }
    public static let hairline = Color.white.opacity(0.12)

    /// A card over the lightest stage stop, as the eye sees it: the worst case for light inks.
    public static var cardOnStage: SRGB { blend(cardSRGB, over: stageTop, opacity: cardOpacity) }
    public static var bandOnStage: SRGB { blend(bandSRGB, over: stageTop, opacity: bandOpacity) }

    static func blend(_ top: SRGB, over base: SRGB, opacity: Double) -> SRGB {
        SRGB(r: top.r * opacity + base.r * (1 - opacity),
             g: top.g * opacity + base.g * (1 - opacity),
             b: top.b * opacity + base.b * (1 - opacity))
    }
}

/// Theater type grows with the stage, so a large window never shows small text.
public struct MiniBoxTheaterType: Equatable, Sendable {
    /// Headline size before the user's text scale.
    public let title: CGFloat
    /// Reading size of sentences before the user's text scale.
    public let body: CGFloat
    /// Multiplier for charts and tables drawn at card sizes.
    public let boost: CGFloat
    /// The stage stays centered past this width so lines stay readable.
    public static let maxStageWidth: CGFloat = 1_680
    /// Longest line of report text, so the eye never travels across a wide screen.
    public static let readingMeasure: CGFloat = 720
    /// The reading column: the measure plus the card's own padding.
    public static let readingColumn: CGFloat = 760

    /// Column widths for the centered stage: the reading column never passes `readingColumn`.
    public static func layout(stage: CGFloat, padding: CGFloat, gap: CGFloat, text: CGFloat) -> (column: CGFloat, rail: CGFloat?) {
        let stage = stage.isFinite ? max(0, min(stage, maxStageWidth)) : 0
        if let split = MiniBoxVisualCanvasView.theaterSplit(width: stage, padding: padding, gap: gap, text: text) {
            return (min(split.canvas, readingColumn), split.rail)
        }
        return (min(max(0, stage - padding * 2), readingColumn), nil)
    }

    public static func make(width: CGFloat) -> Self {
        let w = width.isFinite ? max(0, min(width, maxStageWidth)) : 0
        let title = min(40, max(26, (w / 46).rounded()))
        let body = min(22, max(17, (w / 82 * 2).rounded() / 2))
        return .init(title: title, body: body, boost: body / MiniBoxScaleMetrics.Style.body.rawValue)
    }
}

// MARK: - Pure helpers

/// Deterministic placement of up to N blocks on the 4 Obsidian grids. Narrow widths always stack, so nothing clips.
struct MiniBoxVisualCanvasGridPlan: Equatable {
    struct Row: Equatable {
        var columns: [[Int]]
        var fractions: [CGFloat]
    }

    var rows: [Row]
    var isSplit: Bool { rows.contains { $0.columns.count > 1 } }

    static func make(_ layout: GridLayout, count: Int, width: CGFloat, minColumn: CGFloat, gap: CGFloat) -> Self {
        let stacked = Self(rows: (0..<max(0, count)).map { Row(columns: [[$0]], fractions: [1]) })
        guard count > 1, width.isFinite, width > 0 else { return stacked }
        let half = (width - gap) / 2
        switch layout {
        case .single:
            return stacked
        case .heroPlusRail:
            guard (width - gap) * 0.38 >= minColumn * 0.85 else { return stacked }
            return Self(rows: [Row(columns: [[0], Array(1..<count)], fractions: [0.62, 0.38])])
        case .twoUp:
            guard half >= minColumn else { return stacked }
            return Self(rows: stride(from: 0, to: count, by: 2).map { i in
                i + 1 < count ? Row(columns: [[i], [i + 1]], fractions: [0.5, 0.5]) : Row(columns: [[i]], fractions: [1])
            })
        case .heroOverSplit:
            let rest = Array(1..<count)
            guard half >= minColumn, rest.count >= 2 else { return stacked }
            let left = rest.enumerated().filter { $0.offset.isMultiple(of: 2) }.map(\.element)
            let right = rest.enumerated().filter { !$0.offset.isMultiple(of: 2) }.map(\.element)
            return Self(rows: [Row(columns: [[0]], fractions: [1]), Row(columns: [left, right], fractions: [0.5, 0.5])])
        }
    }
}

/// Reads a row's status word for good news. A healthy status ("sem erros", "ok", "passou") is never
/// drawn as danger, even when the compiler flagged its row as an exception.
public enum MiniBoxCanvasStatusTone {
    static let healthyPhrases: [String] = [
        "sem erros", "sem erro", "sem mudanca", "sem mudancas", "sem regressao", "sem regressoes", "sem falhas",
        "ok", "aprovado", "aprovada", "passou", "passaram", "estavel", "clean", "pass", "passed", "no errors", "no change"
    ]

    public static func normalized(_ status: String) -> String {
        status.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: Locale(identifier: "pt_BR"))
            .trimmingCharacters(in: .whitespacesAndNewlines.union(.punctuationCharacters))
            .replacingOccurrences(of: "  ", with: " ")
    }

    public static func isHealthy(_ status: String) -> Bool {
        let s = normalized(status)
        guard !s.isEmpty else { return false }
        if healthyPhrases.contains(s) { return true }
        let words = s.split(whereSeparator: { !$0.isLetter && !$0.isNumber }).map(String.init)
        if words.first == "ok" || words.first == "pass" || words.first == "passou" { return true }
        return healthyPhrases.contains { $0.contains(" ") && s.hasPrefix($0) }
    }

    /// True only when the row is an exception AND its status is not good news.
    public static func isDanger(isException: Bool, status: String) -> Bool {
        isException && !isHealthy(status)
    }
}

enum MiniBoxVisualCanvasFormat {
    /// "84,4%" uses a decimal comma; "1,890" is a thousands group.
    static func usesDecimalComma(_ tokens: [String]) -> Bool {
        tokens.contains { $0.contains(/\d,\d{1,2}(?!\d)/) }
    }

    static func number(_ value: Double, decimalComma: Bool = false) -> String {
        guard value.isFinite else { return "—" }
        let formatter = NumberFormatter()
        formatter.numberStyle = .decimal
        formatter.minimumFractionDigits = 0
        formatter.maximumFractionDigits = 2
        formatter.locale = Locale(identifier: decimalComma ? "pt_BR" : "en_US")
        return formatter.string(from: NSNumber(value: value)) ?? String(value)
    }

    /// The literal token with its unit, exactly as the source wrote it.
    static func display(_ q: ExtractedQuantity) -> String {
        let token = q.token.trimmingCharacters(in: .whitespaces)
        guard !q.unit.isEmpty, !token.lowercased().contains(q.unit.lowercased()) else { return token }
        return q.unit == "%" ? token + "%" : token + " " + q.unit
    }

    /// Signed difference, in percentage points when both values are percentages.
    static func delta(_ tile: DeltaStripSpec.Tile) -> String {
        let d = tile.delta
        let comma = usesDecimalComma([tile.baseline.token, tile.now.token])
        let sign = d > 0 ? "+" : d < 0 ? "\u{2212}" : "±"
        let unit = tile.now.unit
        let suffix = unit.isEmpty ? "" : unit == "%" ? " p.p." : " " + unit
        return sign + number(abs(d), decimalComma: comma) + suffix
    }

    /// "linha 3", or "new · linha 1" when the scene spans several messages.
    static func reference(_ span: SpanRef, in document: IndexedSourceDocument) -> String {
        let lines = span.startLine == span.endLine ? "linha \(span.startLine)" : "linhas \(span.startLine)–\(span.endLine)"
        guard document.messages.count > 1 else { return lines }
        let label = document.messages.first { $0.index == span.msg }?.sourceLabel ?? ""
        return (label.isEmpty ? "msg \(span.msg)" : label) + " · " + lines
    }

    static func followUpPrompt(for span: SpanRef, in document: IndexedSourceDocument) -> String? {
        guard let text = document.slice(for: span)?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else { return nil }
        return "Sobre \(reference(span, in: document)): “\(text)”"
    }

    /// The same lowering `FlowGraphSpec.diagram` parses, kept as text for the "Copiar Mermaid" tool.
    static func mermaid(_ spec: FlowGraphSpec) -> String {
        var ids: [String: String] = [:]
        var lines = ["flowchart LR"]
        for edge in spec.edges {
            for name in [edge.from, edge.to] where ids[name] == nil {
                let id = "n\(ids.count)"
                ids[name] = id
                lines.append("\(id)[\"\(name.replacingOccurrences(of: "\"", with: "&quot;"))\"]")
            }
            lines.append("\(ids[edge.from, default: ""]) -->|\(edge.verb)| \(ids[edge.to, default: ""])")
        }
        return lines.joined(separator: "\n")
    }

    static func plural(_ n: Int, _ one: String, _ many: String) -> String { "\(n) " + (n == 1 ? one : many) }

    /// Round 1-2-5 steps inside the domain, so axes read 100 · 150 · 200 instead of 95.6 · 132.8.
    static func niceTicks(_ lo: Double, _ hi: Double, target: Int = 4) -> [Double] {
        guard lo.isFinite, hi.isFinite, hi > lo, target > 0 else { return [] }
        let raw = (hi - lo) / Double(target)
        let magnitude = pow(10, floor(log10(raw)))
        let norm = raw / magnitude
        let step = (norm < 1.5 ? 1 : norm < 3 ? 2 : norm < 7 ? 5 : 10) * magnitude
        let first = Int(ceil(lo / step - 1e-9)), last = Int(floor(hi / step + 1e-9))
        guard last >= first, last - first <= 50 else { return [] }
        return (first...last).map { Double($0) * step }
    }
}

// MARK: - Canvas

/// Living composable visual canvas. Draws a verified `VisualSceneSpec` with 7 native block primitives on 4 grids,
/// as a compact Radar/Chat card or as the adaptive fullscreen Theater stage with a live evidence rail.
public struct MiniBoxVisualCanvasView: View {
    @Environment(\.miniboxScale) private var metrics
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private let spec: VisualSceneSpec
    private let document: IndexedSourceDocument
    private let activeLens: VisualLensID
    private let canUndoReframe: Bool
    private let isTheaterMode: Bool
    private let accent: Color
    private let onSelectLens: (VisualLensID) -> Void
    private let onUndoReframe: () -> Void
    private let onToggleTheater: (() -> Void)?
    private let onAskFollowUp: ((String) -> Void)?

    @State private var width: CGFloat = 0
    @State private var stageHeight: CGFloat = 0
    @State private var selected: SpanRef?
    @State private var hovered: SpanRef?

    public init(spec: VisualSceneSpec, document: IndexedSourceDocument, activeLens: VisualLensID, canUndoReframe: Bool,
                isTheaterMode: Bool, accent: Color, onSelectLens: @escaping (VisualLensID) -> Void,
                onUndoReframe: @escaping () -> Void, onToggleTheater: (() -> Void)? = nil,
                onAskFollowUp: ((String) -> Void)? = nil) {
        self.spec = spec
        self.document = document
        self.activeLens = activeLens
        self.canUndoReframe = canUndoReframe
        self.isTheaterMode = isTheaterMode
        self.accent = accent
        self.onSelectLens = onSelectLens
        self.onUndoReframe = onUndoReframe
        self.onToggleTheater = onToggleTheater
        self.onAskFollowUp = onAskFollowUp
    }


    private var motion: Animation? { reduceMotion ? nil : .spring(response: 0.36, dampingFraction: 0.86) }
    private var gap: CGFloat { metrics.space(14) }
    private var theaterPadding: CGFloat { metrics.space(22) }

    /// Theater keeps the proof in view: hover first, then the clicked mark, then the first detected problem.
    private var proofSpan: SpanRef? {
        hovered ?? selected ?? spec.contradictions.first?.span ?? spec.partialWarnings.first?.span
    }

    public var body: some View {
        Group {
            if isTheaterMode { theater } else { card }
        }
        .frame(minWidth: 0, maxWidth: .infinity, maxHeight: isTheaterMode ? .infinity : nil, alignment: .topLeading)
        .onGeometryChange(for: CGFloat.self) { $0.size.width.rounded() } action: { width = $0 }
        .onChange(of: activeLens) { _, _ in
            selected = nil
            hovered = nil
        }
    }

    // MARK: Compact card

    private var card: some View {
        VStack(alignment: .leading, spacing: metrics.space(12)) {
            header
            lensBar(includeTheater: true)
            banners
            grid(width: width)
            if let selected { proofStrip(selected).transition(.opacity) }
        }
        .animation(motion, value: selected)
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: metrics.space(3)) {
            Text(MiniBoxPlainText.line(spec.headline))
                .font(metrics.font(.headline))
                .foregroundStyle(P.ink.color)
                .fixedSize(horizontal: false, vertical: true)
            if let cue = spec.whisperCue, !cue.isEmpty {
                Text(cue).font(metrics.font(.caption)).foregroundStyle(P.muted.color).fixedSize(horizontal: false, vertical: true)
            } else if spec.suggestedLenses.isEmpty, !spec.lensLabel.isEmpty {
                Text(spec.lensLabel).font(metrics.font(.caption)).foregroundStyle(P.muted.color)
            }
        }
    }

    @ViewBuilder private var banners: some View {
        if !spec.contradictions.isEmpty || !spec.partialWarnings.isEmpty {
            VStack(alignment: .leading, spacing: metrics.space(6)) {
                ForEach(Array(spec.contradictions.enumerated()), id: \.offset) { _, item in contradiction(item) }
                ForEach(Array(spec.partialWarnings.enumerated()), id: \.offset) { _, item in partial(item) }
            }
        }
    }

    private func proofStrip(_ span: SpanRef) -> some View {
        HStack(alignment: .top, spacing: metrics.space(10)) {
            CanvasSourceProof(span: span, document: document, accent: accent, context: 0)
            if let onAskFollowUp, let prompt = MiniBoxVisualCanvasFormat.followUpPrompt(for: span, in: document) {
                CanvasPillButton(title: "Perguntar", symbol: "bubble.left", style: .action(.secondary)) { onAskFollowUp(prompt) }
            }
            CanvasPillButton(title: "Fechar trecho", symbol: "xmark", style: .action(.secondary), iconOnly: true) { selected = nil }
        }
        .padding(metrics.space(10))
        .background(RoundedRectangle(cornerRadius: MiniBoxTheme.radiusMD, style: .continuous).fill(P.inset.color))
        .overlay(RoundedRectangle(cornerRadius: MiniBoxTheme.radiusMD, style: .continuous).strokeBorder(P.hairline, lineWidth: 1))
    }

    // MARK: Theater stage

    static func theaterSplit(width: CGFloat, padding: CGFloat, gap: CGFloat, text: CGFloat) -> (canvas: CGFloat, rail: CGFloat)? {
        let inner = width - padding * 2 - gap
        guard inner.isFinite, inner > 0 else { return nil }
        let rail = (inner * 0.35).rounded(.down)
        guard rail >= 280 * text, inner - rail >= 420 * text else { return nil }
        return (inner - rail, rail)
    }

    private var theaterType: MiniBoxTheaterType { .make(width: width) }
    private var stageWidth: CGFloat { min(width, MiniBoxTheaterType.maxStageWidth) }

    private var theater: some View {
        let type = theaterType
        let railGap = metrics.space(22)
        let layout = MiniBoxTheaterType.layout(stage: stageWidth, padding: theaterPadding, gap: railGap, text: metrics.text)
        let content = layout.column + (layout.rail.map { $0 + railGap } ?? 0)
        return VStack(alignment: .leading, spacing: metrics.space(18)) {
            theaterTopBar(type)
            if let rail = layout.rail {
                HStack(alignment: .top, spacing: railGap) {
                    ScrollView(.vertical) { stageColumn(width: layout.column, boost: type.boost).padding(.bottom, metrics.space(8)) }
                        .frame(width: layout.column)
                    ScrollView(.vertical) { proofRail }
                        .frame(width: rail)
                }
                .frame(maxHeight: .infinity, alignment: .top)
            } else {
                // Narrow or portrait: the reading fills the column and the proof stays pinned below it.
                VStack(alignment: .leading, spacing: metrics.space(16)) {
                    ScrollView(.vertical) { stageColumn(width: layout.column, boost: type.boost).padding(.bottom, metrics.space(8)) }
                        .frame(maxHeight: .infinity)
                    ScrollView(.vertical) { proofRail }
                        .frame(height: Self.pinnedRailHeight(stage: stageHeight))
                }
                .frame(maxHeight: .infinity, alignment: .top)
            }
        }
        // Headline, lenses and content share one centered column instead of hugging the left edge.
        .frame(width: content, alignment: .topLeading)
        .frame(maxHeight: .infinity, alignment: .top)
        .padding(theaterPadding)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .onGeometryChange(for: CGFloat.self) { $0.size.height.rounded() } action: { stageHeight = $0 }
        .animation(motion, value: proofSpan)
    }

    /// A chart alone leaves the stage empty and hides the words; the report follows it, read as sentences.
    static func trailingReading(for spec: VisualSceneSpec, document: IndexedSourceDocument) -> EvidenceClaimsSpec? {
        let hasSentences = spec.blocks.contains { if case .evidenceClaims = $0.kind { true } else { false } }
        guard !hasSentences else { return nil }
        let reading = EvidenceClaimsSpec.reading(document)
        return reading.claims.count >= 2 ? reading : nil
    }

    private func stageColumn(width: CGFloat, boost: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: gap) {
            grid(width: width, boost: boost)
            if let reading = Self.trailingReading(for: spec, document: document) {
                blockCard(.evidenceClaims(reading), width: width, title: "O relatório")
                    .environment(\.miniboxScale, MiniBoxScaleMetrics(text: metrics.text * boost, density: metrics.density))
            }
        }
    }

    /// The pinned proof takes about a third of a tall stage, never less than a few lines.
    static func pinnedRailHeight(stage: CGFloat) -> CGFloat {
        guard stage.isFinite, stage > 0 else { return 220 }
        return min(420, max(180, (stage * 0.32).rounded()))
    }

    private func theaterTopBar(_ type: MiniBoxTheaterType) -> some View {
        VStack(alignment: .leading, spacing: metrics.space(12)) {
            HStack(alignment: .top, spacing: metrics.space(14)) {
                VStack(alignment: .leading, spacing: metrics.space(6)) {
                    Text(MiniBoxPlainText.line(spec.headline))
                        .font(metrics.font(type.title, weight: .semibold))
                        .foregroundStyle(MiniBoxTheaterGlass.ink.color)
                        .fixedSize(horizontal: false, vertical: true)
                    if let cue = spec.whisperCue, !cue.isEmpty {
                        Text(MiniBoxPlainText.line(cue))
                            .font(metrics.font(type.body))
                            .foregroundStyle(MiniBoxTheaterGlass.stageMuted.color)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                CanvasFlowLayout(spacing: metrics.space(6), lineSpacing: metrics.space(6)) { statusPills }
                    .fixedSize()
                if let onToggleTheater {
                    CanvasPillButton(title: "Sair do teatro", symbol: "arrow.down.right.and.arrow.up.left",
                                     style: .action(.secondary), action: onToggleTheater)
                        .keyboardShortcut(.cancelAction)
                }
            }
            lensBar(includeTheater: false)
        }
        .miniBoxWindowDragHandle()
    }

    @ViewBuilder private var statusPills: some View {
        let unknown = spec.partialWarnings.reduce(0) { acc, item in
            let next = acc.addingReportingOverflow(max(0, item.unknownCount))
            return next.overflow ? Int.max : next.partialValue
        }
        let hasUnknownMetrics = spec.blocks.contains { block in
            switch block.kind {
            case .magnitudeBars(let m): return m.bars.contains(where: \.isUnknown)
            case .stageSpine(let s): return s.stages.contains { $0.load == nil }
            case .exceptionMatrix(let e): return e.unknownCount > 0
            default: return false
            }
        }
        if !spec.contradictions.isEmpty {
            CanvasStatusPill(text: MiniBoxVisualCanvasFormat.plural(spec.contradictions.count, "conta divergente", "contas divergentes"),
                             symbol: "exclamationmark.triangle.fill", role: .warning)
        }
        if unknown > 0 {
            CanvasStatusPill(text: "+\(unknown) não detalhados", symbol: "list.bullet.rectangle", role: .secondary)
        }
        if spec.contradictions.isEmpty && unknown == 0 {
            CanvasStatusPill(
                text: hasUnknownMetrics ? "Sem divergências · com lacunas" : "Sem divergências detectadas",
                symbol: hasUnknownMetrics ? "exclamationmark.circle" : "checkmark.seal",
                role: hasUnknownMetrics ? .secondary : .positive
            )
        }
    }

    private var proofRail: some View {
        VStack(alignment: .leading, spacing: metrics.space(16)) {
            railSection("Trecho de origem", symbol: "text.quote") {
                if let span = proofSpan {
                    CanvasSourceProof(span: span, document: document, accent: accent, context: 2)
                    if let onAskFollowUp, let prompt = MiniBoxVisualCanvasFormat.followUpPrompt(for: span, in: document) {
                        CanvasPillButton(title: "Perguntar sobre este trecho", symbol: "bubble.left.fill",
                                         style: .action(.primary), fill: true) { onAskFollowUp(prompt) }
                    }
                } else {
                    Text("Passe o cursor ou toque em um ponto, barra, linha ou frase para ver a linha original.")
                        .font(metrics.font(.callout)).foregroundStyle(P.muted.color)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Rectangle().fill(P.hairline).frame(height: 1)
            railSection("Verificação", symbol: "checkmark.shield") {
                if spec.contradictions.isEmpty && spec.partialWarnings.isEmpty {
                    Text("Nenhuma conta divergente nem lista incompleta no texto.")
                        .font(metrics.font(.callout)).foregroundStyle(P.emerald.color)
                        .fixedSize(horizontal: false, vertical: true)
                }
                ForEach(Array(spec.contradictions.enumerated()), id: \.offset) { _, item in contradiction(item) }
                ForEach(Array(spec.partialWarnings.enumerated()), id: \.offset) { _, item in partial(item) }
            }
        }
        .padding(metrics.space(16))
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .background(RoundedRectangle(cornerRadius: MiniBoxTheme.radiusLG, style: .continuous).fill(MiniBoxTheaterGlass.card))
        .overlay(RoundedRectangle(cornerRadius: MiniBoxTheme.radiusLG, style: .continuous).strokeBorder(MiniBoxTheaterGlass.rim, lineWidth: 1))
    }

    private func railSection<Content: View>(_ title: String, symbol: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: metrics.space(10)) {
            Label(title, systemImage: symbol)
                .font(metrics.font(.caption).weight(.semibold))
                .tracking(0.85)
                .textCase(.uppercase)
                .foregroundStyle(P.muted.color)
            content()
        }
    }

    // MARK: Lens bar

    static func symbol(for lens: VisualLensID) -> String {
        switch lens {
        case .auto: "sparkles"
        case .compare: "arrow.left.arrow.right"
        case .bars: "chart.bar.xaxis"
        case .quadrant: "chart.dots.scatter"
        case .matrix: "tablecells"
        case .spine: "point.3.connected.trianglepath.dotted"
        case .claims: "text.quote"
        case .score: "gauge.with.dots.needle.67percent"
        case .choice: "checkmark.seal"
        case .steps: "list.number"
        }
    }

    @ViewBuilder private func lensBar(includeTheater: Bool) -> some View {
        let showTheater = includeTheater && onToggleTheater != nil
        if !spec.suggestedLenses.isEmpty || canUndoReframe || showTheater {
            CanvasFlowLayout(spacing: metrics.space(6), lineSpacing: metrics.space(6)) {
                ForEach(Array(spec.suggestedLenses.enumerated()), id: \.offset) { _, option in
                    CanvasPillButton(title: option.label, symbol: Self.symbol(for: option.id),
                                     style: .lens(isOn: option.id == activeLens, accent: accent)) { onSelectLens(option.id) }
                }
                if canUndoReframe {
                    CanvasPillButton(title: "Desfazer", symbol: "arrow.uturn.backward", hint: "⌘Z",
                                     style: .action(.secondary), action: onUndoReframe)
                        .keyboardShortcut("z", modifiers: .command)
                }
                if showTheater, let onToggleTheater {
                    CanvasPillButton(title: MiniBoxTheaterEntry.title, symbol: MiniBoxTheaterEntry.symbol,
                                     style: .action(.secondary), action: onToggleTheater)
                }
            }
        }
    }

    // MARK: Banners

    private func contradiction(_ item: ArithmeticContradiction) -> some View {
        let token = MiniBoxTheme.actionToken(for: .warning)
        return Button { selected = item.span } label: {
            VStack(alignment: .leading, spacing: metrics.space(4)) {
                HStack(alignment: .firstTextBaseline, spacing: metrics.space(6)) {
                    Image(systemName: "exclamationmark.triangle.fill").font(metrics.font(.caption))
                    Text("A conta não fecha").font(metrics.font(.callout).weight(.semibold))
                    Spacer(minLength: metrics.space(6))
                    Text(MiniBoxVisualCanvasFormat.reference(item.span, in: document))
                        .font(metrics.font(.micro)).monospacedDigit().foregroundStyle(P.muted.color)
                }
                .foregroundStyle(token.foregroundColor)
                Text("relatado \(item.claimed) · calculado \(item.computed) de \(item.expression)")
                    .font(metrics.font(.callout).weight(.medium)).monospacedDigit()
                    .foregroundStyle(P.ink.color)
                    .fixedSize(horizontal: false, vertical: true)
                if let line = document.slice(for: item.span) {
                    Text("“\(line.trimmingCharacters(in: .whitespaces))”")
                        .font(metrics.font(.caption)).foregroundStyle(P.muted.color).lineLimit(2)
                }
            }
            .padding(metrics.space(10))
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: MiniBoxTheme.radiusMD, style: .continuous).fill(token.backgroundColor))
            .overlay(RoundedRectangle(cornerRadius: MiniBoxTheme.radiusMD, style: .continuous)
                .strokeBorder(selected == item.span ? accent : token.borderColor, lineWidth: selected == item.span ? 1.5 : 1))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 ? item.span : (hovered == item.span ? nil : hovered) }
        .accessibilityLabel("Conta divergente: relatado \(item.claimed), calculado \(item.computed)")
    }

    private func partial(_ item: PartialListWarning) -> some View {
        Button { selected = item.span } label: {
            HStack(alignment: .firstTextBaseline, spacing: metrics.space(8)) {
                Image(systemName: "list.bullet.rectangle").font(metrics.font(.caption)).foregroundStyle(P.amber.color)
                VStack(alignment: .leading, spacing: metrics.space(2)) {
                    Text("\(item.statedTotal) relatados · \(item.listedCount) listados · +\(item.unknownCount) não detalhados")
                        .font(metrics.font(.callout).weight(.medium)).monospacedDigit()
                        .foregroundStyle(P.ink.color)
                        .fixedSize(horizontal: false, vertical: true)
                    if !item.label.isEmpty {
                        Text(item.label).font(metrics.font(.caption)).foregroundStyle(P.muted.color).lineLimit(1)
                    }
                }
                Spacer(minLength: metrics.space(6))
                Text(MiniBoxVisualCanvasFormat.reference(item.span, in: document))
                    .font(metrics.font(.micro)).monospacedDigit().foregroundStyle(P.muted.color)
            }
            .padding(metrics.space(10))
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: MiniBoxTheme.radiusMD, style: .continuous).fill(P.inset.color))
            .overlay(RoundedRectangle(cornerRadius: MiniBoxTheme.radiusMD, style: .continuous)
                .strokeBorder(selected == item.span ? accent : P.hairlineStrong, lineWidth: selected == item.span ? 1.5 : 1))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 ? item.span : (hovered == item.span ? nil : hovered) }
    }

    // MARK: Grid

    /// The stage reads from farther away, so its canvas draws 12% larger than the card.
    static let theaterBoost: CGFloat = 1.12

    private func grid(width: CGFloat, boost: CGFloat = 1) -> some View {
        let plan = MiniBoxVisualCanvasGridPlan.make(spec.layout, count: spec.blocks.count, width: width,
                                                    minColumn: 240 * metrics.text * boost, gap: gap)
        return VStack(alignment: .leading, spacing: gap) {
            ForEach(Array(plan.rows.enumerated()), id: \.offset) { _, row in
                if row.columns.count == 1 {
                    column(row.columns[0], width: width)
                } else {
                    let usable = width - gap * CGFloat(row.columns.count - 1)
                    HStack(alignment: .top, spacing: gap) {
                        ForEach(Array(row.columns.enumerated()), id: \.offset) { i, blocks in
                            let w = (usable * row.fractions[i]).rounded(.down)
                            column(blocks, width: w).frame(width: w, alignment: .top)
                        }
                    }
                }
            }
        }
        .frame(minWidth: 0, maxWidth: .infinity, alignment: .topLeading)
        .environment(\.miniboxScale, MiniBoxScaleMetrics(text: metrics.text * boost, density: metrics.density))
    }

    private func column(_ blocks: [Int], width: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: gap) {
            ForEach(blocks, id: \.self) { index in
                if spec.blocks.indices.contains(index) { blockCard(spec.blocks[index].kind, width: width) }
            }
        }
        .frame(minWidth: 0, maxWidth: .infinity, alignment: .topLeading)
    }

    static func title(for kind: VisualBlockKind) -> (title: String, symbol: String, caption: String) {
        switch kind {
        case .deltaStrip(let s):
            return ("Antes e agora", "arrow.left.arrow.right", MiniBoxVisualCanvasFormat.plural(s.tiles.count, "medida", "medidas"))
        case .exceptionMatrix(let s):
            let flagged = s.rows.filter { MiniBoxCanvasStatusTone.isDanger(isException: $0.isException, status: $0.status) }.count
            return ("Exceções", "tablecells",
                    flagged == 0 ? MiniBoxVisualCanvasFormat.plural(s.rows.count, "registro", "registros") : "\(flagged) de \(s.rows.count)")
        case .magnitudeBars(let s):
            let unknown = s.bars.filter(\.isUnknown).count
            let measured = MiniBoxVisualCanvasFormat.plural(s.bars.count - unknown, "medida", "medidas")
            return ("Barras", "chart.bar.xaxis",
                    unknown > 0 ? measured + " · " + MiniBoxVisualCanvasFormat.plural(unknown, "desconhecida", "desconhecidas") : measured)
        case .quadrant2D(let s):
            return ("Gráfico 2D", "chart.dots.scatter", MiniBoxVisualCanvasFormat.plural(s.points.count, "ponto", "pontos"))
        case .stageSpine(let s):
            return ("Etapas", "point.3.connected.trianglepath.dotted", MiniBoxVisualCanvasFormat.plural(s.stages.count, "etapa", "etapas"))
        case .flowGraph(let s):
            return ("Fluxo", "arrow.triangle.branch", MiniBoxVisualCanvasFormat.plural(s.edges.count, "ligação citada", "ligações citadas"))
        case .evidenceClaims(let s):
            return ("Frases", "text.quote", MiniBoxVisualCanvasFormat.plural(s.claims.count, "trecho", "trechos"))
        case .scoreRing(let s):
            return ("Placar", "gauge.with.dots.needle.67percent", s.token)
        case .choiceCards(let s):
            return ("Decisão", "checkmark.seal", s.recommended.map { "recomendado: \($0)" }
                    ?? MiniBoxVisualCanvasFormat.plural(s.options.count, "opção", "opções"))
        case .stepTrack(let s):
            return ("Passos", "list.number", MiniBoxVisualCanvasFormat.plural(s.steps.count, "passo", "passos"))
        }
    }

    private func blockCard(_ kind: VisualBlockKind, width: CGFloat, title: String? = nil) -> some View {
        let pad = metrics.space(14)
        let base = Self.title(for: kind)
        let head = (title: title ?? base.title, symbol: base.symbol, caption: base.caption)
        let inner = max(0, width - pad * 2)
        return VStack(alignment: .leading, spacing: metrics.space(12)) {
            HStack(alignment: .firstTextBaseline, spacing: metrics.space(6)) {
                Image(systemName: head.symbol).font(metrics.font(.caption)).foregroundStyle(accent)
                Text(head.title)
                    .font(metrics.font(.micro).weight(.semibold)).tracking(0.85).textCase(.uppercase)
                    .foregroundStyle(P.muted.color)
                Spacer(minLength: metrics.space(6))
                Text(head.caption).font(metrics.font(.callout)).monospacedDigit().foregroundStyle(P.muted.color)
            }
            blockBody(kind, width: inner)
        }
        .padding(pad)
        .frame(minWidth: 0, maxWidth: .infinity, alignment: .topLeading)
        .background(RoundedRectangle(cornerRadius: MiniBoxTheme.radiusMD, style: .continuous)
            .fill(isTheaterMode ? MiniBoxTheaterGlass.card : P.card.color))
        .overlay(RoundedRectangle(cornerRadius: MiniBoxTheme.radiusMD, style: .continuous)
            .strokeBorder(isTheaterMode ? AnyShapeStyle(MiniBoxTheaterGlass.rim) : AnyShapeStyle(P.hairline), lineWidth: 1))
    }

    @ViewBuilder private func blockBody(_ kind: VisualBlockKind, width: CGFloat) -> some View {
        let ctx = CanvasBlockContext(document: document, accent: accent, selected: selected, isTheater: isTheaterMode,
                                     width: width, select: { span in selected = span },
                                     hover: { span, inside in
                                         if inside { hovered = span } else if hovered == span { hovered = nil }
                                     })
        switch kind {
        case .deltaStrip(let s): DeltaStripBlock(spec: s, ctx: ctx)
        case .exceptionMatrix(let s): ExceptionMatrixBlock(spec: s, ctx: ctx)
        case .magnitudeBars(let s): MagnitudeBarsBlock(spec: s, ctx: ctx)
        case .quadrant2D(let s): QuadrantBlock(spec: s, ctx: ctx)
        case .stageSpine(let s): StageSpineBlock(spec: s, ctx: ctx)
        case .flowGraph(let s): FlowGraphBlock(spec: s, ctx: ctx, onAsk: onAskFollowUp)
        case .evidenceClaims(let s): EvidenceClaimsBlock(spec: s, ctx: ctx, onAsk: onAskFollowUp)
        case .scoreRing(let s): ScoreRingBlock(spec: s, ctx: ctx)
        case .choiceCards(let s): ChoiceCardsBlock(spec: s, ctx: ctx)
        case .stepTrack(let s): StepTrackBlock(spec: s, ctx: ctx)
        }
    }
}

// MARK: - Shared pieces

struct CanvasBlockContext {
    let document: IndexedSourceDocument
    let accent: Color
    let selected: SpanRef?
    let isTheater: Bool
    /// Content width of the block, 0 before the first layout pass.
    let width: CGFloat
    let select: (SpanRef) -> Void
    let hover: (SpanRef, Bool) -> Void
}

/// Wrapping row: pills never clip at 1.44× XL, they move to the next line.
struct CanvasFlowLayout: Layout {
    var spacing: CGFloat
    var lineSpacing: CGFloat

    private func arrange(_ subviews: Subviews, maxWidth: CGFloat) -> (frames: [CGRect], size: CGSize) {
        var frames: [CGRect] = []
        var x: CGFloat = 0, y: CGFloat = 0, line: CGFloat = 0, widest: CGFloat = 0
        for subview in subviews {
            var size = subview.sizeThatFits(.unspecified)
            if size.width > maxWidth { size = subview.sizeThatFits(.init(width: maxWidth, height: nil)) }
            if x > 0, x + size.width > maxWidth {
                y += line + lineSpacing
                x = 0
                line = 0
            }
            frames.append(CGRect(origin: CGPoint(x: x, y: y), size: size))
            x += size.width + spacing
            widest = max(widest, x - spacing)
            line = max(line, size.height)
        }
        return (frames, CGSize(width: min(widest, maxWidth), height: y + line))
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        arrange(subviews, maxWidth: proposal.width ?? .infinity).size
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let frames = arrange(subviews, maxWidth: bounds.width).frames
        for (subview, frame) in zip(subviews, frames) {
            subview.place(at: CGPoint(x: bounds.minX + frame.minX, y: bounds.minY + frame.minY),
                          proposal: ProposedViewSize(frame.size))
        }
    }
}

struct CanvasPillButton: View {
    enum Style {
        case lens(isOn: Bool, accent: Color)
        case action(MiniBoxTheme.ActionRole)
    }

    @Environment(\.miniboxScale) private var metrics
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let title: String
    let symbol: String
    var hint: String = ""
    let style: Style
    var iconOnly = false
    var fill = false
    let action: () -> Void
    @State private var isHovering = false

    init(title: String, symbol: String, hint: String = "", style: Style, iconOnly: Bool = false, fill: Bool = false,
         action: @escaping () -> Void) {
        self.title = title
        self.symbol = symbol
        self.hint = hint
        self.style = style
        self.iconOnly = iconOnly
        self.fill = fill
        self.action = action
    }

    private static func isNeutral(_ accent: Color) -> Bool {
        (NSColor(accent).usingColorSpace(.sRGB)?.saturationComponent ?? 0) < 0.2
    }

    private var colors: (fg: Color, bg: Color, border: Color, width: CGFloat) {
        switch style {
        case .lens(let isOn, let accent):
            if isOn, Self.isNeutral(accent) {
                return (MiniBoxTheme.Obsidian.ink, MiniBoxTheme.Obsidian.raised, .clear, 0)
            }
            return isOn ? (P.ink.color, accent.opacity(isHovering ? 0.26 : 0.2), .clear, 0)
                : (P.ink.color, isHovering ? P.raised.color : P.inset.color, .clear, 0)
        case .action(let role):
            let t = MiniBoxTheme.actionToken(for: role)
            return (t.foregroundColor, t.backgroundColor.opacity(isHovering ? 0.88 : 1), .clear, 0)
        }
    }

    var body: some View {
        let c = colors
        let height = metrics.controlHeight(28)
        Button(action: action) {
            HStack(spacing: metrics.space(5)) {
                if case .lens(true, let accent) = style {
                    Circle().fill(Self.isNeutral(accent) ? MiniBoxTheme.Obsidian.ink : accent)
                        .frame(width: metrics.space(6), height: metrics.space(6))
                }
                Image(systemName: symbol).font(metrics.font(.caption).weight(.semibold))
                if !iconOnly {
                    Text(title).font(metrics.font(.callout).weight(.semibold)).lineLimit(1)
                }
                if !hint.isEmpty && !iconOnly {
                    Text(hint).font(metrics.font(.micro).monospaced()).opacity(0.85)
                }
            }
            .foregroundStyle(c.fg)
            .padding(.horizontal, metrics.space(iconOnly ? 7 : 11))
            .frame(minWidth: height, maxWidth: fill ? .infinity : nil, minHeight: height)
            .background(Capsule().fill(c.bg))
            .overlay(Capsule().strokeBorder(c.border, lineWidth: c.width).opacity(c.width > 0 ? 1 : 0))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .miniBoxIconLabel(name: title, shortcut: hint)
        .onHover { inside in
            if reduceMotion { isHovering = inside } else { withAnimation(MiniBoxTheme.hoverAnimation) { isHovering = inside } }
        }
    }
}

struct CanvasStatusPill: View {
    @Environment(\.miniboxScale) private var metrics
    let text: String
    let symbol: String
    let role: MiniBoxTheme.ActionRole
    var height: CGFloat = 24

    var body: some View {
        let t = MiniBoxTheme.actionToken(for: role)
        Label(text, systemImage: symbol)
            .font(metrics.font(.caption).weight(.semibold))
            .monospacedDigit()
            .lineLimit(1)
            .foregroundStyle(t.foregroundColor)
            .padding(.horizontal, metrics.space(9))
            .frame(minHeight: metrics.controlHeight(height))
            .background(Capsule().fill(t.backgroundColor))
    }
}

struct CanvasEpistemicPill: View {
    @Environment(\.miniboxScale) private var metrics
    let tag: EpistemicTag

    var body: some View {
        let b = MiniBoxVisualCanvasPalette.badge(for: tag)
        Text(b.label)
            .font(metrics.font(.micro).weight(.semibold))
            .lineLimit(1)
            .fixedSize()
            .foregroundStyle(b.foreground.color)
            .padding(.horizontal, metrics.space(6))
            .padding(.vertical, metrics.space(2))
            .background(Capsule().fill(b.background.color))
            .overlay(Capsule().strokeBorder(b.border, lineWidth: 0.75))
    }
}

/// Dashed, hatched pill that stands in for a value the text does not give. Never a short bar.
struct CanvasUnknownPill: View {
    @Environment(\.miniboxScale) private var metrics
    var height: CGFloat

    var body: some View {
        let shape = Capsule()
        ZStack {
            shape.fill(MiniBoxVisualCanvasPalette.inset.color)
            Canvas { context, size in
                var path = Path()
                let step: CGFloat = 7
                var x: CGFloat = -size.height
                while x < size.width {
                    path.move(to: CGPoint(x: x, y: size.height))
                    path.addLine(to: CGPoint(x: x + size.height, y: 0))
                    x += step
                }
                context.stroke(path, with: .color(Color.white.opacity(0.07)), lineWidth: 1)
            }
            .clipShape(shape)
            Text("desconhecido")
                .font(metrics.font(.micro).weight(.semibold))
                .foregroundStyle(MiniBoxVisualCanvasPalette.muted.color)
                .lineLimit(1)
        }
        .frame(height: height)
        .overlay(shape.strokeBorder(MiniBoxVisualCanvasPalette.muted.color.opacity(0.7),
                                    style: StrokeStyle(lineWidth: 1, dash: [4, 3])))
        .accessibilityLabel("Valor desconhecido")
    }
}

/// The literal source lines of a span, optionally with surrounding lines for context.
struct CanvasSourceProof: View {
    @Environment(\.miniboxScale) private var metrics
    let span: SpanRef
    let document: IndexedSourceDocument
    let accent: Color
    let context: Int

    /// Context lines with something to read; the proven lines always stay.
    static func readableLines(_ lines: [String], first: Int, last: Int, span: SpanRef) -> [Int] {
        guard first <= last else { return [] }
        return (first...last).filter { n in
            (n >= span.startLine && n <= span.endLine) || !MiniBoxPlainText.isDecorative(lines[n - 1])
        }
    }

    var body: some View {
        let message = document.messages.first { $0.index == span.msg }
        VStack(alignment: .leading, spacing: metrics.space(6)) {
            HStack(spacing: metrics.space(6)) {
                Text(MiniBoxVisualCanvasFormat.reference(span, in: document))
                    .font(metrics.font(.caption)).monospacedDigit().foregroundStyle(P.muted.color)
                if message?.isAfterLastSeen == true {
                    Text("novo").font(metrics.font(.micro).weight(.semibold)).foregroundStyle(P.amber.color)
                }
            }
            if let message, span.startLine >= 1, span.endLine <= message.lines.count {
                let first = max(1, span.startLine - context), last = min(message.lines.count, span.endLine + context)
                VStack(alignment: .leading, spacing: metrics.space(3)) {
                    ForEach(Self.readableLines(message.lines, first: first, last: last, span: span), id: \.self) { n in
                        let isOn = n >= span.startLine && n <= span.endLine
                        let plain = MiniBoxPlainText.line(message.lines[n - 1])
                        HStack(alignment: .firstTextBaseline, spacing: metrics.space(8)) {
                            Text("\(n)").font(metrics.font(.caption)).monospacedDigit()
                                .foregroundStyle(P.muted.color)
                                .frame(minWidth: metrics.space(18), alignment: .trailing)
                            Text(plain.isEmpty ? " " : plain)
                                .font(metrics.font(.body))
                                .foregroundStyle(isOn ? P.ink.color : P.muted.color)
                                .lineLimit(context == 0 ? 2 : 4)
                                .fixedSize(horizontal: false, vertical: true)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .padding(.vertical, metrics.space(isOn ? 3 : 0))
                        .padding(.horizontal, metrics.space(6))
                        .background(alignment: .leading) {
                            if isOn {
                                ZStack(alignment: .leading) {
                                    RoundedRectangle(cornerRadius: MiniBoxTheme.radiusXS, style: .continuous).fill(accent.opacity(0.14))
                                    Rectangle().fill(accent).frame(width: 2)
                                }
                            }
                        }
                    }
                }
            } else {
                Text("Linha fora do texto indexado.").font(metrics.font(.caption)).foregroundStyle(P.coral.color)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

// MARK: - 1. Delta strip

struct DeltaStripBlock: View {
    @Environment(\.miniboxScale) private var metrics
    let spec: DeltaStripSpec
    let ctx: CanvasBlockContext

    var body: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 168 * metrics.text), spacing: metrics.space(10), alignment: .top)],
                  alignment: .leading, spacing: metrics.space(10)) {
            ForEach(Array(spec.tiles.enumerated()), id: \.offset) { _, tile in tileView(tile) }
        }
    }

    private func tileView(_ tile: DeltaStripSpec.Tile) -> some View {
        let isOn = ctx.selected == tile.now.span || ctx.selected == tile.baseline.span
        return Button { ctx.select(tile.now.span) } label: {
            VStack(alignment: .leading, spacing: metrics.space(8)) {
                HStack(alignment: .firstTextBaseline, spacing: metrics.space(6)) {
                    Text(tile.now.label).font(metrics.font(.body).weight(.semibold)).foregroundStyle(P.ink.color).lineLimit(2)
                    Spacer(minLength: metrics.space(4))
                    CanvasEpistemicPill(tag: tile.tag)
                }
                HStack(alignment: .lastTextBaseline, spacing: metrics.space(8)) {
                    VStack(alignment: .leading, spacing: metrics.space(1)) {
                        Text("antes").font(metrics.font(.micro)).foregroundStyle(P.muted.color)
                        Text(MiniBoxVisualCanvasFormat.display(tile.baseline))
                            .font(metrics.font(15, weight: .medium)).monospacedDigit()
                            .foregroundStyle(P.muted.color).lineLimit(1).minimumScaleFactor(0.8)
                    }
                    Image(systemName: "arrow.right").font(metrics.font(.caption)).foregroundStyle(P.muted.color)
                    VStack(alignment: .leading, spacing: metrics.space(1)) {
                        Text("agora").font(metrics.font(.micro)).foregroundStyle(P.muted.color)
                        Text(MiniBoxVisualCanvasFormat.display(tile.now))
                            .font(metrics.font(20, weight: .semibold)).monospacedDigit()
                            .foregroundStyle(P.ink.color).lineLimit(1).minimumScaleFactor(0.8)
                    }
                }
                HStack(spacing: metrics.space(6)) {
                    Label(MiniBoxVisualCanvasFormat.delta(tile),
                          systemImage: tile.delta > 0 ? "arrow.up.right" : tile.delta < 0 ? "arrow.down.right" : "equal")
                        .font(metrics.font(.caption).weight(.semibold)).monospacedDigit()
                        .foregroundStyle(P.ink.color)
                        .padding(.horizontal, metrics.space(7))
                        .padding(.vertical, metrics.space(3))
                        .background(Capsule().fill(P.raised.color))
                        .overlay(Capsule().strokeBorder(P.hairlineStrong, lineWidth: 1))
                    CanvasEpistemicPill(tag: tile.deltaTag)
                }
            }
            .padding(metrics.space(10))
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: MiniBoxTheme.radiusMD, style: .continuous).fill(P.inset.color))
            .overlay(RoundedRectangle(cornerRadius: MiniBoxTheme.radiusMD, style: .continuous)
                .strokeBorder(isOn ? ctx.accent : P.hairline, lineWidth: isOn ? 1.5 : 1))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { ctx.hover(tile.now.span, $0) }
        .accessibilityLabel("\(tile.now.label): de \(tile.baseline.token) para \(tile.now.token), \(MiniBoxVisualCanvasFormat.delta(tile))")
    }
}

// MARK: - 2. Exception matrix

struct ExceptionMatrixBlock: View {
    @Environment(\.miniboxScale) private var metrics
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let spec: ExceptionMatrixSpec
    let ctx: CanvasBlockContext
    @State private var showsNormal = false

    var body: some View {
        let normal = spec.rows.filter { !$0.isException }
        let flaggedCount = spec.rows.filter { MiniBoxCanvasStatusTone.isDanger(isException: $0.isException, status: $0.status) }.count
        VStack(alignment: .leading, spacing: metrics.space(6)) {
            Text(flaggedCount == 0 ? "Nenhuma exceção nos \(spec.rows.count) registros."
                 : "\(MiniBoxVisualCanvasFormat.plural(flaggedCount, "exceção", "exceções")) em \(spec.rows.count) registros")
                .font(metrics.font(.caption)).foregroundStyle(P.muted.color)
            ForEach(Array(spec.exceptions.enumerated()), id: \.offset) { _, row in rowView(row) }
            if showsNormal {
                ForEach(Array(normal.enumerated()), id: \.offset) { _, row in rowView(row) }
            }
            if !normal.isEmpty || spec.unknownCount > 0 {
                CanvasFlowLayout(spacing: metrics.space(6), lineSpacing: metrics.space(6)) {
                    if !normal.isEmpty {
                        CanvasPillButton(
                            title: showsNormal ? "Ocultar \(MiniBoxVisualCanvasFormat.plural(normal.count, "item normal", "itens normais"))"
                                : "\(MiniBoxVisualCanvasFormat.plural(normal.count, "item normal ocultado", "itens normais ocultados"))",
                            symbol: showsNormal ? "chevron.up" : "chevron.down", style: .action(.secondary)) {
                                withAnimation(reduceMotion ? nil : MiniBoxTheme.stageTransitionAnimation) { showsNormal.toggle() }
                            }
                    }
                    if spec.unknownCount > 0 {
                        CanvasStatusPill(text: "+\(spec.unknownCount) não listados", symbol: "questionmark.square.dashed", role: .warning, height: 28)
                    }
                }
                .padding(.top, metrics.space(2))
            }
        }
    }

    private func rowView(_ row: ExceptionMatrixSpec.Row) -> some View {
        let isOn = ctx.selected == row.span
        let danger = MiniBoxTheme.actionToken(for: .destructive)
        let good = MiniBoxTheme.actionToken(for: .positive)
        let healthy = MiniBoxCanvasStatusTone.isHealthy(row.status)
        let flagged = MiniBoxCanvasStatusTone.isDanger(isException: row.isException, status: row.status)
        return Button { ctx.select(row.span) } label: {
            // No side rule: the tinted row and the status pill carry the signal.
            HStack(spacing: metrics.space(8)) {
                Text(row.label)
                    .font(metrics.font(.callout).weight(flagged ? .semibold : .medium)).monospacedDigit()
                    .foregroundStyle(flagged || healthy ? P.ink.color : P.muted.color)
                    .lineLimit(2)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Text(row.status)
                    .font(metrics.font(.caption).weight(.semibold))
                    .lineLimit(1)
                    .fixedSize()
                    .monospacedDigit()
                    .foregroundStyle(flagged ? danger.foregroundColor : healthy ? good.foregroundColor : P.muted.color)
                    .padding(.horizontal, metrics.space(7))
                    .padding(.vertical, metrics.space(2))
                    .background(Capsule().fill(flagged ? danger.backgroundColor : healthy ? good.backgroundColor : P.inset.color))
            }
            .fixedSize(horizontal: false, vertical: true)
            .padding(.vertical, metrics.space(5))
            .padding(.horizontal, metrics.space(8))
            .frame(minHeight: metrics.controlHeight(28))
            .background(RoundedRectangle(cornerRadius: MiniBoxTheme.radiusSM, style: .continuous)
                .fill(flagged ? danger.backgroundColor.opacity(0.45) : Color.clear))
            .overlay(RoundedRectangle(cornerRadius: MiniBoxTheme.radiusSM, style: .continuous)
                .strokeBorder(isOn ? ctx.accent : Color.clear, lineWidth: 1.5))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { ctx.hover(row.span, $0) }
        .accessibilityLabel("\(row.label): \(row.status)\(flagged ? ", exceção" : "")")
    }
}

// MARK: - 3. Magnitude bars

struct MagnitudeBarsBlock: View {
    @Environment(\.miniboxScale) private var metrics
    let spec: MagnitudeBarsSpec
    let ctx: CanvasBlockContext

    var body: some View {
        let peak = spec.bars.compactMap { $0.quantity.map { abs($0.value) } }.max() ?? 0
        let inline = ctx.width >= 360 * metrics.text
        VStack(alignment: .leading, spacing: metrics.space(ctx.isTheater ? 16 : inline ? 8 : 10)) {
            ForEach(Array(spec.bars.enumerated()), id: \.offset) { _, bar in row(bar, peak: peak, inline: inline) }
        }
    }

    private func row(_ bar: MagnitudeBarsSpec.Bar, peak: Double, inline: Bool) -> some View {
        let isOn = ctx.selected == bar.span
        let label = Text(bar.label).font(metrics.font(.callout).weight(.medium))
            .foregroundStyle(bar.isUnknown ? P.muted.color : P.ink.color).lineLimit(2)
        let value = Text(bar.quantity.map(MiniBoxVisualCanvasFormat.display) ?? "")
            .font(metrics.font(.callout).weight(.semibold)).monospacedDigit()
            .foregroundStyle(P.ink.color).lineLimit(1).fixedSize()
        return Button { ctx.select(bar.span) } label: {
            Group {
                if inline {
                    HStack(spacing: metrics.space(10)) {
                        label.frame(width: min(ctx.width * 0.3, 150 * metrics.text), alignment: .leading)
                        track(bar, peak: peak, isOn: isOn)
                        value.frame(minWidth: 64 * metrics.text, alignment: .trailing)
                    }
                } else {
                    VStack(alignment: .leading, spacing: metrics.space(4)) {
                        HStack(alignment: .firstTextBaseline) {
                            label
                            Spacer(minLength: metrics.space(6))
                            value
                        }
                        track(bar, peak: peak, isOn: isOn)
                    }
                }
            }
            .padding(.vertical, metrics.space(2))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { ctx.hover(bar.span, $0) }
        .accessibilityLabel(bar.quantity.map { "\(bar.label): \(MiniBoxVisualCanvasFormat.display($0))" } ?? "\(bar.label): desconhecido")
    }

    @ViewBuilder private func track(_ bar: MagnitudeBarsSpec.Bar, peak: Double, isOn: Bool) -> some View {
        let height = metrics.space(14) * max(1, metrics.text * 0.9) * (ctx.isTheater ? 1.7 : 1)
        if let q = bar.quantity {
            let fraction = peak > 0 ? CGFloat(min(1, abs(q.value) / peak)) : 0
            Capsule()
                .fill(MiniBoxVisualCanvasPalette.inset.color)
                .frame(height: height)
                .frame(maxWidth: .infinity)
                .overlay(alignment: .leading) {
                    GeometryReader { geo in
                        Capsule()
                            .fill(ctx.accent.opacity(isOn ? 1 : 0.82))
                            .frame(width: max(fraction > 0 ? 3 : 0, geo.size.width * fraction))
                    }
                }
                .overlay(Capsule().strokeBorder(isOn ? ctx.accent : MiniBoxVisualCanvasPalette.hairline,
                                                                  lineWidth: isOn ? 1.5 : 1))
        } else {
            CanvasUnknownPill(height: height + metrics.space(4))
                .frame(maxWidth: .infinity)
                .overlay(Capsule().strokeBorder(isOn ? ctx.accent : Color.clear, lineWidth: 1.5))
        }
    }
}

// MARK: - 4. Quadrant 2D

struct QuadrantBlock: View {
    @Environment(\.miniboxScale) private var metrics
    let spec: Quadrant2DSpec
    let ctx: CanvasBlockContext
    @State private var hoveredIndex: Int?
    @State private var pickedIndex: Int?

    private struct Domain {
        let min: Double
        let max: Double

        init(_ values: [Double]) {
            let lo = values.min() ?? 0, hi = values.max() ?? 1
            let span = hi - lo > 0 ? hi - lo : Swift.max(1, abs(hi))
            min = lo - span * 0.12
            max = hi + span * 0.12
        }

        func unit(_ v: Double) -> CGFloat { CGFloat((v - min) / (max - min)) }
        var ticks: [Double] { MiniBoxVisualCanvasFormat.niceTicks(min, max) }
    }

    var body: some View {
        let height = (ctx.isTheater ? 320 : 230) * metrics.text
        VStack(alignment: .leading, spacing: metrics.space(8)) {
            Text("↑ \(spec.yAxis)").font(metrics.font(.caption).weight(.semibold)).foregroundStyle(P.muted.color)
            GeometryReader { geo in plot(geo.size) }
                .frame(height: height)
            HStack {
                Spacer()
                Text("\(spec.xAxis) →").font(metrics.font(.caption).weight(.semibold)).foregroundStyle(P.muted.color)
            }
            inspector
            legend
        }
    }

    private func plot(_ size: CGSize) -> some View {
        let xs = Domain(spec.points.map(\.x.value)), ys = Domain(spec.points.map(\.y.value))
        let comma = MiniBoxVisualCanvasFormat.usesDecimalComma(spec.points.flatMap { [$0.x.token, $0.y.token] })
        let rect = CGRect(x: 44 * metrics.text, y: 8, width: max(1, size.width - 44 * metrics.text - 16),
                          height: max(1, size.height - 22 * metrics.text - 8))
        func point(_ p: Quadrant2DSpec.Point) -> CGPoint {
            CGPoint(x: rect.minX + xs.unit(p.x.value) * rect.width, y: rect.maxY - ys.unit(p.y.value) * rect.height)
        }
        let tickFont = metrics.font(.caption).monospacedDigit()
        return ZStack(alignment: .topLeading) {
            Canvas { context, _ in
                var grid = Path()
                for t in xs.ticks {
                    let x = rect.minX + xs.unit(t) * rect.width
                    grid.move(to: CGPoint(x: x, y: rect.minY))
                    grid.addLine(to: CGPoint(x: x, y: rect.maxY))
                    context.draw(Text(MiniBoxVisualCanvasFormat.number(t, decimalComma: comma)).font(tickFont)
                        .foregroundColor(P.muted.color), at: CGPoint(x: x, y: rect.maxY + 4), anchor: .top)
                }
                for t in ys.ticks {
                    let y = rect.maxY - ys.unit(t) * rect.height
                    grid.move(to: CGPoint(x: rect.minX, y: y))
                    grid.addLine(to: CGPoint(x: rect.maxX, y: y))
                    context.draw(Text(MiniBoxVisualCanvasFormat.number(t, decimalComma: comma)).font(tickFont)
                        .foregroundColor(P.muted.color), at: CGPoint(x: rect.minX - 6, y: y), anchor: .trailing)
                }
                context.stroke(grid, with: .color(Color.white.opacity(0.07)), lineWidth: 1)
                var axes = Path()
                axes.move(to: CGPoint(x: rect.minX, y: rect.minY))
                axes.addLine(to: CGPoint(x: rect.minX, y: rect.maxY))
                axes.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
                context.stroke(axes, with: .color(Color.white.opacity(0.28)), lineWidth: 1)
                let frontier = spec.points.filter(\.isPareto).sorted { $0.x.value < $1.x.value }.map(point)
                if frontier.count >= 2 {
                    var line = Path()
                    line.addLines(frontier)
                    context.stroke(line, with: .color(P.emerald.color.opacity(0.75)), style: StrokeStyle(lineWidth: 1.5, dash: [5, 4]))
                }
            }
            ForEach(Array(spec.points.enumerated()), id: \.offset) { i, p in
                let center = point(p)
                marker(i, p, center: center, width: size.width).position(center)
            }
        }
        .frame(width: size.width, height: size.height)
    }

    private func marker(_ i: Int, _ p: Quadrant2DSpec.Point, center: CGPoint, width: CGFloat) -> some View {
        let labelLeading = center.x > width / 2
        let isOn = hoveredIndex == i || pickedIndex == i || ctx.selected == p.x.span
        let dot = 11 * metrics.text
        let hit = max(28, dot + 14)
        let gap = dot / 2 + 5 * metrics.text
        let available = max(1, (labelLeading ? center.x : width - center.x) - gap)
        return Button {
            pickedIndex = i
            ctx.select(p.x.span)
        } label: {
            ZStack {
                if isOn { Circle().strokeBorder(ctx.accent, lineWidth: 2).frame(width: dot + 8, height: dot + 8) }
                Circle()
                    .fill(p.isPareto ? P.emerald.color : P.inset.color)
                    .overlay(Circle().strokeBorder(p.isPareto ? P.canvas.color : P.muted.color, lineWidth: 1.5))
                    .frame(width: dot, height: dot)
            }
            .frame(width: hit, height: hit)
            .contentShape(Circle())
            .overlay(alignment: labelLeading ? .trailing : .leading) {
                Text(p.x.label)
                    .font(metrics.font(.caption).weight(p.isPareto ? .semibold : .regular))
                    .foregroundStyle(p.isPareto ? P.ink.color : P.muted.color)
                    .lineLimit(1).frame(width: available, alignment: labelLeading ? .trailing : .leading)
                    .offset(x: (hit / 2 + gap) * (labelLeading ? -1 : 1))
                    .allowsHitTesting(false)
            }
        }
        .buttonStyle(.plain)
        .onHover { inside in
            hoveredIndex = inside ? i : (hoveredIndex == i ? nil : hoveredIndex)
            ctx.hover(p.x.span, inside)
        }
        .help(p.x.label)
        .accessibilityLabel("\(p.x.label): \(spec.xAxis) \(MiniBoxVisualCanvasFormat.display(p.x)), \(spec.yAxis) \(MiniBoxVisualCanvasFormat.display(p.y))")
    }

    /// Fixed place under the chart, so inspecting a point never moves another point under the pointer.
    private var inspector: some View {
        let index = hoveredIndex ?? pickedIndex
        return VStack(alignment: .leading, spacing: metrics.space(4)) {
            if let index, spec.points.indices.contains(index) {
                let p = spec.points[index]
                HStack(spacing: metrics.space(6)) {
                    Text(p.x.label).font(metrics.font(.body).weight(.semibold)).foregroundStyle(P.ink.color)
                    if p.isPareto {
                        CanvasStatusPill(text: "fronteira de Pareto", symbol: "star", role: .positive)
                    }
                    CanvasEpistemicPill(tag: .observed)
                }
                Text("\(spec.xAxis) \(MiniBoxVisualCanvasFormat.display(p.x)) · \(spec.yAxis) \(MiniBoxVisualCanvasFormat.display(p.y))")
                    .font(metrics.font(.callout)).monospacedDigit().foregroundStyle(P.ink.color)
                    .fixedSize(horizontal: false, vertical: true)
                if let line = ctx.document.slice(for: p.x.span) {
                    Text("\(MiniBoxVisualCanvasFormat.reference(p.x.span, in: ctx.document)): “\(MiniBoxPlainText.line(line))”")
                        .font(metrics.font(.caption)).foregroundStyle(P.muted.color).lineLimit(2)
                }
            } else {
                Text("Passe o cursor ou toque em um ponto para ver os valores exatos e a linha de origem.")
                    .font(metrics.font(.caption)).foregroundStyle(P.muted.color)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(metrics.space(10))
        .frame(maxWidth: .infinity, minHeight: 66 * metrics.text, alignment: .topLeading)
        .background(RoundedRectangle(cornerRadius: MiniBoxTheme.radiusMD, style: .continuous).fill(P.inset.color))
    }

    private var legend: some View {
        let pareto = spec.points.filter(\.isPareto).count
        return CanvasFlowLayout(spacing: metrics.space(14), lineSpacing: metrics.space(4)) {
            if pareto > 0 {
                HStack(spacing: metrics.space(5)) {
                    Circle().fill(P.emerald.color).frame(width: 8 * metrics.text, height: 8 * metrics.text)
                    Text("fronteira de Pareto · \(pareto) de \(spec.points.count)")
                }
            }
            HStack(spacing: metrics.space(5)) {
                Circle().strokeBorder(P.muted.color, lineWidth: 1.5).frame(width: 8 * metrics.text, height: 8 * metrics.text)
                Text(pareto > 0 ? "dominados" : "pontos medidos")
            }
        }
        .font(metrics.font(.caption))
        .foregroundStyle(P.muted.color)
    }
}

// MARK: - 5. Stage spine

struct StageSpineBlock: View {
    @Environment(\.miniboxScale) private var metrics
    let spec: StageSpineSpec
    let ctx: CanvasBlockContext

    var body: some View {
        let n = CGFloat(max(1, spec.stages.count))
        let connector = 18 * metrics.text
        let fitted = ctx.width > 0 ? (ctx.width - connector * (n - 1)) / n : 0
        let minimum = 96 * metrics.text
        if ctx.width > 0, fitted < minimum {
            ScrollView(.horizontal) { spine(cardWidth: 124 * metrics.text, connector: connector).padding(.bottom, metrics.space(6)) }
        } else {
            spine(cardWidth: fitted > 0 ? fitted.rounded(.down) : nil, connector: connector)
        }
    }

    private func spine(cardWidth: CGFloat?, connector: CGFloat) -> some View {
        let peak = spec.saturatedStage
        return HStack(alignment: .center, spacing: 0) {
            ForEach(Array(spec.stages.enumerated()), id: \.offset) { i, stage in
                card(stage, isPeak: peak != nil && peak == stage)
                    .frame(width: cardWidth)
                    .frame(maxWidth: cardWidth == nil ? .infinity : nil)
                if i < spec.stages.count - 1 {
                    Image(systemName: "chevron.right")
                        .font(metrics.font(.caption).weight(.semibold))
                        .foregroundStyle(P.muted.color)
                        .frame(width: connector)
                }
            }
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    private func card(_ stage: StageSpineSpec.Stage, isPeak: Bool) -> some View {
        let warm = MiniBoxTheme.actionToken(for: .warning)
        let isOn = ctx.selected == stage.span
        return Button { ctx.select(stage.span) } label: {
            VStack(alignment: .leading, spacing: metrics.space(6)) {
                Text(stage.name).font(metrics.font(.callout).weight(.semibold)).foregroundStyle(P.ink.color).lineLimit(2)
                if let load = stage.load {
                    Text(MiniBoxVisualCanvasFormat.display(load))
                        .font(metrics.font(18, weight: .semibold)).monospacedDigit()
                        .foregroundStyle(isPeak ? warm.foregroundColor : P.ink.color)
                        .lineLimit(1).minimumScaleFactor(0.75)
                } else {
                    CanvasUnknownPill(height: metrics.controlHeight(20))
                }
                Text(isPeak ? "maior carga" : stage.load == nil ? "sem carga medida" : "carga medida")
                    .font(metrics.font(.micro).weight(.semibold))
                    .foregroundStyle(isPeak ? warm.foregroundColor : P.muted.color)
                    .lineLimit(1)
            }
            .padding(metrics.space(10))
            .frame(maxWidth: .infinity, minHeight: 92 * metrics.text, alignment: .topLeading)
            .background(RoundedRectangle(cornerRadius: MiniBoxTheme.radiusMD, style: .continuous)
                .fill(isPeak ? warm.backgroundColor : P.inset.color))
            .overlay(RoundedRectangle(cornerRadius: MiniBoxTheme.radiusMD, style: .continuous)
                .strokeBorder(isOn ? ctx.accent : isPeak ? warm.borderColor : P.hairline, lineWidth: isOn || isPeak ? 1.5 : 1))
            .shadow(color: isPeak ? Color(red: 0.961, green: 0.620, blue: 0.043).opacity(0.28) : .clear, radius: 10)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { ctx.hover(stage.span, $0) }
        .accessibilityLabel("\(stage.name): \(stage.load.map(MiniBoxVisualCanvasFormat.display) ?? "desconhecido")\(isPeak ? ", maior carga" : "")")
    }
}

// MARK: - 6. Flow graph

struct FlowGraphBlock: View {
    @Environment(\.miniboxScale) private var metrics
    let spec: FlowGraphSpec
    let ctx: CanvasBlockContext
    let onAsk: ((String) -> Void)?

    var body: some View {
        if let diagram = spec.diagram {
            MiniBoxDiagramView(diagram, source: MiniBoxVisualCanvasFormat.mermaid(spec), accent: ctx.accent, onAsk: onAsk)
        } else {
            edgeList
        }
    }

    /// Fallback when the lowering does not parse: the same verified edges as plain rows.
    private var edgeList: some View {
        return VStack(alignment: .leading, spacing: metrics.space(6)) {
            ForEach(Array(spec.edges.enumerated()), id: \.offset) { _, edge in
                let isOn = ctx.selected == edge.span
                Button { ctx.select(edge.span) } label: {
                    HStack(spacing: metrics.space(8)) {
                        Text(edge.from).font(metrics.font(.callout).weight(.semibold)).foregroundStyle(P.ink.color)
                        Text("— \(edge.verb) →").font(metrics.font(.caption)).foregroundStyle(P.muted.color)
                        Text(edge.to).font(metrics.font(.callout).weight(.semibold)).foregroundStyle(P.ink.color)
                        Spacer(minLength: metrics.space(6))
                        Text(MiniBoxVisualCanvasFormat.reference(edge.span, in: ctx.document))
                            .font(metrics.font(.micro)).monospacedDigit().foregroundStyle(P.muted.color)
                    }
                    .lineLimit(1)
                    .padding(.horizontal, metrics.space(10))
                    .frame(minHeight: metrics.controlHeight(28))
                    .background(RoundedRectangle(cornerRadius: MiniBoxTheme.radiusSM, style: .continuous).fill(P.inset.color))
                    .overlay(RoundedRectangle(cornerRadius: MiniBoxTheme.radiusSM, style: .continuous)
                        .strokeBorder(isOn ? ctx.accent : P.hairline, lineWidth: isOn ? 1.5 : 1))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .onHover { ctx.hover(edge.span, $0) }
            }
        }
    }
}

// MARK: - 7. Evidence claims (Sentence Playhead)

struct EvidenceClaimsBlock: View {
    @Environment(\.miniboxScale) private var metrics
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let spec: EvidenceClaimsSpec
    let ctx: CanvasBlockContext
    let onAsk: ((String) -> Void)?
    @State private var index = 0

    static let window = 12

    static func tag(for claim: EvidenceClaimsSpec.Claim) -> EpistemicTag { claim.isUnsupported ? .inferred : .observed }

    /// The pills around the playhead, so a long text never floods the card.
    static func visibleRange(count: Int, index: Int, window: Int = window) -> Range<Int> {
        guard count > window else { return 0..<count }
        let start = min(max(0, index - window / 2), count - window)
        return start..<(start + window)
    }

    var body: some View {
        let count = spec.claims.count
        let current = min(index, max(0, count - 1))
        VStack(alignment: .leading, spacing: metrics.space(10)) {
            if count > 0 {
                // The stage reads the whole list in order; a dot per sentence only adds noise there.
                if !ctx.isTheater { scrubber(count: count, current: current) }
                if ctx.isTheater {
                    // The stage has room: read every sentence in order, the current one marked. Its source sits in the proof rail.
                    readingList(current: current)
                } else {
                    CanvasFlowLayout(spacing: metrics.space(6), lineSpacing: metrics.space(6)) {
                        ForEach(Array(Self.visibleRange(count: count, index: current)), id: \.self) { i in pill(i, isOn: i == current) }
                    }
                    proof(spec.claims[current])
                }
            }
        }
        .focusable()
        .focusEffectDisabled()
        .onKeyPress(.rightArrow) { move(1) }
        .onKeyPress(.leftArrow) { move(-1) }
    }

    private func move(_ step: Int) -> KeyPress.Result {
        guard !spec.claims.isEmpty else { return .ignored }
        go(min(spec.claims.count - 1, max(0, index + step)))
        return .handled
    }

    private func go(_ i: Int) {
        guard spec.claims.indices.contains(i) else { return }
        if reduceMotion { index = i } else { withAnimation(.spring(response: 0.3, dampingFraction: 0.85)) { index = i } }
        ctx.select(spec.claims[i].span)
    }

    private func scrubber(count: Int, current: Int) -> some View {
        let height = metrics.controlHeight(28)
        return HStack(spacing: metrics.space(8)) {
            CanvasPillButton(title: "Frase anterior", symbol: "chevron.left", hint: "←", style: .action(.secondary), iconOnly: true) { _ = move(-1) }
            ZStack {
                Capsule().fill(P.inset.color).frame(height: 4)
                GeometryReader { geo in
                    let w = geo.size.width
                    let x = { (i: Int) -> CGFloat in count > 1 ? w * CGFloat(i) / CGFloat(count - 1) : w / 2 }
                    ZStack(alignment: .leading) {
                        Capsule().fill(ctx.accent.opacity(0.85))
                            .frame(width: max(4, x(current)), height: 4)
                            .position(x: max(4, x(current)) / 2, y: geo.size.height / 2)
                        ForEach(0..<count, id: \.self) { i in
                            Circle()
                                .fill(Self.tag(for: spec.claims[i]) == .inferred ? P.amber.color : P.muted.color.opacity(0.8))
                                .frame(width: 4, height: 4)
                                .position(x: x(i), y: geo.size.height / 2)
                        }
                        Circle().fill(P.ink.color)
                            .overlay(Circle().strokeBorder(ctx.accent, lineWidth: 2))
                            .frame(width: 14 * metrics.text, height: 14 * metrics.text)
                            .position(x: x(current), y: geo.size.height / 2)
                    }
                    .contentShape(Rectangle())
                    .gesture(DragGesture(minimumDistance: 0).onChanged { value in
                        guard count > 1, w > 0 else { return }
                        let i = Int((value.location.x / w * CGFloat(count - 1)).rounded())
                        let clamped = min(count - 1, max(0, i))
                        if clamped != index { go(clamped) }
                    })
                }
                .padding(.horizontal, 7 * metrics.text)
            }
            .frame(height: height)
            .accessibilityElement()
            .accessibilityLabel("Frase \(current + 1) de \(count)")
            .accessibilityAdjustableAction { direction in
                switch direction {
                case .increment: _ = move(1)
                case .decrement: _ = move(-1)
                @unknown default: break
                }
            }
            CanvasPillButton(title: "Próxima frase", symbol: "chevron.right", hint: "→", style: .action(.secondary), iconOnly: true) { _ = move(1) }
            Text("\(current + 1)/\(count)")
                .font(metrics.font(.callout)).monospacedDigit().foregroundStyle(P.muted.color).fixedSize()
        }
    }

    /// About 80 characters per line at the current reading size, never past the stage's reading measure.
    static func readingWidth(body: CGFloat) -> CGFloat { min(MiniBoxTheaterType.readingMeasure, (body * 46).rounded()) }

    /// A run of the reading list: one sentence, or a table kept as a table.
    enum ReadingSegment: Equatable {
        case sentence(Int)
        case table(header: [String], rows: [[String]], first: Int)
    }

    /// The stage already shows the title, so a leading level-1 heading is skipped; table rows are grouped.
    static func readingSegments(_ claims: [EvidenceClaimsSpec.Claim]) -> [ReadingSegment] {
        var out: [ReadingSegment] = []
        var rows: [[String]] = []
        var first = 0
        func flush() {
            guard !rows.isEmpty else { return }
            out.append(.table(header: rows[0], rows: Array(rows.dropFirst()), first: first))
            rows = []
        }
        for (i, claim) in claims.enumerated() {
            if i == 0, claim.role == .heading(level: 1) { continue }
            if claim.role == .tableRow, let cells = MiniBoxPlainText.tableCells(claim.quote), !cells.isEmpty {
                if rows.isEmpty { first = i }
                rows.append(cells)
                continue
            }
            flush()
            out.append(.sentence(i))
        }
        flush()
        return out
    }

    private func readingList(current: Int) -> some View {
        let body = MiniBoxScaleMetrics.Style.body.rawValue
        return VStack(alignment: .leading, spacing: metrics.space(2)) {
            ForEach(Array(Self.readingSegments(spec.claims).enumerated()), id: \.offset) { _, segment in
                switch segment {
                case .sentence(let i):
                    readingRow(i, claim: spec.claims[i], isOn: i == current, body: body)
                case let .table(header, rows, first):
                    readingTable(header: header, rows: rows, first: first, body: body)
                }
            }
        }
        .frame(maxWidth: Self.readingWidth(body: body * metrics.text), alignment: .leading)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Frases do relatório")
    }

    private func readingTable(header: [String], rows: [[String]], first: Int, body: CGFloat) -> some View {
        Grid(alignment: .leading, horizontalSpacing: metrics.space(22), verticalSpacing: metrics.space(8)) {
            GridRow {
                ForEach(Array(header.enumerated()), id: \.offset) { _, cell in
                    Text(cell).font(metrics.font(.caption).weight(.semibold)).tracking(0.85).textCase(.uppercase)
                        .foregroundStyle(P.muted.color)
                }
            }
            Rectangle().fill(P.hairline).frame(height: 1).gridCellUnsizedAxes(.horizontal)
            ForEach(Array(rows.enumerated()), id: \.offset) { r, row in
                GridRow {
                    ForEach(Array(row.enumerated()), id: \.offset) { column, cell in
                        Text(cell)
                            .font(metrics.font(body, weight: column == row.count - 1 && row.count > 2 ? .semibold : .regular))
                            .monospacedDigit()
                            .foregroundStyle(P.ink.color)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .contentShape(Rectangle())
                .onTapGesture { go(first + 1 + r) }
            }
        }
        .padding(metrics.space(12))
        .background(RoundedRectangle(cornerRadius: MiniBoxTheme.radiusSM, style: .continuous).fill(P.inset.color.opacity(0.6)))
        .padding(.vertical, metrics.space(6))
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Tabela: " + header.joined(separator: ", "))
    }

    private func readingRow(_ i: Int, claim: EvidenceClaimsSpec.Claim, isOn: Bool, body: CGFloat) -> some View {
        let role = claim.role
        let heading: Bool = if case .heading = role { true } else { false }
        let size = heading ? (body * 1.22).rounded() : body
        return Button { go(i) } label: {
            HStack(alignment: .firstTextBaseline, spacing: metrics.space(10)) {
                switch role {
                case .bullet:
                    Circle().fill(P.muted.color).frame(width: 5 * metrics.text, height: 5 * metrics.text)
                        .alignmentGuide(.firstTextBaseline) { $0[.bottom] + 3 * metrics.text }
                case .quote:
                    Rectangle().fill(P.muted.color.opacity(0.7)).frame(width: 2)
                default:
                    EmptyView()
                }
                Text(claim.displayText)
                    .font(metrics.font(size, weight: heading ? .semibold : (isOn ? .medium : .regular)))
                    .foregroundStyle(claim.isUnsupported ? P.amber.color : P.ink.color)
                    .lineSpacing(metrics.space(3))
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.vertical, metrics.space(heading ? 8 : 5))
            .padding(.horizontal, metrics.space(12))
            .padding(.top, heading && i > 0 ? metrics.space(10) : 0)
            .background(alignment: .leading) {
                if isOn {
                    ZStack(alignment: .leading) {
                        RoundedRectangle(cornerRadius: MiniBoxTheme.radiusSM, style: .continuous).fill(ctx.accent.opacity(0.16))
                        Rectangle().fill(ctx.accent).frame(width: 3)
                    }
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { ctx.hover(claim.span, $0) }
        .accessibilityLabel(claim.displayText)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }

    private func pill(_ i: Int, isOn: Bool) -> some View {
        let claim = spec.claims[i]
        let tag = Self.tag(for: claim)
        return Button { go(i) } label: {
            HStack(spacing: metrics.space(5)) {
                Circle().fill(MiniBoxVisualCanvasPalette.badge(for: tag).foreground.color).frame(width: 6, height: 6)
                Text(claim.displayText)
                    .font(metrics.font(.caption).weight(isOn ? .semibold : .regular))
                    .foregroundStyle(isOn ? P.ink.color : P.muted.color)
                    .lineLimit(1).truncationMode(.tail)
            }
            .padding(.horizontal, metrics.space(9))
            .frame(maxWidth: 240 * metrics.text, minHeight: metrics.controlHeight(26))
            .background(Capsule().fill(isOn ? P.raised.color : P.inset.color))
            .overlay(Capsule().strokeBorder(isOn ? ctx.accent : P.hairline, lineWidth: isOn ? 1.5 : 1))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .fixedSize()
        .onHover { ctx.hover(claim.span, $0) }
        .accessibilityLabel("\(MiniBoxVisualCanvasPalette.badge(for: tag).label): \(claim.displayText)")
    }

    private func proof(_ claim: EvidenceClaimsSpec.Claim) -> some View {
        let line = MiniBoxPlainText.text(ctx.document.slice(for: claim.span) ?? claim.quote)
        var text = AttributedString(line)
        text.foregroundColor = P.muted.color
        if let range = text.range(of: claim.displayText) {
            text[range].foregroundColor = P.ink.color
            text[range].backgroundColor = ctx.accent.opacity(0.22)
        }
        return VStack(alignment: .leading, spacing: metrics.space(6)) {
            HStack(spacing: metrics.space(6)) {
                CanvasEpistemicPill(tag: Self.tag(for: claim))
                Text(MiniBoxVisualCanvasFormat.reference(claim.span, in: ctx.document))
                    .font(metrics.font(.caption)).monospacedDigit().foregroundStyle(P.muted.color)
                Spacer(minLength: metrics.space(6))
                if let onAsk, let prompt = MiniBoxVisualCanvasFormat.followUpPrompt(for: claim.span, in: ctx.document) {
                    CanvasPillButton(title: "Perguntar sobre esta frase", symbol: "bubble.left", style: .action(.secondary),
                                     iconOnly: true) { onAsk(prompt) }
                }
            }
            Text(text).font(metrics.font(.body)).lineSpacing(metrics.space(3)).fixedSize(horizontal: false, vertical: true)
        }
        .padding(metrics.space(10))
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: MiniBoxTheme.radiusMD, style: .continuous).fill(P.inset.color))
        .overlay(alignment: .leading) {
            Rectangle().fill(ctx.accent).frame(width: 2).padding(.vertical, metrics.space(8))
        }
    }
}

// MARK: - Dedicated Visual Canvas Theater Window (Shared by Chat & Core Consumers)

/// Dedicated Radar glass widescreen NSWindow host for `MiniBoxVisualCanvasView(isTheaterMode: true)`.
/// Lives in `MiniBoxCore` so `PrismTool` (Chat) can open a true 65/35 widescreen Theater window
/// without violating R01/R02 module isolation or squeezing inside the 690pt chat column.
@MainActor
public final class MiniBoxVisualTheaterWindowController: NSObject, NSWindowDelegate {
    public static let shared = MiniBoxVisualTheaterWindowController()

    private var window: NSWindow?
    private var closeAfterExitFullScreen = false

    public func open(
        sessionKey: AnyHashable,
        title: String,
        initialHistory: VisualSceneReframeHistory,
        accent: Color = MiniBoxTheme.signalGreen,
        scale: MiniBoxScaleMetrics = MiniBoxScaleMetrics(text: 1.0),
        onUpdateHistory: @escaping @MainActor (VisualSceneReframeHistory) -> Void,
        onAskFollowUp: (@MainActor (String) -> Void)? = nil
    ) {
        guard NSApp != nil else { return }
        closeAfterExitFullScreen = false

        let root = MiniBoxVisualTheaterStageRoot(
            title: title,
            initialHistory: initialHistory,
            accent: accent,
            onUpdateHistory: onUpdateHistory,
            onAskFollowUp: { [weak self] excerpt in
                onAskFollowUp?(excerpt)
                self?.close()
            },
            onToggleNativeFullScreen: { [weak self] in
                self?.window?.toggleFullScreen(nil)
            },
            onClose: { [weak self] in
                self?.close()
            }
        )
        .id(sessionKey)
        .environment(\.miniboxScale, scale)
        .environment(\.colorScheme, .dark)

        let screen = MiniBoxWindowPolicy.currentScreen
        let visible = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let size = NSSize(width: MiniBoxWindowLayout.grid(visible.width * 0.90),
                          height: MiniBoxWindowLayout.grid(visible.height * 0.88))

        if let existing = window {
            existing.minSize = NSSize(width: min(900, size.width), height: min(600, size.height))
            existing.title = "Teatro · \(title)"
            if let host = existing.contentView as? NSHostingView<AnyView> {
                host.rootView = AnyView(root)
            } else {
                let host = NSHostingView(rootView: AnyView(root))
                host.sizingOptions = []
                existing.contentView = host
            }
            MiniBoxWindowPolicy.shared.show(existing, on: screen)
            return
        }

        let win = MiniBoxPlacedWindow(contentRect: MiniBoxWindowLayout.centered(size, in: visible),
                           styleMask: MiniBoxWindowPolicy.style, backing: .buffered, defer: false)
        win.title = "Teatro · \(title)"
        // Clear, so the window glass of the stage view follows Ajustes › Estilo e tema live.
        MiniBoxWindowShellHost.prepare(win)
        win.delegate = self
        let host = NSHostingView(rootView: AnyView(root))
        host.sizingOptions = []
        win.contentView = host
        MiniBoxWindowDragInstaller.install(on: win)
        MiniBoxWindowPolicy.shared.install(win, key: "minibox.core.theater", minimum: CGSize(width: 904, height: 600))
        window = win
        MiniBoxWindowPolicy.shared.show(win, on: screen)
    }

    public func close() {
        guard let win = window else { return }
        if win.styleMask.contains(.fullScreen) {
            closeAfterExitFullScreen = true
            win.toggleFullScreen(nil)
            return
        }
        teardown(win)
    }

    public func windowDidExitFullScreen(_ notification: Notification) {
        guard closeAfterExitFullScreen, let win = window else { return }
        closeAfterExitFullScreen = false
        teardown(win)
    }

    public func windowWillClose(_ notification: Notification) {
        window?.contentView = nil
    }

    private func teardown(_ win: NSWindow) {
        win.orderOut(nil)
        win.contentView = nil
    }
}

private struct MiniBoxVisualTheaterStageRoot: View {
    @Environment(\.miniboxScale) private var metrics
    let title: String
    @State private var history: VisualSceneReframeHistory
    let accent: Color
    let onUpdateHistory: (VisualSceneReframeHistory) -> Void
    let onAskFollowUp: ((String) -> Void)?
    let onToggleNativeFullScreen: () -> Void
    let onClose: () -> Void

    init(
        title: String,
        initialHistory: VisualSceneReframeHistory,
        accent: Color,
        onUpdateHistory: @escaping (VisualSceneReframeHistory) -> Void,
        onAskFollowUp: ((String) -> Void)?,
        onToggleNativeFullScreen: @escaping () -> Void,
        onClose: @escaping () -> Void
    ) {
        self.title = title
        _history = State(initialValue: initialHistory)
        self.accent = accent
        self.onUpdateHistory = onUpdateHistory
        self.onAskFollowUp = onAskFollowUp
        self.onToggleNativeFullScreen = onToggleNativeFullScreen
        self.onClose = onClose
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: metrics.space(10)) {
                Color.clear.frame(width: 66, height: 1)
                Image(systemName: "square.grid.2x2")
                    .font(.system(size: metrics.icon(13), weight: .semibold))
                    .foregroundStyle(accent)
                Text("Teatro · \(title)")
                    .font(metrics.font(13, weight: .semibold))
                    .foregroundStyle(P.ink.color)
                    .lineLimit(1)
                Spacer(minLength: 0)
                Button(action: onToggleNativeFullScreen) {
                    Label("Tela cheia", systemImage: "arrow.up.left.and.arrow.down.right")
                        .font(metrics.font(12, weight: .semibold))
                        .foregroundStyle(P.muted.color)
                        .padding(.horizontal, metrics.space(10))
                        .padding(.vertical, metrics.space(5))
                        .background(Color.white.opacity(0.08), in: Capsule())
                }
                .buttonStyle(.plain)
                Button(action: onClose) {
                    Label("Sair (Esc)", systemImage: "xmark")
                        .font(metrics.font(12, weight: .semibold))
                        .foregroundStyle(P.ink.color)
                        .padding(.horizontal, metrics.space(10))
                        .padding(.vertical, metrics.space(5))
                        .background(Color.white.opacity(0.11), in: Capsule())
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, metrics.space(16))
            .frame(height: metrics.controlHeight(44))
            .background(MiniBoxTheaterGlass.band)
            .miniBoxWindowDragHandle(zoomOnDoubleClick: true)

            Rectangle().fill(P.hairline).frame(height: 1)

            MiniBoxVisualCanvasView(
                spec: history.current.spec,
                document: history.current.document,
                activeLens: history.current.activeLens,
                canUndoReframe: history.canUndo,
                isTheaterMode: true,
                accent: accent,
                onSelectLens: { lens in
                    var updated = history
                    updated.selectLens(lens)
                    history = updated
                    onUpdateHistory(updated)
                },
                onUndoReframe: {
                    var updated = history
                    _ = updated.undo()
                    history = updated
                    onUpdateHistory(updated)
                },
                onToggleTheater: nil,
                onAskFollowUp: onAskFollowUp
            )
            // The stage scrolls its own columns; an outer scroll view would collapse it to its content height.
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        // The one window glass: Vidro, Fosco or Sólido, as chosen in Ajustes › Estilo e tema.
        .miniBoxWindowShell(.system)
        .onExitCommand(perform: onClose)
    }
}
