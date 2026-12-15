import Foundation
import MiniBoxCore
import MiniBoxSharedCore
import Testing
@testable import TickerTool

/// "Ouvir resumo" must say what the card says, not only its title. Every test uses invented cards and a stub
/// inference: nothing here reaches a real model or the speakers.
@MainActor
@Suite("TickerSpokenBrief")
struct TickerSpokenBriefTests {
    /// A report whose decisive facts sit deep in full_content, far from the headline and the details.
    private func reportCard(actions: [String] = ["Aprovar", "Adiar"]) -> TickerItem {
        let full = """
        ## Resumo
        A migração do banco de testes terminou durante a madrugada.

        ## Contexto
        O time trocou o servidor antigo por um novo em outra região.
        A troca levou mais tempo do que o previsto por causa de índices grandes.

        ## Detalhes finais
        A conta mensal sobe de R$ 1.900 para R$ 2.450 com o servidor novo.
        Durante a troca, 37 pedidos ficaram parados por 12 minutos e voltaram sozinhos.
        """
        return TickerItem(
            text: "Migração do banco concluída",
            details: "Troca de servidor feita na madrugada.",
            fullContent: full,
            source: "Infra Bot",
            channel: "ops",
            interaction: actions.isEmpty ? nil : TickerInteractionState(
                status: .pending,
                actions: actions.enumerated().map { TickerCardAction(id: "a\($0.offset)", label: $0.element) }
            )
        )
    }

    private func wait(until condition: @MainActor () -> Bool, seconds: Double = 600) async {
        // Returns as soon as the condition holds; the long ceiling only matters on a machine under heavy load.
        let deadline = ContinuousClock.now + .seconds(seconds)
        while !condition(), ContinuousClock.now < deadline { try? await Task.sleep(for: .milliseconds(10)) }
    }

    // MARK: Private AI

    @Test("With the private AI, the brief says facts that exist only in full_content, and it is cached")
    func aiBriefReadsFullContent() async throws {
        let prompts = PromptLog()
        let answer = """
        {"aconteceu":"A troca de servidor do banco de testes terminou, mas a conta mensal vai subir.",
         "numeros":["conta nova R$ 2.450","37 pedidos parados por 12 minutos"],
         "risco":"Os pedidos parados podem voltar a acontecer na próxima troca.",
         "acao":"Escolha entre Aprovar ou Adiar o servidor novo."}
        """
        let reader = TickerReader(timeout: .seconds(600), infer: { system, prompt in
            await prompts.append(system: system, prompt: prompt)
            return system.contains("resumo falado") ? answer : nil
        })
        let engine = SilentWhisperSpeechEngine()
        let player = TickerAudioBriefWhisperPlayer(engine: engine)
        player.briefSource = reader
        let item = reportCard()

        // The opening is spoken at once: source, status and headline.
        let opening = try #require(player.toggleWhisper(for: item))
        #expect(opening.text.contains("Infra Bot"))
        #expect(opening.text.contains("Migração do banco concluída"))
        #expect(engine.spokenCalls.count == 1)

        await wait { reader.spokenBrief(for: item) != nil }
        let logged = await prompts.prompts
        #expect(logged.contains { $0.contains("37 pedidos ficaram parados") }, "the AI read the full content")

        engine.simulateFinish(itemID: item.id)
        #expect(engine.spokenCalls.count == 2, "the rest follows the opening")
        let rest = try #require(engine.spokenCalls.last?.text)
        #expect(rest.contains("R$ 2.450"))
        #expect(rest.contains("37 pedidos"))
        #expect(rest.contains("Aprovar"))
        #expect(player.spokenText.contains(opening.text) && player.spokenText.contains(rest))
        #expect(player.isSpeaking)
        engine.simulateFinish(itemID: item.id)
        #expect(player.phase == .completed(itemID: item.id.uuidString))

        // Cached per content: the next press reads the whole AI brief in one go, without asking the model again.
        let asked = logged.count
        let whole = try #require(player.toggleWhisper(for: item))
        #expect(whole.text.contains("R$ 2.450"))
        #expect(whole.text.contains("Infra Bot"))
        #expect(whole.wordCount <= TickerSpokenBriefComposer.maxWords)
        #expect(whole.estimatedDurationSeconds >= 12 && whole.estimatedDurationSeconds <= 40)
        #expect(await prompts.prompts.count == asked)
        player.cancelImmediately()
    }

    @Test("An AI brief that invents a number is dropped; the grounded brief is read instead")
    func inventedNumbersAreRejected() async throws {
        let reader = TickerReader(timeout: .seconds(600), infer: { system, _ in
            system.contains("resumo falado")
                ? #"{"aconteceu":"A migração custou 99999 reais e falhou em 3 regiões.","numeros":[],"risco":"","acao":""}"#
                : nil
        })
        let engine = SilentWhisperSpeechEngine()
        let player = TickerAudioBriefWhisperPlayer(engine: engine)
        player.briefSource = reader
        player.continuationWait = .milliseconds(20)
        let item = reportCard()

        _ = try #require(player.toggleWhisper(for: item))
        engine.simulateFinish(itemID: item.id)
        await wait { engine.spokenCalls.count == 2 }
        let rest = try #require(engine.spokenCalls.last?.text)
        #expect(!rest.contains("99999"))
        #expect(rest.contains("Aprovar"), "the grounded rest still names the choices")
        #expect(reader.spokenBrief(for: item) == nil)
        player.cancelImmediately()
    }

    @Test("When the AI is slow, the grounded rest follows the opening; a late answer is not spoken")
    func slowAIFallsBackToGroundedRest() async throws {
        let gate = SlowGate()
        let reader = TickerReader(infer: { _, _ in
            await gate.wait()
            return #"{"aconteceu":"Resposta atrasada sobre a migração do banco.","numeros":[],"risco":"","acao":""}"#
        })
        let engine = SilentWhisperSpeechEngine()
        let player = TickerAudioBriefWhisperPlayer(engine: engine)
        player.briefSource = reader
        player.continuationWait = .milliseconds(30)
        let item = reportCard()

        _ = try #require(player.toggleWhisper(for: item))
        engine.simulateFinish(itemID: item.id)
        await wait { engine.spokenCalls.count == 2 }
        #expect(engine.spokenCalls.count == 2)
        #expect(engine.spokenCalls.last?.text.contains("Atrasada") == false)
        engine.simulateFinish(itemID: item.id)
        #expect(player.phase == .completed(itemID: item.id.uuidString))

        await gate.open()
        await wait { reader.spokenBrief(for: item) != nil }
        #expect(engine.spokenCalls.count == 2, "a late AI answer is cached, never spoken over silence")
    }

    // MARK: Without AI

    @Test("Without the AI, the brief includes the reading's sentence, its numbers and the choices, not only the title")
    func fallbackUsesTheReading() throws {
        let item = reportCard()
        let source = StubSource(reading: MiniBoxReading(
            verdict: .needsYou,
            sentence: "A conta do banco sobe para R$ 2.450 por mês.",
            missing: ["como desfazer"],
            facts: [.init(name: "pedidos parados", value: "37")]
        ))
        let engine = SilentWhisperSpeechEngine()
        let player = TickerAudioBriefWhisperPlayer(engine: engine)
        player.briefSource = source

        let script = try #require(player.toggleWhisper(for: item))
        #expect(engine.spokenCalls.count == 1)
        #expect(script.text.contains("A conta do banco sobe para R$ 2.450 por mês."))
        #expect(script.text.contains("pedidos parados 37"))
        #expect(script.text.contains("Aprovar ou Adiar"))
        #expect(script.text.contains("como desfazer"))
        #expect(script.wordCount > TickerSpokenBriefComposer.wordCount(item.text) + 10)
    }

    @Test("Without the AI or a reading, the brief still reads the details and the report")
    func fallbackUsesDetailsWithoutReading() throws {
        let item = TickerItem(text: "Backup noturno", details: "O backup das fotos terminou sem erro e ocupa menos espaço que ontem.",
                              source: "Cron", channel: "ops")
        let engine = SilentWhisperSpeechEngine()
        let player = TickerAudioBriefWhisperPlayer(engine: engine)
        player.briefSource = TickerReader()   // not live in tests: no model is reached
        let script = try #require(player.toggleWhisper(for: item))
        #expect(script.text.contains("Backup noturno"))
        #expect(script.text.contains("O backup das fotos terminou sem erro"))
    }

    @Test("A card with only a title reads the title once, with no invented content")
    func titleOnlyCard() throws {
        let item = TickerItem(text: "Deploy feito", source: "CI", channel: "ops")
        let player = TickerAudioBriefWhisperPlayer(engine: SilentWhisperSpeechEngine())
        player.briefSource = StubSource()
        let script = try #require(player.toggleWhisper(for: item))
        #expect(script.text == "CI, atualização. Deploy feito.")
    }

    // MARK: Latency

    @Test("Speech starts fast and stops at once, even on a long report with the AI still writing")
    func startAndCancelLatency() async throws {
        let gate = SlowGate()
        let reader = TickerReader(infer: { _, _ in await gate.wait(); return nil })
        let long = (1...600).map { "Linha \($0): o serviço \($0 % 7) respondeu em \($0 * 3) ms." }.joined(separator: "\n")
        let item = TickerItem(text: "Relatório de latência", details: "Resumo do dia.", fullContent: long,
                              source: "Monitor", channel: "ops")
        let engine = SilentWhisperSpeechEngine()
        let player = TickerAudioBriefWhisperPlayer(engine: engine)
        player.briefSource = reader

        _ = try #require(player.toggleWhisper(for: item))
        #expect((player.lastStartLatencyMs ?? 999) < 150)
        #expect(engine.spokenCalls.count == 1)

        engine.simulateFinish(itemID: item.id)   // now waiting for the AI
        #expect(player.isActive)
        player.cancelImmediately()
        #expect(!player.isActive)
        #expect((player.lastCancelLatencyMs ?? 999) < 5)

        await gate.open()
        try? await Task.sleep(for: .milliseconds(50))
        #expect(engine.spokenCalls.count == 1, "nothing is spoken after a cancel")

        // Without the AI, a long report still starts at once; its rest is built while the opening plays.
        let offline = TickerAudioBriefWhisperPlayer(engine: SilentWhisperSpeechEngine())
        let quiet = try #require(offline.engine as? SilentWhisperSpeechEngine)
        offline.briefSource = StubSource()
        _ = try #require(offline.toggleWhisper(for: item))
        #expect((offline.lastStartLatencyMs ?? 999) < 150)
        quiet.simulateFinish(itemID: item.id)
        #expect(quiet.spokenCalls.count == 2)
        #expect(quiet.spokenCalls.last?.text.contains("Linha 1") == true || quiet.spokenCalls.last?.text.contains("Resumo do dia") == true)
        quiet.simulateFinish(itemID: item.id)
        #expect(offline.phase == .completed(itemID: item.id.uuidString))

        // Cancel while the opening is still speaking.
        _ = try #require(player.toggleWhisper(for: item))
        #expect((player.lastStartLatencyMs ?? 999) < 150)
        _ = player.toggleWhisper(for: item)
        #expect(!player.isActive)
        #expect((player.lastCancelLatencyMs ?? 999) < 5)
    }

    // MARK: Composer

    @Test("Numbers are grounded only when every digit run exists in the card")
    func groundingCheck() {
        #expect(TickerSpokenBriefComposer.isGrounded("37 pedidos", in: "foram 37 pedidos"))
        #expect(!TickerSpokenBriefComposer.isGrounded("38 pedidos", in: "foram 37 pedidos"))
        #expect(TickerSpokenBriefComposer.isGrounded("sem números", in: ""))
    }

    @Test("A long brief is cut at a whole sentence inside the word limit")
    func limitCutsAtSentence() {
        let text = (1...60).map { _ in "Uma frase curta de teste." }.joined(separator: " ")
        let cut = TickerSpokenBriefComposer.limit(text)
        #expect(TickerSpokenBriefComposer.wordCount(cut) <= TickerSpokenBriefComposer.maxWords)
        #expect(cut.hasSuffix("."))
    }
}

private actor PromptLog {
    var prompts: [String] = []
    func append(system: String, prompt: String) { prompts.append(system + "\n" + prompt) }
}

private actor SlowGate {
    private var isOpen = false
    private var waiters: [CheckedContinuation<Void, Never>] = []
    func wait() async {
        if isOpen { return }
        await withCheckedContinuation { waiters.append($0) }
    }
    func open() {
        isOpen = true
        waiters.forEach { $0.resume() }
        waiters.removeAll()
    }
}

@MainActor
private final class StubSource: TickerSpokenBriefSource {
    let stubReading: MiniBoxReading?
    init(reading: MiniBoxReading? = nil) { stubReading = reading }
    func reading(for item: TickerItem) -> MiniBoxReading? { stubReading }
    func digest(for item: TickerItem) -> TickerReportDigest? {
        item.reportBody.isEmpty ? nil : TickerReportDigest(body: item.reportBody, reading: stubReading)
    }
    func cachedDigest(for item: TickerItem) -> TickerReportDigest? { nil }
    func spokenBrief(for item: TickerItem) -> TickerSpokenBrief? { nil }
    var canComposeSpokenBrief: Bool { false }
    func composeSpokenBrief(_ item: TickerItem, needsYou: Bool) async -> TickerSpokenBrief? { nil }
}
