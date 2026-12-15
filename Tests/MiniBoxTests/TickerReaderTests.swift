import Foundation
import Testing
@testable import MiniBoxCore
@testable import TickerTool

@MainActor @Suite("The private reading decides what reaches the user", .serialized)
struct TickerReaderTests {
    private nonisolated static func answer(_ verdict: String, _ sentence: String = "Frase", missing: String = "[]") -> String {
        #"{"veredito":"\#(verdict)","frase":"\#(sentence)","motivo":"rotina","falta":\#(missing),"fatos":[],"trecho":""}"#
    }

    private func isolated(_ infer: @escaping TickerReader.Inference,
                          _ test: @MainActor (TickerHUDController, TickerReader) async throws -> Void) async throws {
        let suite = "minibox.test.reader.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(suite + ".json")
        let reader = TickerReader(infer: infer)
        let hud = TickerHUDController(store: TickerStore(storageURL: url), config: .init(defaults: defaults),
                                      urgency: .init(defaults: defaults),
                                      defaults: defaults, reader: reader)
        defer {
            hud.hideHUD()
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: url)
        }
        try await test(hud, reader)
    }

    @Test("Quotes and facts survive only when the original text contains them")
    func honestParse() throws {
        let raw = """
        Claro! {"veredito":"Precisa","frase":"O banco parou","motivo":"serviço parado","falta":["impacto"],
        "fatos":[{"nome":"erro","valor":"HTTP 500"},{"nome":"custo","valor":"R$ 9.000"}],"trecho":"o  banco PAROU às 14h"}
        """
        let reading = try #require(MiniBoxReading.parse(raw, source: "Às 14h: o banco parou às 14h com HTTP 500."))
        #expect(reading.verdict == .needsYou && reading.missing == ["impacto"])
        #expect(reading.facts == [.init(name: "erro", value: "HTTP 500")])
        #expect(reading.quote != nil)
        let invented = #"{"veredito":"saber","frase":"x","trecho":"isto não existe"}"#
        #expect(MiniBoxReading.parse(invented, source: "outra coisa")?.quote == nil)
        for broken in ["", "sem json", #"{"veredito":"talvez","frase":"x"}"#, #"{"veredito":"saber","frase":" "}"#] {
            #expect(MiniBoxReading.parse(broken, source: "x") == nil)
        }
    }

    @Test("A malformed detail never costs the whole reading")
    func tolerantParse() throws {
        let raw = #"{"veredito":"precisa","frase":"Erro 500","motivo":null,"falta":"nada","trecho":7,"fatos":[{"nome":"erro","value":500},{"nome":"sem valor"}]}"#
        let reading = try #require(MiniBoxReading.parse(raw, source: "erro 500 no servidor"))
        #expect(reading.verdict == .needsYou && reading.facts == [.init(name: "erro", value: "500")])
        #expect(reading.missing.isEmpty && reading.reason.isEmpty)
    }

    @Test("A failed reading gets one quiet second attempt, and only one")
    func retry() async throws {
        let calls = Counter()
        let reader = TickerReader(retryDelay: .milliseconds(600)) { _, prompt in
            await calls.add()
            return prompt.contains("NUNCA") ? nil : await calls.value == 1 ? nil : Self.answer("saber", "Agora sim")
        }
        let item = TickerItem(text: "Backup feito")
        #expect(await reader.waitForReading(item, seconds: 30) == nil)
        for _ in 0..<250 where reader.reading(for: item) == nil { try await Task.sleep(for: .milliseconds(20)) }
        #expect(reader.reading(for: item)?.sentence == "Agora sim" && !reader.hasFailed(item))

        let lost = TickerItem(text: "NUNCA responde")
        reader.read(lost)
        for _ in 0..<250 where await calls.value < 4 { try await Task.sleep(for: .milliseconds(20)) }
        try await Task.sleep(for: .milliseconds(900))
        let total = await calls.value
        #expect(total == 4 && reader.hasFailed(lost))
    }

    @Test("A long message keeps its last lines, and a partial reading never hides it")
    func partial() {
        let item = TickerItem(text: "Log", fullContent: String(repeating: "linha sem novidade\n", count: 2_000) + "PRAZO: amanhã às 9h")
        let evidence = TickerReader.evidence(item)
        #expect(evidence.isPartial && evidence.text.contains("PRAZO: amanhã às 9h"))
        #expect(evidence.text.utf8.count < TickerReader.maxEvidenceBytes + 200)
        #expect(MiniBoxReading.parse(Self.answer("ruido"), source: "", isPartial: true)?.verdict == .goodToKnow)
    }

    @Test("Noise is filtered whatever the sender calls it; decisions, failures and receipts are not")
    func placement() async throws {
        try await isolated({ _, prompt in prompt.contains("SEM RESPOSTA") ? nil : Self.answer("ruido") }) { hud, reader in
            let noise = try #require(hud.store.post(text: "Comecei a tarefa", priority: .breaking))
            let decision = try #require(hud.store.post(text: "Publicar?", interaction: .init(actions: [.init(id: "ok", label: "OK")])))
            let failed = try #require(hud.store.post(text: "SEM RESPOSTA"))
            #expect(reader.placement(noise) == .goodToKnow)
            for item in [noise, decision, failed] { _ = await reader.waitForReading(item, seconds: 30) }
            #expect(reader.placement(noise) == .filtered)
            #expect(reader.placement(decision) == .needsYou)
            #expect(reader.placement(failed) == .goodToKnow && reader.hasFailed(failed))
            #expect(hud.visibleItems.map(\.id).first == decision.id && hud.visibleItems.last?.id == noise.id)

            reader.setRescued(true, noise)
            #expect(reader.placement(noise) == .goodToKnow)
            reader.setRescued(false, noise)

            guard case .committed = TickerResponseBroker.shared.commitResponse(
                interactionID: try #require(decision.interaction?.interactionID), actionID: "ok", store: hud.store) else {
                Issue.record("Expected a saved answer"); return
            }
            let answered = try #require(hud.store.items.first { $0.id == decision.id })
            #expect(reader.placement(answered) == .goodToKnow)
        }
    }

    @Test("Only the verdict wakes the window; without a verdict the older rules still work")
    func interruptions() async throws {
        let verdicts = ["ROTINA": "ruido", "FATO": "saber", "RISCO": "precisa"]
        try await isolated({ _, prompt in
            verdicts.first { prompt.contains($0.key) }.map { Self.answer($0.value) }
        }) { hud, _ in
            @MainActor func arrives(_ text: String, _ priority: TickerPriority) async throws -> Bool {
                hud.hideHUD()
                hud.incomingDecisionID = nil
                let item = try #require(hud.store.post(text: text, priority: priority))
                await hud.receiveIncoming(item, patience: 5)?.value
                return hud.config.isHUDVisible && hud.incomingDecision?.id == item.id
            }
            let cases: [(String, TickerPriority, Bool)] = [
                ("ROTINA urgente", .breaking, false), ("FATO urgente", .breaking, false), ("RISCO sem alarde", .normal, true),
                ("sem leitura, urgente", .urgent, true), ("sem leitura, normal", .normal, false)
            ]
            for (text, priority, wakes) in cases {
                let woke = try await arrives(text, priority)
                #expect(woke == wakes, "\(text)")
            }
            hud.urgency.dndEnabled = true
            let disturbed = try await arrives("RISCO em não perturbe", .breaking)
            #expect(disturbed == false)
        }
    }

    @Test("One reading per content is saved, and it survives a restart with the user's rescue")
    func persistence() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("readings-\(UUID()).json")
        defer { try? FileManager.default.removeItem(at: url) }
        let calls = Counter()
        let item = TickerItem(text: "Backup feito")
        let reader = TickerReader(cacheURL: url) { _, _ in await calls.add(); return Self.answer("ruido", "Backup ok") }
        reader.read(item)
        reader.read(item)
        await reader.worker?.value
        reader.read(item)
        reader.setRescued(true, item)
        let count = await calls.value
        #expect(count == 1)
        await reader.cacheWrite?.value
        let mode = try FileManager.default.attributesOfItem(atPath: url.path)[.posixPermissions] as? Int
        #expect(mode == 0o600)
        let reloaded = TickerReader(cacheURL: url) { _, _ in nil }
        #expect(reloaded.reading(for: item)?.sentence == "Backup ok" && reloaded.isRescued(item))
        var edited = item
        edited.text = "Backup falhou"
        #expect(reloaded.reading(for: edited) == nil)
    }

    @Test("Asking for what is missing approves nothing and lets the agent reopen the question")
    func missingContext() async throws {
        try await isolated({ _, _ in Self.answer("precisa", missing: #"["impacto","como desfazer"]"#) }) { hud, reader in
            let item = try #require(hud.store.post(text: "Apagar a tabela?", interaction: .init(
                ownerPrincipalID: "local", actions: [.init(id: "approve", label: "Apagar", style: .destructive)])))
            _ = await reader.waitForReading(item, seconds: 30)
            #expect(hud.askForContext(item))
            let saved = try #require(hud.store.items.first { $0.id == item.id }?.interaction)
            #expect(saved.response?.actionID == "need_more_context" && saved.response?.asksForContext == true)
            #expect(saved.response?.inputText == "Antes de decidir, me explica em palavras simples: impacto; como desfazer.")
            #expect(saved.multiTurn && saved.status == .responded)
            #expect(hud.askForContext(item) == false)
            #expect(!MiniBoxReading.isHisOwn("como desfazer") && MiniBoxReading.isHisOwn("confirmação de que ele quer apagar"))
            let guidance = TickerProtocolContract.guidance(
                interactionID: saved.interactionID, itemID: item.id, status: .responded, responseID: saved.response?.id,
                phase: nil, multiTurn: true, needsContext: true)
            #expect((guidance["next"] as? [String: Any])?["tool"] as? String == "ticker_reply")
            #expect((guidance["guidance"] as? String)?.hasPrefix("Nothing was approved") == true)
        }
    }

    @Test("A late verdict takes noise out of the bar")
    func lateVerdict() async throws {
        try await isolated({ _, _ in
            try? await Task.sleep(for: .milliseconds(1500))
            return Self.answer("ruido")
        }) { hud, reader in
            let item = try #require(hud.store.post(text: "Heartbeat ok", priority: .breaking))
            await hud.receiveIncoming(item, patience: 0.05)?.value
            #expect(hud.incomingDecision?.id == item.id)
            // A long ceiling: the reading lands after about 1.5 s; only a starved machine needs more.
            _ = await reader.waitForReading(item, seconds: 120)
            let deadline = ContinuousClock.now + .seconds(120)
            while hud.incomingDecision != nil, ContinuousClock.now < deadline { try? await Task.sleep(for: .milliseconds(20)) }
            #expect(hud.incomingDecision == nil)
        }
    }

    private actor Counter {
        private(set) var value = 0
        func add() { value += 1 }
    }
}
