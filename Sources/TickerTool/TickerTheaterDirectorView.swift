import MiniBoxCore
import SwiftUI

/// How deep the Theater reads: the 10-second gist, the 2-minute proof, or the whole report.
enum TheaterReadingDepth: String, CaseIterable, Identifiable {
    case gist, deep, all
    var id: String { rawValue }
    var label: String {
        switch self {
        case .gist: "10 s"
        case .deep: "2 min"
        case .all: "Tudo"
        }
    }
}

/// Sizes that grow with the window, so the answer reads from a metre away.
struct TheaterDirectorType: Equatable {
    let answer: CGFloat
    let body: CGFloat
    let prompt: CGFloat

    static func make(width: CGFloat) -> Self {
        let w = width.isFinite ? max(0, width) : 0
        // W16Z: one large line at most, and it stays readable, not a poster: the answer tops out at 30 pt.
        let answer = min(30, max(22, (w / 40).rounded()))
        let body = min(19, max(15, (w / 80).rounded()))
        return .init(answer: answer, body: body, prompt: min(20, max(16, (w / 70).rounded())))
    }

    /// The question beside the brief on a short stage (W16Z): half the width, so a calmer answer.
    static let half = TheaterDirectorType(answer: 22, body: 15, prompt: 16)

    /// The rail sits left of the stage from this width on; narrower windows get a stepper on top.
    static let railFrom: CGFloat = 1_100
    static func railWidth(_ width: CGFloat) -> CGFloat { min(380, max(300, (width * 0.235).rounded())) }
}

/// The Diretor view: the private AI stages the report as five answers, one question at a time.
struct TickerTheaterDirectorView: View {
    @Environment(\.miniboxScale) private var metrics
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let script: TheaterDirectorScript
    let depth: TheaterReadingDepth
    @Binding var index: Int
    /// Shown while the private AI is still writing its staging.
    let isDirecting: Bool
    /// The card's conversation. When there is one it fills the left column under the five questions,
    /// so a reply never takes width from the stage.
    var conversation: AnyView?
    let onSeeAll: () -> Void
    let onAskAgent: (String) -> Void
    /// What happened to the last answer sent from this stage. The card says it in words.
    var sendState: TheaterSendState = .idle
    /// "Itens do Radar", when the user chose it: it takes ROTEIRO's place in the left column (one column, never two).
    var itemsPanel: AnyView?
    /// The first-question click waiting in its undo window: the card shows "Enviando… Desfazer" in place of its suggestion.
    var firstQuestionWaiting: TickerPendingChoice?
    /// Whether the cut card suggests a question to the agent: only on a report with nothing pending, so the
    /// suggestion never competes with the card's own answers.
    var suggestsQuestion = true
    var onUndo: () -> Void = {}
    /// W16Z: who sent it, its title and the 60-word brief. The stage card starts with it, before the questions.
    var lead: AnyView?
    /// W16Z: the brief under `lead`. Beside the question on a short, wide stage.
    var brief: AnyView?
    @State private var visited: Set<Int> = [0]
    @State private var dismissedFirstQuestion = false
    @FocusState private var focused: Bool
    /// What is on screen. A new staging or another question swaps in under one veil: the old text leaves,
    /// then the new one settles in, so two texts never share the same place.
    @State private var shown: TheaterDirectorScript?
    @State private var shownIndex: Int?
    @State private var veil: Double = 1
    @State private var railVeil: Double = 1
    @State private var lift: CGFloat = 0
    /// The question's height and the two cards' height at the stage's width: when both do not fit the stage,
    /// the cards fold to one pinned line and the question scrolls above it.
    @State private var questionHeight: CGFloat = 0
    @State private var footerHeight: CGFloat = 0

    private var live: TheaterDirectorScript { shown ?? script }
    private var liveIndex: Int { min(max(0, shownIndex ?? index), live.questions.count - 1) }
    private var current: TheaterDirectorScript.Question { live.questions[liveIndex] }

    var body: some View {
        GeometryReader { proxy in
            let width = proxy.size.width
            let type = TheaterDirectorType.make(width: width)
            Group {
                if width >= TheaterDirectorType.railFrom {
                    HStack(alignment: .top, spacing: metrics.space(22)) {
                        leftColumn
                            .frame(width: TheaterDirectorType.railWidth(width))
                            .frame(maxHeight: .infinity, alignment: .top)
                            .theaterLayer(TheaterLayer.column)
                        stage(type: type)
                    }
                } else {
                    VStack(alignment: .leading, spacing: metrics.space(16)) {
                        // A very short stage gives the stepper's row to the brief and the answer: the question card
                        // still says "pergunta 1 de 5" and moves with Anterior and Próxima.
                        if !TheaterStageFit.hidesStepper(height: proxy.size.height, metrics: metrics) {
                            DirectorStepper(script: live, index: index, visited: visited,
                                            compact: TheaterStageFit.compactStepper(height: proxy.size.height, metrics: metrics),
                                            select: go)
                                .opacity(railVeil)
                                .theaterLayer(TheaterLayer.column)
                        }
                        HStack(alignment: .top, spacing: metrics.space(16)) {
                            stage(type: type)
                            if let conversation {
                                conversation
                                    .frame(width: TheaterDirectorType.railWidth(width))
                                    .theaterLayer(TheaterLayer.conversation)
                            }
                        }
                    }
                }
            }
            .padding(.horizontal, metrics.space(22)).padding(.vertical, metrics.space(18))
        }
        .focusable()
        .focusEffectDisabled()
        .focused($focused)
        .onKeyPress(.leftArrow) { step(-1) }
        .onKeyPress(.rightArrow) { step(1) }
        .onAppear {
            focused = true
            shown = script
            shownIndex = index
            // Opening on a later question means the earlier ones were read in the 10-second rail.
            visited.formUnion(0...max(0, index))
        }
        .onChange(of: script) { _, _ in swap(newStaging: true) }
        .onChange(of: index) { _, _ in swap(newStaging: false) }
    }

    /// The five questions, and under them the conversation when there is one. The column always ends
    /// at the dock: the rows spread over its height, and a short window gets the compact rows.
    @ViewBuilder private var leftColumn: some View {
        if let itemsPanel {
            VStack(alignment: .leading, spacing: metrics.space(16)) {
                itemsPanel.frame(maxHeight: .infinity)
                if let conversation {
                    conversation
                        .frame(maxHeight: .infinity)
                        .theaterLayer(TheaterLayer.conversation)
                }
            }
        } else if let conversation {
            VStack(alignment: .leading, spacing: metrics.space(16)) {
                rail(.compact)
                conversation
                    .frame(maxHeight: .infinity)
                    .theaterLayer(TheaterLayer.conversation)
            }
        } else {
            ViewThatFits(in: .vertical) {
                rail(.natural, fills: true).frame(maxHeight: .infinity, alignment: .top)
                rail(.compact, fills: true).frame(maxHeight: .infinity, alignment: .top)
                // The rail never draws over the dock: on a very short window it scrolls.
                ScrollView(.vertical, showsIndicators: false) { rail(.compact) }
            }
        }
    }

    private func rail(_ style: DirectorRail.Style, fills: Bool = false) -> some View {
        DirectorRail(script: live, index: index, visited: visited, isDirecting: isDirecting, style: style, fills: fills,
                     textOpacity: railVeil, select: go)
    }

    private func step(_ delta: Int) -> KeyPress.Result {
        let next = index + delta
        guard script.questions.indices.contains(next) else { return .ignored }
        go(next)
        return .handled
    }

    private func go(_ next: Int) {
        guard script.questions.indices.contains(next) else { return }
        withAnimation(reduceMotion ? nil : MiniBoxTheme.Motion.settle) { index = next }
        visited.insert(next)
    }

    /// One clear motion: fade the old text out, swap, settle the new text in. Reduce motion swaps at once.
    private func swap(newStaging: Bool) {
        guard !reduceMotion, shown != nil else {
            shown = script
            shownIndex = index
            return
        }
        withAnimation(MiniBoxTheme.Motion.fade) {
            veil = 0
            if newStaging { railVeil = 0 }
        } completion: {
            shown = script
            shownIndex = index
            lift = newStaging ? 0 : metrics.space(14)
            withAnimation(MiniBoxTheme.Motion.settle) {
                veil = 1
                railVeil = 1
                lift = 0
            }
        }
    }

    /// The question on top, what comes next at the bottom: the stage card is always filled to its edges.
    /// When the question and the two cards do not fit, the cards fold to one line pinned at the bottom
    /// and the question scrolls above it, so nothing falls below the fold.
    private func stage(type: TheaterDirectorType) -> some View {
        GeometryReader { viewport in
            let folded = TheaterStageFit.folds(question: questionHeight, footer: hasFooter ? footerHeight : 0,
                                               viewport: viewport.size.height, metrics: metrics)
            let arrangement = lead == nil ? TheaterStageArrangement.stacked
                : TheaterStageArrangement.choose(width: viewport.size.width, height: viewport.size.height, text: metrics.text)
            VStack(spacing: 0) {
                ScrollView(.vertical) {
                    VStack(alignment: .leading, spacing: metrics.space(20)) {
                        stageContent(arrangement, type: type)
                            .background(TheaterHeightReader { questionHeight = $0 })
                        if folded {
                            // The suggestion and its undo stay on the stage, under the question.
                            if cutSuggests { cutCard(summary: false) }
                        } else {
                            Spacer(minLength: 0)
                            footer.theaterLayer(TheaterLayer.stageFooter)
                        }
                    }
                    .padding(.horizontal, metrics.space(arrangement == .sideBySide ? 24 : 32))
                    .padding(.top, metrics.space(folded ? 18 : 24))
                    .padding(.bottom, metrics.space(folded ? 18 + TheaterStageFit.fade : 24))
                    .frame(maxWidth: .infinity, minHeight: folded ? 0 : viewport.size.height, alignment: .topLeading)
                    .opacity(veil)
                    .offset(y: lift)
                }
                // A soft edge over the last line says the question goes on below.
                .mask {
                    VStack(spacing: 0) {
                        Rectangle()
                        LinearGradient(colors: [.black, .black.opacity(folded ? 0 : 1)], startPoint: .top, endPoint: .bottom)
                            .frame(height: metrics.space(TheaterStageFit.fade))
                    }
                }
                if folded, hasFooter {
                    foldedFooter
                        .opacity(veil)
                        .theaterLayer(TheaterLayer.stageFooter)
                        .transition(.opacity)
                }
            }
            // The two cards measured at the stage's width, out of sight, to know whether they fit.
            .background(alignment: .top) {
                footer
                    .frame(width: max(0, viewport.size.width - 2 * metrics.space(32)))
                    .fixedSize(horizontal: false, vertical: true)
                    .background(TheaterHeightReader { footerHeight = $0 })
                    .hidden()
                    .accessibilityHidden(true)
                    .allowsHitTesting(false)
            }
        }
        .background(RoundedRectangle(cornerRadius: metrics.corner(MiniBoxTheme.Radius.floating), style: .continuous).fill(MiniBoxTheaterGlass.card))
        .overlay(RoundedRectangle(cornerRadius: metrics.corner(MiniBoxTheme.Radius.floating), style: .continuous)
            .strokeBorder(MiniBoxTheaterGlass.rim, lineWidth: 1))
        .theaterLayer(TheaterLayer.stage)
    }

    /// `ownsNext` false: the line under the stage already carries "A seguir →", so the card does not repeat it.
    private func question(type: TheaterDirectorType, ownsNext: Bool = true) -> some View {
        DirectorQuestionView(script: live, question: current, number: liveIndex + 1, depth: depth, type: type,
                             onPrevious: index > 0 ? { go(index - 1) } : nil,
                             onNext: ownsNext && index + 1 < script.questions.count ? { go(index + 1) } : nil,
                             afterBrief: lead != nil)
            .id(current.kind)
    }

    /// W16Z: the brief first, then the current question. Stacked on a tall stage; side by side on a short, wide one.
    @ViewBuilder private func stageContent(_ arrangement: TheaterStageArrangement, type: TheaterDirectorType) -> some View {
        if let lead {
            switch arrangement {
            case .stacked:
                VStack(alignment: .leading, spacing: metrics.space(16)) {
                    lead
                    brief
                    roteiroDivider.padding(.top, metrics.space(4))
                    question(type: type)
                }
            case .sideBySide:
                VStack(alignment: .leading, spacing: metrics.space(14)) {
                    lead
                    HStack(alignment: .top, spacing: metrics.space(20)) {
                        brief.frame(maxWidth: .infinity, alignment: .leading)
                        question(type: .half, ownsNext: !hasFooter).frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            }
        } else {
            question(type: type)
        }
    }

    private var roteiroDivider: some View {
        Rectangle().fill(MiniBoxTheaterGlass.hairline).frame(height: 1)
    }

    private var nextQuestion: TheaterDirectorScript.Question? {
        live.questions.indices.contains(liveIndex + 1) ? live.questions[liveIndex + 1] : nil
    }

    private var showsCut: Bool { !dismissedFirstQuestion }
    private var hasFooter: Bool { showsCut || nextQuestion != nil }
    private var askAction: (() -> Void)? {
        live.cut.firstQuestion.isEmpty || !suggestsQuestion ? nil : { onAskAgent(askText) }
    }
    /// The cut card carries a suggestion (or its undo): folded, it stays on the stage under the question.
    private var cutSuggests: Bool { showsCut && askAction != nil }

    /// What the private AI cut and the next question, side by side when they fit.
    @ViewBuilder private var footer: some View {
        let next = nextQuestion
        let cut = showsCut
        if cut || next != nil {
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .top, spacing: metrics.space(16)) {
                    // Each card asks for 380 pt and shares what is left, so the pair fits a 1320 pt window side by side.
                    if cut { cutCard().frame(minWidth: metrics.space(380), idealWidth: metrics.space(380), maxWidth: .infinity) }
                    if let next { DirectorNext(question: next, number: liveIndex + 2, total: live.questions.count,
                                               onNext: { go(liveIndex + 1) })
                        .frame(minWidth: metrics.space(380), idealWidth: metrics.space(380), maxWidth: .infinity) }
                }
                VStack(alignment: .leading, spacing: metrics.space(16)) {
                    if let next { DirectorNext(question: next, number: liveIndex + 2, total: live.questions.count,
                                               onNext: { go(liveIndex + 1) }) }
                    if cut { cutCard() }
                }
            }
        }
    }

    /// The two cards as one line: "Sua IA cortou 2 de 5 trechos · Ver tudo" and "A seguir: <pergunta> →".
    private var foldedFooter: some View {
        DirectorFoldedFooter(cut: showsCut ? live.cut : nil, next: nextQuestion, onSeeAll: onSeeAll,
                             onNext: nextQuestion == nil ? nil : { go(liveIndex + 1) })
    }

    private func cutCard(summary: Bool = true) -> some View {
        DirectorCutCard(cut: live.cut, sendState: sendState, waiting: firstQuestionWaiting, showsSummary: summary,
                        onUndo: onUndo, onSeeAll: onSeeAll, onAsk: askAction,
                        onDismiss: { withAnimation(reduceMotion ? nil : MiniBoxTheme.Motion.fade) { dismissedFirstQuestion = true } })
    }

    /// What goes to the agent when the user presses the suggestion: the question he read, nothing else.
    private var askText: String { TheaterDecisionReply.firstQuestion(live.cut.firstQuestion) }
}

/// The named parts of the Theater, so a test can check that no two of them overlap after an opening.
enum TheaterLayer {
    static let topBar = "topBar"
    static let column = "column"
    static let conversation = "conversation"
    static let stage = "stage"
    static let stageFooter = "stageFooter"
    /// W16Z: the origin line and title at the top of the stage card, the brief under it and the question's answer.
    static let origin = "origin"
    static let brief = "brief"
    static let answer = "answer"
    static let arrival = "arrival"
    static let barOrigin = "barOrigin"
    static let railRows = "railRows"
    static let dock = "dock"
    static let band = "band"
    static let composer = "composer"
    static let sideConversation = "sideConversation"
}

/// When the Diretor's stage folds its two cards to one line, and when the stepper takes one line.
enum TheaterStageFit {
    /// The soft edge over the last line of a scrolling question, in points at 1.0×.
    static let fade: CGFloat = 22

    /// The question, the 20 pt gap, the cards and the stage's 28 pt top and bottom padding must fit the stage.
    /// The question's height does not depend on the fold, so the choice never flips back and forth.
    @MainActor static func folds(question: CGFloat, footer: CGFloat, viewport: CGFloat, metrics: MiniBoxScaleMetrics) -> Bool {
        guard question > 0, footer > 0, viewport > 0 else { return false }
        return question + metrics.space(20) + footer + 2 * metrics.space(28) > viewport + 0.5
    }

    /// Below this height (at 1.0×, grown with the text) the stepper over the stage shows each question on one line.
    static let compactStepperBelow: CGFloat = 520

    @MainActor static func compactStepper(height: CGFloat, metrics: MiniBoxScaleMetrics) -> Bool {
        height < metrics.space(compactStepperBelow) * max(1, metrics.text)
    }

    /// Below this height (at 1.0×, grown with the text) the stepper leaves, so the stage keeps the brief and the answer.
    static let hiddenStepperBelow: CGFloat = 400

    @MainActor static func hidesStepper(height: CGFloat, metrics: MiniBoxScaleMetrics) -> Bool {
        height < hiddenStepperBelow * max(1, metrics.text)
    }
}

/// Reports a view's height to the parent, on appear and on every change.
struct TheaterHeightReader: View {
    let onChange: (CGFloat) -> Void

    var body: some View {
        GeometryReader { proxy in
            Color.clear
                .onAppear { onChange(proxy.size.height) }
                .onChange(of: proxy.size.height) { _, height in onChange(height) }
        }
    }
}

/// Where the conversation goes when it opens. In the Diretor it shares the left column, so the stage keeps its width.
/// In "Tudo" it sits beside the canvas only while the canvas keeps room for its numbers, unless the user asked for it.
enum TheaterOpeningLayout {
    static let sideConversationWidth: CGFloat = 360
    static let canvasMinWidth: CGFloat = 900

    static func sideConversationFits(width: CGFloat) -> Bool {
        width - sideConversationWidth - 1 >= canvasMinWidth
    }

    static func showsSideConversation(isVisible: Bool, asked: Bool, width: CGFloat) -> Bool {
        isVisible && (asked || sideConversationFits(width: width))
    }
}

struct TheaterLayerFrames: PreferenceKey {
    static let defaultValue: [String: CGRect] = [:]
    static func reduce(value: inout [String: CGRect], nextValue: () -> [String: CGRect]) {
        value.merge(nextValue()) { _, new in new }
    }
}

extension View {
    /// Reports this part's frame in window points under its name.
    func theaterLayer(_ name: String) -> some View {
        background(GeometryReader { proxy in
            Color.clear.preference(key: TheaterLayerFrames.self, value: [name: proxy.frame(in: .global)])
        })
    }
}

// MARK: - Rail and stepper

struct DirectorRail: View {
    /// `compact` drops the one-line summaries for a short window or a column shared with the conversation.
    enum Style { case natural, compact }
    @Environment(\.miniboxScale) private var metrics
    let script: TheaterDirectorScript
    let index: Int
    let visited: Set<Int>
    let isDirecting: Bool
    var style: Style = .natural
    /// The rows share the column's height, so the column ends at the dock with no empty card.
    var fills = false
    /// The words dim while a new staging swaps in; the numbers and the card stay put.
    var textOpacity: Double = 1
    let select: (Int) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: metrics.space(2)) {
            Text("Roteiro da sua IA")
                .font(metrics.font(.caption).weight(.semibold)).tracking(1.4).textCase(.uppercase)
                .foregroundStyle(RadarGlass.tertiary)
            Text(summary)
                .font(metrics.font(15, weight: .medium)).foregroundStyle(RadarGlass.secondary)
                .lineLimit(style == .compact ? 1 : 2).fixedSize(horizontal: false, vertical: true)
                .padding(.bottom, metrics.space(4))
                .opacity(textOpacity)
            ForEach(Array(script.questions.enumerated()), id: \.offset) { i, question in
                if fills, i > 0 { Spacer(minLength: 0) }
                Button { select(i) } label: {
                    HStack(alignment: style == .compact ? .center : .top, spacing: metrics.space(12)) {
                        DirectorNumber(number: i + 1, state: DirectorNumber.state(i, index: index, visited: visited, kind: question.kind),
                                       size: style == .compact ? 26 : 30)
                        VStack(alignment: .leading, spacing: metrics.space(3)) {
                            HStack(alignment: .firstTextBaseline) {
                                Text(question.kind.title).font(metrics.font(15.5, weight: .semibold)).foregroundStyle(RadarGlass.primary)
                                    .lineLimit(1)
                                Spacer(minLength: metrics.space(6))
                                Text(timing(question))
                                    .font(metrics.font(.caption)).monospacedDigit().foregroundStyle(RadarGlass.tertiary)
                            }
                            if style != .compact {
                                Text(question.gist)
                                    .font(metrics.font(14)).foregroundStyle(RadarGlass.secondary)
                                    .lineLimit(2).fixedSize(horizontal: false, vertical: true)
                                    .opacity(textOpacity)
                            }
                        }
                    }
                    .padding(.horizontal, metrics.space(10)).padding(.vertical, metrics.space(style == .compact ? 5 : 8))
                    .background(RoundedRectangle(cornerRadius: metrics.corner(MiniBoxTheme.Radius.card), style: .continuous)
                        .fill(i == index ? Color.white.opacity(0.07) : .clear))
                    .contentShape(Rectangle())
                }
                    .buttonStyle(.plain)
                    .accessibilityLabel("\(question.kind.title): \(question.gist)")
                    .accessibilityAddTraits(i == index ? .isSelected : [])
                    .theaterLayer(i == script.questions.count - 1 ? TheaterLayer.railRows : "railRow\(i)")
            }
        }
        .padding(metrics.space(18))
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: metrics.corner(MiniBoxTheme.Radius.floating), style: .continuous).fill(MiniBoxTheaterGlass.card))
        .overlay(RoundedRectangle(cornerRadius: metrics.corner(MiniBoxTheme.Radius.floating), style: .continuous)
            .strokeBorder(MiniBoxTheaterGlass.rim, lineWidth: 1))
    }

    private var summary: String {
        let n = script.cut.total
        let pieces = n == 1 ? "1 trecho" : "\(n) trechos"
        if isDirecting && !script.cut.byAI { return "\(pieces) em 5 respostas. Sua IA ainda está lendo." }
        return script.cut.byAI ? "\(pieces) \(n == 1 ? "virou" : "viraram") 5 respostas, na ordem em que você precisa delas."
            : "\(pieces) em 5 respostas, montadas da estrutura do relatório."
    }

    private func timing(_ question: TheaterDirectorScript.Question) -> String {
        question.kind == .decide && !script.decisions.isEmpty ? "fixo embaixo" : "\(question.seconds) s"
    }
}

private struct DirectorStepper: View {
    @Environment(\.miniboxScale) private var metrics
    let script: TheaterDirectorScript
    let index: Int
    let visited: Set<Int>
    /// A short window: each question on one line, number and title side by side.
    var compact = false
    let select: (Int) -> Void

    var body: some View {
        HStack(spacing: metrics.space(compact ? 4 : 6)) {
            ForEach(Array(script.questions.enumerated()), id: \.offset) { i, question in
                if compact {
                    compactStep(i, question)
                } else {
                    fullStep(i, question)
                }
            }
        }
        .padding(metrics.space(compact ? 6 : 10))
        .background(RoundedRectangle(cornerRadius: metrics.corner(MiniBoxTheme.Radius.floating), style: .continuous).fill(MiniBoxTheaterGlass.card))
        .overlay(RoundedRectangle(cornerRadius: metrics.corner(MiniBoxTheme.Radius.floating), style: .continuous)
            .strokeBorder(MiniBoxTheaterGlass.rim, lineWidth: 1))
    }

    private func compactStep(_ i: Int, _ question: TheaterDirectorScript.Question) -> some View {
        Button { select(i) } label: {
            HStack(spacing: metrics.space(8)) {
                DirectorNumber(number: i + 1, state: DirectorNumber.state(i, index: index, visited: visited, kind: question.kind), size: 24)
                Text(question.kind.title).font(metrics.font(13.5, weight: .semibold)).foregroundStyle(RadarGlass.primary)
                    .lineLimit(1).minimumScaleFactor(0.85).truncationMode(.tail)
            }
            .frame(maxWidth: .infinity, minHeight: metrics.controlHeight(30))
            .padding(.horizontal, metrics.space(6)).padding(.vertical, metrics.space(4))
            .background(RoundedRectangle(cornerRadius: metrics.corner(MiniBoxTheme.Radius.card), style: .continuous)
                .fill(i == index ? Color.white.opacity(0.07) : .clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(question.kind.title)
        .accessibilityLabel("\(question.kind.title): \(question.gist)")
    }

    private func fullStep(_ i: Int, _ question: TheaterDirectorScript.Question) -> some View {
        Button { select(i) } label: {
            VStack(spacing: metrics.space(5)) {
                DirectorNumber(number: i + 1, state: DirectorNumber.state(i, index: index, visited: visited, kind: question.kind), size: 28)
                Text(question.kind.title).font(metrics.font(13.5, weight: .semibold)).foregroundStyle(RadarGlass.primary)
                    .multilineTextAlignment(.center).lineLimit(2)
                Text(question.kind == .decide && !script.decisions.isEmpty ? "fixo embaixo" : "\(question.seconds) s")
                    .font(metrics.font(.caption)).monospacedDigit().foregroundStyle(RadarGlass.tertiary)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, metrics.space(10))
            .background(RoundedRectangle(cornerRadius: metrics.corner(MiniBoxTheme.Radius.card), style: .continuous)
                .fill(i == index ? Color.white.opacity(0.07) : .clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(question.kind.title): \(question.gist)")
    }
}

/// The numbered circle: coral for the decision, amber for the current question, mint once read.
private struct DirectorNumber: View {
    @Environment(\.miniboxScale) private var metrics
    enum State { case decide, current, read, ahead }
    let number: Int
    let state: State
    let size: CGFloat

    static func state(_ i: Int, index: Int, visited: Set<Int>, kind: TheaterDirectorScript.Kind) -> State {
        if i == index { return .current }
        if kind == .decide { return .decide }
        return visited.contains(i) ? .read : .ahead
    }

    var body: some View {
        let coral = MiniBoxTheme.PlaceAccent.radar.color
        let ring: Color = switch state {
        case .decide: coral
        case .current: RadarGlass.amber
        case .read: RadarGlass.metric
        case .ahead: RadarGlass.tertiary.opacity(0.6)
        }
        Text("\(number)")
            .font(metrics.font(14, weight: .semibold)).monospacedDigit()
            .foregroundStyle(state == .read ? MiniBoxTheme.Obsidian.darkInk : (state == .decide ? coral : RadarGlass.primary))
            .frame(width: metrics.space(size), height: metrics.space(size))
            .background(Circle().fill(state == .read ? RadarGlass.metric : Color.black.opacity(0.2)))
            .overlay(Circle().strokeBorder(ring, lineWidth: state == .current ? 2.5 : 1.5))
            .shadow(color: state == .current ? RadarGlass.amber.opacity(0.35) : .clear, radius: 6)
    }
}

// MARK: - One question on the stage

private struct DirectorQuestionView: View {
    @Environment(\.miniboxScale) private var metrics
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let script: TheaterDirectorScript
    let question: TheaterDirectorScript.Question
    let number: Int
    let depth: TheaterReadingDepth
    let type: TheaterDirectorType
    let onPrevious: (() -> Void)?
    let onNext: (() -> Void)?
    /// W16Z: the brief is above, so the header says the question belongs to the Roteiro.
    var afterBrief = false
    @State private var open: TheaterDirectorScript.DeeperKind?
    @State private var selectedLine: Int?

    var body: some View {
        VStack(alignment: .leading, spacing: metrics.space(14)) {
            header
            VStack(alignment: .leading, spacing: metrics.space(10)) {
                Text(question.kind.prompt)
                    .font(metrics.font(type.prompt, weight: .medium)).foregroundStyle(RadarGlass.secondary)
                Text(DirectorText.highlighted(question.answer))
                    .font(metrics.font(depth == .deep ? (type.answer * 0.86).rounded() : type.answer, weight: .bold))
                    .foregroundStyle(RadarGlass.primary)
                    .lineSpacing(metrics.space(2))
                    .fixedSize(horizontal: false, vertical: true)
                    .theaterLayer(TheaterLayer.answer)
                if !question.detail.isEmpty {
                    Text(question.detail)
                        .font(metrics.font(type.body + 2)).foregroundStyle(RadarGlass.secondary)
                        .lineSpacing(metrics.space(3))
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: MiniBoxTheaterType.readingMeasure * 1.2, alignment: .leading)
                }
            }
            if depth == .deep {
                deepBody
            } else {
                gistBody
            }
            // A caption that only repeats the answer is not drawn twice (W16Z).
            if DirectorText.addsToAnswer(caption: question.caption, answer: question.answer) {
                DirectorCaption(text: question.caption, size: type.body + 2)
            }
        }
    }

    /// The label and the two buttons on one row; in a narrow half the buttons go under the label (W16Z).
    private var header: some View {
        ViewThatFits(in: .horizontal) {
            headerRow
            VStack(alignment: .leading, spacing: metrics.space(8)) {
                headerLabel
                HStack(spacing: metrics.space(10)) { headerButtons }
            }
        }
    }

    private var headerRow: some View {
        HStack(alignment: .center, spacing: metrics.space(12)) {
            headerLabel
            Spacer(minLength: metrics.space(12))
            headerButtons
        }
    }

    @ViewBuilder private var headerButtons: some View {
        // A dimmed button reads as broken; on the first and last question the button is not drawn.
        if let onPrevious { DirectorButton(title: "Anterior", leading: "arrow.left", primary: false, action: onPrevious) }
        if let onNext { DirectorButton(title: "Próxima pergunta", trailing: "arrow.right", primary: true, action: onNext) }
    }

    private var headerLabel: some View {
        HStack(alignment: .center, spacing: metrics.space(12)) {
            Text((afterBrief ? "Roteiro · pergunta " : "Pergunta ") + "\(number) de \(script.questions.count)"
                 + (depth == .deep ? " · modo 2 min" : ""))
                .lineLimit(1).minimumScaleFactor(0.85)
                .font(metrics.font(.callout).weight(.semibold)).tracking(1.6).textCase(.uppercase)
                .foregroundStyle(RadarGlass.amber)
            if !question.tag.isEmpty {
                Text(question.tag)
                    .font(metrics.font(.callout).weight(.medium))
                    .foregroundStyle(question.tagIsOpen ? RadarGlass.amber : RadarGlass.metric)
                    .padding(.horizontal, metrics.space(10)).padding(.vertical, metrics.space(3))
                    .background(Capsule().fill((question.tagIsOpen ? RadarGlass.amber : RadarGlass.metric).opacity(0.12)))
                    .overlay(Capsule().strokeBorder((question.tagIsOpen ? RadarGlass.amber : RadarGlass.metric).opacity(0.45), lineWidth: 1))
            }
        }
    }

    // 10 s: the answer, its measured picture and the chips that open in place.
    @ViewBuilder private var gistBody: some View {
        if question.kind == .happened, !script.measures.isEmpty {
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .top, spacing: metrics.space(20)) {
                    DirectorBars(measures: script.measures)
                    DirectorCountCard(measures: script.measures, size: type.answer * 2.1)
                }
                VStack(alignment: .leading, spacing: metrics.space(16)) {
                    DirectorCountCard(measures: script.measures, size: type.answer * 1.8)
                    DirectorBars(measures: script.measures)
                }
            }
        }
        if question.kind == .decide { DirectorDecisionList(decisions: script.decisions) }
        if !question.deeper.isEmpty {
            DirectorFlow(spacing: metrics.space(12)) {
                Text("Mais fundo").font(metrics.font(type.body)).foregroundStyle(RadarGlass.tertiary)
                    .frame(minHeight: metrics.controlHeight(40))
                ForEach(question.deeper) { deeper in
                    DirectorChip(deeper: deeper, isOpen: open == deeper.kind) {
                        withAnimation(reduceMotion ? nil : MiniBoxTheme.Motion.settle) { open = open == deeper.kind ? nil : deeper.kind }
                    }
                }
            }
            if let open, let deeper = question.deeper.first(where: { $0.kind == open }) {
                DirectorDeeperPanel(deeper: deeper, table: script.table)
                    .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
    }

    // 2 min: every item with its source line, the exact words of the one selected.
    @ViewBuilder private var deepBody: some View {
        if question.kind == .decide {
            DirectorDecisionList(decisions: script.decisions)
        } else if !question.items.isEmpty {
            VStack(alignment: .leading, spacing: metrics.space(12)) {
                ForEach(question.items, id: \.self) { line in
                    DirectorItemRow(line: line, isOn: line.number == (selectedLine ?? question.items.first?.number)) {
                        withAnimation(reduceMotion ? nil : MiniBoxTheme.Motion.fade) { selectedLine = line.number }
                    }
                }
            }
            if let number = selectedLine ?? question.items.first?.number, let line = question.items.first(where: { $0.number == number }) {
                DirectorSource(line: line)
            }
        }
        if question.kind == .happened, let table = script.table { DirectorTable(table: table) }
        if !question.note.isEmpty {
            VStack(alignment: .leading, spacing: metrics.space(8)) {
                Text("Nota da sua IA").font(metrics.font(.callout).weight(.semibold)).tracking(1.4).textCase(.uppercase)
                    .foregroundStyle(MiniBoxTheme.PlaceAccent.chat.color)
                Text(question.note).font(metrics.font(type.body + 1)).foregroundStyle(RadarGlass.primary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(metrics.space(20))
            .frame(maxWidth: .infinity, alignment: .leading)
            .overlay(RoundedRectangle(cornerRadius: metrics.corner(MiniBoxTheme.Radius.panel), style: .continuous)
                .strokeBorder(MiniBoxTheme.PlaceAccent.chat.color.opacity(0.35), lineWidth: 1))
        }
    }
}

// MARK: - Pieces

enum DirectorText {
    /// False when the caption says the same words as the answer, quotes and punctuation aside.
    static func addsToAnswer(caption: String, answer: String) -> Bool {
        func fold(_ text: String) -> String {
            text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
                .split(whereSeparator: { !$0.isLetter && !$0.isNumber }).joined(separator: " ")
        }
        let words = fold(caption)
        return !words.isEmpty && words != fold(answer)
    }

    /// Numbers with their unit in amber, so the eye lands on what changed.
    static func highlighted(_ text: String) -> AttributedString {
        var out = AttributedString(text)
        for range in TheaterDirectorScript.highlightRanges(in: text) {
            if let r = Range(range, in: out) { out[r].foregroundColor = RadarGlass.amber }
        }
        return out
    }

    /// The caption's first sentence carries the weight; the rest follows in regular.
    static func caption(_ text: String) -> AttributedString {
        let parts = TheaterDirectorScript.sentences(text)
        var out = AttributedString("“" + (parts.first ?? text))
        out.inlinePresentationIntent = .stronglyEmphasized
        let rest = parts.dropFirst().joined(separator: " ")
        out += AttributedString((rest.isEmpty ? "" : " " + rest) + "”")
        return out
    }
}

private struct DirectorButton: View {
    @Environment(\.miniboxScale) private var metrics
    let title: String
    var leading: String?
    var trailing: String?
    let primary: Bool
    let action: () -> Void

    var body: some View {
        let token = MiniBoxTheme.actionToken(for: .primaryMint)
        Button(action: action) {
            HStack(spacing: metrics.space(8)) {
                if let leading { Image(systemName: leading).font(metrics.iconFont(14, weight: .semibold)) }
                Text(title).font(metrics.font(17, weight: .semibold)).lineLimit(1)
                if let trailing { Image(systemName: trailing).font(metrics.iconFont(14, weight: .semibold)) }
            }
            .padding(.horizontal, metrics.space(15))
            .frame(minHeight: metrics.controlHeight(38))
            .foregroundStyle(primary ? token.foregroundColor : RadarGlass.primary)
            .background(RoundedRectangle(cornerRadius: metrics.corner(MiniBoxTheme.Radius.card), style: .continuous)
                .fill(primary ? token.backgroundColor : Color.white.opacity(0.07)))
            .overlay(RoundedRectangle(cornerRadius: metrics.corner(MiniBoxTheme.Radius.card), style: .continuous)
                .strokeBorder(primary ? .clear : Color.white.opacity(0.14), lineWidth: 1))
            .contentShape(Rectangle())
        }
        .buttonStyle(TheaterPressStyle())
        .fixedSize()
    }
}

/// Every press shows at once: the button sinks and dims while held.
struct TheaterPressStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.95 : 1)
            .brightness(configuration.isPressed ? -0.12 : 0)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.08), value: configuration.isPressed)
    }
}

private struct DirectorChip: View {
    @Environment(\.miniboxScale) private var metrics
    let deeper: TheaterDirectorScript.Deeper
    let isOpen: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(alignment: .firstTextBaseline, spacing: metrics.space(8)) {
                Text(deeper.title).font(metrics.font(17, weight: .medium)).foregroundStyle(RadarGlass.primary)
                Text(deeper.badge).font(metrics.font(.callout)).monospacedDigit().foregroundStyle(RadarGlass.tertiary)
            }
            .padding(.horizontal, metrics.space(16))
            .frame(minHeight: metrics.controlHeight(40))
            .background(RoundedRectangle(cornerRadius: metrics.corner(MiniBoxTheme.Radius.card), style: .continuous)
                .fill(isOpen ? RadarGlass.metric.opacity(0.14) : Color.white.opacity(0.05)))
            .overlay(RoundedRectangle(cornerRadius: metrics.corner(MiniBoxTheme.Radius.card), style: .continuous)
                .strokeBorder(isOpen ? RadarGlass.metric.opacity(0.6) : Color.white.opacity(0.14), lineWidth: 1))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .fixedSize()
        .accessibilityAddTraits(isOpen ? .isSelected : [])
    }
}

/// Wraps chips onto the next line instead of squeezing them.
private struct DirectorFlow: Layout {
    var spacing: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        arrange(subviews, width: proposal.width ?? .infinity).size
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for (frame, subview) in zip(arrange(subviews, width: bounds.width).frames, subviews) {
            subview.place(at: CGPoint(x: bounds.minX + frame.minX, y: bounds.minY + frame.minY), proposal: .init(frame.size))
        }
    }

    private func arrange(_ subviews: Subviews, width: CGFloat) -> (frames: [CGRect], size: CGSize) {
        var frames: [CGRect] = [], x: CGFloat = 0, y: CGFloat = 0, line: CGFloat = 0, widest: CGFloat = 0
        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if x > 0, x + size.width > width { x = 0; y += line + spacing; line = 0 }
            frames.append(CGRect(origin: CGPoint(x: x, y: y), size: size))
            x += size.width + spacing
            line = max(line, size.height)
            widest = max(widest, x - spacing)
        }
        return (frames, CGSize(width: min(widest, width), height: y + line))
    }
}

private struct DirectorCaption: View {
    @Environment(\.miniboxScale) private var metrics
    let text: String
    let size: CGFloat

    var body: some View {
        HStack(alignment: .center, spacing: metrics.space(16)) {
            Image(systemName: "waveform")
                .font(metrics.iconFont(24, weight: .semibold))
                .foregroundStyle(RadarGlass.metric)
                .accessibilityHidden(true)
            Text(DirectorText.caption(text))
                .font(metrics.font(size)).foregroundStyle(RadarGlass.primary)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, metrics.space(20)).padding(.vertical, metrics.space(16))
        .background(RoundedRectangle(cornerRadius: metrics.corner(MiniBoxTheme.Radius.panel), style: .continuous).fill(MiniBoxTheaterGlass.band))
        .overlay(RoundedRectangle(cornerRadius: metrics.corner(MiniBoxTheme.Radius.panel), style: .continuous)
            .strokeBorder(Color.white.opacity(0.08), lineWidth: 1))
        .accessibilityLabel("Legenda para ouvir: \(text)")
    }
}

/// Each measure as two bars on the same scale: before in coral, now in mint.
private struct DirectorBars: View {
    @Environment(\.miniboxScale) private var metrics
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let measures: [TheaterDirectorScript.Measure]
    @State private var grown = false

    var body: some View {
        VStack(alignment: .leading, spacing: metrics.space(10)) {
            Text("Antes e agora").font(metrics.font(.callout).weight(.semibold)).tracking(1.6).textCase(.uppercase)
                .foregroundStyle(RadarGlass.tertiary)
            ForEach(Array(measures.prefix(2).enumerated()), id: \.offset) { _, measure in
                let before = abs(TheaterDirectorScript.Measure.number(measure.before)?.value ?? 0)
                let after = abs(TheaterDirectorScript.Measure.number(measure.after)?.value ?? 0)
                let peak = max(before, after, 0.0001)
                VStack(alignment: .leading, spacing: metrics.space(5)) {
                    Text(measure.label).font(metrics.font(15, weight: .medium)).foregroundStyle(RadarGlass.secondary)
                    bar(value: before / peak, text: measure.before, color: MiniBoxTheme.PlaceAccent.radar.color.opacity(0.75), label: "antes")
                    bar(value: grown ? after / peak : before / peak, text: measure.after, color: RadarGlass.metric, label: "agora")
                }
            }
        }
        .padding(metrics.space(20))
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .background(RoundedRectangle(cornerRadius: metrics.corner(MiniBoxTheme.Radius.panel), style: .continuous).fill(MiniBoxTheaterGlass.band.opacity(0.6)))
        .overlay(RoundedRectangle(cornerRadius: metrics.corner(MiniBoxTheme.Radius.panel), style: .continuous)
            .strokeBorder(Color.white.opacity(0.1), lineWidth: 1))
        .onAppear {
            // The "now" bar starts at the old value and settles where it is today.
            if reduceMotion { grown = true } else { withAnimation(MiniBoxTheme.Motion.settle.delay(0.4)) { grown = true } }
        }
    }

    private func bar(value: Double, text: String, color: Color, label: String) -> some View {
        HStack(spacing: metrics.space(10)) {
            Text(label).font(metrics.font(.caption)).foregroundStyle(RadarGlass.tertiary).frame(width: metrics.space(44), alignment: .leading)
            GeometryReader { geo in
                Capsule().fill(color).frame(width: max(6, geo.size.width * value))
            }
            .frame(height: metrics.space(10))
            Text(text).font(metrics.font(15, weight: .semibold)).monospacedDigit().foregroundStyle(RadarGlass.primary)
                .frame(minWidth: metrics.space(64), alignment: .trailing)
        }
    }
}

/// The first measure, counting from its old value into place.
private struct DirectorCountCard: View {
    @Environment(\.miniboxScale) private var metrics
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let measures: [TheaterDirectorScript.Measure]
    let size: CGFloat
    @State private var shown: Double?

    var body: some View {
        let first = measures[0]
        let target = TheaterDirectorScript.Measure.number(first.after)
        VStack(alignment: .leading, spacing: metrics.space(8)) {
            Text(first.label).font(metrics.font(.callout).weight(.semibold)).tracking(1.6).textCase(.uppercase)
                .foregroundStyle(RadarGlass.tertiary)
            Text(display(shown ?? target?.value, unit: target?.unit ?? "", like: first.after))
                .font(metrics.font(size, weight: .bold)).monospacedDigit()
                .foregroundStyle(RadarGlass.primary)
                .contentTransition(.numericText(value: shown ?? 0))
                .lineLimit(1).minimumScaleFactor(0.5)
            HStack(spacing: metrics.space(6)) {
                Text("era").foregroundStyle(RadarGlass.secondary)
                Text(first.before).strikethrough(color: MiniBoxTheme.PlaceAccent.radar.color)
                    .foregroundStyle(MiniBoxTheme.PlaceAccent.radar.color)
                if let change = first.change { Text("· " + change).foregroundStyle(RadarGlass.secondary) }
            }
            .font(metrics.font(20))
            ForEach(Array(measures.dropFirst().prefix(1).enumerated()), id: \.offset) { _, other in
                HStack(spacing: metrics.space(6)) {
                    Text(other.label.lowercased()).foregroundStyle(RadarGlass.secondary)
                    Text(other.after).fontWeight(.bold).foregroundStyle(RadarGlass.primary)
                    Text("era " + other.before).foregroundStyle(RadarGlass.secondary)
                }
                .font(metrics.font(18)).lineLimit(1).minimumScaleFactor(0.8)
            }
        }
        .padding(metrics.space(22))
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .background(RoundedRectangle(cornerRadius: metrics.corner(MiniBoxTheme.Radius.panel), style: .continuous).fill(MiniBoxTheaterGlass.band.opacity(0.6)))
        .overlay(RoundedRectangle(cornerRadius: metrics.corner(MiniBoxTheme.Radius.panel), style: .continuous)
            .strokeBorder(Color.white.opacity(0.1), lineWidth: 1))
        .task(id: first.after) { await count(first) }
        .accessibilityElement(children: .combine)
    }

    /// 46 → 28 → 12 → 6: a few eased steps, never past the value.
    private func count(_ measure: TheaterDirectorScript.Measure) async {
        guard let from = TheaterDirectorScript.Measure.number(measure.before)?.value,
              let to = TheaterDirectorScript.Measure.number(measure.after)?.value else { return }
        guard !reduceMotion else { shown = to; return }
        shown = from
        try? await Task.sleep(for: .milliseconds(400))
        for fraction in [0.45, 0.85, 1.0] {
            guard !Task.isCancelled else { return }
            withAnimation(.easeOut(duration: 0.2)) { shown = from + (to - from) * fraction }
            try? await Task.sleep(for: .milliseconds(200))
        }
        shown = to
    }

    private func display(_ value: Double?, unit: String, like original: String) -> String {
        guard let value else { return original }
        let head = original.components(separatedBy: " ").first ?? ""
        let decimals = head.components(separatedBy: ",").dropFirst().first?.count ?? 0
        let number = decimals == 0 ? String(Int(value.rounded())) : String(format: "%.\(decimals)f", value).replacingOccurrences(of: ".", with: ",")
        return unit.isEmpty ? number : number + " " + unit
    }
}

private struct DirectorDeeperPanel: View {
    @Environment(\.miniboxScale) private var metrics
    let deeper: TheaterDirectorScript.Deeper
    let table: TheaterDirectorScript.Table?

    var body: some View {
        switch deeper.kind {
        case .table:
            if let table { DirectorTable(table: table) }
        case .source:
            if let line = deeper.lines.first { DirectorSource(line: line) }
        default:
            VStack(alignment: .leading, spacing: metrics.space(10)) {
                ForEach(deeper.lines, id: \.self) { line in
                    HStack(alignment: .firstTextBaseline, spacing: metrics.space(12)) {
                        Text(line.text).font(metrics.font(17)).foregroundStyle(line.isOpen ? RadarGlass.amber : RadarGlass.primary)
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        Text("linha \(line.number)").font(metrics.font(.callout)).monospacedDigit().foregroundStyle(RadarGlass.tertiary)
                    }
                }
            }
            .padding(metrics.space(20))
            .background(RoundedRectangle(cornerRadius: metrics.corner(MiniBoxTheme.Radius.panel), style: .continuous).fill(MiniBoxTheaterGlass.band))
        }
    }
}

/// A report table drawn as a table: header, rows, the "after" column in mint.
struct DirectorTable: View {
    @Environment(\.miniboxScale) private var metrics
    let table: TheaterDirectorScript.Table

    var body: some View {
        Grid(alignment: .leading, horizontalSpacing: metrics.space(24), verticalSpacing: metrics.space(12)) {
            GridRow {
                ForEach(Array(table.header.enumerated()), id: \.offset) { _, cell in
                    Text(cell).font(metrics.font(.callout).weight(.semibold)).tracking(1.2).textCase(.uppercase)
                        .foregroundStyle(RadarGlass.tertiary)
                }
            }
            Divider().overlay(Color.white.opacity(0.12)).gridCellUnsizedAxes(.horizontal)
            ForEach(Array(table.rows.enumerated()), id: \.offset) { _, row in
                GridRow {
                    ForEach(Array(row.enumerated()), id: \.offset) { column, cell in
                        Text(cell)
                            .font(metrics.font(17, weight: column == row.count - 1 ? .semibold : .regular)).monospacedDigit()
                            .foregroundStyle(column == 0 ? RadarGlass.primary : (column == row.count - 1 ? RadarGlass.metric : RadarGlass.secondary))
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
        }
        .padding(metrics.space(20))
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: metrics.corner(MiniBoxTheme.Radius.panel), style: .continuous).fill(MiniBoxTheaterGlass.band))
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Tabela: " + table.header.joined(separator: ", "))
    }
}

private struct DirectorSource: View {
    @Environment(\.miniboxScale) private var metrics
    let line: TheaterDirectorScript.Line

    var body: some View {
        VStack(alignment: .leading, spacing: metrics.space(8)) {
            Text("Fonte, palavra por palavra · linha \(line.number)")
                .font(metrics.font(.callout).weight(.semibold)).tracking(1.6).textCase(.uppercase)
                .foregroundStyle(RadarGlass.amber)
            Text("“" + line.text + "”").font(metrics.font(19)).foregroundStyle(RadarGlass.primary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, metrics.space(22)).padding(.vertical, metrics.space(16))
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: metrics.corner(MiniBoxTheme.Radius.panel), style: .continuous).fill(MiniBoxTheaterGlass.band))
        .overlay(alignment: .leading) {
            UnevenRoundedRectangle(topLeadingRadius: metrics.corner(MiniBoxTheme.Radius.panel), bottomLeadingRadius: metrics.corner(MiniBoxTheme.Radius.panel))
                .fill(RadarGlass.amber).frame(width: 3)
        }
        .transition(.opacity)
    }
}

private struct DirectorItemRow: View {
    @Environment(\.miniboxScale) private var metrics
    let line: TheaterDirectorScript.Line
    let isOn: Bool
    let action: () -> Void

    var body: some View {
        let parts = TheaterDirectorScript.sentences(line.text)
        let tint = line.isOpen ? RadarGlass.amber : RadarGlass.metric
        Button(action: action) {
            HStack(alignment: .center, spacing: metrics.space(18)) {
                Image(systemName: line.isOpen ? "exclamationmark" : "checkmark")
                    .font(metrics.iconFont(18, weight: .bold)).foregroundStyle(tint)
                    .frame(width: metrics.space(44), height: metrics.space(44))
                    .background(RoundedRectangle(cornerRadius: metrics.corner(MiniBoxTheme.Radius.card), style: .continuous).fill(tint.opacity(0.12)))
                    .overlay(RoundedRectangle(cornerRadius: metrics.corner(MiniBoxTheme.Radius.card), style: .continuous).strokeBorder(tint.opacity(0.4), lineWidth: 1))
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: metrics.space(4)) {
                    Text(parts.first ?? line.text).font(metrics.font(20, weight: .semibold)).foregroundStyle(RadarGlass.primary)
                        .fixedSize(horizontal: false, vertical: true)
                    if parts.count > 1 {
                        Text(parts.dropFirst().joined(separator: " ")).font(metrics.font(17)).foregroundStyle(RadarGlass.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                Text("linha \(line.number)").font(metrics.font(.callout)).monospacedDigit().foregroundStyle(RadarGlass.tertiary)
            }
            .padding(metrics.space(18))
            .background(RoundedRectangle(cornerRadius: metrics.corner(MiniBoxTheme.Radius.panel), style: .continuous)
                .fill(isOn ? Color.white.opacity(0.06) : Color.white.opacity(0.025)))
            .overlay(RoundedRectangle(cornerRadius: metrics.corner(MiniBoxTheme.Radius.panel), style: .continuous)
                .strokeBorder(isOn ? tint.opacity(0.5) : Color.white.opacity(0.1), lineWidth: 1))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(line.text + ", linha \(line.number)")
    }
}

private struct DirectorDecisionList: View {
    @Environment(\.miniboxScale) private var metrics
    let decisions: [TheaterDirectorScript.Decision]

    var body: some View {
        VStack(alignment: .leading, spacing: metrics.space(10)) {
            ForEach(decisions) { decision in
                HStack(alignment: .firstTextBaseline, spacing: metrics.space(12)) {
                    Text("\(decision.id + 1)").font(metrics.font(15, weight: .semibold)).monospacedDigit()
                        .foregroundStyle(MiniBoxTheme.PlaceAccent.radar.color)
                    Text(decision.question).font(metrics.font(20, weight: .medium)).foregroundStyle(RadarGlass.primary)
                    Text("linha \(decision.line)").font(metrics.font(.callout)).monospacedDigit().foregroundStyle(RadarGlass.tertiary)
                }
            }
            // Only a report that asks something has buttons below; "nothing asked" says nothing about them.
            if !decisions.isEmpty {
                Text("Os botões ficam fixos embaixo até você responder.")
                    .font(metrics.font(15)).foregroundStyle(RadarGlass.tertiary)
            }
        }
    }
}

private struct DirectorNext: View {
    @Environment(\.miniboxScale) private var metrics
    let question: TheaterDirectorScript.Question
    let number: Int
    let total: Int
    let onNext: (() -> Void)?

    var body: some View {
        HStack(alignment: .center, spacing: metrics.space(20)) {
            VStack(alignment: .leading, spacing: metrics.space(6)) {
                Text("A seguir · pergunta \(number) de \(total)").font(metrics.font(.callout).weight(.semibold)).tracking(1.6).textCase(.uppercase)
                    .foregroundStyle(RadarGlass.tertiary)
                Text(question.kind.prompt).font(metrics.font(19, weight: .semibold)).foregroundStyle(RadarGlass.primary)
                Text(question.gist).font(metrics.font(15)).foregroundStyle(RadarGlass.secondary).lineLimit(2)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if let onNext { DirectorButton(title: "Continuar", trailing: "arrow.right", primary: true, action: onNext) }
        }
        .padding(metrics.space(22))
        .overlay(RoundedRectangle(cornerRadius: metrics.corner(MiniBoxTheme.Radius.panel), style: .continuous)
            .strokeBorder(Color.white.opacity(0.16), style: StrokeStyle(lineWidth: 1, dash: [4, 4])))
    }
}

/// The cut card and "A seguir" folded to one line, pinned at the stage's bottom on a short window.
/// Each half is still a click: "Ver tudo" opens the whole report, "A seguir" goes to the next question.
private struct DirectorFoldedFooter: View {
    @Environment(\.miniboxScale) private var metrics
    let cut: TheaterDirectorScript.Cut?
    let next: TheaterDirectorScript.Question?
    let onSeeAll: () -> Void
    let onNext: (() -> Void)?

    var body: some View {
        VStack(spacing: 0) {
            Rectangle().fill(MiniBoxTheaterGlass.hairline).frame(height: 1)
            ViewThatFits(in: .horizontal) {
                line(namesNext: true)
                line(namesNext: false)
            }
            // The same left edge as the question above it.
            .padding(.horizontal, metrics.space(36))
            .padding(.vertical, metrics.space(10))
        }
    }

    private func line(namesNext: Bool) -> some View {
        HStack(spacing: metrics.space(14)) {
            if let cut { cutButton(cut) }
            Spacer(minLength: metrics.space(8))
            if let next, let onNext {
                DirectorButton(title: namesNext ? "A seguir: \(next.kind.prompt)" : "A seguir", trailing: "arrow.right",
                               primary: false, action: onNext)
                    .help("Pergunta seguinte: \(next.kind.prompt) (→)")
                    .accessibilityLabel("A seguir: \(next.kind.prompt)")
            }
        }
    }

    private func cutButton(_ cut: TheaterDirectorScript.Cut) -> some View {
        let violet = MiniBoxTheme.PlaceAccent.chat.color
        let title = cut.line
        return Button(action: onSeeAll) {
            HStack(spacing: metrics.space(8)) {
                Image(systemName: "scissors").font(metrics.iconFont(14, weight: .semibold)).foregroundStyle(violet)
                Text(title).font(metrics.font(16, weight: .semibold)).foregroundStyle(violet)
                    .lineLimit(1).truncationMode(.tail)
                Text("Ver tudo →").font(metrics.font(16, weight: .semibold)).foregroundStyle(RadarGlass.metric)
                    .lineLimit(1).fixedSize()
            }
            .frame(minHeight: metrics.controlHeight(38))
            .contentShape(Rectangle())
            .miniBoxFocusRing(cornerRadius: metrics.corner(MiniBoxTheme.Radius.small))
        }
        .buttonStyle(.plain)
        .help(cut.reasons.isEmpty ? "Ver o relatório inteiro" : cut.reasons + " Ver o relatório inteiro.")
        .accessibilityLabel(title + ". Ver o relatório inteiro")
    }
}

/// What the private AI left out, and one quiet suggestion: the question the reader would send the agent first.
private struct DirectorCutCard: View {
    @Environment(\.miniboxScale) private var metrics
    let cut: TheaterDirectorScript.Cut
    let sendState: TheaterSendState
    /// The click waits in its undo window: the buttons give their place to "Enviando… Desfazer".
    var waiting: TickerPendingChoice?
    /// False when the stage folded its cards to one line: the line says what was cut, this card keeps the suggestion.
    var showsSummary = true
    var onUndo: () -> Void = {}
    let onSeeAll: () -> Void
    let onAsk: (() -> Void)?
    let onDismiss: () -> Void

    var body: some View {
        let violet = MiniBoxTheme.PlaceAccent.chat.color
        VStack(alignment: .leading, spacing: metrics.space(12)) {
            if showsSummary { summary(violet) }
            if let onAsk, !cut.firstQuestion.isEmpty {
                if let waiting {
                    TickerUndoChoiceBar(choice: waiting, large: true, onUndo: onUndo)
                        .transition(.opacity)
                } else {
                    suggestion(onAsk)
                    if sendState != .idle { TheaterSendLine(state: sendState, idle: "") }
                }
            }
        }
        .padding(metrics.space(18))
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: metrics.corner(MiniBoxTheme.Radius.floating), style: .continuous).fill(MiniBoxTheaterGlass.card))
        .overlay(RoundedRectangle(cornerRadius: metrics.corner(MiniBoxTheme.Radius.floating), style: .continuous)
            .strokeBorder(violet.opacity(0.35), lineWidth: 1))
    }

    @ViewBuilder private func summary(_ violet: Color) -> some View {
            Text(cut.line)
                .font(metrics.font(.callout).weight(.bold)).tracking(1.6).textCase(.uppercase)
                .foregroundStyle(violet)
            (Text(cut.reasons + " ").foregroundStyle(RadarGlass.secondary)
                + Text("Ver tudo →").foregroundStyle(RadarGlass.metric).fontWeight(.semibold))
                .font(metrics.font(16))
                .fixedSize(horizontal: false, vertical: true)
                .onTapGesture(perform: onSeeAll)
                .accessibilityAddTraits(.isButton)
                .accessibilityAction(named: "Ver o relatório inteiro", onSeeAll)
    }

    /// One line, one click: "Perguntar ao agente: “…”" sends exactly the quoted question. The ✕ hides it.
    private func suggestion(_ onAsk: @escaping () -> Void) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: metrics.space(8)) {
            Button(action: onAsk) {
                Text("\(Text(TheaterDirectorScript.Cut.askLabel + ":").foregroundStyle(RadarGlass.metric).fontWeight(.semibold)) “\(cut.firstQuestion)”")
                    .foregroundStyle(RadarGlass.primary)
                    .font(metrics.font(16))
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                    .contentShape(Rectangle())
                    .miniBoxFocusRing(cornerRadius: metrics.corner(MiniBoxTheme.Radius.small))
            }
            .buttonStyle(.plain)
            .disabled(sendState == .sending)
            .accessibilityLabel(TheaterDirectorScript.Cut.askLabel + ": " + cut.firstQuestion)
            .accessibilityHint("Envia só esta pergunta ao agente. Dá 4 segundos para desfazer.")
            Spacer(minLength: 0)
            Button(action: onDismiss) {
                Image(systemName: "xmark")
                    .font(metrics.font(12, weight: .semibold))
                    .foregroundStyle(RadarGlass.secondary)
                    .frame(width: metrics.space(24), height: metrics.space(24))
                    .contentShape(Rectangle())
                    .miniBoxFocusRing(cornerRadius: metrics.corner(MiniBoxTheme.Radius.small))
            }
            .buttonStyle(.plain)
            .miniBoxIconLabel(name: "Esconder sugestão")
        }
    }
}

// MARK: - The decision dock

/// The report's own questions, pinned under the stage until the user answers.
/// A button writes the answer into the reply; sending stays one explicit click in the dock below.
struct TickerTheaterDecisionDock: View {
    @Environment(\.miniboxScale) private var metrics
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let decisions: [TheaterDirectorScript.Decision]
    let sender: String
    let canSend: Bool
    @Binding var chosen: [Int: String]
    var sendState: TheaterSendState = .idle
    let onSend: (String) -> Void

    var body: some View {
        let coral = MiniBoxTheme.PlaceAccent.radar.color
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .center, spacing: metrics.space(14)) {
                title.fixedSize()
                ForEach(decisions) { decision in
                    Rectangle().fill(coral.opacity(0.3)).frame(width: 1, height: metrics.space(44))
                    row(decision).fixedSize()
                }
                Spacer(minLength: 0)
                sendButton
            }
            // The title on one line, the decisions side by side with their questions on two lines:
            // about half the height of one row per decision.
            VStack(alignment: .leading, spacing: metrics.space(8)) {
                titleLine
                HStack(alignment: .center, spacing: metrics.space(14)) {
                    ForEach(decisions) { decision in
                        if decision.id != decisions.first?.id {
                            Rectangle().fill(coral.opacity(0.3)).frame(width: 1, height: metrics.space(44))
                        }
                        row(decision, questionWidth: metrics.space(250)).fixedSize()
                    }
                    Spacer(minLength: 0)
                    sendButton
                }
            }
            VStack(alignment: .leading, spacing: metrics.space(12)) {
                title
                ForEach(decisions) { decision in row(decision) }
                sendButton
            }
        }
        .padding(.horizontal, metrics.space(20))
        .padding(.vertical, metrics.space(12))
        .frame(maxWidth: .infinity, alignment: .leading)
        // A solid band first, then the coral tint: at Vidro the desktop never shows behind "Precisa de você".
        .background {
            let shape = RoundedRectangle(cornerRadius: metrics.corner(MiniBoxTheme.Radius.floating), style: .continuous)
            shape.fill(MiniBoxTheaterGlass.band)
                .overlay(shape.fill(LinearGradient(colors: [coral.opacity(TheaterDockTint.coral), .clear],
                                                   startPoint: .topLeading, endPoint: .bottomTrailing)))
        }
        .overlay(RoundedRectangle(cornerRadius: metrics.corner(MiniBoxTheme.Radius.floating), style: .continuous)
            .strokeBorder(coral.opacity(0.55), lineWidth: 1))
        .animation(reduceMotion ? nil : MiniBoxTheme.Motion.pop, value: chosen)
    }

    private var title: some View {
        VStack(alignment: .leading, spacing: metrics.space(3)) {
            Text("Precisa de você · \(decisions.count)")
                .font(metrics.font(16, weight: .semibold)).foregroundStyle(MiniBoxTheme.PlaceAccent.radar.color)
            TheaterSendLine(state: sendState, idle: caption)
        }
    }

    private var titleLine: some View {
        HStack(alignment: .firstTextBaseline, spacing: metrics.space(10)) {
            Text("Precisa de você · \(decisions.count)")
                .font(metrics.font(16, weight: .semibold)).foregroundStyle(MiniBoxTheme.PlaceAccent.radar.color)
            TheaterSendLine(state: sendState, idle: caption)
        }
    }

    private var caption: String {
        TheaterDecisionReply.caption(count: decisions.count, chosen: chosen.count, canSend: canSend, sender: sender)
    }

    /// The send lives in the dock itself, next to the choices. Nothing waits in a hidden field.
    @ViewBuilder private var sendButton: some View {
        // Shown once something is chosen: a dimmed send reads as broken.
        if canSend, !chosen.isEmpty {
            let sending = sendState == .sending
            DecisionOption(title: sending ? "Enviando…" : "Enviar a \(sender)", primary: true,
                           picked: false, dimmed: false, isSend: true) {
                onSend(TheaterDecisionReply.text(decisions: decisions, chosen: chosen))
            }
            .disabled(sending)
            .accessibilityLabel("Enviar as escolhas a \(sender)")
        }
    }

    private func row(_ decision: TheaterDirectorScript.Decision, questionWidth: CGFloat? = nil) -> some View {
        HStack(spacing: metrics.space(12)) {
            Text("\(decision.id + 1)").font(metrics.font(15, weight: .semibold)).monospacedDigit()
                .foregroundStyle(MiniBoxTheme.PlaceAccent.radar.color)
                .frame(width: metrics.space(28), height: metrics.space(28))
                .background(Circle().fill(MiniBoxTheme.PlaceAccent.radar.color.opacity(0.14)))
            Text(decision.question).font(metrics.font(17, weight: .medium)).foregroundStyle(RadarGlass.primary)
                .lineLimit(questionWidth == nil ? nil : 2)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: questionWidth, alignment: .leading)
            ForEach(Array(decision.options.enumerated()), id: \.offset) { offset, option in
                let picked = chosen[decision.id] == option
                DecisionOption(title: option, primary: offset == 0, picked: picked,
                               dimmed: chosen[decision.id] != nil && !picked) {
                    var next = chosen
                    next[decision.id] = picked ? nil : option
                    chosen = next
                }
                .disabled(!canSend)
            }
        }
    }
}

private struct DecisionOption: View {
    @Environment(\.miniboxScale) private var metrics
    let title: String
    let primary: Bool
    let picked: Bool
    let dimmed: Bool
    /// The dock's send button. Choices are filled only once picked, so nothing looks chosen before a press.
    var isSend = false
    let action: () -> Void

    var body: some View {
        let token = MiniBoxTheme.actionToken(for: .primaryMint)
        let solid = picked || isSend
        Button(action: action) {
            HStack(spacing: metrics.space(6)) {
                if picked { Image(systemName: "checkmark").font(metrics.iconFont(13, weight: .bold)) }
                Text(title).font(metrics.font(16, weight: .semibold)).lineLimit(1)
            }
            .padding(.horizontal, metrics.space(14))
            .frame(minHeight: metrics.controlHeight(38))
            .foregroundStyle(solid ? token.foregroundColor : RadarGlass.primary)
            .background(RoundedRectangle(cornerRadius: metrics.corner(MiniBoxTheme.Radius.card), style: .continuous)
                .fill(solid ? token.backgroundColor : Color.white.opacity(0.06)))
            .overlay(RoundedRectangle(cornerRadius: metrics.corner(MiniBoxTheme.Radius.card), style: .continuous)
                .strokeBorder(solid ? .clear : Color.white.opacity(0.16), lineWidth: 1))
            .opacity(dimmed ? 0.55 : 1)
            .contentShape(Rectangle())
        }
        .buttonStyle(TheaterPressStyle())
        .fixedSize()
        .accessibilityAddTraits(picked ? .isSelected : [])
    }
}

/// How much coral tints the decision dock, over its solid band. The contrast tests read it.
enum TheaterDockTint {
    static let coral = 0.14
}


// MARK: - Sending from the stage

/// What happened to the last answer the user sent from the Theater stage.
enum TheaterSendState: Equatable {
    case idle, sending
    case failed(String)
}

/// The words a stage button sends, and what the dock says before anything is sent.
enum TheaterDecisionReply {
    static func text(decisions: [TheaterDirectorScript.Decision], chosen: [Int: String]) -> String {
        decisions.compactMap { d in chosen[d.id].map { "\(d.id + 1). \(d.question) \($0)" } }.joined(separator: "\n")
    }

    /// The suggested question goes out as written: no button name in front of it.
    static func firstQuestion(_ question: String) -> String {
        question.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func caption(count: Int, chosen: Int, canSend: Bool, sender: String) -> String {
        if !canSend { return "\(sender) não recebe respostas pelo Radar" }
        if chosen == 0 { return "escolha uma opção; o botão Enviar aparece aqui" }
        return chosen == count ? "pronto para enviar a \(sender)" : "\(chosen) de \(count) escolhidas"
    }
}

/// One line under stage buttons: the hint, "Enviando…", or a failure in red with what to do.
struct TheaterSendLine: View {
    @Environment(\.miniboxScale) private var metrics
    let state: TheaterSendState
    let idle: String

    var body: some View {
        switch state {
        case .idle:
            Text(idle).font(metrics.font(13)).foregroundStyle(RadarGlass.secondary)
        case .sending:
            Label("Enviando…", systemImage: "paperplane.fill")
                .font(metrics.font(13, weight: .semibold)).foregroundStyle(RadarGlass.amber)
        case .failed(let reason):
            Label("Não foi salvo. " + reason, systemImage: "exclamationmark.triangle.fill")
                .font(metrics.font(13, weight: .semibold)).foregroundStyle(TickerTheme.breaking)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

extension TheaterDirectorScript.Cut {
    /// "Na tela: 1 de 1 trecho", never "1 de 1 trechos".
    var line: String {
        let unit = total == 1 ? "trecho" : "trechos"
        return byAI ? "Sua IA cortou \(total - shown) de \(total) \(unit)" : "Na tela: \(shown) de \(total) \(unit)"
    }
}
