import Foundation
import Testing
@testable import TickerTool

@MainActor @Suite(.serialized)
struct ConnectedConversationTests {
    @Test func restoredTimeline() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let file = dir.appendingPathComponent("board.json")
        let item = TickerItem(text: "Quatro etapas do telefone", source: "Norte",
                              interaction: .init(ownerPrincipalID: "local:norte"))
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let data = try encoder.encode([item])
        try data.write(to: file)
        let store = TickerStore(storageURL: file)
        #expect(try Data(contentsOf: file.appendingPathExtension("before-history")) == data)
        let pilot = TickerAILayerEngine { _, _ in "Primeiro confirme a cópia." }
        await pilot.chatDirect("Por onde começo?", about: item, context: "", consent: .init(store: store))
        let broker = TickerResponseBroker()
        guard case .committed(let reply) = broker.say("Já tenho a cópia", itemID: item.id, store: store) else {
            Issue.record("Missing human reply")
            return
        }
        let interaction = try #require(store.items.first?.interaction)
        broker.markDeliveredToAgent(interactionID: interaction.interactionID, expectedResponseID: reply.id,
                                    via: "mcp_inbox", store: store)
        let current = try #require(store.items.first)
        let inbox = TickerResponseInboxStore(board: store)
        try inbox.acknowledge(item: current, phase: "received", detail: nil, date: Date())
        try inbox.acknowledge(item: current, phase: "completed", detail: "Conferida", date: Date())
        #expect(try inbox.entries(owner: "local:norte").map(\.note) == ["Já tenho a cópia"])
        _ = store.archive(id: item.id)
        let fresh = TickerStore(storageURL: file)
        fresh.reload()
        let history = fresh.history
        #expect(history.problem == nil)
        #expect(history.timeline(item.id.uuidString).map(\.kind) == [.post, .question, .answer, .human, .delivered, .received, .completed, .removed])
        #expect(history.search("copia", agent: item.conversationAgent).count == 2)
        #expect(history.search("copia", agent: "other/norte").isEmpty)
        #expect(history.context(for: item.conversationAgent, question: "etapas").contains("Primeiro confirme"))
        #expect(history.search("Conferida").first?.card == item.id.uuidString)
        await fresh.askAboutAgent(item.conversationAgent, question: "O que decidi?") { _, prompt in
            #expect(prompt.contains("Conferida") && prompt.contains("Primeiro confirme"))
            return "Você confirmou que já tinha uma cópia."
        }
        #expect(history.timeline("space/" + item.conversationAgent).map(\.kind) == [.question, .answer])
        let long = String(repeating: "trecho de apoio ", count: 120) + "O protocolo é girassol."
        let other = try #require(fresh.postWithOutcome(text: "Segunda etapa", fullContent: long, source: "Norte · Planejamento",
                                                      interaction: .init(ownerPrincipalID: "local:norte"))).item
        #expect(other.conversationAgent == item.conversationAgent)
        #expect(history.context(for: item.conversationAgent, question: "protocolo").contains("girassol"))
        history.prune(now: Date().addingTimeInterval(1200 * 86400))
        #expect(history.timeline("space/" + item.conversationAgent).isEmpty)
        #expect(history.timeline(item.id.uuidString).map(\.kind).suffix(2) == [.completed, .removed])
    }

    @Test func wakeDoesNotClaimDelivery() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = TickerStore(storageURL: dir.appendingPathComponent("board.json"))
        let defaults = try #require(UserDefaults(suiteName: dir.lastPathComponent))
        defer { defaults.removePersistentDomain(forName: dir.lastPathComponent) }
        let broker = TickerResponseBroker()
        let handler = TickerMCPHandler(store: store, config: .init(defaults: defaults), broker: broker,
            principalStore: .init(defaults: defaults, secretStore: TickerInMemoryPrincipalSecretStore(), responseBroker: broker))
        let args: [String: Any] = ["text": "Revisar?", "full_content": radarPostContext, "source": "Norte",
            "origin": ["app": "t3code", "environment_id": "desk", "thread_id": "mcp:test"],
            "session_id": "norte", "multi_turn": true, "actions": [["id": "ok", "label": "Revisar"]]]
        let rpc: [String: Any] = ["jsonrpc": "2.0", "id": 1, "method": "tools/call",
                                  "params": ["name": "ticker_post_interactive", "arguments": args]]
        _ = await handler.handleAsync(.init(method: "POST", path: "/mcp", body: try JSONSerialization.data(withJSONObject: rpc)))
        let item = try #require(store.items.first)
        #expect(item.origin?.link.absoluteString == "t3code://threads/desk/mcp%3Atest" && item.wakeKey != nil)
        guard case .committed(let reply) = broker.say("palavras particulares", itemID: item.id, store: store) else {
            Issue.record("Failed to submit")
            return
        }
        let sent = try #require(store.items.first)
        let wake = TickerReplyWake { args, input in
            if args[1] == "show" {
                return Data(#"{"thread":{"threadId":"mcp:test","link":"[Demo](t3-thread://v2/desk/mcp:test)","pendingRequestCount":0}}"#.utf8)
            }
            #expect(args == ["thread", "send", "mcp:test", "-", "--json"])
            #expect(input?.contains("session_id=norte") == true && input?.contains("particulares") == false)
            return Data(#"{"threadId":"mcp:test","messageId":"msg","delivery":"queued"}"#.utf8)
        }
        await wake.forward(sent, responseID: reply.id, store: store)
        #expect(store.history.timeline(item.id.uuidString).last?.text.contains("fila") == true)
        let blocked = TickerReplyWake { args, _ in
            #expect(args[1] == "show")
            return Data(#"{"thread":{"threadId":"mcp:test","link":"[Demo](t3-thread://v2/desk/mcp:test)","pendingRequestCount":1}}"#.utf8)
        }
        await blocked.forward(sent, responseID: reply.id, store: store)
        #expect(store.items.first?.interaction?.wakeResult == "refused_pending_request")
        #expect(store.history.timeline(item.id.uuidString).last?.text.contains("Não consegui") == true)
        #expect(store.items.first?.interaction?.deliveredToAgentAt == nil)
        #expect(try TickerResponseInboxStore(board: store).entries(owner: "local:norte").first?.acknowledgedAt == nil)
    }
}
