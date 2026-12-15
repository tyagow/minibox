import SwiftUI

// The score, decision and steps blocks of the visual canvas. They enter once with motion when they appear,
// then stay still. Every word comes from the source line; a click shows that line.

private typealias P = MiniBoxVisualCanvasPalette

// MARK: - Intro motion

private struct CanvasIntroOverrideKey: EnvironmentKey { static let defaultValue: Double? = nil }

// MARK: - Answering from the Decisão lens

/// The answers a card accepts, so the Decisão lens can send one. Without it the lens only shows what a report says.
public struct VisualCanvasAnswer: Sendable {
    public struct Choice: Sendable, Equatable {
        public let id: String
        public let label: String
        public init(id: String, label: String) { self.id = id; self.label = label }
    }

    public let choices: [Choice]
    public let choose: @MainActor @Sendable (String) -> Void

    public init(choices: [Choice], choose: @escaping @MainActor @Sendable (String) -> Void) {
        self.choices = choices
        self.choose = choose
    }

    /// Option name → choice id, only when every option matches a different choice. A label matches when it is the
    /// name or holds it as whole words, ignoring case and accents ("Escolher sqlite" matches "SQLite").
    public static func match(options: [String], choices: [Choice]) -> [String: String]? {
        guard !options.isEmpty, !choices.isEmpty else { return nil }
        var used = Set<String>()
        var result: [String: String] = [:]
        for option in options {
            let name = words(option)
            guard !name.isEmpty else { return nil }
            let found = choices.filter { choice in
                guard !used.contains(choice.id) else { return false }
                let label = words(choice.label)
                guard label.count >= name.count else { return false }
                return (0...(label.count - name.count)).contains { Array(label[$0..<($0 + name.count)]) == name }
            }
            guard found.count == 1, let choice = found.first else { return nil }
            used.insert(choice.id)
            result[option] = choice.id
        }
        return result
    }

    private static func words(_ text: String) -> [String] {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
            .split { !$0.isLetter && !$0.isNumber }.map(String.init)
    }
}

/// How the Decisão lens behaves for one card.
enum ChoiceLensMode: Equatable {
    /// A report: the options are text, with nothing to click.
    case readOnly
    /// Every option is one of the card's answers: clicking the option sends it.
    case options([String: String])
    /// The card asks, but its answers are not the options: its own buttons sit under the lens.
    case buttons

    static func resolve(_ spec: ChoiceSpec, answer: VisualCanvasAnswer?) -> ChoiceLensMode {
        guard let answer, !answer.choices.isEmpty else { return .readOnly }
        if let map = VisualCanvasAnswer.match(options: spec.options.map(\.name), choices: answer.choices) { return .options(map) }
        return .buttons
    }
}

private struct CanvasAnswerKey: EnvironmentKey { static let defaultValue: VisualCanvasAnswer? = nil }

public extension EnvironmentValues {
    /// The answers of the card the canvas belongs to; nil for a report, which only informs.
    var miniboxCanvasAnswer: VisualCanvasAnswer? {
        get { self[CanvasAnswerKey.self] }
        set { self[CanvasAnswerKey.self] = newValue }
    }
}

extension EnvironmentValues {
    /// Draws the intro at a fixed point, 0...1, instead of playing it. Used to export frames of the motion.
    var miniboxCanvasIntroOverride: Double? {
        get { self[CanvasIntroOverrideKey.self] }
        set { self[CanvasIntroOverrideKey.self] = newValue }
    }
}

enum CanvasIntroCurve {
    static func ease(_ x: Double) -> Double { let c = min(max(x, 0), 1); return 1 - pow(1 - c, 3) }
    /// A soft spring: overshoots a little, then settles.
    static func spring(_ x: Double) -> Double { let c = min(max(x, 0), 1); return 1 - exp(-6 * c) * cos(8 * c) }
    /// Progress of a part that starts at `start` and lasts `length`, both on the 0...1 intro.
    static func part(_ t: Double, _ start: Double, _ length: Double) -> Double { ease((t - start) / length) }
    static func pop(_ t: Double, _ start: Double, _ length: Double) -> Double { spring((t - start) / length) }
}

private struct CanvasIntroFrame<Content: View>: View, @preconcurrency Animatable {
    var phase: Double
    let content: (Double) -> Content
    var animatableData: Double {
        get { phase }
        set { phase = newValue }
    }
    var body: some View { content(phase) }
}

/// Plays `content` from 0 to 1 once on appear. Reduce Motion shows the end at once.
struct CanvasIntro<Content: View>: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.miniboxCanvasIntroOverride) private var override
    @State private var phase: Double = 0
    let duration: Double
    @ViewBuilder let content: (Double) -> Content

    var body: some View {
        CanvasIntroFrame(phase: override ?? (reduceMotion ? 1 : phase), content: content)
            .onAppear {
                guard override == nil, !reduceMotion, phase == 0 else { return }
                withAnimation(.linear(duration: duration)) { phase = 1 }
            }
    }
}

/// A number that counts up as the intro plays.
private struct CountUpText: View, @preconcurrency Animatable {
    var value: Double
    var animatableData: Double {
        get { value }
        set { value = newValue }
    }
    var body: some View { Text("\(Int(value.rounded()))") }
}

// MARK: - Shared rows

private struct StoryToneStyle {
    let ink: Color
    let symbol: String

    init(_ tone: SourcePhrase.Tone) {
        switch tone {
        case .positive: ink = P.emerald.color; symbol = "checkmark.circle.fill"
        case .negative: ink = P.coral.color; symbol = "exclamationmark.triangle.fill"
        case .neutral: ink = P.muted.color; symbol = "circle.fill"
        }
    }
}

/// "PRÓXIMO  subir o timeout para 15 s" — the one line that says what happens next.
private struct StoryLeadBar: View {
    @Environment(\.miniboxScale) private var metrics
    let label: String
    let phrase: SourcePhrase
    let ctx: CanvasBlockContext
    let progress: Double
    /// False in a report's Decisão lens: plain text, nothing that looks clickable.
    var interactive = true

    var body: some View {
        if interactive {
            Button { ctx.select(phrase.span) } label: { bar }
                .buttonStyle(.plain)
                .miniBoxIconLabel(name: "Mostrar esta frase no texto")
                .onHover { ctx.hover(phrase.span, $0) }
                .opacity(progress)
                .offset(y: 10 * (1 - progress))
                .accessibilityLabel("\(label.capitalized): \(phrase.text)")
        } else {
            bar
                .opacity(progress)
                .offset(y: 10 * (1 - progress))
                .accessibilityElement(children: .combine)
        }
    }

    private var bar: some View {
        let isOn = interactive && ctx.selected == phrase.span
        return HStack(alignment: .firstTextBaseline, spacing: metrics.space(10)) {
                Text(label)
                    .font(metrics.font(.micro).weight(.heavy)).tracking(1.2)
                    .foregroundStyle(ctx.accent)
                    .fixedSize()
                Text(MiniBoxPlainText.line(phrase.text))
                    .font(metrics.font(.headline).weight(.medium))
                    .foregroundStyle(P.ink.color)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                if interactive {
                    Image(systemName: "arrow.right")
                        .font(metrics.font(.caption).weight(.bold))
                        .foregroundStyle(ctx.accent)
                        .offset(x: -6 * (1 - progress))
                }
            }
            .padding(.horizontal, metrics.space(14))
            .padding(.vertical, metrics.space(10))
            .background(RoundedRectangle(cornerRadius: MiniBoxTheme.radiusMD, style: .continuous).fill(ctx.accent.opacity(interactive ? 0.10 : 0.06)))
            .overlay(RoundedRectangle(cornerRadius: MiniBoxTheme.radiusMD, style: .continuous)
                .strokeBorder(ctx.accent.opacity(isOn ? 0.9 : interactive ? 0.32 : 0.16), lineWidth: isOn ? 1.5 : 1))
            .contentShape(Rectangle())
    }
}

// MARK: - Score ring

struct ScoreRingBlock: View {
    @Environment(\.miniboxScale) private var metrics
    let spec: ScoreRingSpec
    let ctx: CanvasBlockContext

    var body: some View {
        CanvasIntro(duration: 1.8) { t in
            let stacked = ctx.width > 0 && ctx.width < 440 * metrics.text
            VStack(alignment: .leading, spacing: metrics.space(16)) {
                if stacked {
                    VStack(alignment: .leading, spacing: metrics.space(14)) { ring(t); facts(t) }
                } else {
                    HStack(alignment: .center, spacing: metrics.space(24)) { ring(t); facts(t) }
                }
                if let next = spec.next {
                    StoryLeadBar(label: "PRÓXIMO", phrase: next, ctx: ctx, progress: CanvasIntroCurve.part(t, 0.72, 0.2))
                }
            }
        }
    }

    private func ring(_ t: Double) -> some View {
        let size = 128 * metrics.text
        let line = 11 * metrics.text
        let fill = CanvasIntroCurve.part(t, 0.06, 0.5)
        let rest = CanvasIntroCurve.part(t, 0.52, 0.16)
        let gap = spec.ratio < 1 && spec.ratio > 0 ? 0.008 : 0
        let isOn = ctx.selected == spec.span
        return Button { ctx.select(spec.span) } label: {
            VStack(spacing: metrics.space(8)) {
                ZStack {
                    Circle().stroke(P.inset.color, lineWidth: line)
                    Circle().trim(from: 0, to: spec.ratio * fill)
                        .stroke(P.emerald.color, style: StrokeStyle(lineWidth: line, lineCap: .butt))
                        .rotationEffect(.degrees(-90))
                        .shadow(color: P.emerald.color.opacity(0.35 * fill), radius: 8)
                    if spec.ratio < 1 {
                        Circle().trim(from: spec.ratio + gap, to: spec.ratio + gap + (1 - spec.ratio - gap * 2) * rest)
                            .stroke(P.coral.color, style: StrokeStyle(lineWidth: line, lineCap: .butt))
                            .rotationEffect(.degrees(-90))
                    }
                    VStack(spacing: 0) {
                        CountUpText(value: spec.part * fill)
                            .font(metrics.font(40, weight: .bold, design: .rounded)).monospacedDigit()
                            .foregroundStyle(P.ink.color)
                        Text(spec.token.replacingOccurrences(of: "^\\d+\\s+", with: "", options: .regularExpression))
                            .font(metrics.font(.callout).weight(.medium)).monospacedDigit()
                            .foregroundStyle(P.muted.color)
                    }
                }
                .frame(width: size, height: size)
                .overlay(Circle().strokeBorder(isOn ? ctx.accent : .clear, lineWidth: 1.5).padding(-line))
                if !spec.subject.isEmpty {
                    Text(spec.subject)
                        .font(metrics.font(.callout).weight(.medium))
                        .foregroundStyle(P.muted.color)
                        .multilineTextAlignment(.center)
                        .lineLimit(2)
                        .frame(maxWidth: size + metrics.space(24))
                        .opacity(CanvasIntroCurve.part(t, 0.3, 0.2))
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { ctx.hover(spec.span, $0) }
        .scaleEffect(0.86 + 0.14 * CanvasIntroCurve.pop(t, 0, 0.36))
        .opacity(CanvasIntroCurve.part(t, 0, 0.12))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(spec.token) \(spec.subject)")
    }

    private func facts(_ t: Double) -> some View {
        VStack(alignment: .leading, spacing: metrics.space(8)) {
            ForEach(Array(spec.facts.enumerated()), id: \.offset) { i, fact in
                let start = 0.3 + Double(i) * 0.09
                let p = CanvasIntroCurve.part(t, start, 0.16)
                let style = StoryToneStyle(fact.tone)
                let isOn = ctx.selected == fact.span
                Button { ctx.select(fact.span) } label: {
                    HStack(alignment: .firstTextBaseline, spacing: metrics.space(10)) {
                        Image(systemName: style.symbol)
                            .font(metrics.font(fact.tone == .neutral ? 6 : 13))
                            .foregroundStyle(style.ink)
                            .scaleEffect(CanvasIntroCurve.pop(t, start + 0.04, 0.24))
                        Text(MiniBoxPlainText.line(fact.text))
                            .font(metrics.font(.headline))
                            .foregroundStyle(P.ink.color)
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .padding(.horizontal, metrics.space(12))
                    .padding(.vertical, metrics.space(9))
                    .background(RoundedRectangle(cornerRadius: MiniBoxTheme.radiusMD, style: .continuous).fill(P.inset.color))
                    .overlay(RoundedRectangle(cornerRadius: MiniBoxTheme.radiusMD, style: .continuous)
                        .strokeBorder(isOn ? ctx.accent : P.hairline, lineWidth: isOn ? 1.5 : 1))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .onHover { ctx.hover(fact.span, $0) }
                .opacity(p)
                .offset(x: 18 * (1 - p))
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

// MARK: - Choice cards

struct ChoiceCardsBlock: View {
    @Environment(\.miniboxScale) private var metrics
    @Environment(\.miniboxCanvasAnswer) private var answer
    @State private var hovered: String?
    let spec: ChoiceSpec
    let ctx: CanvasBlockContext

    var body: some View {
        let mode = ChoiceLensMode.resolve(spec, answer: answer)
        CanvasIntro(duration: 1.8) { t in
            let stacked = ctx.width > 0 && ctx.width < 420 * metrics.text
            VStack(alignment: .leading, spacing: metrics.space(16)) {
                if stacked {
                    VStack(spacing: metrics.space(12)) { cards(t, mode) }
                } else {
                    HStack(alignment: .top, spacing: metrics.space(14)) { cards(t, mode) }
                }
                if let rationale = spec.rationale {
                    StoryLeadBar(label: mode == .readOnly ? "O RELATÓRIO RECOMENDA" : "RECOMENDAÇÃO", phrase: rationale, ctx: ctx,
                                 progress: CanvasIntroCurve.part(t, 0.74, 0.2), interactive: mode != .readOnly)
                }
                if mode == .buttons, let answer { answerButtons(answer).opacity(CanvasIntroCurve.part(t, 0.8, 0.2)) }
            }
        }
    }

    @ViewBuilder private func cards(_ t: Double, _ mode: ChoiceLensMode) -> some View {
        ForEach(Array(spec.options.enumerated()), id: \.offset) { i, option in
            card(option, index: i, t: t, mode: mode)
        }
    }

    /// The card's own answers, as text buttons, when its options are not the report's.
    private func answerButtons(_ answer: VisualCanvasAnswer) -> some View {
        VStack(alignment: .leading, spacing: metrics.space(8)) {
            Text("O card pede uma resposta").font(metrics.font(.callout).weight(.semibold)).foregroundStyle(P.ink.color)
            CanvasFlowLayout(spacing: metrics.space(8), lineSpacing: metrics.space(8)) {
                ForEach(Array(answer.choices.enumerated()), id: \.offset) { i, choice in
                    if i == 0 {
                        Button(choice.label) { answer.choose(choice.id) }.buttonStyle(.miniBoxPrimary)
                    } else {
                        Button(choice.label) { answer.choose(choice.id) }.buttonStyle(.miniBoxSecondary)
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func card(_ option: ChoiceSpec.Option, index: Int, t: Double, mode: ChoiceLensMode) -> some View {
        let enter = CanvasIntroCurve.part(t, 0.04 + Double(index) * 0.1, 0.18)
        let isPick = spec.recommended == option.name
        let decided = spec.recommended != nil
        let settle = CanvasIntroCurve.part(t, 0.42, 0.2)
        let pick = isPick ? CanvasIntroCurve.pop(t, 0.42, 0.4) : 0
        let placed = { (view: AnyView) in
            view
                .scaleEffect(isPick ? 1 + 0.02 * pick : decided ? 1 - 0.02 * settle : 1)
                .opacity(enter)
                .offset(y: 16 * (1 - enter))
        }
        if case .options(let map) = mode, let id = map[option.name], let answer {
            placed(AnyView(
                Button { answer.choose(id) } label: { face(option, t: t, index: index, sendLabel: "Escolher \(option.name)") }
                    .buttonStyle(.plain)
                    .onHover { hovered = $0 ? option.name : (hovered == option.name ? nil : hovered) }
                    .miniBoxIconLabel(name: "Envia \(option.name) como a sua resposta")
                    .accessibilityLabel("Escolher \(option.name)")
            ))
        } else {
            placed(AnyView(
                face(option, t: t, index: index, sendLabel: nil)
                    .accessibilityElement(children: .combine)
            ))
        }
    }

    private func face(_ option: ChoiceSpec.Option, t: Double, index: Int, sendLabel: String?) -> some View {
        let isPick = spec.recommended == option.name
        let decided = spec.recommended != nil
        let pick = isPick ? CanvasIntroCurve.pop(t, 0.42, 0.4) : 0
        let positive = MiniBoxTheme.actionToken(for: .positive)
        let primary = MiniBoxTheme.actionToken(for: .primary)
        let isHover = sendLabel != nil && hovered == option.name
        let tag = sendLabel == nil ? (!decided ? "OPÇÃO" : isPick ? "O RELATÓRIO RECOMENDA" : "ALTERNATIVA")
            : (!decided ? "OPÇÃO" : isPick ? "RECOMENDADO" : "ALTERNATIVA")
        return VStack(alignment: .leading, spacing: metrics.space(10)) {
            HStack(alignment: .center) {
                Text(tag)
                    .font(metrics.font(.micro).weight(.heavy)).tracking(1.2)
                    .foregroundStyle(isPick ? P.emerald.color : P.muted.color)
                Spacer(minLength: metrics.space(6))
                if isPick {
                    Image(systemName: "checkmark.seal.fill")
                        .font(metrics.font(20, weight: .semibold))
                        .foregroundStyle(P.emerald.color)
                        .scaleEffect(max(0, pick))
                        .rotationEffect(.degrees(-24 * (1 - min(pick, 1))))
                        .accessibilityHidden(true)
                }
            }
            Text(option.name)
                .font(metrics.font(24, weight: .bold))
                .foregroundStyle(decided && !isPick ? P.muted.color : P.ink.color)
                .lineLimit(1).minimumScaleFactor(0.7)
            VStack(alignment: .leading, spacing: metrics.space(6)) {
                ForEach(Array(option.facts.enumerated()), id: \.offset) { j, fact in
                    HStack(alignment: .firstTextBaseline, spacing: metrics.space(8)) {
                        Circle().fill(isPick ? P.emerald.color : P.muted.color)
                            .frame(width: metrics.space(5), height: metrics.space(5))
                        Text(fact)
                            .font(metrics.font(.headline).weight(.medium))
                            .foregroundStyle(isPick ? P.ink.color : P.muted.color)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .opacity(CanvasIntroCurve.part(t, 0.16 + Double(index) * 0.1 + Double(j) * 0.06, 0.14))
                }
            }
            if let sendLabel {
                Text(sendLabel)
                    .font(metrics.font(.callout).weight(.semibold))
                    .foregroundStyle(isPick ? primary.foregroundColor : P.ink.color)
                    .lineLimit(1).minimumScaleFactor(0.8)
                    .frame(maxWidth: .infinity)
                    .frame(minHeight: metrics.controlHeight(30))
                    .background(RoundedRectangle(cornerRadius: MiniBoxTheme.radiusMD, style: .continuous)
                        .fill(isPick ? primary.backgroundColor : P.card.color))
                    .overlay(RoundedRectangle(cornerRadius: MiniBoxTheme.radiusMD, style: .continuous)
                        .strokeBorder(isPick ? primary.borderColor : P.hairline, lineWidth: 1))
                    .padding(.top, metrics.space(4))
            }
        }
        .padding(metrics.space(16))
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .background(RoundedRectangle(cornerRadius: MiniBoxTheme.radiusLG, style: .continuous)
            .fill(isPick ? positive.backgroundColor.opacity(min(pick, 1)) : .clear)
            .background(RoundedRectangle(cornerRadius: MiniBoxTheme.radiusLG, style: .continuous).fill(P.inset.color)))
        .overlay(RoundedRectangle(cornerRadius: MiniBoxTheme.radiusLG, style: .continuous)
            .strokeBorder(isHover ? ctx.accent : isPick ? P.emerald.color.opacity(0.85 * min(pick, 1)) : P.hairline,
                          lineWidth: isHover || isPick ? 1.5 : 1))
        .shadow(color: P.emerald.color.opacity(isPick ? 0.22 * min(pick, 1) : 0), radius: 14)
        .contentShape(Rectangle())
    }
}

// MARK: - Step track

struct StepTrackBlock: View {
    @Environment(\.miniboxScale) private var metrics
    let spec: StepTrackSpec
    let ctx: CanvasBlockContext

    var body: some View {
        CanvasIntro(duration: 1.9) { t in
            let n = CGFloat(max(spec.steps.count, 1))
            if ctx.width > 0, ctx.width / n < 104 * metrics.text {
                vertical(t)
            } else {
                horizontal(t)
            }
        }
    }

    /// Display only: a step cut from the middle of a sentence starts with a capital. The source text is unchanged.
    static func sentenceCase(_ text: String) -> String {
        guard let first = text.first, first.isLowercase else { return text }
        return first.uppercased() + text.dropFirst()
    }

    private func reach(_ i: Int) -> Double {
        spec.steps.count <= 1 ? 0 : Double(i) / Double(spec.steps.count - 1)
    }

    private var draw: (Double) -> Double { { CanvasIntroCurve.part($0, 0.08, 0.66) } }

    private func node(_ i: Int, t: Double) -> some View {
        let size = 34 * metrics.text
        let on = draw(t) >= reach(i) - 0.001
        let pop = CanvasIntroCurve.pop(t, 0.08 + 0.66 * reach(i) - 0.04, 0.26)
        let isOn = ctx.selected == spec.steps[i].span
        return ZStack {
            Circle().fill(P.card.color)
            Circle().fill(ctx.accent.opacity(on ? 0.18 : 0.04))
            Circle().strokeBorder(isOn ? P.ink.color : ctx.accent.opacity(on ? 1 : 0.28), lineWidth: on ? 2 : 1.5)
            Text("\(i + 1)")
                .font(metrics.font(15, weight: .bold, design: .rounded)).monospacedDigit()
                .foregroundStyle(on ? P.ink.color : P.muted.color)
        }
        .frame(width: size, height: size)
        .scaleEffect(0.7 + 0.3 * pop)
    }

    /// One step: its number and its words, as one button that shows the source line.
    private func step(_ i: Int, t: Double, vertical: Bool, labelWidth: CGFloat? = nil) -> some View {
        let on = draw(t) >= reach(i) - 0.001
        let layout = vertical ? AnyLayout(HStackLayout(alignment: .center, spacing: metrics.space(12)))
            : AnyLayout(VStackLayout(spacing: metrics.space(10)))
        return Button { ctx.select(spec.steps[i].span) } label: {
            layout {
                node(i, t: t)
                Text(Self.sentenceCase(MiniBoxPlainText.line(spec.steps[i].text)))
                    .font(metrics.font(.headline).weight(.medium))
                    .foregroundStyle(on ? P.ink.color : P.muted.color)
                    .multilineTextAlignment(vertical ? .leading : .center)
                    .lineLimit(vertical ? nil : 4)
                    .fixedSize(horizontal: false, vertical: vertical)
                    .frame(width: labelWidth)
                    .frame(maxWidth: vertical ? .infinity : nil, alignment: .leading)
                    .opacity(CanvasIntroCurve.part(t, 0.08 + 0.66 * reach(i), 0.14))
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { ctx.hover(spec.steps[i].span, $0) }
        .accessibilityLabel("Passo \(i + 1): \(spec.steps[i].text)")
    }

    private func horizontal(_ t: Double) -> some View {
        let n = spec.steps.count
        let size = 34 * metrics.text
        return GeometryReader { g in
            let slot = g.size.width / CGFloat(max(n, 1))
            let x0 = slot / 2, x1 = g.size.width - slot / 2
            ZStack(alignment: .topLeading) {
                Capsule().fill(P.inset.color).frame(width: max(0, x1 - x0), height: 3).offset(x: x0, y: size / 2 - 1.5)
                Capsule().fill(LinearGradient(colors: [ctx.accent.opacity(0.55), ctx.accent], startPoint: .leading, endPoint: .trailing))
                    .frame(width: max(0, (x1 - x0) * draw(t)), height: 3).offset(x: x0, y: size / 2 - 1.5)
                ForEach(0..<n, id: \.self) { i in
                    step(i, t: t, vertical: false, labelWidth: slot - metrics.space(10))
                    .frame(width: slot)
                    .offset(x: slot * CGFloat(i))
                }
            }
        }
        .frame(height: size + metrics.space(10) + 4 * 18 * metrics.text)
    }

    private func vertical(_ t: Double) -> some View {
        let size = 34 * metrics.text
        return VStack(alignment: .leading, spacing: metrics.space(10)) {
            ForEach(0..<spec.steps.count, id: \.self) { i in
                step(i, t: t, vertical: true)
            }
        }
        .background(alignment: .topLeading) {
            GeometryReader { g in
                Capsule().fill(ctx.accent)
                    .frame(width: 3, height: max(0, (g.size.height - size) * draw(t)))
                    .offset(x: size / 2 - 1.5, y: size / 2)
            }
        }
    }
}
