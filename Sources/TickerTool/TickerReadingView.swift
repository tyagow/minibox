import AppKit
import MiniBoxCore
import SwiftUI

/// One message, from the headline to the rendered Markdown proof and structured cards.
/// The conversation about it comes after, in `TickerConversationView`.
struct TickerReadingView: View {
    @Environment(\.miniboxScale) private var metrics
    let item: TickerItem
    let controller: TickerHUDController
    let palette: TickerHUDPalette
    var suppressDetachedLens: FluidLensKind? = nil
    @State private var showRawSource = false
    @State private var copied = false

    private var store: TickerStore { controller.store }
    private var reader: TickerReader { controller.reader }
    private var reading: MiniBoxReading? { reader.reading(for: item) }
    private var canAnswer: Bool { item.isAnswerablePendingInteraction }

    private var richBody: String {
        let title = item.text.trimmingCharacters(in: .whitespacesAndNewlines)
        let details = item.details?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let full = item.fullContent?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        var parts: [String] = []
        if !details.isEmpty, details != title, !full.contains(details) {
            parts.append(details)
        }
        if !full.isEmpty, full != title {
            parts.append(full)
        }
        return parts.joined(separator: "\n\n")
    }

    private var original: String {
        [item.text, item.details, item.fullContent].compactMap { $0 }.joined(separator: "\n\n")
    }

    private var hasVisualOrReadOnlyBlocks: Bool {
        item.visual != nil || (item.interaction?.blocks.contains(where: { !$0.isInput }) == true)
    }

    private var hasInputBlocks: Bool {
        item.interaction?.blocks.contains(where: \.isInput) == true
    }

    var body: some View {
        VStack(alignment: .leading, spacing: metrics.space(14)) {
            summary
            if richBody.isEmpty, let facts = reading?.facts, !facts.isEmpty {
                factGrid(facts)
            }
            if canAnswer { missing }
            // Natural top-to-bottom page flow: visual evidence -> Markdown page -> interactive inputs above buttons.
            if hasVisualOrReadOnlyBlocks {
                TickerDynamicCardView(
                    item: item,
                    style: palette.visualStyle,
                    store: store,
                    section: .evidenceOnly,
                    suppressDetachedLens: suppressDetachedLens
                )
            }
            if !richBody.isEmpty {
                renderedBody
            }
            if hasInputBlocks {
                TickerDynamicCardView(item: item, style: palette.visualStyle, store: store, section: .inputsOnly)
            }
            footerTools
        }
        .foregroundStyle(palette.primaryText)
        .task(id: TickerReader.key(item)) { reader.read(item) }
    }

    // MARK: - What matters

    private var summary: some View {
        let title = controller.engine.cleanLayer1Title(for: item, followsThread: false)
        let isQuestion = item.interaction != nil
        let hasBody = !richBody.isEmpty
        // Keep the sender's headline whenever there is a real body or a decision; use the AI reading for bare updates.
        let headline = (isQuestion || hasBody) ? title : (reading?.sentence ?? title)
        let showQuickDigest: Bool = {
            guard let sentence = reading?.sentence.trimmingCharacters(in: .whitespacesAndNewlines),
                  !sentence.isEmpty,
                  sentence.lowercased() != headline.lowercased() else { return false }
            return isQuestion || richBody.count > 260
        }()
        return VStack(alignment: .leading, spacing: metrics.space(8)) {
            HStack(spacing: metrics.space(8)) {
                (Text(item.source + " · ") + Text(item.updatedAt, style: .time)).lineLimit(1)
                    .foregroundStyle(palette.secondaryText).help("#" + item.channel)
                if item.streamID != nil, item.isAnswerablePendingInteraction {
                    Text("Pede confirmação")
                        .font(metrics.font(10.5, weight: .semibold))
                        .foregroundStyle(MiniBoxTheme.signalGreen)
                        .padding(.horizontal, metrics.space(7))
                        .padding(.vertical, metrics.space(2))
                        .background(MiniBoxTheme.signalGreen.opacity(0.14), in: Capsule())
                }
                Spacer(minLength: 0)
                if !isQuestion && reader.placement(item) == .goodToKnow {
                    Button {
                        let rule = reader.filterSimilar(to: item)
                        ToastHUD.shared.show(
                            title: "Regra salva no filtro",
                            subtitle: rule.text,
                            symbolName: "line.3.horizontal.decrease.circle",
                            accent: MiniBoxTheme.signalAmber
                        )
                    } label: {
                        Label("Filtrar parecidos", systemImage: "line.3.horizontal.decrease")
                    }
                    .foregroundStyle(palette.secondaryText)
                    .help("Cria uma regra visível em Ajustes → Radar")
                }
                Button { controller.archiveItem(item) } label: { Label("Arquivar", systemImage: "archivebox") }
                    .foregroundStyle(palette.secondaryText).help("Arquivar (E)")
            }
            .font(metrics.font(.caption))
            Text(headline)
                .font(metrics.font(20, weight: .bold, design: controller.config.fontStyle.fontDesign))
                .lineSpacing(metrics.space(2)).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
            if showQuickDigest, let reading {
                Text(reading.sentence)
                    .font(metrics.font(.callout))
                    .foregroundStyle(palette.secondaryText)
                    .padding(.leading, metrics.space(10))
                    .overlay(alignment: .leading) {
                        Capsule().fill(.mint.opacity(0.7)).frame(width: 2.5)
                    }
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
            }
            if reader.placement(item) == .filtered {
                HStack(spacing: metrics.space(8)) {
                    Text("Filtrada: " + (reading?.reason ?? "rotina"))
                    Button("Trazer de volta") { reader.setRescued(true, item) }.foregroundStyle(.mint)
                }.font(metrics.font(.caption)).foregroundStyle(palette.secondaryText)
            } else if let note, !hasBody {
                Text(note).font(metrics.font(.caption)).foregroundStyle(palette.tertiaryText)
            }
        }
    }

    private var note: String? {
        if let reading {
            return reading.isPartial ? "Mensagem muito longa: sua IA leu só o começo e o fim." : nil
        }
        if reader.isReading(item) { return "Sua IA local está lendo…" }
        return reader.hasFailed(item) ? "Sua IA local não respondeu." : nil
    }

    private func factGrid(_ facts: [MiniBoxReading.Fact]) -> some View {
        Grid(alignment: .topLeading, horizontalSpacing: metrics.space(14), verticalSpacing: metrics.space(6)) {
            ForEach(facts, id: \.self) { fact in
                GridRow {
                    Text(fact.name).foregroundStyle(palette.tertiaryText)
                    Text(fact.value).fontWeight(.semibold).textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }.font(metrics.font(.callout))
    }

    @ViewBuilder private var missing: some View {
        let gaps = reading?.missing ?? []
        if controller.lacksContext(item) {
            VStack(alignment: .leading, spacing: metrics.space(3)) {
                Text(gaps.isEmpty ? "\(item.source) mandou só a pergunta, sem contexto." : "Falta: " + gaps.joined(separator: " · "))
                    .foregroundStyle(MiniBoxTheme.signalAmber)
                if reader.hasAsked(item) { Text("Sua IA já pediu para \(item.source).").foregroundStyle(palette.secondaryText) }
            }.font(metrics.font(.callout)).fixedSize(horizontal: false, vertical: true)
        }
    }

    // MARK: - Rendered Markdown body

    @ViewBuilder private var renderedBody: some View {
        if hasVisualOrReadOnlyBlocks || hasInputBlocks {
            // Continuous page feel (avoid stacked box-in-box borders when visuals/forms are already present).
            VStack(alignment: .leading, spacing: metrics.space(10)) {
                Rectangle().fill(.white.opacity(0.08)).frame(height: 1)
                MiniBoxMarkdownView(markdown: richBody, accent: .mint)
                    .padding(.vertical, metrics.space(2))
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        } else {
            let shape = RoundedRectangle(cornerRadius: metrics.corner(11), style: .continuous)
            MiniBoxMarkdownView(markdown: richBody, accent: .mint)
                .padding(metrics.space(14))
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(palette.card, in: shape)
                .overlay(shape.strokeBorder(.white.opacity(0.08), lineWidth: 1))
        }
    }

    // MARK: - Quiet utilities (copy + optional raw source)

    @ViewBuilder private var footerTools: some View {
        let text = original
        let lines = text.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline).count
        VStack(alignment: .leading, spacing: metrics.space(8)) {
            HStack(spacing: metrics.space(12)) {
                Button {
                    NSPasteboard.general.clearContents()
                    copied = NSPasteboard.general.setString(text, forType: .string)
                } label: {
                    Label(copied ? "Copiado" : "Copiar", systemImage: copied ? "checkmark" : "doc.on.doc")
                }
                .foregroundStyle(.mint)

                if !richBody.isEmpty {
                    Button { showRawSource.toggle() } label: {
                        HStack(spacing: metrics.space(5)) {
                            Image(systemName: showRawSource ? "chevron.down" : "chevron.right").imageScale(.small)
                            Text(lines == 1 ? "Texto bruto" : "Texto bruto (\(lines) linhas)")
                        }
                        .foregroundStyle(palette.tertiaryText)
                    }
                }
                Spacer(minLength: 0)
            }
            .font(metrics.font(.caption))

            if showRawSource {
                Text(verbatim: text)
                    .font(metrics.font(.mono))
                    .foregroundStyle(palette.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(metrics.space(12))
                    .background(palette.card, in: RoundedRectangle(cornerRadius: metrics.corner(9)))
            }
        }
    }
}
