import SwiftUI

// MARK: - Decision Sheet contract (pure, Sendable, Codable)

/// How much harm a wrong answer does. `.high` items are never answered for the user.
public enum MiniBoxDecisionStakes: String, Codable, Equatable, Sendable {
    case normal, high

    /// Lenient decoding: AIs send "low", "medium", "critical", "HIGH". Anything that is not
    /// clearly normal is treated as high, so an unknown word never removes the safety rule.
    public init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        self = Self.parse(raw)
    }

    public static func parse(_ raw: String) -> Self {
        switch raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
        case "normal", "low", "medium", "default", "": .normal
        default: .high
        }
    }
}

public enum MiniBoxDecisionChoice: String, Codable, Equatable, Sendable {
    case accept, opposite, change
}

public struct MiniBoxDecisionAnswer: Codable, Equatable, Sendable {
    public var choice: MiniBoxDecisionChoice
    public var note: String?

    public init(choice: MiniBoxDecisionChoice, note: String? = nil) {
        self.choice = choice
        self.note = note
    }

    /// The note without surrounding whitespace, or nil when there is nothing written.
    public var trimmedNote: String? {
        guard let text = note?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else { return nil }
        return text
    }

    /// `.change` means nothing without a written alternative; `.accept` and `.opposite` stand alone.
    public var isValid: Bool {
        choice != .change || trimmedNote != nil
    }
}

/// Reads one key in snake_case or camelCase (`if_accept` or `ifAccept`).
private struct MiniBoxDecisionKey: CodingKey {
    let stringValue: String
    var intValue: Int? { nil }
    init(_ string: String) { stringValue = string }
    init?(stringValue: String) { self.stringValue = stringValue }
    init?(intValue: Int) { nil }
}

private extension KeyedDecodingContainer where K == MiniBoxDecisionKey {
    func first<T: Decodable>(_ type: T.Type, _ names: String...) throws -> T? {
        for name in names {
            let key = MiniBoxDecisionKey(name)
            if contains(key), try !decodeNil(forKey: key) {
                return try decode(T.self, forKey: key)
            }
        }
        return nil
    }

    func required<T: Decodable>(_ type: T.Type, _ names: String...) throws -> T {
        for name in names {
            let key = MiniBoxDecisionKey(name)
            if contains(key), try !decodeNil(forKey: key) {
                return try decode(T.self, forKey: key)
            }
        }
        throw DecodingError.keyNotFound(MiniBoxDecisionKey(names[0]), .init(codingPath: codingPath,
                                                                           debugDescription: "Missing \(names.joined(separator: " / "))"))
    }
}

public struct MiniBoxDecisionItem: Identifiable, Codable, Equatable, Sendable {
    public static let defaultAcceptLabel = "Aceitar"
    public static let defaultOppositeLabel = "Oposto"

    public let id: String
    public let title: String
    public let recommendation: String
    public let meaning: String?
    public let ifAccept: String?
    public let ifOpposite: String?
    public let acceptLabel: String?
    public let oppositeLabel: String?
    public let stakes: MiniBoxDecisionStakes
    public let evidence: [String]
    /// False only when MiniBox read the item from an agent's prose and found no recommendation:
    /// then no tile says "Recomendado". Not part of the wire format.
    public var marksRecommendedTile = true

    public init(id: String, title: String, recommendation: String, meaning: String? = nil,
                ifAccept: String? = nil, ifOpposite: String? = nil, acceptLabel: String? = nil,
                oppositeLabel: String? = nil, stakes: MiniBoxDecisionStakes = .normal, evidence: [String] = [],
                marksRecommendedTile: Bool = true) {
        self.marksRecommendedTile = marksRecommendedTile
        self.id = id
        self.title = title
        self.recommendation = recommendation
        self.meaning = meaning
        self.ifAccept = ifAccept
        self.ifOpposite = ifOpposite
        self.acceptLabel = acceptLabel
        self.oppositeLabel = oppositeLabel
        self.stakes = stakes
        self.evidence = evidence
    }

    /// The label on the accept tile, never empty.
    public var resolvedAcceptLabel: String { Self.nonEmpty(acceptLabel) ?? Self.defaultAcceptLabel }
    /// The label on the opposite tile, never empty.
    public var resolvedOppositeLabel: String { Self.nonEmpty(oppositeLabel) ?? Self.defaultOppositeLabel }

    static func nonEmpty(_ text: String?) -> String? {
        guard let text = text?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else { return nil }
        return text
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: MiniBoxDecisionKey.self)
        id = try c.required(String.self, "id")
        title = try c.required(String.self, "title", "question")
        recommendation = try c.first(String.self, "recommendation") ?? ""
        meaning = try c.first(String.self, "meaning", "why")
        ifAccept = try c.first(String.self, "if_accept", "ifAccept")
        ifOpposite = try c.first(String.self, "if_opposite", "ifOpposite")
        acceptLabel = try c.first(String.self, "accept_label", "acceptLabel")
        oppositeLabel = try c.first(String.self, "opposite_label", "oppositeLabel")
        stakes = try c.first(MiniBoxDecisionStakes.self, "stakes") ?? .normal
        evidence = try c.first([String].self, "evidence") ?? []
    }

    /// Writes snake_case, the wire format agents send.
    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: MiniBoxDecisionKey.self)
        try c.encode(id, forKey: .init("id"))
        try c.encode(title, forKey: .init("title"))
        try c.encode(recommendation, forKey: .init("recommendation"))
        try c.encodeIfPresent(meaning, forKey: .init("meaning"))
        try c.encodeIfPresent(ifAccept, forKey: .init("if_accept"))
        try c.encodeIfPresent(ifOpposite, forKey: .init("if_opposite"))
        try c.encodeIfPresent(acceptLabel, forKey: .init("accept_label"))
        try c.encodeIfPresent(oppositeLabel, forKey: .init("opposite_label"))
        try c.encode(stakes, forKey: .init("stakes"))
        if !evidence.isEmpty { try c.encode(evidence, forKey: .init("evidence")) }
    }
}

public struct MiniBoxDecisionSheetProgress: Equatable, Sendable {
    public let totalCount: Int
    /// Items with a valid answer.
    public let answeredCount: Int
    /// Items with no answer at all.
    public let pendingCount: Int
    /// High-stakes items with no answer at all.
    public let pendingHighStakesCount: Int
    /// Items marked `.change` whose note is still empty.
    public let invalidChangeCount: Int
    /// The first item, in sheet order, that is unanswered or has a `.change` without a note.
    public let firstPendingID: String?

    public init(totalCount: Int, answeredCount: Int, pendingCount: Int, pendingHighStakesCount: Int,
                invalidChangeCount: Int, firstPendingID: String?) {
        self.totalCount = totalCount
        self.answeredCount = answeredCount
        self.pendingCount = pendingCount
        self.pendingHighStakesCount = pendingHighStakesCount
        self.invalidChangeCount = invalidChangeCount
        self.firstPendingID = firstPendingID
    }

    public var isReadyToSubmit: Bool { pendingCount == 0 && invalidChangeCount == 0 && totalCount > 0 }
}

public struct MiniBoxDecisionSheet: Codable, Equatable, Sendable {
    public static let maxItems = 12

    public let title: String?
    public let summary: String?
    public let preselectNormalRecommendations: Bool
    public let items: [MiniBoxDecisionItem]

    public init(title: String? = nil, summary: String? = nil, preselectNormalRecommendations: Bool = true,
                items: [MiniBoxDecisionItem]) {
        self.title = title
        self.summary = summary
        self.preselectNormalRecommendations = preselectNormalRecommendations
        self.items = items
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: MiniBoxDecisionKey.self)
        title = try c.first(String.self, "title")
        summary = try c.first(String.self, "summary")
        preselectNormalRecommendations = try c.first(Bool.self, "preselect_normal_recommendations",
                                                     "preselectNormalRecommendations") ?? true
        items = try c.first([MiniBoxDecisionItem].self, "items", "decisions") ?? []
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: MiniBoxDecisionKey.self)
        try c.encodeIfPresent(title, forKey: .init("title"))
        try c.encodeIfPresent(summary, forKey: .init("summary"))
        try c.encode(preselectNormalRecommendations, forKey: .init("preselect_normal_recommendations"))
        try c.encode(items, forKey: .init("items"))
    }

    /// Accepts the recommendation for normal items only. High-stakes items stay empty until Tiago clicks.
    public func initialAnswers() -> [String: MiniBoxDecisionAnswer] {
        guard preselectNormalRecommendations else { return [:] }
        var answers: [String: MiniBoxDecisionAnswer] = [:]
        for item in items where item.stakes == .normal {
            answers[item.id] = MiniBoxDecisionAnswer(choice: .accept)
        }
        return answers
    }

    public func progress(for answers: [String: MiniBoxDecisionAnswer]) -> MiniBoxDecisionSheetProgress {
        var answered = 0, pending = 0, pendingHigh = 0, invalid = 0
        var firstPending: String?
        for item in items {
            guard let answer = answers[item.id] else {
                pending += 1
                if item.stakes == .high { pendingHigh += 1 }
                firstPending = firstPending ?? item.id
                continue
            }
            if answer.isValid {
                answered += 1
            } else {
                invalid += 1
                firstPending = firstPending ?? item.id
            }
        }
        return MiniBoxDecisionSheetProgress(totalCount: items.count, answeredCount: answered, pendingCount: pending,
                                            pendingHighStakesCount: pendingHigh, invalidChangeCount: invalid,
                                            firstPendingID: firstPending)
    }

    /// One line for the agent and the receipt, e.g. `D1: Aceitar · D3: Mudar (US$ 400) · D4: Oposto`.
    public func formattedSummary(for answers: [String: MiniBoxDecisionAnswer]) -> String {
        items.map { item in
            guard let answer = answers[item.id] else { return "\(item.id): Pendente" }
            let word = switch answer.choice {
            case .accept: "Aceitar"
            case .opposite: "Oposto"
            case .change: "Mudar"
            }
            guard let note = answer.trimmedNote else { return "\(item.id): \(word)" }
            let oneLine = note.split(whereSeparator: \.isNewline).joined(separator: " ")
            return "\(item.id): \(word) (\(oneLine))"
        }.joined(separator: " · ")
    }

    /// Fills unanswered normal items with `.accept`. High-stakes items and existing answers are left alone.
    public func acceptingPendingNormal(_ answers: [String: MiniBoxDecisionAnswer]) -> [String: MiniBoxDecisionAnswer] {
        var result = answers
        for item in items where item.stakes == .normal && result[item.id] == nil {
            result[item.id] = MiniBoxDecisionAnswer(choice: .accept)
        }
        return result
    }
}

// MARK: - Palette (R18, every pair verified in DecisionSheetViewTests)

enum MiniBoxDecisionSheetPalette {
    typealias SRGB = MiniBoxTheme.SRGB
    static let canvas = MiniBoxVisualCanvasPalette.canvas      // #0B0D12
    static let card = MiniBoxVisualCanvasPalette.card          // #12151C
    static let inset = MiniBoxVisualCanvasPalette.inset        // #191D26
    static let raised = MiniBoxVisualCanvasPalette.raised      // #242A36
    static let ink = MiniBoxVisualCanvasPalette.ink            // #EDF1F7
    static let muted = MiniBoxVisualCanvasPalette.muted        // #9AA3B2
    static let coral = MiniBoxTheme.actionToken(for: .destructive).foreground  // #FF8A93
    static let amber = MiniBoxTheme.actionToken(for: .warning).foreground      // #FCD34D
    static let emerald = MiniBoxTheme.actionToken(for: .positive).foreground   // #6EE7B7
    static let hairline = Color.white.opacity(0.09)
    static let hairlineStrong = Color.white.opacity(0.16)

    static let surfaces: [SRGB] = [canvas, card, inset, raised,
                                   MiniBoxTheme.actionToken(for: .positive).background,
                                   MiniBoxTheme.actionToken(for: .destructive).background,
                                   MiniBoxTheme.actionToken(for: .warning).background,
                                   MiniBoxTheme.actionToken(for: .secondary).background]
    static let inks: [SRGB] = [ink, muted, coral, amber, emerald]

    struct Chip: Equatable {
        let label: String
        let foreground: SRGB
        let background: SRGB
        let border: Color
    }

    static func chip(_ role: MiniBoxTheme.ActionRole, _ label: String) -> Chip {
        let t = MiniBoxTheme.actionToken(for: role)
        return Chip(label: label, foreground: t.foreground, background: t.background, border: t.borderColor)
    }

    /// The state chip shown on each card.
    static func stateChip(for answer: MiniBoxDecisionAnswer?) -> Chip {
        switch answer?.choice {
        case .accept: chip(.positive, "Aceito")
        case .opposite: chip(.destructive, "Oposto")
        case .change: chip(.warning, "Mudar")
        case nil: Chip(label: "Aguardando", foreground: muted, background: inset, border: hairlineStrong)
        }
    }

    /// Ink and tinted surface used by a selected choice tile.
    static func tone(for choice: MiniBoxDecisionChoice) -> (ink: SRGB, fill: SRGB) {
        switch choice {
        case .accept: (emerald, MiniBoxTheme.actionToken(for: .positive).background)
        case .opposite: (coral, MiniBoxTheme.actionToken(for: .destructive).background)
        case .change: (amber, MiniBoxTheme.actionToken(for: .warning).background)
        }
    }
}

// MARK: - Adaptive tile layout

/// Three choice tiles side by side when each column gets `minColumn`, otherwise full-width and stacked.
/// Row mode gives every tile the same height, so consequence lines never clip.
struct MiniBoxDecisionTileLayout: Layout {
    var minColumn: CGFloat
    var spacing: CGFloat

    static func columns(width: CGFloat?, count: Int, minColumn: CGFloat, spacing: CGFloat) -> Int {
        guard let width, width.isFinite, width > 0, count > 1 else { return 1 }
        let column = (width - spacing * CGFloat(count - 1)) / CGFloat(count)
        return column >= minColumn ? count : 1
    }

    private func columnWidth(_ width: CGFloat, _ columns: Int) -> CGFloat {
        max(0, (width - spacing * CGFloat(columns - 1)) / CGFloat(columns))
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard !subviews.isEmpty else { return .zero }
        let width = proposal.width ?? minColumn
        let columns = Self.columns(width: proposal.width, count: subviews.count, minColumn: minColumn, spacing: spacing)
        if columns > 1 {
            let w = columnWidth(width, columns)
            let height = subviews.map { $0.sizeThatFits(.init(width: w, height: nil)).height }.max() ?? 0
            return CGSize(width: width, height: height)
        }
        let heights = subviews.map { $0.sizeThatFits(.init(width: width, height: nil)).height }
        return CGSize(width: width, height: heights.reduce(0, +) + spacing * CGFloat(subviews.count - 1))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let columns = Self.columns(width: bounds.width, count: subviews.count, minColumn: minColumn, spacing: spacing)
        if columns > 1 {
            let w = columnWidth(bounds.width, columns)
            for (index, subview) in subviews.enumerated() {
                let x = bounds.minX + CGFloat(index) * (w + spacing)
                subview.place(at: CGPoint(x: x, y: bounds.minY), proposal: .init(width: w, height: bounds.height))
            }
            return
        }
        var y = bounds.minY
        for subview in subviews {
            let h = subview.sizeThatFits(.init(width: bounds.width, height: nil)).height
            subview.place(at: CGPoint(x: bounds.minX, y: y), proposal: .init(width: bounds.width, height: h))
            y += h + spacing
        }
    }
}

// MARK: - View

/// Praxis-grade sheet of 1…12 structured decisions for one Radar card (and Theater).
/// The host owns `answers` (start from `sheet.initialAnswers()`) and the single Send button.
@MainActor
public struct MiniBoxDecisionSheetView: View {
    public enum DisplayMode: String, CaseIterable, Equatable, Sendable {
        case list, focus

        public var label: String {
            switch self {
            case .list: "Lista"
            case .focus: "Uma por vez"
            }
        }
    }

    typealias P = MiniBoxDecisionSheetPalette

    let sheet: MiniBoxDecisionSheet
    @Binding var answers: [String: MiniBoxDecisionAnswer]
    let isTheaterMode: Bool
    let accent: Color

    @State private var mode: DisplayMode
    @State private var focusIndex: Int
    @State private var openEvidence: Set<String> = []
    @State private var openNotes: Set<String> = []

    @Environment(\.miniboxScale) private var metrics
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    public init(sheet: MiniBoxDecisionSheet, answers: Binding<[String: MiniBoxDecisionAnswer]>,
                initialMode: DisplayMode = .list, isTheaterMode: Bool = false,
                accent: Color = MiniBoxTheme.signalGreen) {
        self.sheet = sheet
        self._answers = answers
        self.isTheaterMode = isTheaterMode
        self.accent = accent
        let resolved: DisplayMode = sheet.items.count > 1 ? initialMode : .list
        self._mode = State(initialValue: resolved)
        self._focusIndex = State(initialValue: Self.startIndex(sheet: sheet, answers: answers.wrappedValue))
    }

    /// Focus mode opens on the first item that still needs Tiago, else on the first item.
    static func startIndex(sheet: MiniBoxDecisionSheet, answers: [String: MiniBoxDecisionAnswer]) -> Int {
        guard let id = sheet.progress(for: answers).firstPendingID,
              let index = sheet.items.firstIndex(where: { $0.id == id }) else { return 0 }
        return index
    }

    // MARK: Pure labels (tested)

    static func progressLabel(_ progress: MiniBoxDecisionSheetProgress) -> String {
        progress.isReadyToSubmit
            ? "\(progress.totalCount)/\(progress.totalCount) prontas"
            : "\(progress.answeredCount)/\(progress.totalCount) respondidas"
    }

    static func highStakesLabel(_ count: Int) -> String? {
        guard count > 0 else { return nil }
        return count == 1 ? "1 alto impacto pendente" : "\(count) altos impactos pendentes"
    }

    static func missingNoteLabel(_ count: Int) -> String? {
        guard count > 0 else { return nil }
        return count == 1 ? "1 mudança sem texto" : "\(count) mudanças sem texto"
    }

    static func counterLabel(index: Int, total: Int) -> String { "\(index + 1) de \(total)" }

    /// Narrowest column that still holds a tile label beside the "Recomendado" tag.
    static func minTileColumn(text: CGFloat) -> CGFloat { 170 * text }

    // MARK: Sizes

    private var boost: CGFloat { isTheaterMode ? 1.12 : 1 }
    private func font(_ size: CGFloat, _ weight: Font.Weight = .regular, mono: Bool = false) -> Font {
        metrics.font(size * boost, weight: weight, design: mono ? .monospaced : .default)
    }
    private func space(_ size: CGFloat) -> CGFloat { metrics.space(size * (isTheaterMode ? 1.25 : 1)) }
    private var target: CGFloat { metrics.controlHeight(30) }
    private var motion: Animation? { reduceMotion ? nil : MiniBoxTheme.stageTransitionAnimation }

    // MARK: Body

    public var body: some View {
        let progress = sheet.progress(for: answers)
        VStack(alignment: .leading, spacing: space(12)) {
            header(progress)
            if sheet.items.isEmpty {
                Text("Nenhuma decisão nesta folha.")
                    .font(font(12))
                    .foregroundStyle(P.muted.color)
            } else if mode == .focus && sheet.items.count > 1 {
                focusStage(progress)
            } else {
                VStack(alignment: .leading, spacing: space(10)) {
                    ForEach(sheet.items) { item in
                        card(item)
                    }
                }
            }
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    // MARK: Header

    @ViewBuilder
    private func header(_ progress: MiniBoxDecisionSheetProgress) -> some View {
        VStack(alignment: .leading, spacing: space(8)) {
            if let title = MiniBoxDecisionItem.nonEmpty(sheet.title) {
                Text(title)
                    .font(font(isTheaterMode ? 17 : 14.5, .semibold))
                    .foregroundStyle(P.ink.color)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let summary = MiniBoxDecisionItem.nonEmpty(sheet.summary) {
                Text(summary)
                    .font(font(12))
                    .foregroundStyle(P.muted.color)
                    .fixedSize(horizontal: false, vertical: true)
            }
            ViewThatFits(in: .horizontal) {
                HStack(spacing: space(6)) {
                    statusChips(progress)
                    Spacer(minLength: space(6))
                    controls(progress)
                }
                VStack(alignment: .leading, spacing: space(6)) {
                    HStack(spacing: space(6)) { statusChips(progress) }
                    HStack(spacing: space(6)) { controls(progress) }
                }
                VStack(alignment: .leading, spacing: space(6)) {
                    statusChips(progress)
                    controls(progress)
                }
            }
        }
    }

    @ViewBuilder
    private func statusChips(_ progress: MiniBoxDecisionSheetProgress) -> some View {
        let label = Self.progressLabel(progress)
        if progress.isReadyToSubmit {
            chip(P.chip(.positive, label), symbol: "checkmark")
        } else {
            chip(.init(label: label, foreground: P.ink, background: P.inset, border: P.hairlineStrong), symbol: nil)
        }
        if let high = Self.highStakesLabel(progress.pendingHighStakesCount) {
            chip(P.chip(.warning, high), symbol: "exclamationmark.triangle.fill")
        }
        if let missing = Self.missingNoteLabel(progress.invalidChangeCount) {
            chip(P.chip(.warning, missing), symbol: "pencil")
        }
    }

    @ViewBuilder
    private func controls(_ progress: MiniBoxDecisionSheetProgress) -> some View {
        if sheet.items.count > 1 {
            modeSwitcher
        }
        if sheet.acceptingPendingNormal(answers) != answers {
            Button {
                withAnimation(motion) { answers = sheet.acceptingPendingNormal(answers) }
            } label: {
                Label("Aceitar pendentes", systemImage: "checkmark.circle")
                    .labelStyle(.titleAndIcon)
                    .font(font(11.5, .medium))
                    .lineLimit(1)
                    .fixedSize()
                    .foregroundStyle(MiniBoxTheme.actionToken(for: .secondary).foregroundColor)
                    .padding(.horizontal, space(10))
                    .frame(minHeight: target)
                    .background(RoundedRectangle(cornerRadius: MiniBoxTheme.radiusSM, style: .continuous)
                        .fill(MiniBoxTheme.actionToken(for: .secondary).backgroundColor))
                    .overlay(RoundedRectangle(cornerRadius: MiniBoxTheme.radiusSM, style: .continuous)
                        .strokeBorder(MiniBoxTheme.actionToken(for: .secondary).borderColor, lineWidth: 1))
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Aceita a recomendação das decisões sem resposta. Alto impacto continua com você.")
            .accessibilityHint("Itens de alto impacto não são preenchidos.")
        }
    }

    private var modeSwitcher: some View {
        HStack(spacing: 2) {
            ForEach(DisplayMode.allCases, id: \.self) { option in
                let selected = option == mode
                Button {
                    withAnimation(motion) {
                        if option == .focus, mode != .focus {
                            focusIndex = Self.startIndex(sheet: sheet, answers: answers)
                        }
                        mode = option
                    }
                } label: {
                    Text(option.label)
                        .font(font(11.5, selected ? .semibold : .medium))
                        .lineLimit(1)
                        .fixedSize()
                        .foregroundStyle((selected ? P.ink : P.muted).color)
                        .padding(.horizontal, space(10))
                        .frame(minHeight: target - 4)
                        .background(RoundedRectangle(cornerRadius: MiniBoxTheme.radiusXS, style: .continuous)
                            .fill(selected ? P.raised.color : Color.clear))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
        .padding(2)
        .background(RoundedRectangle(cornerRadius: MiniBoxTheme.radiusSM, style: .continuous).fill(P.inset.color))
        .overlay(RoundedRectangle(cornerRadius: MiniBoxTheme.radiusSM, style: .continuous)
            .strokeBorder(P.hairline, lineWidth: 1))
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Modo de exibição")
    }

    private func chip(_ chip: P.Chip, symbol: String?, mono: Bool = false) -> some View {
        HStack(spacing: space(4)) {
            if let symbol {
                Image(systemName: symbol).font(font(9.5, .bold))
            }
            Text(chip.label)
                .font(font(mono ? 10.5 : 11, .semibold, mono: mono))
                .lineLimit(1)
                .fixedSize()
        }
        .foregroundStyle(chip.foreground.color)
        .padding(.horizontal, space(7))
        .padding(.vertical, space(3))
        .background(Capsule(style: .continuous).fill(chip.background.color))
        .overlay(Capsule(style: .continuous).strokeBorder(chip.border, lineWidth: 1))
    }

    // MARK: Card

    private func card(_ item: MiniBoxDecisionItem) -> some View {
        let answer = answers[item.id]
        let pendingHigh = item.stakes == .high && answer == nil
        return VStack(alignment: .leading, spacing: space(10)) {
            HStack(spacing: space(6)) {
                chip(.init(label: item.id, foreground: P.ink, background: P.raised, border: P.hairlineStrong),
                     symbol: nil, mono: true)
                if item.stakes == .high {
                    chip(P.chip(.warning, "Alto impacto"), symbol: "exclamationmark.triangle.fill")
                }
                Spacer(minLength: space(6))
                chip(P.stateChip(for: answer), symbol: nil)
            }

            VStack(alignment: .leading, spacing: space(4)) {
                Text(item.title)
                    .font(font(isTheaterMode ? 16 : 14, .semibold))
                    .foregroundStyle(P.ink.color)
                    .fixedSize(horizontal: false, vertical: true)
                if let meaning = MiniBoxDecisionItem.nonEmpty(item.meaning) {
                    Text(meaning)
                        .font(font(12))
                        .foregroundStyle(P.muted.color)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            if let recommendation = MiniBoxDecisionItem.nonEmpty(item.recommendation) {
                recommendationStrip(recommendation)
            }

            MiniBoxDecisionTileLayout(minColumn: Self.minTileColumn(text: metrics.text), spacing: space(8)) {
                tile(item, .accept, answer: answer)
                tile(item, .opposite, answer: answer)
                tile(item, .change, answer: answer)
            }

            noteField(item, answer: answer)

            if !item.evidence.isEmpty || showsNoteToggle(item, answer: answer) {
                HStack(alignment: .top, spacing: space(10)) {
                    if !item.evidence.isEmpty { evidence(item) }
                    Spacer(minLength: 0)
                    noteToggle(item, answer: answer)
                }
            }
        }
        .padding(space(14))
        .background(RoundedRectangle(cornerRadius: MiniBoxTheme.radiusMD, style: .continuous).fill(P.card.color))
        .overlay(RoundedRectangle(cornerRadius: MiniBoxTheme.radiusMD, style: .continuous)
            .strokeBorder(pendingHigh ? P.amber.color.opacity(0.45) : P.hairline, lineWidth: 1))
        .accessibilityElement(children: .contain)
        .accessibilityLabel("\(item.id): \(item.title)")
    }

    private func recommendationStrip(_ text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: space(6)) {
            Image(systemName: "sparkle")
                .font(font(10.5, .semibold))
                .foregroundStyle(P.emerald.color)
            Text(recommendationText(text))
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, space(10))
        .padding(.vertical, space(7))
        .background(RoundedRectangle(cornerRadius: MiniBoxTheme.radiusSM, style: .continuous).fill(P.inset.color))
        .overlay(alignment: .leading) {
            Capsule().fill(accent).frame(width: 3).padding(.vertical, space(5)).padding(.leading, 3)
        }
    }

    private func recommendationText(_ text: String) -> AttributedString {
        var lead = AttributedString("Recomendação: ")
        lead.font = font(12, .semibold)
        lead.foregroundColor = P.emerald.color
        var body = AttributedString(text)
        body.font = font(12, .medium)
        body.foregroundColor = P.ink.color
        return lead + body
    }

    private func tileLabel(_ label: String, selected: Bool, tone: (ink: P.SRGB, fill: P.SRGB)) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: space(6)) {
            Image(systemName: selected ? "largecircle.fill.circle" : "circle")
                .font(font(11.5, .semibold))
                .foregroundStyle((selected ? tone.ink : P.muted).color)
            Text(label)
                .font(font(12.5, .semibold))
                .foregroundStyle((selected ? tone.ink : P.ink).color)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func tile(_ item: MiniBoxDecisionItem, _ choice: MiniBoxDecisionChoice,
                      answer: MiniBoxDecisionAnswer?) -> some View {
        let selected = answer?.choice == choice
        let tone = P.tone(for: choice)
        let label = switch choice {
        case .accept: item.resolvedAcceptLabel
        case .opposite: item.resolvedOppositeLabel
        case .change: "Mudar…"
        }
        let consequence: String? = switch choice {
        case .accept: MiniBoxDecisionItem.nonEmpty(item.ifAccept)
        case .opposite: MiniBoxDecisionItem.nonEmpty(item.ifOpposite)
        case .change: "Você escreve como prefere."
        }
        return Button {
            withAnimation(motion) { select(choice, for: item) }
        } label: {
            VStack(alignment: .leading, spacing: space(4)) {
                // The tag drops under the label when both do not fit, so a word never breaks letter by letter.
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .firstTextBaseline, spacing: space(6)) {
                        tileLabel(label, selected: selected, tone: tone)
                        Spacer(minLength: space(4))
                        if choice == .accept, item.marksRecommendedTile { chip(P.chip(.positive, "Recomendado"), symbol: nil) }
                    }
                    VStack(alignment: .leading, spacing: space(4)) {
                        tileLabel(label, selected: selected, tone: tone)
                        if choice == .accept, item.marksRecommendedTile { chip(P.chip(.positive, "Recomendado"), symbol: nil) }
                    }
                }
                if let consequence {
                    Text(consequence)
                        .font(font(11.5))
                        .foregroundStyle((selected ? P.ink : P.muted).color)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .padding(.horizontal, space(10))
            .padding(.vertical, space(8))
            .frame(minHeight: target)
            .background(RoundedRectangle(cornerRadius: MiniBoxTheme.radiusSM, style: .continuous)
                .fill((selected ? tone.fill : P.inset).color))
            .overlay(RoundedRectangle(cornerRadius: MiniBoxTheme.radiusSM, style: .continuous)
                .strokeBorder(selected ? tone.ink.color.opacity(0.7) : P.hairline, lineWidth: selected ? 1.5 : 1))
            .contentShape(RoundedRectangle(cornerRadius: MiniBoxTheme.radiusSM, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(item.id): \(label)")
        .accessibilityValue(consequence ?? "")
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    /// The note field: always open for `.change`, open on request for `.accept` / `.opposite`.
    @ViewBuilder
    private func noteField(_ item: MiniBoxDecisionItem, answer: MiniBoxDecisionAnswer?) -> some View {
        if let answer {
            if answer.choice == .change {
                VStack(alignment: .leading, spacing: space(4)) {
                    noteField(item, prompt: "Como prefere fazer?", strong: true)
                    if answer.trimmedNote == nil {
                        Text("Escreva como prefere para poder enviar.")
                            .font(font(11, .medium))
                            .foregroundStyle(P.amber.color)
                    }
                }
            } else if openNotes.contains(item.id) || answer.trimmedNote != nil {
                noteField(item, prompt: "Nota opcional", strong: false)
            }
        }
    }

    private func showsNoteToggle(_ item: MiniBoxDecisionItem, answer: MiniBoxDecisionAnswer?) -> Bool {
        guard let answer, answer.choice != .change else { return false }
        return !openNotes.contains(item.id) && answer.trimmedNote == nil
    }

    /// The subtle "Nota" button beside "Evidências", shown only while no note field is open.
    @ViewBuilder
    private func noteToggle(_ item: MiniBoxDecisionItem, answer: MiniBoxDecisionAnswer?) -> some View {
        if showsNoteToggle(item, answer: answer) {
            Button {
                withAnimation(motion) { _ = openNotes.insert(item.id) }
            } label: {
                Label("Nota", systemImage: "square.and.pencil")
                    .font(font(11, .medium))
                    .foregroundStyle(P.muted.color)
                    .frame(minHeight: target)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Adicionar uma nota curta a esta resposta")
        }
    }

    private func noteField(_ item: MiniBoxDecisionItem, prompt: String, strong: Bool) -> some View {
        TextField(prompt, text: noteBinding(for: item.id), axis: .vertical)
            .textFieldStyle(.plain)
            .font(font(12.5))
            .foregroundStyle(P.ink.color)
            .lineLimit(1...4)
            .padding(.horizontal, space(10))
            .padding(.vertical, space(7))
            .frame(minHeight: target)
            .background(RoundedRectangle(cornerRadius: MiniBoxTheme.radiusSM, style: .continuous).fill(P.inset.color))
            .overlay(RoundedRectangle(cornerRadius: MiniBoxTheme.radiusSM, style: .continuous)
                .strokeBorder(strong ? P.amber.color.opacity(0.45) : P.hairlineStrong, lineWidth: 1))
            .accessibilityLabel("\(item.id): \(prompt)")
    }

    private func evidence(_ item: MiniBoxDecisionItem) -> some View {
        let open = openEvidence.contains(item.id)
        return VStack(alignment: .leading, spacing: space(6)) {
            Button {
                withAnimation(motion) {
                    if open { openEvidence.remove(item.id) } else { openEvidence.insert(item.id) }
                }
            } label: {
                HStack(spacing: space(5)) {
                    Image(systemName: open ? "chevron.down" : "chevron.right")
                        .font(font(9.5, .bold))
                    Text("Evidências (\(item.evidence.count))")
                        .font(font(11.5, .medium))
                }
                .foregroundStyle(P.muted.color)
                .frame(minHeight: target)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityValue(open ? "aberto" : "fechado")
            if open {
                VStack(alignment: .leading, spacing: space(4)) {
                    ForEach(Array(item.evidence.enumerated()), id: \.offset) { _, line in
                        HStack(alignment: .firstTextBaseline, spacing: space(6)) {
                            Text("•").foregroundStyle(P.muted.color)
                            Text(line)
                                .foregroundStyle(P.ink.color)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .font(font(11.5))
                    }
                }
                .padding(.leading, space(4))
            }
        }
    }

    // MARK: Focus stepper

    @ViewBuilder
    private func focusStage(_ progress: MiniBoxDecisionSheetProgress) -> some View {
        let count = sheet.items.count
        let index = min(max(0, focusIndex), count - 1)
        let item = sheet.items[index]
        let answered = answers[item.id]?.isValid == true
        VStack(alignment: .leading, spacing: space(10)) {
            Text(Self.counterLabel(index: index, total: count))
                .font(font(11.5, .semibold))
                .monospacedDigit()
                .foregroundStyle(P.muted.color)
                .accessibilityLabel("Decisão \(index + 1) de \(count)")
            card(item)
                .id(item.id)
                .transition(reduceMotion ? .identity : .opacity)
            HStack(spacing: space(6)) {
                stepButton("chevron.left", label: "Anterior", enabled: index > 0) { move(to: index - 1) }
                Spacer(minLength: 0)
                dotStrip(current: index)
                Spacer(minLength: 0)
                if answered && index < count - 1 {
                    Button { move(to: index + 1) } label: {
                        Text("Próxima →")
                            .font(font(11.5, .semibold))
                            .lineLimit(1)
                            .fixedSize()
                            .foregroundStyle(MiniBoxTheme.actionToken(for: .positive).foregroundColor)
                            .padding(.horizontal, space(10))
                            .frame(minHeight: target)
                            .background(RoundedRectangle(cornerRadius: MiniBoxTheme.radiusSM, style: .continuous)
                                .fill(MiniBoxTheme.actionToken(for: .positive).backgroundColor))
                            .overlay(RoundedRectangle(cornerRadius: MiniBoxTheme.radiusSM, style: .continuous)
                                .strokeBorder(MiniBoxTheme.actionToken(for: .positive).borderColor, lineWidth: 1))
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
                stepButton("chevron.right", label: "Próxima", enabled: index < count - 1) { move(to: index + 1) }
            }
            .focusable()
            .focusEffectDisabled()
            .onKeyPress(.leftArrow) { move(to: index - 1); return .handled }
            .onKeyPress(.rightArrow) { move(to: index + 1); return .handled }
        }
    }

    private func stepButton(_ symbol: String, label: String, enabled: Bool,
                            action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(font(12, .semibold))
                .foregroundStyle((enabled ? P.ink : P.muted).color)
                .frame(width: target, height: target)
                .background(RoundedRectangle(cornerRadius: MiniBoxTheme.radiusSM, style: .continuous).fill(P.inset.color))
                .overlay(RoundedRectangle(cornerRadius: MiniBoxTheme.radiusSM, style: .continuous)
                    .strokeBorder(P.hairline, lineWidth: 1))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .opacity(enabled ? 1 : 0.55)
        .miniBoxIconLabel(name: label, shortcut: symbol == "chevron.left" ? "←" : "→")
    }

    private func dotStrip(current: Int) -> some View {
        let dot = metrics.space(11)
        return HStack(spacing: 0) {
            ForEach(Array(sheet.items.enumerated()), id: \.element.id) { offset, item in
                let answer = answers[item.id]
                let fill: Color = switch answer?.choice {
                case .accept: P.emerald.color
                case .opposite: P.coral.color
                case .change: P.amber.color
                case nil: P.raised.color
                }
                let highPending = item.stakes == .high && answer == nil
                Button { move(to: offset) } label: {
                    ZStack {
                        Circle().fill(fill).frame(width: dot, height: dot)
                        if highPending {
                            Circle().strokeBorder(P.amber.color, lineWidth: 2).frame(width: dot + 3, height: dot + 3)
                        }
                        if offset == current {
                            Circle().strokeBorder(Color.white, lineWidth: 1.5).frame(width: dot + 8, height: dot + 8)
                        }
                    }
                    .frame(width: max(target - 4, dot + 12), height: target)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .miniBoxIconLabel(name: "\(item.id) · \(item.title)")
                .accessibilityValue(P.stateChip(for: answer).label)
                .accessibilityAddTraits(offset == current ? .isSelected : [])
            }
        }
    }

    // MARK: Mutations

    private func move(to index: Int) {
        guard !sheet.items.isEmpty else { return }
        let clamped = min(max(0, index), sheet.items.count - 1)
        withAnimation(motion) { focusIndex = clamped }
    }

    private func select(_ choice: MiniBoxDecisionChoice, for item: MiniBoxDecisionItem) {
        var answer = answers[item.id] ?? MiniBoxDecisionAnswer(choice: choice)
        answer.choice = choice
        answers[item.id] = answer
    }

    private func noteBinding(for id: String) -> Binding<String> {
        Binding(
            get: { answers[id]?.note ?? "" },
            set: { text in
                guard var answer = answers[id] else { return }
                answer.note = text.isEmpty ? nil : text
                answers[id] = answer
            }
        )
    }
}
