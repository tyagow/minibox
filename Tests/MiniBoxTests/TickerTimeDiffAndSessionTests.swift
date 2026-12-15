import Foundation
import Testing
@testable import TickerTool

@MainActor
struct TickerTimeDiffAndSessionTests {
    @Test func localRepliesBelongToThePostingSession() async throws {
        let suite = UUID().uuidString
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(suite)
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer {
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: dir)
        }
        let config = TickerConfigStore(defaults: defaults)
        config.requireAuthToken = false
        config.allowExternalBind = false
        let board = TickerStore(storageURL: dir.appendingPathComponent("board.json"))
        let broker = TickerResponseBroker()
        let handler = TickerMCPHandler(store: board, config: config, broker: broker,
            principalStore: .init(defaults: defaults, secretStore: TickerInMemoryPrincipalSecretStore(), responseBroker: broker))
        for session in ["alpha", nil] {
            var args: [String: Any] = ["text": "Ready?", "full_content": radarPostContext, "actions": [["id": "ok", "label": "OK"]], "wait_ms": 0]
            args["session_id"] = session
            let rpc: [String: Any] = ["jsonrpc": "2.0", "id": 1, "method": "tools/call",
                                      "params": ["name": "ticker_ask", "arguments": args]]
            let posted = await handler.handleAsync(.init(method: "POST", path: "/mcp", body: try JSONSerialization.data(withJSONObject: rpc)))
            let envelope = try #require(JSONSerialization.jsonObject(with: posted.body) as? [String: Any])
            let result = try #require(envelope["result"] as? [String: Any])
            let text = try #require((result["content"] as? [[String: Any]])?.first?["text"] as? String)
            let payload = try #require(JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any])
            let item = try #require(board.items.first)
            let interaction = try #require(item.interaction)
            #expect(item.priority == .urgent)
            #expect(interaction.ownerPrincipalID == (session == nil ? "local" : "local:alpha"))
            guard case .committed(let reply) = broker.commitResponse(interactionID: interaction.interactionID,
                                                                    actionID: "ok", store: board) else {
                Issue.record("Could not respond to local question")
                return
            }
            func ack(header: String? = nil, agent: String? = nil) throws -> Int {
                var body = ["response_id": reply.id.uuidString, "agent_receipt_phase": "received"]
                body["agent_id"] = agent
                body["session_key"] = payload["session_key"] as? String
                return handler.handle(.init(method: "PATCH", path: "/api/items/\(item.id.uuidString)",
                    headers: header.map { ["X-MiniBox-Session": $0] } ?? [:],
                    body: try JSONSerialization.data(withJSONObject: body))).statusCode
            }
            #expect(try ack(header: "beta") == 403)
            #expect(try ack(agent: "beta") == 403)
            #expect(try ack(header: "bad token") == 400)
            #expect(board.items.first?.interaction?.agentReceipt == nil)
            #expect(try ack(header: session) == 200)
        }
    }
}
