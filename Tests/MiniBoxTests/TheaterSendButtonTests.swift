import Foundation
import Testing
@testable import TickerTool
@testable import MiniBoxSharedCore

/// Teatro answer buttons must send, and say what happened. Invented cards only.
@MainActor @Suite(.serialized)
struct TheaterSendButtonTests {
    private func decisions() -> [TheaterDirectorScript.Decision] {
        [.init(id: 0, question: "Definição de pronto?", options: ["Lido pela IA", "Bytes enviados"], line: 1, source: "linha 1"),
         .init(id: 1, question: "Prazo do alerta?", options: ["60 s", "5 min"], line: 2, source: "linha 2")]
    }

    private func reportStore() throws -> (TickerStore, TickerItem, URL) {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("theater-send-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        var item = TickerItem(text: "Relatório inventado do agente de teste", source: "Agente Teste")
        item.authenticatedPrincipalID = "local:agente-teste"
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let file = dir.appendingPathComponent("board.json")
        try encoder.encode([item]).write(to: file)
        return (TickerStore(storageURL: file), item, dir)
    }

    @Test("Pressing the dock's send stores a TickerUserResponse with the chosen words")
    func dockSendStoresResponse() throws {
        let (store, item, dir) = try reportStore()
        defer { try? FileManager.default.removeItem(at: dir) }
        #expect(store.items.first?.canReachSender == true)

        let text = TheaterDecisionReply.text(decisions: decisions(), chosen: [0: "Lido pela IA", 1: "60 s"])
        let broker = TickerResponseBroker()
        guard case .committed(let response) = broker.say(text, itemID: item.id, store: store) else {
            Issue.record("The dock send did not store an answer")
            return
        }
        let saved = try #require(store.items.first?.interaction?.response)
        #expect(saved.id == response.id)
        #expect(saved.inputText == "1. Definição de pronto? Lido pela IA\n2. Prazo do alerta? 60 s")
        // The answer band takes over once the answer is stored.
        #expect(TickerTheaterAnswerState.evaluate(store.items.first?.interaction, sender: item.source) != nil)
    }

    @Test("The first-question button sends the label and the question the user saw")
    func firstQuestionSendsWhatItShows() throws {
        let (store, item, dir) = try reportStore()
        defer { try? FileManager.default.removeItem(at: dir) }
        let text = TheaterDecisionReply.firstQuestion(action: "Aprovar plano", question: "Você aceita o novo prazo?")
        #expect(text == "Aprovar plano: Você aceita o novo prazo?")
        guard case .committed = TickerResponseBroker().say(text, itemID: item.id, store: store) else {
            Issue.record("The first-question button did not store an answer")
            return
        }
        #expect(store.items.first?.interaction?.response?.inputText == text)
    }

    @Test("The dock never points to a hidden field")
    func captionsNeverPointBelow() {
        for chosen in 0...2 {
            let caption = TheaterDecisionReply.caption(count: 2, chosen: chosen, canSend: true, sender: "Agente Teste")
            #expect(!caption.contains("campo abaixo"))
            #expect(!caption.contains("tecle Enviar no"))
        }
        #expect(TheaterDecisionReply.caption(count: 2, chosen: 2, canSend: true, sender: "Agente Teste")
                == "pronto para enviar a Agente Teste")
        #expect(TheaterDecisionReply.caption(count: 2, chosen: 1, canSend: true, sender: "Agente Teste")
                == "1 de 2 escolhidas")
        #expect(TheaterDecisionReply.caption(count: 2, chosen: 0, canSend: false, sender: "Agente Teste")
                == "Agente Teste não recebe respostas pelo Radar")
    }
}
