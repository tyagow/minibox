import AVFoundation
import MiniBoxSharedCore
import Observation
import Speech
import SwiftUI

// Voice-to-Lens, AudioBrief Whisper and Quick Chat (plan §5).
// - Recognition is on-device pt-BR only. No silent switch to network transcription.
// - Intents map locally to lenses, undo and pin dictation. No voice intent can approve, archive or send.
// - The brief is opt-in, ≤ 6 s, never auto-plays, and stops on tap, card change or interruption.
// - Quick Chat streams from the paired M5 Max only: no tools, no fetching, no cloud fallback.

// MARK: - Push-to-talk

@MainActor
@Observable
final class MobileVoiceController {
    enum State: Equatable {
        case idle
        case listening
        case unavailable(String)
    }

    private(set) var state: State = .idle
    private(set) var transcript = ""

    @ObservationIgnored private let recognizer = SFSpeechRecognizer(locale: Locale(identifier: "pt-BR"))
    @ObservationIgnored private let engine = AVAudioEngine()
    @ObservationIgnored private var request: SFSpeechAudioBufferRecognitionRequest?
    @ObservationIgnored private var task: SFSpeechRecognitionTask?

    /// `SFSpeechAudioBufferRecognitionRequest.append` is designed to be fed from the audio tap thread.
    private struct RequestBox: @unchecked Sendable { let request: SFSpeechAudioBufferRecognitionRequest }

    func start(stopping brief: MobileAudioBriefPlayer?) async {
        brief?.stop()   // stop synthesis before recording
        guard let recognizer, recognizer.supportsOnDeviceRecognition else {
            state = .unavailable("Ditado em português indisponível. Confira Ajustes › Geral › Teclado.")
            return
        }
        guard await Self.authorize() else {
            state = .unavailable("Libere o microfone e o reconhecimento de fala nos Ajustes.")
            return
        }
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.record, mode: .measurement, options: .duckOthers)
            try session.setActive(true, options: .notifyOthersOnDeactivation)

            let request = SFSpeechAudioBufferRecognitionRequest()
            request.requiresOnDeviceRecognition = true
            request.shouldReportPartialResults = true
            request.taskHint = .confirmation
            self.request = request
            transcript = ""

            let box = RequestBox(request: request)
            let input = engine.inputNode
            input.removeTap(onBus: 0)
            input.installTap(onBus: 0, bufferSize: 1_024, format: input.outputFormat(forBus: 0)) { @Sendable buffer, _ in
                box.request.append(buffer)
            }
            engine.prepare()
            try engine.start()
            state = .listening
            task = recognizer.recognitionTask(with: request) { @Sendable [weak self] result, _ in
                guard let text = result?.bestTranscription.formattedString, let owner = self else { return }
                Task { @MainActor in owner.transcript = text }
            }
        } catch {
            stopEngine()
            state = .unavailable("Não foi possível usar o microfone agora.")
        }
    }

    /// Ends listening and returns the final transcript. Raw audio is never stored.
    func finish() async -> String {
        guard state == .listening else { return transcript }
        request?.endAudio()
        try? await Task.sleep(for: .milliseconds(350))   // let the last partial result land
        stopEngine()
        state = .idle
        return transcript
    }

    func dismissError() {
        if case .unavailable = state { state = .idle }
    }

    func cancel() {
        task?.cancel()
        stopEngine()
        if state == .listening { state = .idle }
    }

    private func stopEngine() {
        if engine.isRunning { engine.stop() }
        engine.inputNode.removeTap(onBus: 0)
        task?.finish()
        task = nil
        request = nil
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }

    nonisolated private static func authorize() async -> Bool {
        let speech = await withCheckedContinuation { (continuation: CheckedContinuation<Bool, Never>) in
            SFSpeechRecognizer.requestAuthorization { @Sendable status in continuation.resume(returning: status == .authorized) }
        }
        guard speech else { return false }
        return await AVAudioApplication.requestRecordPermission()
    }
}

/// Press and hold to talk. Routes deterministic intents; an unmatched phrase stays an editable question.
struct MobileVoiceButton: View {
    let pinMode: Bool
    let brief: MobileAudioBriefPlayer?
    let onIntent: (MobileVoiceIntent) -> Void

    @State private var voice = MobileVoiceController()
    @State private var pressing = false

    var body: some View {
        VStack(alignment: .leading, spacing: Veto.Spacing.xs) {
            Label(pressing ? "Ouvindo…" : "Segure para falar", systemImage: pressing ? "waveform" : "mic")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(pressing ? Veto.darkInk : Veto.ink)
                .frame(maxWidth: .infinity, minHeight: Veto.minTouch)
                .vetoGlass(fill: pressing ? Veto.mint : Veto.card)
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { _ in
                            guard !pressing else { return }
                            pressing = true
                            Task { await voice.start(stopping: brief) }
                        }
                        .onEnded { _ in
                            pressing = false
                            Task {
                                let text = await voice.finish()
                                guard !text.isEmpty else { return }
                                onIntent(MobileVoiceIntent.classify(text, pinModeActive: pinMode))
                            }
                        }
                )
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Falar")
                .accessibilityHint("Diga compare, barras, só exceções, etapas, frases ou desfazer. Voz nunca aprova nada.")
            if !voice.transcript.isEmpty {
                Text("“\(voice.transcript)”").font(.footnote).foregroundStyle(Veto.mist)
            }
            if case .unavailable(let message) = voice.state {
                Text(message).font(.footnote).foregroundStyle(Veto.amber)
            }
        }
        .onDisappear { voice.cancel() }
    }
}

extension MobileVoiceIntent {
    /// The lens a voice intent selects, if any.
    var lens: VisualLensID? {
        if case .lens(let raw) = self { return VisualLensID(rawValue: raw) }
        return nil
    }
}

// MARK: - AudioBrief Whisper

@MainActor
@Observable
final class MobileAudioBriefPlayer: NSObject, AVSpeechSynthesizerDelegate {
    static let enabledKey = "minibox.mobile.audio-brief.enabled"

    private(set) var speakingCardID: UUID?
    @ObservationIgnored private let synthesizer = AVSpeechSynthesizer()
    @ObservationIgnored private var cutoff: Task<Void, Never>?

    override init() {
        super.init()
        synthesizer.delegate = self
    }

    var isEnabled: Bool {
        get { UserDefaults.standard.bool(forKey: Self.enabledKey) }
        set { UserDefaults.standard.set(newValue, forKey: Self.enabledKey) }
    }

    /// One safe consequence from verified state; no raw labels, identifiers or model claims.
    static func brief(for card: MobileRadarCard, spec: VisualSceneSpec?) -> String {
        var sentences: [String] = []
        if let spec, !spec.contradictions.isEmpty {
            sentences.append(spec.contradictions.count == 1 ? "Há uma medição conflitante." : "Há medições conflitantes.")
            sentences.append("Confira a origem antes de decidir.")
        } else if let spec, !spec.partialWarnings.isEmpty {
            sentences.append("A lista está incompleta.")
            sentences.append("Veja o que não foi listado.")
        }
        if card.isAnswerable(at: .now) {
            sentences.append(card.decisionSheet.map { "\($0.items.count) decisões aguardam você." } ?? "Uma decisão aguarda você.")
        } else if sentences.isEmpty {
            sentences.append("Atualização sem decisão pendente.")
        }
        return MobileAudioBrief.fit(sentences)
    }

    func toggle(card: MobileRadarCard, spec: VisualSceneSpec?) {
        if speakingCardID == card.id {
            stop()
            return
        }
        stop()
        let text = Self.brief(for: card, spec: spec)
        guard !text.isEmpty else { return }
        do {
            try AVAudioSession.sharedInstance().setCategory(.playback, mode: .spokenAudio, options: .duckOthers)
            try AVAudioSession.sharedInstance().setActive(true)
        } catch {
            return
        }
        let utterance = AVSpeechUtterance(string: text)
        utterance.voice = AVSpeechSynthesisVoice(language: "pt-BR")
        utterance.rate = AVSpeechUtteranceDefaultSpeechRate
        speakingCardID = card.id
        synthesizer.speak(utterance)
        cutoff = Task { [weak self] in
            try? await Task.sleep(for: .seconds(MobileAudioBrief.maxSeconds + 0.2))
            guard !Task.isCancelled else { return }
            self?.stop()
        }
    }

    /// Immediate stop: tap, card change, interruption or headphone removal.
    func stop() {
        cutoff?.cancel()
        cutoff = nil
        if synthesizer.isSpeaking { synthesizer.stopSpeaking(at: .immediate) }
        speakingCardID = nil
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        Task { @MainActor in self.stop() }
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) {
        Task { @MainActor in self.speakingCardID = nil }
    }
}

// MARK: - Quick Chat ("Perguntar à minha IA")

struct MobileQuickChatSheet: View {
    let card: MobileRadarCard
    var initialQuestion: String = ""

    @Environment(MobileRadarStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var question = ""
    @State private var settings = false
    @Environment(\.dynamicTypeSize) private var type
    @State private var answer = ""
    @State private var status: String?
    @State private var streaming: Task<Void, Never>?
    @FocusState private var focused: Bool

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: Veto.Spacing.md) {
                    Text(MobileCardReading(card: card).headline)
                        .font(.subheadline)
                        .foregroundStyle(.white)
                        .lineLimit(2).minimumScaleFactor(0.75)
                    MobileConversationHistory(cardID: card.id)
                    if !store.hasInference {
                        if !question.isEmpty {
                            Text(question).font(.body).foregroundStyle(.white).textSelection(.enabled)
                        }
                        Text("Conecte sua IA nos Ajustes para conversar em privado.")
                            .font(.subheadline).foregroundStyle(Veto.pearl)
                        Button("Abrir Ajustes") { settings = true }.buttonStyle(VetoButtonStyle(primary: true))
                    } else {
                        TextField("Perguntar à minha IA", text: $question,
                                  prompt: Text("Perguntar à minha IA").foregroundColor(Veto.pearl), axis: .vertical)
                            .lineLimit(1...5)
                            .focused($focused)
                            .padding(Veto.Spacing.sm)
                            .frame(minHeight: Veto.minTouch)
                            .vetoGlass()
                            .foregroundStyle(Veto.ink)
                            .submitLabel(.send)
                            .onSubmit(ask)
                        let layout = type >= .xxLarge ? AnyLayout(VStackLayout()) : AnyLayout(HStackLayout())
                        layout {
                            Button(action: ask) {
                                Label(streaming == nil ? "Perguntar" : "Parar", systemImage: streaming == nil ? "paperplane" : "stop.fill")
                                    .frame(maxWidth: .infinity)
                            }
                            .buttonStyle(VetoButtonStyle(primary: true))
                            .disabled(question.trimmingCharacters(in: .whitespaces).isEmpty && streaming == nil)
                            Button {
                                Task { status = await store.semanticLens(instruction: question, for: card.id) ?? "Lente aplicada e verificada." }
                            } label: {
                                Label("Mudar lente", systemImage: "eye")
                                    .frame(maxWidth: .infinity)
                            }
                            .buttonStyle(VetoButtonStyle())
                            .disabled(question.isEmpty || streaming != nil)
                        }
                    }
                    MobileVoiceButton(pinMode: false, brief: nil) { intent in
                        switch intent {
                        case .question(let text), .pinDictation(let text): question = text
                        case .lens(let raw):
                            if let lens = VisualLensID(rawValue: raw) { Task { await store.selectLens(lens, for: card.id) } }
                        case .undo: store.undoLens(for: card.id)
                        }
                    }
                    if let status {
                        Text(status).font(.footnote).foregroundStyle(Veto.mist)
                    }
                    if !answer.isEmpty {
                        VStack(alignment: .leading, spacing: Veto.Spacing.xs) {
                            MobilePill("Inferido · sua IA", systemImage: "cpu", role: .warning)
                            MobileMarkdown(answer)
                                .font(.body)
                                .foregroundStyle(Veto.ink)
                                .textSelection(.enabled)
                        }
                        .padding(Veto.Spacing.md)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .vetoGlass()
                        Text("A resposta é só leitura. Nada é enviado ao agente nem aprovado por aqui.")
                            .font(.footnote)
                            .foregroundStyle(Veto.mist)
                    }
                }
                .padding(Veto.Spacing.lg)
            }
            .scrollDismissesKeyboard(.interactively)
            .background(VetoStage())
            .navigationTitle("Conversa privada")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Fechar") { dismiss() } }
            }
        }
        .tint(.white)
        .sheet(isPresented: $settings) { MobileSettingsSheet() }
        .presentationDetents([.large])
        .presentationBackground { VetoStage() }
        .onAppear {
            question = initialQuestion
            focused = store.hasInference && initialQuestion.isEmpty
        }
        .task(id: card.revision) { await store.loadEvidence(for: card) }
        .onDisappear { streaming?.cancel() }
    }

    private func ask() {
        if let running = streaming {
            running.cancel()
            return
        }
        guard let stream = store.askMyAI(question: question, about: card) else { return }
        let prompt = question
        question = ""
        answer = ""
        status = "Pensando no M5 Max…"
        streaming = Task {
            do {
                await store.remember(prompt, question: true, card: card.id)
                for try await delta in stream {
                    answer += delta
                    status = nil
                }
            } catch let error as MobileHubError {
                status = error.message
            } catch is CancellationError {
                status = "Parado."
            } catch {
                status = "Sua IA não respondeu. Tente de novo."
            }
            if !answer.isEmpty {
                await store.remember(answer, question: false, card: card.id)
                answer = ""
            }
            streaming = nil
        }
    }
}

struct MobileConversationHistory: View {
    let cardID: UUID
    var preview = false
    @State private var expanded = false
    @Environment(MobileRadarStore.self) private var store

    var body: some View {
        let lines = store.conversation(for: cardID)
        if !lines.isEmpty {
            LazyVStack(alignment: .leading, spacing: 11) {
                if preview && lines.count > 2 {
                    Button(expanded ? "Mostrar só as últimas" : "Ver conversa completa (\(lines.count))") {
                        expanded.toggle()
                    }
                    .buttonStyle(VetoButtonStyle(compact: true))
                }
                ForEach(lines.suffix(preview && !expanded ? 2 : lines.count)) { line in
                    let answer = line.role == "answer"
                    HStack(alignment: .top, spacing: 9) {
                        Image(systemName: answer ? "sparkles" : line.role == "question" ? "person" : "chevron.left.forwardslash.chevron.right")
                            .font(.system(size: 14, weight: .semibold))
                            .frame(width: 29, height: 29)
                            .background(.white.opacity(0.065), in: Circle())
                        VStack(alignment: .leading, spacing: 3) {
                            HStack {
                                Text(line.author).font(.footnote.weight(.semibold))
                                Text(MobileStatusLine.age(from: line.timestamp, now: .now))
                                    .font(.caption).foregroundStyle(Veto.mist)
                            }
                            .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                            if preview && !expanded {
                                Text(MobileCardReading.lines(line.text, report: true).first ?? "Ver em Ler tudo")
                                    .font(.footnote).lineLimit(3)
                                    .foregroundStyle(answer ? Veto.mint : Veto.pearl)
                            } else {
                                MobileMarkdown(line.text).font(.subheadline)
                                    .foregroundStyle(answer ? Veto.mint : Veto.pearl)
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .foregroundStyle(answer ? Veto.mint : .white)
                    .padding(12)
                    .vetoGlass(radius: 18, fill: answer ? Veto.ActionRole.positive.surface : Veto.card)
                }
            }
        }
    }
}

/// The draft stays editable in private chat. Dictation never submits a decision.
struct MobileComposer: View {
    let card: MobileRadarCard?
    let brief: MobileAudioBriefPlayer
    var compact = false
    var searching = false
    @State private var draft = ""
    @State private var target: MobileRadarCard?
    @State private var voice = MobileVoiceController()
    @State private var listening = false
    @FocusState private var editing: Bool

    var body: some View {
        // Keep the draft, but remove the field and its focus while searching.
        if !searching { composer }
    }

    private var composer: some View {
        VStack(spacing: 4) {
            if case .unavailable(let reason) = voice.state {
                Text(reason).font(.footnote).foregroundStyle(.white)
                    .padding(12).vetoGlass().frame(maxWidth: .infinity, alignment: .trailing)
                    .task(id: reason) {
                        do { try await Task.sleep(for: .seconds(4)) } catch { return }
                        voice.dismissError()
                    }
            }
            if compact, let card, editing || !draft.isEmpty || listening {
                Text("Sobre \(MobileCardReading(card: card).headline)")
                    .font(.footnote).foregroundStyle(Veto.pearl).lineLimit(1)
            }
            HStack(spacing: 0) {
                Button { target = card } label: {
                    Image(systemName: "terminal").frame(width: 44, height: 44).contentShape(Rectangle())
                }.accessibilityLabel("Abrir conversa privada")
                let prompt = "Pergunte à sua IA…"
                TextField(prompt, text: $draft, prompt: Text(prompt).foregroundColor(Veto.mist))
                    .font(.subheadline).frame(minHeight: 44).focused($editing).submitLabel(.continue)
                    .onSubmit { target = card }
                Button {
                    Task {
                        if listening {
                            draft = await voice.finish()
                            listening = false
                        } else {
                            await voice.start(stopping: brief)
                            listening = voice.state == .listening
                        }
                    }
                } label: {
                    Image(systemName: listening ? "stop.fill" : "mic")
                        .frame(width: 44, height: 44).contentShape(Rectangle())
                        .foregroundStyle(listening ? Veto.coral : Veto.mist)
                }.accessibilityLabel(listening ? "Terminar ditado" : "Ditar pergunta")
                if !compact || !draft.isEmpty {
                    Button { target = card } label: {
                        Image(systemName: "arrow.up").font(.headline)
                            .frame(width: 30, height: 30).foregroundStyle(Veto.darkInk)
                            .background(Veto.mint, in: Circle())
                            .frame(width: 44, height: 44).contentShape(Rectangle())
                    }.accessibilityLabel("Continuar na conversa privada")
                }
            }
            .font(.system(size: 17, weight: .semibold))
            .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
            .padding(.horizontal, 3).padding(.vertical, 2)
            .vetoGlass(radius: 24, fill: Veto.band)
            .disabled(card == nil)
        }
        .sheet(item: $target) { selected in MobileQuickChatSheet(card: selected, initialQuestion: draft) }
        .onChange(of: target) { _, _ in editing = false }
        // A draft belongs to the card it was written about. When the user moves to another card,
        // the question must not travel with it: clear the text, the dictation and the "Sobre" line.
        .onChange(of: card?.id) { _, _ in
            draft = ""
            if listening { voice.cancel(); listening = false }
            editing = false
        }
        .onDisappear { if listening { voice.cancel(); listening = false } }
    }
}
