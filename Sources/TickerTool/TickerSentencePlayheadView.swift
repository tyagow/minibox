import MiniBoxCore
import SwiftUI

struct SentenceProofAnchor: Equatable, Sendable {
    enum Field: Sendable { case title, summary, details, fullContent }
    let field: Field
    let range: NSRange // UTF-16 in the original field, including any leading whitespace.
    let quote: String
}

struct SentencePlayheadSegment: Equatable, Sendable {
    let sentence: String
    let proof: SentenceProofAnchor
}

enum SentencePlayheadExtractor {
    static func extract(title: String, summary: String?, details: String?, fullContent: String?) -> [SentencePlayheadSegment] {
        // Prefer sender evidence over generated summaries. Never infer a match from similar words.
        let fields: [(SentenceProofAnchor.Field, String?)] = [
            (.fullContent, fullContent), (.details, details), (.summary, summary), (.title, title)
        ]
        var result: [SentencePlayheadSegment] = []
        for (field, raw) in fields {
            guard let raw, !raw.isEmpty else { continue }
            if field == .details, fullContent?.contains(raw) == true { continue }
            if !result.isEmpty && (field == .summary || field == .title) { break }
            for line in raw.split(whereSeparator: \.isNewline) {
                raw.enumerateSubstrings(in: line.startIndex..<line.endIndex, options: .bySentences) { _, range, _, _ in
                    let text = raw[range].trimmingCharacters(in: .whitespacesAndNewlines)
                    guard text.contains(where: { $0.isLetter || $0.isNumber }),
                          let literal = raw.range(of: text, options: .literal, range: range) else { return }
                    let proof = SentenceProofAnchor(field: field, range: NSRange(literal, in: raw), quote: text)
                    result.append(.init(sentence: text, proof: proof))
                }
            }
        }
        return result
    }
}

@MainActor
final class SentenceProofHover {
    private(set) var task: Task<Void, Never>?
    private var target: SentenceProofAnchor?

    func move(to anchor: SentenceProofAnchor?, emit: @escaping (SentenceProofAnchor?) -> Void) {
        guard anchor != target else { return }
        task?.cancel()
        target = anchor
        emit(nil)
        guard let anchor else { return }
        task = Task {
            do { try await Task.sleep(for: .milliseconds(180)) } catch { return }
            guard !Task.isCancelled else { return }
            emit(anchor)
        }
    }
}

struct TickerSentencePlayheadView: View {
    @Environment(\.miniboxScale) private var metrics
    @State private var selected = 0
    @State private var hover = SentenceProofHover()
    @FocusState private var focused: Bool
    let segments: [SentencePlayheadSegment]
    let highlightedProof: SentenceProofAnchor?
    let onHoverProof: (SentenceProofAnchor?) -> Void

    var body: some View {
        let count = segments.count
        VStack(alignment: .leading, spacing: metrics.space(4)) {
            HStack {
                Text("\(selected + 1) / \(count)").monospacedDigit().fixedSize()
                GeometryReader { proxy in
                    let step = proxy.size.width / CGFloat(count)
                    let index: (CGFloat) -> Int = { x in min(count - 1, max(0, Int(x / max(0.01, step)))) }
                    Canvas { context, size in
                        for i in segments.indices {
                            let height: CGFloat = i == selected ? 16 : 7
                            let rect = CGRect(x: (CGFloat(i) + 0.5) * step - min(3, step * 0.3),
                                              y: (size.height - height) / 2, width: min(6, step * 0.6), height: height)
                            context.fill(Path(roundedRect: rect, cornerRadius: 3),
                                         with: .color(i == selected ? TickerTheme.radar : MiniBoxTheme.Obsidian.muted))
                        }
                    }
                    .contentShape(Rectangle())
                    .gesture(DragGesture(minimumDistance: 0).onChanged { value in
                        focused = true
                        selected = index(value.location.x)
                    })
                    .onContinuousHover { phase in
                        switch phase {
                        case .active(let point): hover.move(to: segments[index(point.x)].proof, emit: onHoverProof)
                        case .ended: hover.move(to: nil, emit: onHoverProof)
                        }
                    }
                }
                .frame(height: metrics.controlHeight(28))
                .focusable().focused($focused)
                .onKeyPress(.leftArrow) { selected = max(0, selected - 1); return .handled }
                .onKeyPress(.rightArrow) { selected = min(count - 1, selected + 1); return .handled }
                .accessibilityLabel("Frase \(selected + 1) de \(count)")
            }
            Text(verbatim: highlightedProof?.quote ?? segments[selected].sentence)
                .textSelection(.enabled)
                .padding(metrics.space(6))
                .background(highlightedProof == nil ? Color.clear : TickerTheme.radar.opacity(0.15),
                            in: RoundedRectangle(cornerRadius: metrics.corner(7)))
        }
        .font(metrics.font(.callout))
        .onDisappear { hover.move(to: nil, emit: onHoverProof) }
    }
}
