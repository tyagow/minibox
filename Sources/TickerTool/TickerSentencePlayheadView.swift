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
    @State private var hovered: Int?
    @State private var cursorPushed = false
    @State private var hover = SentenceProofHover()
    @FocusState private var focused: Bool
    let segments: [SentencePlayheadSegment]
    let highlightedProof: SentenceProofAnchor?
    var onHoverProof: ((SentenceProofAnchor?) -> Void)? = nil

    private func preview(_ index: Int?) {
        hovered = index
        if let onHoverProof { hover.move(to: index.map { segments[$0].proof }, emit: onHoverProof) }
    }

    private func setCursor(_ active: Bool) {
        guard active != cursorPushed else { return }
        cursorPushed = active
        if active { NSCursor.resizeLeftRight.push() } else { NSCursor.pop() }
    }

    var body: some View {
        if !segments.isEmpty { playhead }
    }

    private var playhead: some View {
        let count = segments.count
        let displayed = min(hovered ?? selected, count - 1)
        let highlighted = hovered != nil || highlightedProof == segments[displayed].proof
        return VStack(alignment: .leading, spacing: metrics.space(4)) {
            HStack {
                Text("\(displayed + 1) / \(count)").monospacedDigit().fixedSize()
                GeometryReader { proxy in
                    let step = min(proxy.size.width / CGFloat(count), metrics.space(18))
                    let width = min(metrics.space(6), step * 0.6)
                    let index: (CGFloat) -> Int = { x in min(count - 1, max(0, Int(x / max(0.01, step)))) }
                    Canvas { context, size in
                        for i in segments.indices {
                            let height = metrics.space(i == displayed ? 16 : 7)
                            let rect = CGRect(x: (CGFloat(i) + 0.5) * step - width / 2,
                                              y: (size.height - height) / 2, width: width, height: height)
                            context.fill(Path(roundedRect: rect, cornerRadius: width / 2),
                                         with: .color(i == displayed ? TickerTheme.radar : MiniBoxTheme.Obsidian.muted))
                        }
                    }
                    .frame(width: step * CGFloat(count), alignment: .leading)
                    .contentShape(Rectangle())
                    .help("Arraste ou use ← → para ler frase a frase")
                    .onHover { setCursor($0) }
                    .gesture(DragGesture(minimumDistance: 0).onChanged { value in
                        focused = true
                        selected = index(value.location.x)
                        if hovered != nil { preview(selected) }
                    })
                    .onContinuousHover { phase in
                        switch phase {
                        case .active(let point): preview(index(point.x))
                        case .ended: preview(nil)
                        }
                    }
                }
                .frame(height: metrics.controlHeight(28))
                .focusable().focused($focused)
                .onKeyPress(.leftArrow) { selected = max(0, displayed - 1); preview(nil); return .handled }
                .onKeyPress(.rightArrow) { selected = min(count - 1, displayed + 1); preview(nil); return .handled }
                .accessibilityLabel("Frase \(displayed + 1) de \(count)")
            }
            Text(verbatim: MiniBoxPlainText.line(segments[displayed].sentence))
                .textSelection(.enabled)
                .padding(.vertical, metrics.space(6))
                .background {
                    if highlighted {
                        RoundedRectangle(cornerRadius: metrics.corner(MiniBoxTheme.Radius.control))
                            .fill(TickerTheme.radar.opacity(0.15))
                            .padding(.horizontal, -metrics.space(6))
                    }
                }
        }
        .font(metrics.font(.callout))
        .onChange(of: segments) { _, _ in
            selected = 0
            preview(nil)
        }
        .onDisappear {
            preview(nil)
            setCursor(false)
        }
    }
}
