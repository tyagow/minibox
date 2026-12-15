import SwiftUI
import UIKit

// A · Manchete: the open card on the iPhone reads like the Mac "Diretor".
// One headline, the numbers that prove it, then up to three questions (O que mudou? · Qual o risco? · E depois?)
// paged by swiping up. Decision buttons and tools live in the reader's fixed bottom band, not here.

extension MobileCardReading {
    struct Question: Identifiable, Equatable {
        let id: Int
        let title: String
        let answer: String
    }

    /// The questions the card can answer, in reading order. "O que mudou?" prefers the one-line summary.
    var questions: [Question] {
        func row(_ label: String) -> String? { rows.first { $0.label == label }?.value }
        var pairs: [(String, String)] = []
        if let changed = summary.isEmpty ? row("Mudou") : summary { pairs.append(("O que mudou?", changed)) }
        if let risk = row("Risco") { pairs.append(("Qual o risco?", risk)) }
        if let next = row("Próximo passo") { pairs.append(("E depois?", next)) }
        return pairs.enumerated().map { Question(id: $0.offset, title: $0.element.0, answer: $0.element.1) }
    }

    /// "212/212" → (212, 212). Only a real part of a whole draws a ring.
    static func ratio(_ value: String) -> (done: Int, total: Int)? {
        let parts = value.split(separator: "/").map { $0.trimmingCharacters(in: .whitespaces) }
        guard parts.count == 2, let done = Int(parts[0]), let total = Int(parts[1]),
              total > 0, (0...total).contains(done) else { return nil }
        return (done, total)
    }

    /// Number phrases worth tinting: "212 de 212", "38", "1 clique", "820 ms", "40%".
    static func numberPhrases(in text: String) -> [Range<String.Index>] {
        let unit = #"(?:\s?(?:%|ms|s|min|h|dias?|horas?|cliques?|pessoas|testes|GB|MB|KB|x))?"#
        let number = #"\d+(?:[.,:]\d+)*"#
        let pattern = number + #"(?:\s?(?:/|de)\s?"# + number + ")?" + unit + #"(?![\p{L}\d])"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return [] }
        let range = NSRange(text.startIndex..., in: text)
        return regex.matches(in: text, range: range).compactMap { Range($0.range, in: text) }
    }

    static func highlighted(_ text: String) -> AttributedString {
        var output = AttributedString(text)
        for range in numberPhrases(in: text) {
            guard let lower = AttributedString.Index(range.lowerBound, within: output),
                  let upper = AttributedString.Index(range.upperBound, within: output) else { continue }
            output[lower..<upper].foregroundColor = Veto.mint
        }
        return output
    }
}

struct MobileHeadlineView: View {
    let card: MobileRadarCard
    var readAll: (() -> Void)?
    @Environment(MobileRadarStore.self) private var store
    @Environment(\.dynamicTypeSize) private var type
    @ScaledMetric(relativeTo: .largeTitle) private var headlineSize = 34

    var body: some View {
        let reading = MobileCardReading(card: card, evidence: store.evidence[card.id])
        VStack(alignment: .leading, spacing: 16) {
            header
            Text(reading.headline)
                .font(.system(size: headlineSize, weight: .heavy))
                .tracking(-0.5)
                .lineLimit(type.isAccessibilitySize ? nil : 4)
                .minimumScaleFactor(0.7)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
            if let warning = reading.warning {
                Text(warning).font(.subheadline.bold()).foregroundStyle(Veto.amber)
            }
            if !reading.metrics.isEmpty {
                MobileHeroNumbers(metrics: reading.metrics)
            }
            if !reading.questions.isEmpty {
                MobileQuestionPager(questions: reading.questions)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var header: some View {
        let chipFirst = HStack(spacing: 8) { chip; MobileSourceLine(card: card) }
        return HStack(spacing: 6) {
            ViewThatFits(in: .horizontal) {
                chipFirst
                VStack(alignment: .leading, spacing: 6) { chip; MobileSourceLine(card: card) }
            }
            Spacer(minLength: 0)
            if let readAll {
                Button(action: readAll) {
                    Text("Ler tudo").font(.footnote.weight(.semibold)).foregroundStyle(Veto.mint)
                        .frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
                }
                .fixedSize()
            }
        }
        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
    }

    @ViewBuilder private var chip: some View {
        let question = card.question(at: .now)
        if question == .answerable || question == .expired || question == .noOptions {
            let live = question == .answerable
            Label(live ? "Precisa de você" : question == .expired ? "Expirou" : "Sem opções",
                  systemImage: live ? "hand.raised.fill" : question == .expired ? "clock.badge.xmark" : "checklist.unchecked")
                .font(.footnote.weight(.bold))
                .foregroundStyle(live ? Veto.coral : Veto.mist)
                .padding(.horizontal, 11).padding(.vertical, 5)
                .background((live ? Veto.coral : Veto.mist).opacity(0.16), in: Capsule())
                .fixedSize()
        }
    }
}

// MARK: - Numbers

/// The proof in numbers: a ring when the first number is a part of a whole, glass tiles for the rest.
struct MobileHeroNumbers: View {
    let metrics: [MobileCardReading.Fact]
    @Environment(\.dynamicTypeSize) private var type
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ScaledMetric(relativeTo: .title) private var ringSize = 148
    @State private var progress: Double = 0

    var body: some View {
        let ratio = metrics.first.flatMap { MobileCardReading.ratio($0.value) }
        let tiles = ratio == nil ? metrics : Array(metrics.dropFirst())
        let layout = type.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 12))
                                               : AnyLayout(HStackLayout(alignment: .center, spacing: 14))
        layout {
            if let ratio, let first = metrics.first {
                ring(ratio, label: first.label)
            }
            if !tiles.isEmpty {
                let stacked = ratio != nil || tiles.count == 1
                let inner = stacked ? AnyLayout(VStackLayout(spacing: 10)) : AnyLayout(HStackLayout(spacing: 10))
                inner {
                    ForEach(tiles) { tile($0, large: ratio == nil && tiles.count == 1) }
                }
            }
        }
        .onAppear {
            guard progress == 0 else { return }
            if reduceMotion { progress = 1 } else {
                withAnimation(.easeOut(duration: 0.9).delay(0.15)) { progress = 1 }
            }
        }
    }

    private func ring(_ ratio: (done: Int, total: Int), label: String) -> some View {
        let fraction = Double(ratio.done) / Double(ratio.total)
        return ZStack {
            Circle().stroke(.white.opacity(0.10), lineWidth: 14)
            Circle().trim(from: 0, to: fraction * progress)
                .stroke(Veto.mint, style: StrokeStyle(lineWidth: 14, lineCap: .round))
                .rotationEffect(.degrees(-90))
            VStack(spacing: 0) {
                MobileCountingRatio(done: Double(ratio.done) * progress, total: ratio.total)
                    .font(.system(size: 28, weight: .heavy).monospacedDigit())
                    .foregroundStyle(Veto.mint)
                    .lineLimit(1).minimumScaleFactor(0.6)
                Text(label.lowercased()).font(.footnote.weight(.semibold)).foregroundStyle(Veto.mist)
            }
            .padding(18)
        }
        .frame(width: ringSize, height: ringSize)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(label): \(ratio.done) de \(ratio.total)")
    }

    private func tile(_ fact: MobileCardReading.Fact, large: Bool) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(fact.value)
                .font(.system(size: large ? 34 : 25, weight: .heavy).monospacedDigit())
                .foregroundStyle(Veto.mint).lineLimit(1).minimumScaleFactor(0.6)
            Text(fact.label).font(.footnote.weight(.medium)).foregroundStyle(Veto.mist).lineLimit(2)
        }
        .padding(.horizontal, 14).padding(.vertical, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .vetoGlass(radius: Veto.Radius.lg)
        .accessibilityElement(children: .combine)
    }
}

/// "148/212" counting up to "212/212" while the ring fills.
private struct MobileCountingRatio: View, @preconcurrency Animatable {
    var done: Double
    let total: Int
    var animatableData: Double {
        get { done }
        set { done = newValue }
    }

    var body: some View { Text(verbatim: "\(Int(done.rounded()))/\(total)") }
}

// MARK: - Questions

/// "Pergunta 1 de 3": one question at a time, swipe up for the next. Large text shows them all, stacked.
struct MobileQuestionPager: View {
    let questions: [MobileCardReading.Question]
    @Environment(\.dynamicTypeSize) private var type
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ScaledMetric(relativeTo: .title2) private var pageHeight = 152
    @State private var current = 0
    /// +1 when the last move went to a later question: the next card comes up from below, otherwise from above.
    @State private var forward = true

    var body: some View {
        if type.isAccessibilitySize {
            VStack(spacing: 10) { ForEach(questions) { card($0) } }
        } else {
            pager
        }
    }

    private var index: Int { min(max(current, 0), questions.count - 1) }

    private var pager: some View {
        VStack(alignment: .leading, spacing: 10) {
            if questions.count > 1 {
                HStack(spacing: 6) {
                    Text("Pergunta \(index + 1) de \(questions.count)")
                        .font(.caption.weight(.semibold)).tracking(0.7).textCase(.uppercase)
                        .foregroundStyle(Veto.mist)
                    Spacer(minLength: 0)
                    ForEach(questions) { question in
                        Capsule().fill(question.id == index ? Veto.ink : Veto.ink.opacity(0.3))
                            .frame(width: question.id == index ? 22 : 8, height: 5)
                    }
                }
            }
            ZStack {
                card(questions[index])
                    .id(index)
                    .transition(reduceMotion ? .opacity : .push(from: forward ? .bottom : .top))
            }
            .frame(height: pageHeight)
            .clipShape(RoundedRectangle(cornerRadius: Veto.Radius.card, style: .continuous))
            // One question at a time, no inner scroll: a vertical flick on the card moves it, a sideways swipe
            // still pages between cards, and the page's own scroll waits until the flick fails.
            .overlay { if questions.count > 1 { MobileFlickSurface { move($0) } } }
            if questions.count > 1 {
                Button(action: advance) {
                    Text(hint).font(.caption.weight(.medium)).foregroundStyle(Veto.mist)
                        .frame(maxWidth: .infinity, minHeight: 32).contentShape(Rectangle())
                }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(questions.count > 1 ? "Pergunta \(index + 1) de \(questions.count): \(questions[index].title)"
                                                : questions[index].title)
        .accessibilityValue(questions[index].answer)
        .accessibilityHint(questions.count > 1 ? "Deslize para cima ou para baixo com um dedo para mudar de pergunta" : "")
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: move(1)
            case .decrement: move(-1)
            @unknown default: break
            }
        }
    }

    private var hint: String {
        let rest = questions.dropFirst(index + 1).map(\.title)
        return rest.isEmpty ? "Deslize para baixo para voltar" : "Deslize para cima: " + rest.joined(separator: " · ")
    }

    /// The hint walks forward and wraps to the first question at the end.
    private func advance() { go(index + 1 < questions.count ? index + 1 : 0) }

    private func move(_ delta: Int) { go(index + delta) }

    private func go(_ target: Int) {
        let next = min(max(target, 0), questions.count - 1)
        guard next != index else { return }
        forward = next > index
        withAnimation(reduceMotion ? nil : Veto.Motion.settle) { current = next }
    }

    private func card(_ question: MobileCardReading.Question) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(question.title).font(.subheadline.weight(.bold)).foregroundStyle(Veto.mist)
            Text(MobileCardReading.highlighted(question.answer))
                .font(.title2.weight(.semibold))
                .lineSpacing(2)
                .lineLimit(type.isAccessibilitySize ? nil : 4)
                .minimumScaleFactor(0.7)
                .fixedSize(horizontal: false, vertical: type.isAccessibilitySize)
        }
        .padding(.horizontal, 18).padding(.vertical, 16)
        .frame(maxWidth: .infinity, maxHeight: type.isAccessibilitySize ? nil : .infinity, alignment: .topLeading)
        .vetoGlass()
    }
}

// MARK: - Vertical flick

/// A clear UIKit layer over the question card that owns vertical flicks.
/// - It only begins when the finger moves more up or down than sideways, so the reader's sideways paging
///   (an ancestor scroll view) keeps every horizontal swipe.
/// - The page's vertical scroll waits for it to fail, so a flick on the card never scrolls the page instead.
private struct MobileFlickSurface: UIViewRepresentable {
    /// +1 = flicked up (next question), -1 = flicked down (previous).
    let onFlick: (Int) -> Void

    func makeUIView(context: Context) -> UIView {
        let view = UIView()
        view.backgroundColor = .clear
        let pan = UIPanGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.pan(_:)))
        pan.delegate = context.coordinator
        view.addGestureRecognizer(pan)
        return view
    }

    func updateUIView(_ view: UIView, context: Context) { context.coordinator.onFlick = onFlick }

    func makeCoordinator() -> Coordinator { Coordinator(onFlick: onFlick) }

    @MainActor final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        var onFlick: (Int) -> Void

        init(onFlick: @escaping (Int) -> Void) { self.onFlick = onFlick }

        @objc func pan(_ pan: UIPanGestureRecognizer) {
            guard pan.state == .ended else { return }
            let travel = pan.translation(in: pan.view).y + pan.velocity(in: pan.view).y * 0.15
            if travel < -40 { onFlick(1) } else if travel > 40 { onFlick(-1) }
        }

        func gestureRecognizerShouldBegin(_ recognizer: UIGestureRecognizer) -> Bool {
            guard let pan = recognizer as? UIPanGestureRecognizer else { return false }
            // Direction from the speed; when a stalled frame reads no speed, from the distance moved.
            let velocity = pan.velocity(in: pan.view)
            let direction = abs(velocity.x) + abs(velocity.y) > 1 ? velocity : pan.translation(in: pan.view)
            return abs(direction.y) > abs(direction.x)
        }

        /// Vertical scroll views around the card (the page) wait for the flick to fail.
        func gestureRecognizer(_ recognizer: UIGestureRecognizer,
                               shouldBeRequiredToFailBy other: UIGestureRecognizer) -> Bool {
            guard let scroll = other.view as? UIScrollView, other === scroll.panGestureRecognizer else { return false }
            return scroll.contentSize.width <= scroll.bounds.width + 1
        }
    }
}
