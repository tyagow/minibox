import MiniBoxCore
import SwiftUI

/// Step 1 of an opened card (W16X): "O que aconteceu", "O que precisa de você" and up to 3 context lines. Reads only
/// a `TickerReadingBrief`, so Teatro can show the same block in a later pass.
struct TickerReadingBriefView: View {
    @Environment(\.miniboxScale) private var metrics
    let brief: TickerReadingBrief

    var body: some View {
        VStack(alignment: .leading, spacing: metrics.space(10)) {
            VStack(alignment: .leading, spacing: metrics.space(3)) {
                label("O que aconteceu")
                Text(brief.happened)
                    .font(metrics.font(17, weight: .medium)).foregroundStyle(RadarGlass.primary)
                    .fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
            }
            VStack(alignment: .leading, spacing: metrics.space(3)) {
                label("O que precisa de você")
                HStack(alignment: .firstTextBaseline, spacing: metrics.space(7)) {
                    Image(systemName: brief.needsAction ? "hand.point.right.fill" : "checkmark.circle")
                        .font(metrics.iconFont(13, weight: .semibold))
                        .foregroundStyle(brief.needsAction ? RadarGlass.amber : RadarGlass.metric)
                        .accessibilityHidden(true)
                    Text(brief.needs)
                        .font(metrics.font(15, weight: .semibold))
                        .foregroundStyle(brief.needsAction ? RadarGlass.amber : RadarGlass.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            if !brief.context.isEmpty {
                VStack(alignment: .leading, spacing: metrics.space(4)) {
                    // Read on the main actor here: Swift 6.1 refuses `metrics` inside the Sendable guide closure.
                    let dotLift: CGFloat = 4 + 4 * metrics.text
                    label("Contexto")
                    ForEach(brief.context, id: \.self) { line in
                        HStack(alignment: .firstTextBaseline, spacing: metrics.space(7)) {
                            Circle().fill(RadarGlass.secondary).frame(width: 4, height: 4)
                                .alignmentGuide(.firstTextBaseline) { _ in dotLift }
                            Text(line).font(metrics.font(14)).foregroundStyle(RadarGlass.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
            }
        }
        .padding(metrics.space(14))
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RadarGlass.smoke, in: RoundedRectangle(cornerRadius: metrics.corner(MiniBoxTheme.Radius.card), style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: metrics.corner(MiniBoxTheme.Radius.card), style: .continuous)
            .strokeBorder(RadarGlass.hairline, lineWidth: 0.5))
        .accessibilityElement(children: .combine)
    }

    private func label(_ title: String) -> some View {
        Text(title).font(metrics.font(12, weight: .semibold)).foregroundStyle(RadarGlass.secondary)
            .textCase(nil)
    }
}

/// The two steps past the brief, as two visible buttons under it: "Mais contexto" and "Texto original" (W16X).
/// Each opens its step; pressed again it closes back to the brief.
struct TickerReadingStepButtons: View {
    @Environment(\.miniboxScale) private var metrics
    let step: TickerReadingStep
    /// False for a message without a body: then there is no original to show.
    let hasOriginal: Bool
    let choose: (TickerReadingStep) -> Void

    var body: some View {
        HStack(spacing: metrics.space(8)) {
            button(.context, icon: "list.bullet.indent",
                   title: step >= .context ? "Menos contexto" : "Mais contexto",
                   on: step >= .context) { choose(step >= .context ? .brief : .context) }
            if hasOriginal {
                button(.original, icon: "doc.text",
                       title: step == .original ? "Esconder texto original" : "Texto original",
                       on: step == .original) { choose(step == .original ? .context : .original) }
            }
            Spacer(minLength: 0)
        }
    }

    private func button(_ target: TickerReadingStep, icon: String, title: String, on: Bool,
                        action: @escaping () -> Void) -> some View {
        let token = MiniBoxTheme.actionToken(for: .secondary)
        return Button(action: action) {
            HStack(spacing: metrics.space(6)) {
                Image(systemName: icon).font(metrics.iconFont(12, weight: .semibold))
                Text(title).font(metrics.font(13, weight: .semibold)).lineLimit(1)
                Image(systemName: "chevron.down").font(metrics.iconFont(10, weight: .bold))
                    .rotationEffect(.degrees(on ? 180 : 0))
            }
            .foregroundStyle(token.foregroundColor)
            .padding(.horizontal, metrics.space(12))
            .frame(minHeight: metrics.controlHeight(30))
            .background(token.backgroundColor.opacity(on ? 1 : 0.85), in: Capsule())
            .overlay(Capsule().strokeBorder(on ? RadarGlass.metric.opacity(0.6) : RadarGlass.hairline, lineWidth: on ? 1 : 0.5))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(on ? .isSelected : [])
        .help(title)
    }
}

/// "Próximo · 2 de 5 · de Agente Exemplo": the quiet label the next Foco card wears after Arquivar (W16X).
struct TickerArchiveArrivalLabel: View {
    @Environment(\.miniboxScale) private var metrics
    let text: String

    var body: some View {
        let token = MiniBoxTheme.actionToken(for: .secondary)
        HStack(spacing: metrics.space(6)) {
            Image(systemName: "arrow.forward.circle.fill").font(metrics.iconFont(13, weight: .semibold))
                .foregroundStyle(RadarGlass.metric).accessibilityHidden(true)
            Text(text).font(metrics.font(13, weight: .semibold)).foregroundStyle(token.foregroundColor).lineLimit(1)
        }
        .padding(.horizontal, metrics.space(12))
        .frame(minHeight: metrics.controlHeight(30))
        .background(token.backgroundColor, in: Capsule())
        .overlay(Capsule().strokeBorder(RadarGlass.hairline, lineWidth: 0.5))
        .shadow(color: .black.opacity(0.35), radius: 6, y: 2)
        .fixedSize()
        .accessibilityElement(children: .combine)
        .accessibilityLabel(text)
    }
}

/// The calm empty Foco after the last card was archived (W16X).
struct TickerAllReadView: View {
    @Environment(\.miniboxScale) private var metrics

    var body: some View {
        VStack(spacing: metrics.space(10)) {
            Image(systemName: "checkmark.circle").font(metrics.font(30)).foregroundStyle(RadarGlass.metric)
            Text(TickerArchiveHandoff.allReadTitle).font(metrics.font(19, weight: .semibold)).foregroundStyle(RadarGlass.primary)
            Text(TickerArchiveHandoff.allReadDetail).font(metrics.font(14)).foregroundStyle(RadarGlass.secondary)
                .multilineTextAlignment(.center)
        }
        .shadow(color: .black.opacity(0.85), radius: 3, y: 1)
        .frame(maxWidth: .infinity, minHeight: metrics.space(160))
        .accessibilityElement(children: .combine)
    }
}
