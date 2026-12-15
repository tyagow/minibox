import Foundation
import Testing
@testable import MiniBoxCore
@testable import TickerTool

/// The Lista (Mock A): a "Precisa de você" row answers with the open card's own commit, sends anything that needs
/// words or evidence to the card, and shows only what the item and its reading carry. Invented cards only.
@MainActor @Suite(.serialized)
struct RadarListaInlineAnswerTests {
    private nonisolated static func answer(_ verdict: String, _ sentence: String, missing: [String] = [],
                                           facts: [(String, String)] = []) -> String {
        let list = facts.map { #"{"nome":"\#($0.0)","valor":"\#($0.1)"}"# }.joined(separator: ",")
        let gaps = missing.map { "\"\($0)\"" }.joined(separator: ",")
        return #"{"veredito":"\#(verdict)","frase":"\#(sentence)","motivo":"inventado","falta":[\#(gaps)],"fatos":[\#(list)],"trecho":""}"#
    }

    private struct Radar {
        let store: TickerStore
        let reader: TickerReader
        let controller: TickerHUDController
        let cleanup: () -> Void
    }

    private static func radar() throws -> Radar {
        let suite = "minibox.test.lista.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(suite + ".json")
        let reader = TickerReader(defaults: defaults) { _, prompt in
            if prompt.contains("Publicar") {
                return Self.answer("precisa", "Os testes passaram e a reversão leva um clique.",
                                   facts: [("Testes", "212/212"), ("Reversão", "1 clique"), ("Pessoas", "38"), ("Erros", "0")])
            }
            if prompt.contains("Apagar") { return Self.answer("precisa", "Falta a cópia de segurança.", missing: ["cópia"]) }
            return Self.answer("precisa", "Uma pergunta simples de teste.")
        }
        let store = TickerStore(storageURL: url)
        let config = TickerConfigStore(defaults: defaults)
        config.isHUDVisible = false
        let controller = TickerHUDController(store: store, config: config, urgency: .init(defaults: defaults),
                                             place: .main, defaults: defaults, reader: reader)
        return Radar(store: store, reader: reader, controller: controller) {
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: url)
        }
    }

    private static func publish(_ store: TickerStore, _ title: String = "Publicar a versão 2.4 agora?") throws -> TickerItem {
        try #require(store.post(text: title, fullContent: "| Verificação | Resultado |\n| --- | --- |\n| Testes | 212/212 |\n| Reversão | 1 clique |\n| Pessoas | 38 |\n| Erros | 0 |\n| Build | 187 |",
                                source: "Claude Code",
                                interaction: .init(actions: [.init(id: "yes", label: "Publicar", style: .primary),
                                                             .init(id: "no", label: "Esperar")])))
    }

    @Test("An answer from the row is the same response the open card commits: same action, same broker, same store")
    func inlineAnswerMatchesTheCard() async throws {
        let radar = try Self.radar()
        defer { radar.cleanup() }
        let inline = try Self.publish(radar.store)
        let card = try Self.publish(radar.store, "Publicar a versão 2.4 agora? (cópia)")
        for item in [inline, card] { _ = await radar.reader.waitForReading(item, seconds: 60) }

        let answers = radar.controller.listAnswers(inline)
        #expect(answers.map(\.label) == ["Publicar", "Esperar"])
        #expect(answers.map(\.kind) == [.send, .send])
        #expect(answers.map(\.isPrimary) == [true, false])
        let publish = try #require(answers.first)
        // W16F: the click first waits in its undo window; its end makes the same commit.
        #expect(radar.controller.answerInline(inline, publish) == .pending)
        #expect(radar.store.items.first { $0.id == inline.id }?.hasPendingInteraction == true)
        radar.controller.choiceUndo.fire(inline.id)
        #expect(radar.controller.inlineSends[inline.id] == .sent)

        // The card's own call, on a twin card.
        let draft = radar.store.decisions.draft(for: card)
        let result = try #require(radar.store.decisions.commit(draft, actionID: "yes", explicitClick: true, store: radar.store))
        #expect(TickerDecisionSession.problem(result) == nil)

        let fromRow = try #require(radar.store.items.first { $0.id == inline.id }?.interaction?.response)
        let fromCard = try #require(radar.store.items.first { $0.id == card.id }?.interaction?.response)
        #expect(fromRow.actionID == "yes" && fromRow.actionID == fromCard.actionID)
        #expect(fromRow.actionLabel == fromCard.actionLabel)
        #expect(fromRow.inputText == fromCard.inputText)
        #expect(radar.store.items.first { $0.id == inline.id }?.hasPendingInteraction == false)

        // The sent row confirms in "Precisa de você", then moves to "Vale saber".
        #expect(radar.reader.placement(radar.store.items.first { $0.id == inline.id }!) == .goodToKnow)
        #expect(radar.controller.listPlacement(radar.store.items.first { $0.id == inline.id }!) == .needsYou)
        radar.controller.releaseInlineSend(inline.id, after: .milliseconds(1))
        // Returns as soon as the row is released; the long ceiling only matters on a machine under heavy load.
        let deadline = ContinuousClock.now + .seconds(60)
        while radar.controller.inlineSends[inline.id] != nil, ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(20))
        }
        #expect(radar.controller.inlineSends[inline.id] == nil)
        #expect(radar.controller.listPlacement(radar.store.items.first { $0.id == inline.id }!) == .goodToKnow)
    }

    @Test("An action that needs typed words or a confirmation opens the card and sends nothing")
    func inputRequiredActionOpensTheCard() async throws {
        let radar = try Self.radar()
        defer { radar.cleanup() }
        let item = try #require(radar.store.post(text: "Trocar o nome do projeto de teste?", source: "Codex", interaction: .init(actions: [
            .init(id: "rename", label: "Sugerir nome", requiresInput: true),
            .init(id: "keep", label: "Manter", requiresConfirmation: true),
            .init(id: "later", label: "Depois"),
        ])))
        _ = await radar.reader.waitForReading(item, seconds: 60)
        let answers = radar.controller.listAnswers(item)
        #expect(answers.map(\.kind) == [.openCard, .openCard, .send])
        for answer in answers.prefix(2) {
            #expect(radar.controller.answerInline(item, answer) == nil)
            #expect(radar.controller.state.selectedItemID == item.id)
            #expect(radar.store.items.first { $0.id == item.id }?.hasPendingInteraction == true)
            radar.controller.closeDetail()
        }
    }

    @Test("A risky action, missing information or an unread question give one Responder that opens the card")
    func evidenceOrGapsOpenTheCard() async throws {
        let radar = try Self.radar()
        defer { radar.cleanup() }
        let risky = try #require(radar.store.post(text: "Remover a tabela antiga de pedidos?", source: "Codex", interaction: .init(actions: [
            .init(id: "go", label: "Apagar", style: .destructive), .init(id: "no", label: "Esperar"),
        ])))
        _ = await radar.reader.waitForReading(risky, seconds: 60)
        #expect(radar.controller.listAnswers(risky) == [.respond])
        #expect(radar.controller.answerInline(risky, .respond) == nil)
        #expect(radar.controller.state.selectedItemID == risky.id)
        #expect(radar.store.items.first { $0.id == risky.id }?.hasPendingInteraction == true)

        // A button the row no longer offers is never sent: the card opens instead.
        radar.controller.closeDetail()
        let forged = TickerListAnswer(id: "go", label: "Apagar", kind: .send, isPrimary: true)
        #expect(radar.controller.answerInline(risky, forged) == nil)
        #expect(radar.store.items.first { $0.id == risky.id }?.hasPendingInteraction == true)
    }

    @Test("Summary, numbers and gaps come only from the item and its reading, at most three numbers")
    func contentComesFromTheItem() async throws {
        let radar = try Self.radar()
        defer { radar.cleanup() }
        let bare = try #require(radar.store.post(text: "Uma pergunta sem corpo?", source: "Codex",
                                                 interaction: .init(actions: [.init(id: "ok", label: "Ok")])))
        let empty = TickerListRowContent(title: bare.text, news: nil, reading: nil, digest: radar.reader.digest(for: bare))
        #expect(empty.summary == nil && empty.facts.isEmpty && empty.missing.isEmpty)

        let item = try Self.publish(radar.store)
        _ = await radar.reader.waitForReading(item, seconds: 60)
        let reading = try #require(radar.reader.reading(for: item))
        let digest = try #require(radar.reader.digest(for: item))
        let content = TickerListRowContent(title: item.text, news: nil, reading: reading, digest: digest)
        #expect(content.summary == reading.sentence)
        // The reading names 4 numbers; the row shows 3 of them, each one the reading's own.
        #expect(reading.facts.count == 4)
        #expect(content.facts.count == TickerListRowContent.maxFacts)
        #expect(content.facts == digest.metrics)
        #expect(content.facts.allSatisfy { fact in reading.facts.contains(fact) || item.reportBody.contains(fact.value) })

        // The sentence never repeats the title, and turning the summary off hides it and the numbers.
        let same = TickerListRowContent(title: reading.sentence, news: nil, reading: reading, digest: digest)
        #expect(same.summary == nil)
        let off = TickerListRowContent(title: item.text, news: nil, reading: reading, digest: digest, showsSummary: false)
        #expect(off.summary == nil && off.facts.isEmpty)

        let gap = try #require(radar.store.post(text: "Apagar a tabela antiga?", source: "Codex",
                                                interaction: .init(actions: [.init(id: "no", label: "Esperar")])))
        _ = await radar.reader.waitForReading(gap, seconds: 60)
        let missing = TickerListRowContent(title: gap.text, news: nil, reading: radar.reader.reading(for: gap), digest: nil)
        #expect(missing.missing == ["cópia"])
        #expect(radar.controller.listAnswers(gap) == [.respond])
    }

    @Test("The row and the card say the same words when a response was not saved")
    func failureWordsMatchTheCard() {
        #expect(TickerDecisionSession.problem(.closed(.expired)) == "Esta pergunta expirou.")
        #expect(TickerDecisionSession.problem(.notFound) == "Esta pergunta já foi encerrada.")
        #expect(TickerDecisionSession.problem(.persistenceFailed("disco cheio")) == "Não consegui salvar: disco cheio")
    }
}
