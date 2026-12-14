import SwiftUI

/// Only promote explicitly labeled facts. The proof sheet always retains the verbatim body.
struct MobileCardReading {
    struct Fact: Identifiable {
        var id: String { label }
        let label: String
        let value: String
        let symbol: String
    }

    var summary = ""
    var metrics: [Fact] = []
    var rows: [Fact] = []
    var warning: String?

    init(card: MobileRadarCard, evidence: MobileEvidence? = nil) {
        let details = card.summary ?? card.decisionSheet?.summary ?? ""
        for line in details.split(separator: "\n") {
            let pieces = line.components(separatedBy: " · ")
            let values = pieces.compactMap { part -> Fact? in
                let pair = part.components(separatedBy: ": ")
                guard pair.count == 2, pair[0].count <= 16, pair[1].count <= 14,
                      pair[1].contains(where: \.isNumber) else { return nil }
                return Fact(label: pair[0], value: pair[1], symbol: "")
            }
            if line.hasPrefix("Falta: ") {
                warning = String(line)
            } else if values.count == pieces.count && metrics.count + values.count <= 3 {
                metrics += values
            } else {
                summary += (summary.isEmpty ? "" : "\n") + line
            }
        }
        let body = (evidence?.body ?? details).split(separator: "\n")
        for (label, symbol) in [("Mudou", "point.3.connected.trianglepath.dotted"),
                                ("Risco", "bolt"), ("Próximo passo", "scope")] {
            let prefix = label + ": "
            if let line = body.first(where: { $0.hasPrefix(prefix) }) {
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
        let layout = type.isAccessibilitySize ? AnyLayout(VStackLayout()) : AnyLayout(HStackLayout(spacing: 7))
        layout {
            Button(action: open) {
                HStack(alignment: .top, spacing: 7) {
                    Circle().fill(Dusk.amber).frame(width: 6, height: 6).padding(.top, 6)
                    VStack(alignment: .leading, spacing: 3) {
                        ViewThatFits(in: .horizontal) {
                            Text(card.title).font(.subheadline.weight(.semibold)).fixedSize()
                            Text(card.title).font(.footnote.weight(.semibold))
                        }
                        if !reading.summary.isEmpty {
                            Text(reading.summary).font(.caption).foregroundStyle(Dusk.secondary)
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
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            if card.isAnswerable(at: .now) {
                MobileReviewButtons(card: card, compact: true, review: review)
                    .frame(width: type.isAccessibilitySize ? nil : 88)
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
            Text("\(card.source) · \(MobileStatusLine.age(from: card.updatedAt, now: .now))")
                .foregroundStyle(Dusk.muted)
            if card.isRead == false {
                Text(compact ? "· nova" : "nova")
                    .fontWeight(.semibold).foregroundStyle(Dusk.gold)
                    .padding(.horizontal, compact ? 0 : 9).padding(.vertical, compact ? 0 : 3)
                    .background(Dusk.navy.opacity(compact ? 0 : 0.32), in: Capsule())
            }
        }
        .font(compact ? .caption2 : .footnote)
    }
}

struct MobileNewsRow: View {
    let card: MobileRadarCard
    let open: () -> Void

    var body: some View {
        Button(action: open) {
            HStack(spacing: 9) {
                Circle().fill(card.isRead == true ? Dusk.muted : Dusk.amber).frame(width: 6, height: 6)
                Text(card.title).font(card.isFiltered ? .caption.weight(.medium) : .footnote.weight(.semibold)).multilineTextAlignment(.leading)
                Spacer(minLength: 0)
                if let metric = MobileCardReading(card: card).metrics.first {
                    Text(metric.value).font(.subheadline.bold()).foregroundStyle(Dusk.mint).fixedSize()
                }
            }
            .padding(.horizontal, 8)
            .frame(minHeight: 30)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}
