import AppKit
import MiniBoxCore
import SwiftUI

/// One message, from the answer to the proof: the sentence, the facts, what is missing, the card, the original text.
/// The conversation about it comes after, in `TickerConversationView`.
struct TickerReadingView: View {
    @Environment(\.miniboxScale) private var metrics
    let item: TickerItem
    let controller: TickerHUDController
    let palette: TickerHUDPalette
    @State private var showOriginal = false
    @State private var copied = false

    private var store: TickerStore { controller.store }
    private var reader: TickerReader { controller.reader }
    private var reading: MiniBoxReading? { reader.reading(for: item) }
    private var canAnswer: Bool { item.hasPendingInteraction && item.streamID == nil }
    private var original: String {
        [item.text, item.details, item.fullContent].compactMap { $0 }.joined(separator: "\n\n")
    }
    var body: some View {
        VStack(alignment: .leading, spacing: metrics.space(16)) {
            summary
            if let facts = reading?.facts, !facts.isEmpty { factGrid(facts) }
            if canAnswer { missing }
            if item.visual != nil || item.interaction?.blocks.isEmpty == false {
                TickerDynamicCardView(item: item, style: palette.visualStyle, store: store)
            }
            originalText
        }
        .foregroundStyle(palette.primaryText)
        .task(id: TickerReader.key(item)) { reader.read(item) }
    }

    // MARK: - What matters

    private var summary: some View {
        let title = controller.engine.cleanLayer1Title(for: item, followsThread: false)
        // A question keeps the sender's own words, also after the answer. Everything else leads with the reading.
        let isQuestion = item.interaction != nil
        let headline = isQuestion ? title : reading?.sentence ?? title
        return VStack(alignment: .leading, spacing: metrics.space(8)) {
            HStack(spacing: metrics.space(8)) {
                (Text(item.source + " · ") + Text(item.updatedAt, style: .time)).lineLimit(1)
                    .foregroundStyle(palette.secondaryText).help("#" + item.channel)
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
            if isQuestion, let reading {
                Text(reading.sentence).font(metrics.font(.body)).foregroundStyle(palette.secondaryText)
                    .fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
            }
            if reader.placement(item) == .filtered {
                HStack(spacing: metrics.space(8)) {
                    Text("Filtrada: " + (reading?.reason ?? "rotina"))
                    Button("Trazer de volta") { reader.setRescued(true, item) }.foregroundStyle(.mint)
                }.font(metrics.font(.caption)).foregroundStyle(palette.secondaryText)
            } else if let note { Text(note).font(metrics.font(.caption)).foregroundStyle(palette.tertiaryText) }
        }
    }

    private var note: String? {
        if let reading {
            return reading.isPartial ? "Mensagem muito longa: sua IA leu só o começo e o fim." : nil
        }
        if reader.isReading(item) { return "Sua IA local está lendo…" }
        return reader.hasFailed(item) ? "Sua IA local não respondeu. Veja o texto original abaixo." : nil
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

    // MARK: - The proof

    @ViewBuilder private var originalText: some View {
        let text = original
        let lines = text.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline).count
        // Without a reading, the original is the only truth on screen.
        let open = showOriginal || (reading == nil && !controller.isBare(item) && !reader.isReading(item))
        VStack(alignment: .leading, spacing: metrics.space(10)) {
            Button { showOriginal = !open } label: {
                HStack(spacing: metrics.space(6)) {
                    Image(systemName: open ? "chevron.down" : "chevron.right").imageScale(.small)
                    Text(lines == 1 ? "Ver original" : "Ver original (\(lines) linhas)")
                }.foregroundStyle(palette.secondaryText).contentShape(Rectangle())
            }
            if open {
                if let quote = reading?.quote {
                    Text("“\(quote)”").italic().textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                        .padding(.leading, metrics.space(12))
                        .overlay(alignment: .leading) { Capsule().fill(.mint).frame(width: 3) }
                        .help("Trecho que prova a leitura")
                }
                let blocks = controller.engine.blocks(for: item)
                if !blocks.isEmpty {
                    TickerDynamicCardView(item: item, style: palette.visualStyle, store: store, inferredBlocks: blocks)
                }
                VStack(alignment: .leading, spacing: metrics.space(8)) {
                    Text(verbatim: text).font(metrics.font(.mono)).foregroundStyle(palette.secondaryText)
                        .fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Button(copied ? "Copiado" : "Copiar") {
                        NSPasteboard.general.clearContents()
                        copied = NSPasteboard.general.setString(text, forType: .string)
                    }.font(metrics.font(.caption)).foregroundStyle(.mint)
                }
                .padding(metrics.space(12)).background(palette.card, in: RoundedRectangle(cornerRadius: metrics.corner(9)))
            }
        }.font(metrics.font(.callout))
    }
}
