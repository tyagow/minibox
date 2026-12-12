import AppKit
import MiniBoxCore
import SwiftUI

/// One message, from the answer to the proof: the sentence, the facts, what is missing, the card, the original text.
struct TickerReadingView: View {
    @Environment(\.miniboxScale) private var metrics
    let item: TickerItem
    let controller: TickerHUDController
    let palette: TickerHUDPalette
    @Bindable var draft: TickerDecisionSession.Draft
    @State private var showOriginal = false
    @State private var copied = false
    @State private var voice = TickerVoiceInputController(onDeviceOnly: true)
    @State private var host = TickerHostWindowBox()
    @FocusState private var asking: Bool
    private let engine = TickerAILayerEngine.shared

    private var store: TickerStore { controller.store }
    private var reader: TickerReader { controller.reader }
    private var reading: MiniBoxReading? { reader.reading(for: item) }
    private var canAnswer: Bool { item.hasPendingInteraction && item.streamID == nil }
    private var connected: TickerConnectedContext { .init(references: draft.references, store: store) }
    private var context: String { canAnswer ? connected.text : MiniBoxContextVault.shared.injection.text }
    private var original: String {
        [item.text, item.details, item.fullContent].compactMap { $0 }.joined(separator: "\n\n")
    }
    /// The agent asked for a decision and sent only the question.
    private var isBare: Bool {
        (item.fullContent ?? "").isEmpty && (item.details ?? "").isEmpty
            && item.visual?.isEmpty != false && item.interaction?.blocks.isEmpty != false
    }

    var body: some View {
        VStack(alignment: .leading, spacing: metrics.space(16)) {
            summary
            if let facts = reading?.facts, !facts.isEmpty { factGrid(facts) }
            if canAnswer { missing }
            card
            originalText
            ask
        }
        .foregroundStyle(palette.primaryText)
        .background(TickerHostWindowBinder(box: host))
        .task(id: TickerReader.key(item)) { reader.read(item) }
        .onReceive(NotificationCenter.default.publisher(for: MiniBoxUnifiedSurfaceBus.stopObserverVoiceNotification)) { note in
            // Only this window, or a message for every window, stops this microphone.
            if note.object == nil || (note.object as? NSWindow) === host.window { voice.stopListening(commitFinal: false) }
        }
        .onAppear { voice.onTranscript = { text, _ in draft.observerQuestion = text } }
        .onDisappear {
            voice.stopListening(commitFinal: false)
            voice.onTranscript = nil
        }
    }

    // MARK: - What matters

    private var summary: some View {
        let title = engine.cleanLayer1Title(for: item)
        // A question keeps the sender's own words, also after the answer. Everything else leads with the reading.
        let isQuestion = item.interaction != nil
        let headline = isQuestion ? title : reading?.sentence ?? title
        return VStack(alignment: .leading, spacing: metrics.space(8)) {
            HStack(spacing: metrics.space(8)) {
                (Text(item.source + " · ") + Text(item.updatedAt, style: .time)).lineLimit(1)
                    .foregroundStyle(palette.secondaryText).help("#" + item.channel)
                Spacer(minLength: 0)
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
        if isBare || !gaps.isEmpty {
            VStack(alignment: .leading, spacing: metrics.space(8)) {
                Text(gaps.isEmpty ? "A IA mandou só a pergunta, sem contexto." : "Falta: " + gaps.joined(separator: " · "))
                    .foregroundStyle(MiniBoxTheme.signalAmber).fixedSize(horizontal: false, vertical: true)
                Button { controller.askForContext(item) } label: {
                    Label("Pedir o que falta", systemImage: "arrow.uturn.backward")
                        .fontWeight(.semibold).padding(.horizontal, metrics.space(12)).frame(minHeight: metrics.controlHeight(30))
                        .background(.primary.opacity(0.1), in: Capsule()).contentShape(Capsule())
                }.help("Pede os dados à IA. Não aprova nada.")
            }.font(metrics.font(.callout))
        }
    }

    // MARK: - The agent's card

    @ViewBuilder private var card: some View {
        if item.interaction != nil {
            // While the answer is open, the note and the buttons stay in the dock below.
            TickerDynamicCardView(item: item, style: palette.visualStyle, store: store, section: canAnswer ? .evidence : .all)
        } else if let visual = item.visual {
            TickerVisualEvidence(visual: visual, style: palette.visualStyle, accent: .mint)
        }
    }

    // MARK: - The proof

    @ViewBuilder private var originalText: some View {
        let text = original
        let lines = text.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline).count
        // Without a reading, the original is the only truth on screen.
        let open = showOriginal || (reading == nil && !isBare && !reader.isReading(item))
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
                let blocks = engine.blocks(for: item)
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

    // MARK: - Questions, answered on the private server

    private var ask: some View {
        let turns = engine.coPilotTurns(for: item, context: context)
        let busy = engine.isCoPilotBusy(for: item, context: context)
        let listening = voice.state.isListening
        return VStack(alignment: .leading, spacing: metrics.space(9)) {
            ForEach(turns.suffix(6)) { turn in
                Text(turn.text).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                    .foregroundStyle(turn.role == .human ? palette.secondaryText : palette.primaryText)
                    .fontWeight(turn.role == .human ? .semibold : .regular)
            }
            if canAnswer, let last = turns.last, last.role == .agent, last.text != TickerAILayerEngine.unavailable {
                Button("Usar como resposta") { draft.stage(last.text, for: item) }.foregroundStyle(.mint)
            }
            HStack(spacing: metrics.space(8)) {
                TextField("Perguntar à sua IA sobre isto…", text: $draft.observerQuestion)
                    .textFieldStyle(.plain).focused($asking).onSubmit(send)
                if busy { ProgressView().controlSize(.small) }
                Button { voice.toggleListening() } label: {
                    Image(systemName: listening ? "waveform" : "mic").foregroundStyle(listening ? .orange : palette.secondaryText)
                }.help("Ditar a pergunta")
            }
            .padding(.horizontal, metrics.space(11)).frame(minHeight: metrics.controlHeight(34))
            .background(palette.card, in: RoundedRectangle(cornerRadius: metrics.corner(9)))
            if let error = voice.state.errorMessage { Text(error).foregroundStyle(.orange) }
            // Extra context appears only for a person who is asking something.
            if asking || !draft.observerQuestion.isEmpty || !draft.references.isEmpty {
                if canAnswer { TickerContextPicker(item: item, store: store, draft: draft, context: connected) }
                else { MiniBoxContextBar(draft: $draft.observerQuestion) }
            }
        }.font(metrics.font(.callout))
    }

    private func send() {
        let question = draft.observerQuestion.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !question.isEmpty, !engine.isCoPilotBusy(for: item, context: context) else { return }
        voice.stopListening(commitFinal: false)
        draft.observerQuestion = ""
        engine.askCoPilot(about: item, question: question, context: context,
                          consent: .init(draft: draft, store: store, expectedContext: canAnswer ? context : nil))
    }
}
