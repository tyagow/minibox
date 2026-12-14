import Foundation
import MiniBoxSharedCore
import Testing

struct MiniBoxHandsFreeEngineTests {
    private let now = Date(timeIntervalSince1970: 100)

    private func item(_ id: String, _ age: Double = 0, urgent: Bool = false) -> FaixaSlotEntry {
        .init(itemID: id, priority: urgent ? .needsYou : .update, createdAt: now.addingTimeInterval(-age))
    }

    @Test func stableSlotsAndOrderedOverflow() {
        var ledger = FaixaSlotLedger(maxSlots: 2)
        let first = ledger.update([item("b", 2), item("a", 1)], now: now)
        #expect(first.slots.map { $0?.itemID } == ["a", "b"])
        let bumped = item("b", 2, urgent: true)
        let arrivals = [item("e", 3), item("z", 1, urgent: true), item("c"), item("d", urgent: true)]
        let next = ledger.update(arrivals + [bumped, item("a"), bumped], now: now)
        #expect(next.slots == [item("a"), bumped])
        #expect(next.overflowCount == 4)
        #expect(next.overflowItemIDs == ["d", "z", "c", "e"])
        #expect(FaixaSlotLedger(maxSlots: 0).maxSlots == 1)
        #expect(FaixaSlotLedger(maxSlots: 9).maxSlots == 8)
    }

    @Test func cooldownAndOldestUrgentReclaim() {
        var ledger = FaixaSlotLedger(maxSlots: 3)
        _ = ledger.update([item("a"), item("b")], now: now)
        _ = ledger.update([item("a")], now: now)
        let urgent = item("urgent", urgent: true)
        let free = ledger.update([urgent], now: now.addingTimeInterval(1))
        #expect(free.slots == [nil, nil, urgent])
        let second = item("second", urgent: true)
        let active = [item("waiting"), urgent, second]
        let reclaimed = ledger.update(active, now: now.addingTimeInterval(2))
        #expect(reclaimed.slots == [nil, second, urgent])
        #expect(reclaimed.overflowItemIDs == ["waiting"])
        #expect(ledger.update(active, now: now.addingTimeInterval(8.99)) == reclaimed)
        #expect(ledger.update(active, now: now.addingTimeInterval(9)).slots == [item("waiting"), second, urgent])
    }

    @Test func verbatimBriefAndBudget() throws {
        let input = WhisperBriefInput(source: "Hub", needsYou: true, headline: "Outro título",
                                      delta: "PR #412: 12,5% em 10.0.0.0/24", choices: ["Publicar", "Esperar"])
        let script = try #require(AudioBriefWhisperComposer.compose(input))
        #expect(script.text == "Hub, precisa da sua decisão. PR #412: 12,5% em 10.0.0.0/24. Opções: Publicar ou Esperar.")
        #expect(script.estimatedDurationSeconds <= 6)
        let long = WhisperBriefInput(source: "CI", needsYou: false,
                                    headline: String(repeating: "42% de progresso ", count: 50), choices: ["Ignorar"])
        let brief = try #require(AudioBriefWhisperComposer.compose(long))
        #expect(brief.text.hasPrefix("CI, atualização. 42% de progresso"))
        #expect(!brief.text.contains("Ignorar"))
        #expect(brief.wordCount == brief.text.split(separator: " ").count)
        #expect(brief.wordCount <= 22)
        #expect(brief.estimatedDurationSeconds <= 6)
        #expect(AudioBriefWhisperComposer.compose(long, maxWords: 5)?.wordCount == 5)
        #expect(AudioBriefWhisperComposer.compose(long, maxWords: 2) == nil)
    }

    @Test func explicitPlaybackAndCancellation() throws {
        let script = try #require(AudioBriefWhisperComposer.compose(.init(source: "CI", needsYou: false, headline: "OK")))
        var player = WhisperBriefStateMachine()
        #expect(player.phase == .idle)
        player.toggle(itemID: "a")
        #expect(player.phase == .preparing(itemID: "a"))
        player.toggle(itemID: "b")
        player.speak(itemID: "a", script: script)
        #expect(player.phase == .cancelled(itemID: "a"))
        player.toggle(itemID: "b")
        player.speak(itemID: "b", script: script)
        #expect(player.phase == .speaking(itemID: "b", script: script))
        player.cancel()
        player.complete(itemID: "b")
        #expect(player.phase == .cancelled(itemID: "b"))
        player.toggle(itemID: "c")
        player.speak(itemID: "c", script: script)
        player.complete(itemID: "b")
        player.complete(itemID: "c")
        #expect(player.phase == .completed(itemID: "c"))
    }

    @Test func lensCommandsAndReplies() {
        let examples: [(String, VisualLensPerspective)] = [
            ("Mostra como tabela!", .table), ("SÓ o que mudou", .diff), ("diferenca", .diff),
            ("comparação", .compare), ("A e B", .compare), ("arquitetura", .diagram),
            ("resumo curto", .sentences), ("foca nos riscos", .risks), ("excecoes", .risks),
            ("tela cheia", .theater), ("texto bruto", .original), ("linha do tempo", .timeline),
            ("MÉTRICAS", .bars), ("show me a table", .table), ("what changed", .diff)
        ]
        for (phrase, lens) in examples {
            let command = VoiceLensParser.parse(phrase)
            #expect(command?.perspective == lens)
            #expect(command?.shouldRemember == false)
        }
        for phrase in ["sempre usar tabela", "tabela, sempre assim", "lembra disso: tabela", "always use table"] {
            let command = VoiceLensParser.parse(phrase)
            #expect(command?.perspective == .table)
            #expect(command?.shouldRemember == true)
        }
        #expect(VoiceLensParser.parse("lembra disso")?.shouldRemember == true)
        #expect(VoiceLensParser.parse("Pode publicar a tabela com os riscos") == nil)
        #expect(VoiceLensParser.parse("always use the original file") == nil)
        #expect(VoiceLensParser.parse("") == nil)
    }

    @Test func conversationalParseNeedsAnExplicitLensVerb() {
        // Bare words are ordinary replies in the reply field and in dictation.
        for reply in ["original", "Completo", "a e b", "riscos", "o que mudou?", "tabela", "diagrama", "teatro",
                      "Concordo com o deploy", "Pode publicar a tabela com os riscos", "mostra o log"] {
            #expect(VoiceLensParser.parseConversational(reply) == nil, "\(reply) must stay a reply")
        }
        let commands: [(String, VisualLensPerspective)] = [
            ("mostra como tabela", .table), ("Ver diagrama", .diagram), ("abre no teatro", .theater),
            ("modo frases", .sentences), ("muda para tabela", .table), ("Só o que mudou", .diff),
            ("ver o original", .original), ("ver como comparação", .compare), ("show me as a table", .table),
            ("lente riscos", .risks), ("tela cheia", .theater)
        ]
        for (phrase, lens) in commands {
            let command = VoiceLensParser.parseConversational(phrase)
            #expect(command?.perspective == lens, "\(phrase)")
            #expect(command?.shouldRemember == false)
        }
        let remembered = VoiceLensParser.parseConversational("original, sempre assim")
        #expect(remembered?.perspective == .original)
        #expect(remembered?.shouldRemember == true)
        #expect(VoiceLensParser.parseConversational("sempre assim")?.shouldRemember == true)
        // The lenient parser keeps its old contract.
        #expect(VoiceLensParser.parse("original")?.perspective == .original)
        #expect(VoiceLensParser.parse("o que mudou?")?.perspective == .diff)
    }

    @Test func normalizedMemoryRoundTrip() throws {
        var store = PerspectiveMemoryStore()
        store.remember(.bars, for: .init(source: "  MÉTRICAS "))
        store.remember(.diff, for: .init(source: "metricas", reportKind: "Build   diário"))
        let data = try store.jsonData()
        let decoded = try JSONDecoder().decode(PerspectiveMemoryStore.self, from: data)
        #expect(try decoded.jsonData() == data)
        #expect(decoded.preferred(for: .init(source: "Metricas", reportKind: "build diario")) == .diff)
        #expect(decoded.preferred(for: .init(source: "metricas", reportKind: "rss")) == .bars)
        #expect(decoded.preferred(for: .init(source: "other")) == nil)
        let suite = "minibox.test.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        try store.save(to: defaults, key: "lens")
        #expect(try PerspectiveMemoryStore.load(from: defaults, key: "lens") == store)
    }
}
