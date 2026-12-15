import MiniBoxCore
import SwiftUI

/// Calm Swiss/Obsidian renderer for the 5 deterministic `VetoPresentation` anti-slop archetypes.
/// Zero box-in-box clutter, strict WCAG >= 4.5:1 contrast (R18), scaled cleanly at 1.0x / 1.25x / 1.44x XL.
struct VetoPresentationView: View {
    @Environment(\.miniboxScale) private var metrics
    let presentation: VetoPresentation
    let palette: TickerHUDPalette

    private let insetFill = RadarGlass.row
    private let winTint = RadarGlass.metric.opacity(0.12)

    var body: some View {
        VStack(alignment: .leading, spacing: metrics.space(12)) {
            switch presentation.kind {
            case .decision:
                decisionBody
            case .metric:
                metricBody
            case .compare:
                compareBody
            case .timeline:
                timelineBody
            case .brief:
                briefBody
            }
        }
    }

    // MARK: - 1. Decision

    @ViewBuilder
    private var decisionBody: some View {
        if !presentation.points.isEmpty {
            bulletList(presentation.points)
        }
        if !presentation.facts.isEmpty {
            factGrid(presentation.facts)
        }
        if presentation.risk != nil || presentation.reversible != nil {
            HStack(spacing: metrics.space(10)) {
                if let risk = presentation.risk, !risk.isEmpty {
                    HStack(spacing: metrics.space(6)) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .font(metrics.iconFont(11, weight: .semibold))
                            .foregroundStyle(RadarGlass.amber)
                        Text(risk)
                            .font(metrics.font(12.5, weight: .medium))
                            .foregroundStyle(palette.primaryText)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                Spacer(minLength: 0)
                if let rev = presentation.reversible, !rev.isEmpty {
                    let isEasy = rev == "sim" || rev == "yes"
                    let isHard = rev == "nao" || rev == "não" || rev == "no"
                    let toneColor = isEasy ? RadarGlass.metric : (isHard ? RadarGlass.orange : RadarGlass.amber)
                    Text(isEasy ? "Reversível" : (isHard ? "Irreversível" : "Reversão parcial"))
                        .font(metrics.font(11, weight: .semibold))
                        .foregroundStyle(toneColor)
                        .padding(.horizontal, metrics.space(8))
                        .padding(.vertical, metrics.space(3))
                        .background(toneColor.opacity(0.14), in: Capsule())
                }
            }
            .padding(.horizontal, metrics.space(12))
            .padding(.vertical, metrics.space(9))
            .background(insetFill, in: RoundedRectangle(cornerRadius: metrics.corner(MiniBoxTheme.Radius.card), style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: metrics.corner(MiniBoxTheme.Radius.card), style: .continuous)
                    .strokeBorder(palette.divider, lineWidth: 0.75)
            )
        }
    }

    // MARK: - 2. Metric

    @ViewBuilder
    private var metricBody: some View {
        LazyVGrid(
            columns: [GridItem(.adaptive(minimum: max(124, 130 * metrics.text)), spacing: metrics.space(10))],
            spacing: metrics.space(10)
        ) {
            ForEach(Array(presentation.metrics.enumerated()), id: \.offset) { _, item in
                let shape = RoundedRectangle(cornerRadius: metrics.corner(MiniBoxTheme.Radius.card), style: .continuous)
                VStack(alignment: .leading, spacing: metrics.space(4)) {
                    Text(item.label)
                        .font(metrics.font(11.5, weight: .medium))
                        .foregroundStyle(palette.tertiaryText)
                        .lineLimit(1)
                    if TickerMetricVerdict.isCleanZero(label: item.label, value: item.value) {
                        // A zero on a lower-is-better metric is good news: a checkmark, not an empty number.
                        HStack(spacing: metrics.space(6)) {
                            Image(systemName: "checkmark.circle.fill").font(metrics.iconFont(17, weight: .semibold))
                            Text(item.value).font(metrics.font(22, weight: .semibold, design: .rounded)).monospacedDigit().lineLimit(1)
                        }
                        .foregroundStyle(RadarGlass.metric)
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel("\(item.value) \(item.label), tudo certo")
                    } else {
                        Text(item.value)
                            .font(metrics.font(22, weight: .semibold, design: .rounded))
                            .monospacedDigit()
                            .foregroundStyle(toneColor(item.tone))
                            .lineLimit(1)
                            .minimumScaleFactor(0.75)
                    }
                    if let delta = item.delta, !delta.isEmpty {
                        Text(delta)
                            .font(metrics.font(11.5, weight: .medium))
                            .monospacedDigit()
                            .foregroundStyle(palette.secondaryText)
                            .lineLimit(1)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, metrics.space(12))
                .padding(.vertical, metrics.space(10))
                .background(insetFill, in: shape)
                .overlay(shape.strokeBorder(palette.divider, lineWidth: 0.75))
            }
        }
        .textSelection(.enabled)

        if let note = presentation.note, !note.isEmpty {
            Text(note)
                .font(metrics.font(13, weight: .regular))
                .foregroundStyle(palette.secondaryText)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    // MARK: - 3. Compare

    @ViewBuilder
    private var compareBody: some View {
        let shape = RoundedRectangle(cornerRadius: metrics.corner(MiniBoxTheme.Radius.card), style: .continuous)
        VStack(spacing: 0) {
            HStack(spacing: metrics.space(8)) {
                Text("")
                    .frame(maxWidth: .infinity, alignment: .leading)
                Text(presentation.columns.first ?? "A")
                    .font(metrics.font(11, weight: .semibold))
                    .foregroundStyle(palette.tertiaryText)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Text(presentation.columns.dropFirst().first ?? "B")
                    .font(metrics.font(11, weight: .semibold))
                    .foregroundStyle(palette.tertiaryText)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.horizontal, metrics.space(12))
            .padding(.vertical, metrics.space(8))
            .background(insetFill)

            ForEach(Array(presentation.compareRows.enumerated()), id: \.offset) { index, row in
                Rectangle().fill(palette.divider).frame(height: 0.75)
                HStack(spacing: metrics.space(8)) {
                    Text(row.label)
                        .font(metrics.font(12, weight: .medium))
                        .foregroundStyle(palette.secondaryText)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Text(row.colA)
                        .font(metrics.font(12.5, weight: row.winner == "a" ? .semibold : .regular))
                        .monospacedDigit()
                        .foregroundStyle(row.winner == "a" ? RadarGlass.metric : palette.primaryText)
                        .padding(.horizontal, row.winner == "a" ? metrics.space(6) : 0)
                        .padding(.vertical, row.winner == "a" ? metrics.space(2) : 0)
                        .background(row.winner == "a" ? winTint : Color.clear, in: RoundedRectangle(cornerRadius: metrics.corner(MiniBoxTheme.Radius.small), style: .continuous))
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Text(row.colB)
                        .font(metrics.font(12.5, weight: row.winner == "b" ? .semibold : .regular))
                        .monospacedDigit()
                        .foregroundStyle(row.winner == "b" ? RadarGlass.metric : palette.primaryText)
                        .padding(.horizontal, row.winner == "b" ? metrics.space(6) : 0)
                        .padding(.vertical, row.winner == "b" ? metrics.space(2) : 0)
                        .background(row.winner == "b" ? winTint : Color.clear, in: RoundedRectangle(cornerRadius: metrics.corner(MiniBoxTheme.Radius.small), style: .continuous))
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding(.horizontal, metrics.space(12))
                .padding(.vertical, metrics.space(9))
                .background(index.isMultiple(of: 2) ? Color.clear : Color.white.opacity(0.015))
            }
        }
        .clipShape(shape)
        .overlay(shape.strokeBorder(palette.divider, lineWidth: 0.75))
        .textSelection(.enabled)
    }

    // MARK: - 4. Timeline

    @ViewBuilder
    private var timelineBody: some View {
        VStack(alignment: .leading, spacing: metrics.space(10)) {
            ForEach(Array(presentation.steps.enumerated()), id: \.offset) { index, step in
                HStack(alignment: .top, spacing: metrics.space(10)) {
                    VStack(spacing: 0) {
                        Circle()
                            .fill(toneColor(step.status))
                            .frame(width: metrics.icon(8), height: metrics.icon(8))
                            .padding(.top, metrics.space(4))
                        if index < presentation.steps.count - 1 {
                            Rectangle()
                                .fill(palette.divider)
                                .frame(width: 1.5)
                                .frame(minHeight: metrics.space(14))
                        }
                    }
                    VStack(alignment: .leading, spacing: metrics.space(2)) {
                        if !step.when.isEmpty {
                            Text(step.when)
                                .font(metrics.font(11, weight: .semibold, design: .monospaced))
                                .foregroundStyle(palette.tertiaryText)
                        }
                        Text(step.what)
                            .font(metrics.font(13.5, weight: .regular))
                            .foregroundStyle(palette.primaryText)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
        }
        .textSelection(.enabled)
    }

    // MARK: - 5. Brief

    @ViewBuilder
    private var briefBody: some View {
        if !presentation.points.isEmpty {
            bulletList(presentation.points)
        }
        if !presentation.facts.isEmpty {
            factGrid(presentation.facts)
        }
        if let note = presentation.note, !note.isEmpty {
            Text(note)
                .font(metrics.font(13, weight: .regular))
                .foregroundStyle(palette.secondaryText)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    // MARK: - Shared Clean Primitives

    private func bulletList(_ points: [String]) -> some View {
        VStack(alignment: .leading, spacing: metrics.space(7)) {
            ForEach(Array(points.enumerated()), id: \.offset) { _, point in
                HStack(alignment: .top, spacing: metrics.space(9)) {
                    Capsule()
                        .fill(RadarGlass.metric.opacity(0.75))
                        .frame(width: 2.5, height: metrics.space(14))
                        .padding(.top, metrics.space(2))
                    Text(point)
                        .font(metrics.font(14, weight: .regular))
                        .foregroundStyle(palette.primaryText)
                        .lineSpacing(metrics.space(2))
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .textSelection(.enabled)
    }

    private func factGrid(_ facts: [VetoPresentation.Fact]) -> some View {
        LazyVGrid(
            columns: [GridItem(.adaptive(minimum: max(140, 146 * metrics.text)), spacing: metrics.space(10))],
            spacing: metrics.space(8)
        ) {
            ForEach(Array(facts.enumerated()), id: \.offset) { _, fact in
                VStack(alignment: .leading, spacing: metrics.space(2)) {
                    Text(fact.name)
                        .font(metrics.font(11.5, weight: .medium))
                        .foregroundStyle(palette.tertiaryText)
                        .lineLimit(1)
                    Text(fact.value)
                        .font(metrics.font(13.5, weight: .semibold))
                        .monospacedDigit()
                        .foregroundStyle(toneColor(fact.tone))
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, metrics.space(11))
                .padding(.vertical, metrics.space(8))
                .background(insetFill, in: RoundedRectangle(cornerRadius: metrics.corner(MiniBoxTheme.Radius.card), style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: metrics.corner(MiniBoxTheme.Radius.card), style: .continuous)
                        .strokeBorder(palette.divider, lineWidth: 0.75)
                )
            }
        }
        .textSelection(.enabled)
    }

    private func toneColor(_ tone: VetoPresentation.Tone) -> Color {
        switch tone {
        case .ok: RadarGlass.metric
        case .warn: RadarGlass.amber
        case .bad: RadarGlass.orange
        case .neutral: palette.primaryText
        }
    }
}
