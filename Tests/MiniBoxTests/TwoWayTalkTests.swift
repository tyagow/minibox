import AppKit
import SwiftUI
import MiniBoxCore
import Testing
@testable import TickerTool

/// The user, the private AI and the sender talk about one message.
@MainActor @Suite("Two-way conversation", .serialized)
struct TwoWayTalkTests {
    private typealias JSON = [String: Any]
    private let yes = TickerCardAction(id: "approve", label: "Apagar", style: .destructive)
    private let no = TickerCardAction(id: "wait", label: "Esperar")

    /// One board, one Radar and one agent called Codex. `answer` is what the private AI says.
    @MainActor private final class World {
        let store: TickerStore
        let hud: TickerHUDController
        let handler: TickerMCPHandler
        let codex: TickerAuthenticatedPrincipal
        private let headers: [String: String]

        init(_ suite: String, reading: String? = nil, answer: String?) throws {
            let defaults = try #require(UserDefaults(suiteName: suite))
            store = TickerStore(storageURL: FileManager.default.temporaryDirectory.appendingPathComponent(suite).appendingPathComponent("board.json"))
            let config = TickerConfigStore(defaults: defaults)
            config.requireAuthToken = true
            config.autoShowOnIncoming = false
            let principals = TickerPrincipalStore(defaults: defaults, secretStore: TickerInMemoryPrincipalSecretStore(), responseBroker: .shared)
            let made = principals.createPrincipal(name: "Codex", scope: .tickerOnly)
            codex = .init(id: made.record.id, displayName: "Codex", scope: .tickerOnly, isLegacyToken: false)
            headers = ["Authorization": "Bearer \(made.rawToken)", "Content-Type": "application/json"]
            handler = TickerMCPHandler(store: store, config: config, broker: .shared, principalStore: principals)
            let reader = TickerReader { _, _ in reading }
            handler.reader = reader
            hud = TickerHUDController(store: store, config: config, defaults: defaults, reader: reader)
            hud.engine = TickerAILayerEngine { _, _ in answer }
        }

        func call(_ tool: String, _ arguments: JSON) async throws -> JSON {
            let body: JSON = ["jsonrpc": "2.0", "id": 1, "method": "tools/call", "params": ["name": tool, "arguments": arguments]]
            let response = await handler.handleAsync(.init(method: "POST", path: "/mcp", headers: headers, body: try JSONSerialization.data(withJSONObject: body)))
            response.onTransportDelivered?()
            let root = try #require(try JSONSerialization.jsonObject(with: response.body) as? JSON)
            let content = try #require((root["result"] as? JSON)?["content"] as? [JSON])
            return try #require(try JSONSerialization.jsonObject(with: Data((content[0]["text"] as? String ?? "").utf8)) as? JSON)
        }

        func item(_ id: UUID) throws -> TickerItem { try #require(store.items.first { $0.id == id }) }
        func ask(_ text: String, _ actions: [TickerCardAction]) throws -> TickerItem {
            try post(text, .init(provenance: "Codex", ownerPrincipalID: codex.id, actions: actions))
        }
        func post(_ text: String, _ interaction: TickerInteractionState? = nil) throws -> TickerItem {
            try #require(store.postWithOutcome(text: text, fullContent: "A tabela não recebe gravação há 94 dias.", source: "Codex",
                                               interaction: interaction, principal: codex)).item
        }
    }

    private func world(reading: String? = nil, answer: String? = nil, _ run: @MainActor (World) async throws -> Void) async throws {
        let suite = "minibox.test.talk.\(UUID())"
        defer {
            UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: FileManager.default.temporaryDirectory.appendingPathComponent(suite))
        }
        try await run(World(suite, reading: reading, answer: answer))
    }

    @Test func theFirstWordDecidesWhereALineGoes() {
        let item = TickerItem(text: "Apagar?", interaction: .init(ownerPrincipalID: "codex", actions: [yes, no]))
        #expect(TickerTalkRoute.parse("PROVA: restaurar do backup\nRESPONDER:\nSim, dá.", item: item, sources: "Dá para voltar: restaurar do backup.") == .answer("Sim, dá."))
        #expect(TickerTalkRoute.parse("Sim, dá.", item: item, sources: "Dá para voltar: restaurar do backup.") == .sender, "No proof, no answer")
        #expect(TickerTalkRoute.parse("PROVA: banco principal\nRESPONDER: no banco principal", item: item, sources: "A tabela tem 18 linhas.") == .sender)
        #expect(TickerTalkRoute.parse("PROVA: A tabela mudou\nRESPONDER: As fontes não informam para onde.", item: item, sources: "A tabela mudou.") == .sender)
        #expect(TickerTalkRoute.parse("PERGUNTAR: quem usa", item: item, sources: "Dá para voltar: restaurar do backup.") == .sender)
        #expect(TickerTalkRoute.parse("ESCOLHER <approve>", item: item, sources: "Dá para voltar: restaurar do backup.") == .choose("approve"))
        #expect(TickerTalkRoute.parse("ESCOLHER inventada", item: item, sources: "Dá para voltar: restaurar do backup.") == .sender)
        #expect(TickerTalkRoute.parse(nil, item: item, sources: "Dá para voltar: restaurar do backup.") == .sender)
        let feed = TickerItem(text: "Notícia")
        #expect(TickerTalkRoute.parse("PERGUNTAR", item: feed, sources: "Dá para voltar: restaurar do backup.") == .answer(TickerTalkRoute.unknown))
        #expect(TickerTalkRoute.parse(nil, item: feed, sources: "Dá para voltar: restaurar do backup.") == .answer(TickerTalkRoute.silent))
    }

    @Test("What the message says is answered here and nobody else hears the question")
    func answeredHere() async throws {
        try await world(answer: "PROVA: não recebe gravação há 94 dias\nRESPONDER: Sim, em 20 minutos.") { w in
            let item = try w.ask("Apagar a tabela?", [yes, no])
            w.hud.open(item)
            w.store.decisions.draft(for: item).inputText = "dá para voltar atrás?"
            await w.hud.talk("dá para voltar atrás?", about: item)?.value
            #expect(w.hud.conversation(item).map(\.speaker) == [.user, .privateAI])
            #expect(w.hud.conversation(item).allSatisfy { !$0.isShared })
            #expect(try w.item(item.id).hasPendingInteraction)
            #expect(w.store.decisions.draft(for: item).inputText.isEmpty)
        }
    }

    @Test("Direct AI chat brainstorms freely about a card without forwarding to the worker")
    func directAIChatNeverForwardsToWorker() async throws {
        try await world(answer: "Ótima pergunta — **eu manteria** o plano e ajustaria o ponto 2 antes de aprovar.") { w in
            let item = try w.ask("Apagar a tabela?", [yes, no])
            w.hud.open(item)
            w.hud.talkTarget = .localAI
            await w.hud.chatWithAI("O que você acha dessa ideia?", about: item)?.value
            let lines = w.hud.conversation(item)
            #expect(lines.map(\.speaker) == [.user, .privateAI])
            #expect(lines.allSatisfy { !$0.isShared })
            #expect(lines.last?.text.contains("ajustaria o ponto 2") == true)
            #expect(try w.item(item.id).interaction?.response == nil)
        }
    }

    @Test("A clear choice waits for one click and never leaves alone")
    func choice() async throws {
        try await world(answer: "ESCOLHER approve") { w in
            let item = try w.ask("Apagar a tabela?", [yes, no])
            w.hud.open(item)
            await w.hud.talk("pode apagar", about: item)?.value
            #expect(w.store.decisions.draft(for: item).preparedActionID == "approve")
            #expect(try w.item(item.id).interaction?.response == nil)
        }
    }

    @Test("A question goes out in his words, the answer comes back, and late receipts still count")
    func roundTrip() async throws {
        try await world(answer: "PERGUNTAR") { w in
            let item = try w.ask("Apagar a tabela?", [yes, no])
            w.hud.open(item)
            await w.hud.talk("quem usa essa tabela?", about: item)?.value
            let state = try #require(try w.item(item.id).interaction)
            let question = try #require(state.response)
            #expect(question.inputText == "quem usa essa tabela?" && question.asksForContext)
            let asked = try w.item(item.id)
            #expect(w.hud.state.selectedItemID == item.id && w.hud.conversation(asked).map(\.text) == ["quem usa essa tabela?"])

            let got = try await w.call("ticker_get_response", ["interaction_id": state.interactionID])
            #expect((got["response"] as? JSON)?["input_text"] as? String == "quem usa essa tabela?")
            #expect((got["next"] as? JSON)?["tool"] as? String == "ticker_reply")
            #expect(try w.item(item.id).interaction?.deliveredToAgentAt != nil)

            let id = question.id.uuidString
            _ = try await w.call("ticker_reply", ["interaction_id": state.interactionID, "response_id": id, "mode": "ask", "message": "Ninguém desde setembro."])
            let current = try w.item(item.id)
            #expect(current.hasPendingInteraction && current.interaction?.actions.map(\.id) == ["approve", "wait"])
            #expect(w.hud.conversation(current).map(\.speaker) == [.user, .sender])
            #expect(w.hud.engine.cleanLayer1Title(for: current, followsThread: false) == "Apagar a tabela?")

            // The receipt comes after the reply, and a progress note leaves the new question open.
            let late = try await w.call("ticker_update", ["id": item.id.uuidString, "response_id": id, "agent_receipt_phase": "received"])
            #expect(late["ok"] as? Bool == true && (late["next"] as? JSON)?["tool"] as? String == "ticker_get_response")
            _ = try await w.call("ticker_reply", ["interaction_id": state.interactionID, "mode": "inform", "message": "Conferi nos registros também."])
            #expect(try w.item(item.id).interaction?.threadMessages.count == 3)
        }
    }

    @Test func replyFieldOpensOnEveryTemplateAndPlainUpdates() async throws {
        try await world { w in
            _ = NSApplication.shared
            @MainActor func hasEditor(_ view: NSView) -> Bool {
                guard !view.isHidden else { return false }
                if let field = view as? NSTextField { return field.isEditable && field.bounds.width > 0 }
                if let editor = view as? NSTextView { return editor.isEditable && editor.bounds.width > 0 }
                return view.subviews.contains { hasEditor($0) }
            }
            let templates: [TickerCardTemplate?] = TickerCardTemplate.builtInTemplates + [nil]
            for template in templates {
                let state = template.map {
                    TickerInteractionState(templateID: $0.id, ownerPrincipalID: w.codex.id,
                                           actions: $0.actions, blocks: $0.blocks, input: $0.input)
                }
                let item = try w.post(template?.name ?? "Update", state)
                let dock = TickerDock(controller: w.hud, palette: .init(accent: .mint), item: item,
                                      draft: w.store.decisions.draft(for: item), progressiveHoverComposer: true)
                let host = NSHostingView(rootView: dock.frame(width: 640))
                host.setFrameSize(host.fittingSize)
                host.layoutSubtreeIfNeeded()
                #expect(item.canReachSender && hasEditor(host), "Missing field on \(item.text)")
            }
        }
    }

    @Test("He can write first on a plain update, and the agent hears it on its next call")
    func speakFirst() async throws {
        try await world { w in
            _ = try await w.call("ticker_post", ["text": "Migração terminada", "full_content": radarPostContext])
            let item = try #require(w.store.items.first)
            #expect(item.interaction == nil)
            w.hud.open(item)
            #expect(w.hud.askSender("refaz no outro banco também", about: item))
            let response = try #require(try w.item(item.id).interaction?.response)
            #expect(response.asksForContext && response.inputText == "refaz no outro banco também")
            let beat = try await w.call("ticker_heartbeat", [:])
            let waiting = try #require((beat["pending_human_replies"] as? [JSON])?.first)
            #expect(waiting["input_text"] as? String == "refaz no outro banco também")
            let inbox = try await w.call("ticker_inbox", [:])
            let row = try #require((inbox["responses"] as? [JSON])?.first)
            #expect(row["note"] as? String == response.inputText)
            for entry in [waiting, row] {
                #expect(entry["action_id"] as? String == "need_more_context")
                #expect(entry["response_id"] as? String == response.id.uuidString)
                #expect(entry["item_id"] as? String == item.id.uuidString)
            }
            var reply = try #require((inbox["next"] as? JSON)?["arguments"] as? JSON)
            #expect(reply["response_id"] as? String == response.id.uuidString)
            reply["message"] = "Feito nos dois."
            reply["resolve"] = true
            var heard: [UUID] = []
            w.store.onItemPosted = { posted, _ in heard.append(posted.id) }
            _ = try await w.call("ticker_reply", reply)
            let done = try w.item(item.id)
            #expect(heard == [item.id] && !done.hasPendingInteraction && !done.isRead && w.hud.reader.placement(done) == .goodToKnow)

            // The conversation is never over for him.
            #expect(w.hud.askSender("e o terceiro?", about: done))
            #expect(try w.item(item.id).interaction?.threadMessages.map(\.text) == ["refaz no outro banco também", "Feito nos dois.", "e o terceiro?"])
        }
    }

    @Test("Words after an unread approval get their own response and do not bring back old buttons")
    func afterTheAnswer() async throws {
        try await world { w in
            let item = try w.ask("Apagar a tabela?", [yes, no])
            let id = try #require(item.interaction?.interactionID)
            guard case .committed(let answer) = TickerResponseBroker.shared.commitResponse(interactionID: id, actionID: "approve", store: w.store) else {
                Issue.record("Expected an answer"); return
            }
            #expect(w.hud.askSender("faz uma cópia antes", about: item))
            let note = try #require(try w.item(item.id).interaction?.response)
            #expect(note.id != answer.id && note.asksForContext && note.inputText == "faz uma cópia antes")
            let inbox = try await w.call("ticker_inbox", [:])
            let rows = try #require(inbox["responses"] as? [JSON])
            #expect(rows.compactMap { $0["action_id"] as? String } == ["approve", "need_more_context"])
            #expect(rows.compactMap { $0["note"] as? String } == ["faz uma cópia antes"])
            _ = try await w.call("ticker_update", ["id": item.id.uuidString, "response_id": answer.id.uuidString, "agent_receipt_phase": "completed"])

            #expect(w.hud.askSender("quanto liberou?", about: item))
            let state = try #require(try w.item(item.id).interaction)
            #expect(state.response?.asksForContext == true && state.actions.isEmpty)
        }
    }

    @Test("While the agent waits, the private AI asks it once for what is missing")
    func privateAIAsks() async throws {
        let reading = #"{"veredito":"precisa","frase":"Quer apagar a tabela","falta":["como desfazer","confirmação de que ele quer apagar"]}"#
        try await world(reading: reading) { w in
            let item = try w.ask("Apagar a tabela?", [yes, no])
            _ = await w.hud.reader.waitForReading(item, seconds: 5)
            let id = try #require(item.interaction?.interactionID)
            let first = try await w.call("ticker_get_response", ["interaction_id": id, "wait_ms": 1])
            #expect(first["missing_for_human"] as? [String] == ["como desfazer"])
            #expect((first["next"] as? JSON)?["tool"] as? String == "ticker_update")
            #expect(w.hud.reader.hasAsked(item))
            let second = try await w.call("ticker_get_response", ["interaction_id": id, "wait_ms": 1])
            #expect(second["missing_for_human"] == nil)
        }
    }
}
