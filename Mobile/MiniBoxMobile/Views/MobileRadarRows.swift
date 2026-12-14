import SwiftUI

/// Only promote explicitly labeled facts. The proof sheet always retains the verbatim body.
struct MobileCardReading {
    struct Fact: Identifiable {
        var id: String { label }
        let label: String
        let value: String
        let symbol: String
    }

    let headline: String
    var summary = ""
    var metrics: [Fact] = []
    var rows: [Fact] = []
    var warning: String?

    /// Only a bounded excerpt is parsed in the list. Keep the signed source intact.
    static func lines(_ source: String, report: Bool = false) -> [String] {
        var fence: String?
        var lines: [String] = []
        var section: String?
        for raw in source.prefix(4096).split(whereSeparator: \.isNewline) {
            var line = raw.trimmingCharacters(in: .whitespaces)
            if let marker = fence {
                if line.hasPrefix(marker) { fence = nil }
                continue
            }
            if line.hasPrefix("```") || line.hasPrefix("~~~") {
                fence = String(line.prefix(3))
                continue
            }
            guard !line.hasPrefix("|"), !line.hasPrefix("---") else { continue }
            if report, line.hasPrefix("#") {
                let heading = line.drop(while: { $0 == "#" || $0 == " " }).lowercased()
                switch heading {
                case "o que mudou", "mudanças": section = "Mudou"
                case "riscos", "risco": section = "Risco"
                case "próximos passos", "próximo passo": section = "Próximo passo"
                default: section = nil
                }
                continue
            }
            line = line.replacingOccurrences(of: #"^(?:#{1,6}|>|[-*+•]|\d+[.)])\s+"#, with: "", options: .regularExpression)
            if let parsed = try? AttributedString(markdown: line, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)) {
                line = String(parsed.characters)
            }
            line = line.replacingOccurrences(of: #"(?i)^(summary|resumo|tl;dr|título)(?:\s*:\s*|$)"#, with: "", options: .regularExpression)
            if !line.isEmpty {
                if let section { line = section + ": " + line }
                section = nil
                lines.append(line)
            }
        }
        return lines
    }

    init(card: MobileRadarCard, evidence: MobileEvidence? = nil) {
        let title = Self.lines(card.title)
        headline = title.first ?? card.source
        let details = Self.lines(card.summary ?? card.decisionSheet?.summary ?? "", report: true)
        let body = evidence.map { Self.lines($0.body, report: true) } ?? []
        let facts = [("Mudou", "point.3.connected.trianglepath.dotted"), ("Risco", "bolt"), ("Próximo passo", "scope")]
        let preview = details.isEmpty ? Array(title.dropFirst()) + body : details
        for line in preview where line != headline {
            let pieces = line.components(separatedBy: " · ")
            let values = pieces.compactMap { part -> Fact? in
                let pair = part.components(separatedBy: ": ")
                guard pair.count == 2, pair[0].count <= 16, pair[1].count <= 14,
                      pair[1].contains(where: \.isNumber) else { return nil }
                return Fact(label: pair[0], value: pair[1], symbol: "")
            }
            if line.hasPrefix("Falta: ") {
                warning = line
            } else if values.count == pieces.count {
                metrics += values.prefix(3 - metrics.count)
            } else if summary.isEmpty, !facts.contains(where: { line.hasPrefix($0.0 + ": ") }) {
                summary = line.count > 140 ? String(line.prefix(139)) + "…" : line
            }
        }
        for (label, symbol) in facts {
            let prefix = label + ": "
            if let line = (body + details).first(where: { $0.hasPrefix(prefix) }) {
                rows.append(Fact(label: label, value: String(line.dropFirst(prefix.count)), symbol: symbol))
            }
        }
    }
}

struct MobileMetricStrip: View {
    let facts: [MobileCardReading.Fact]
    var compact = false
    @Environment(\.displayScale) private var scale
    @Environment(\.dynamicTypeSize) private var type

    var body: some View {
        let layout = type.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading))
                                               : AnyLayout(HStackLayout(spacing: 0))
        layout {
            ForEach(facts.indices, id: \.self) { index in
                if index > 0 && !type.isAccessibilitySize {
                    Rectangle().fill(.white.opacity(0.4)).frame(width: 1 / scale, height: compact ? 23 : 36)
                        .padding(.trailing, compact ? 9 : 16)
                }
                VStack(alignment: .leading, spacing: 0) {
                    Text(facts[index].value)
                        .font(compact ? .footnote.bold() : .title3.bold())
                        .foregroundStyle(Dusk.mint)
                    Text(facts[index].label)
                        .font(compact ? .caption2 : .subheadline)
                        .foregroundStyle(Dusk.muted)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityElement(children: .combine)
            }
        }
    }
}

struct MobileDecisionRow: View {
    let card: MobileRadarCard
    let open: () -> Void
    let review: (MobileRadarAction?) -> Void
    @Environment(\.dynamicTypeSize) private var type

    var body: some View {
        let reading = MobileCardReading(card: card)
        let stack = type >= .xxLarge || card.actions.contains { $0.label.count > 12 }
        let layout = stack ? AnyLayout(VStackLayout()) : AnyLayout(HStackLayout(spacing: 7))
        layout {
            Button(action: open) {
                HStack(alignment: .top, spacing: 7) {
                    Circle().fill(Dusk.amber).frame(width: 6, height: 6).padding(.top, 6)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(reading.headline).font(.subheadline.weight(.semibold)).lineLimit(type.isAccessibilitySize ? nil : 2)
                        if !reading.summary.isEmpty {
                            Text(reading.summary).lineLimit(type.isAccessibilitySize ? nil : 3).font(.caption).foregroundStyle(Dusk.secondary)
                        }
                        if let warning = reading.warning {
                            Text(warning).font(.caption.bold()).foregroundStyle(Dusk.gold)
                        }
                        if !reading.metrics.isEmpty {
                            MobileMetricStrip(facts: reading.metrics, compact: true).padding(.vertical, 1)
                        }
                        MobileSourceLine(card: card, compact: true)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .multilineTextAlignment(.leading)
                }
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityValue(card.isRead == false ? "Nova" : "")
            if card.isAnswerable(at: .now) {
                MobileReviewButtons(card: card, compact: true, review: review)
                    .frame(width: stack ? nil : 92)
            }
        }
        .padding(.leading, 14).padding(.trailing, 9).padding(.vertical, 8)
        .duskGlass(radius: 18, urgent: true)
    }
}

struct MobileSourceLine: View {
    let card: MobileRadarCard
    var compact = false

    var body: some View {
        HStack(spacing: compact ? 4 : 9) {
            if !compact { Circle().fill(Dusk.amber).frame(width: 7, height: 7) }
            Text("\(card.source) · \(MobileStatusLine.age(from: card.updatedAt, now: .now))").lineLimit(2)
                .foregroundStyle(Dusk.muted)
            if card.isRead == false {
                Text(compact ? "· nova" : "nova")
                    .accessibilityHidden(compact)
                    .fontWeight(.semibold).foregroundStyle(Dusk.gold)
                    .padding(.horizontal, compact ? 0 : 9).padding(.vertical, compact ? 0 : 3)
                    .background(Dusk.navy.opacity(compact ? 0 : 0.32), in: Capsule())
            }
        }
        .font(compact ? .caption2 : .footnote)
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
    }
}

struct MobileNewsRow: View {
    let card: MobileRadarCard
    let open: () -> Void
    @Environment(\.dynamicTypeSize) private var type

    var body: some View {
        Button(action: open) {
            let layout = type.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading)) : AnyLayout(HStackLayout(spacing: 9))
            layout {
                Circle().fill(card.isRead == true ? Dusk.muted : Dusk.amber).frame(width: 6, height: 6)
                Text(MobileCardReading.lines(card.title).first ?? card.source).lineLimit(type.isAccessibilitySize ? nil : 2).font(card.isFiltered ? .caption.weight(.medium) : .footnote.weight(.semibold)).multilineTextAlignment(.leading)
                Spacer(minLength: 0)
                if let metric = MobileCardReading(card: card).metrics.first {
                    Text(metric.value).font(.subheadline.bold()).foregroundStyle(Dusk.mint).layoutPriority(1)
                }
            }
            .padding(.horizontal, 8)
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}
