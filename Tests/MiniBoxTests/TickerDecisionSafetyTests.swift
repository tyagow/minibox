import Foundation
import MiniBoxCore
import Testing
@testable import TickerTool

@Suite("Ticker decision safety")
@MainActor
struct TickerDecisionSafetyTests {
    private let publish = TickerCardAction(id: "yes", label: "Publicar", style: .primary)
    private let wait = TickerCardAction(id: "no", label: "Aguardar")

    private func withStore(_ body: (TickerStore, UserDefaults) throws -> Void) throws {
        let suite = "minibox.test.safety.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(suite + ".json")
        defer {
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: url)
        }
        try body(TickerStore(storageURL: url), defaults)
    }

    @Test("A typed note plus Return or ⌘Return never presses the primary action")
    func returnNeverApproves() throws {
        try withStore { store, _ in
            let item = try #require(store.post(text: "Publicar agora?", source: "Codex",
                                               interaction: .init(actions: [publish, wait])))
            let draft = store.decisions.draft(for: item)
            draft.inputText = "não publique ainda"
            #expect(draft.keyboardAction(in: [publish, wait], command: false) == nil)
            #expect(draft.keyboardAction(in: [publish, wait], command: true) == nil)
            #expect(draft.keyboardAction(in: [publish], command: false) == nil)
            // The user chose the button first, then wrote the note it asked for.
            draft.pendingInputActionID = "no"
            #expect(draft.keyboardAction(in: [publish, wait], command: false)?.id == "no")
        }
    }

    @Test("Plain text questions still send with Return")
    func textSubmit() throws {
        try withStore { store, _ in
            let submit = TickerCardAction(id: "submit", label: "Enviar", style: .primary)
            let item = try #require(store.post(text: "Qual o nome?", source: "Codex", interaction: .init(actions: [submit])))
            let draft = store.decisions.draft(for: item)
            draft.inputText = "MiniBox"
            #expect(draft.keyboardAction(in: [submit], command: false)?.id == "submit")
        }
    }

    @Test("The size limit never removes an open decision")
    func limitKeepsDecisions() throws {
        try withStore { store, _ in
            let decision = try #require(store.post(text: "Apagar a tabela antiga?", source: "Codex",
                                                   interaction: .init(actions: [publish, wait])))
            for index in 0..<(TickerStore.maxStoredItems + 5) { _ = store.post(text: "Aviso \(index)", source: "Monitor") }
            #expect(store.items.count == TickerStore.maxStoredItems)
            #expect(store.items.contains { $0.id == decision.id })
            #expect(store.items.first?.text == "Aviso \(TickerStore.maxStoredItems + 4)")
        }
    }

    @Test("A card the app opened by itself stays unread and unviewed; the answer stays on screen")
    func automaticOpenIsNotReading() throws {
        try withStore { store, defaults in
            let hud = TickerHUDController(store: store, config: .init(defaults: defaults),
                                          defaults: defaults)
            let item = try #require(store.post(text: "Publicar agora?", source: "Codex",
                                               interaction: .init(actions: [publish, wait])))
            hud.open(item, byUser: false)
            #expect(store.items.first?.isRead == false)
            #expect(store.items.first?.interaction?.status == .pending)
            hud.open(item)
            #expect(store.items.first?.isRead == true)
            hud.didRespond(to: item.id)
            #expect(hud.state.selectedItemID == item.id)
        }
    }

    @Test("A failed or unconfirmed action is never shown as confirmed delivered")
    func failureLabel() {
        let t0 = Date(timeIntervalSince1970: 1_797_284_926)
        var interaction = TickerInteractionState(status: .responded, actions: [publish])
        interaction.response = .init(actionID: "yes", actionLabel: "Publicar", respondedAt: t0)
        var item = TickerItem(text: "Publicar agora?", source: "Codex", interaction: interaction)
        #expect(TickerAILayerEngine.statusLabel(for: item, now: t0.addingTimeInterval(12)) == "Na fila · leitura pendente")
        item.interaction?.deliveredToAgentAt = t0.addingTimeInterval(2)
        #expect(TickerAILayerEngine.statusLabel(for: item, now: t0.addingTimeInterval(12)) == "Entregue ao ouvinte · leitura pendente")
        item.interaction?.agentReceipt = .init(phase: .received, declaredByAgent: true, updatedAt: t0.addingTimeInterval(15))
        #expect(TickerAILayerEngine.statusLabel(for: item, now: t0.addingTimeInterval(20)) == "Recebido")
        item.interaction?.agentReceipt = .init(phase: .failed, declaredByAgent: true, updatedAt: t0.addingTimeInterval(25))
        #expect(TickerAILayerEngine.statusLabel(for: item, now: t0.addingTimeInterval(30)) == "Falhou")
    }
}
