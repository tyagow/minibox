import Foundation
import Testing
@testable import TickerTool

@MainActor
struct TickerTimeDiffAndSessionTests {
    @Test func readDiffFollowsTheLogicalAlertAcrossReplacementAndRestart() throws {
        let suite = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let stream = UUID()
        let first = TickerItem(text: "Service", details: "Down", priority: .urgent, streamID: stream,
                               dedupeKey: "stream:\(stream.uuidString):db")
        #expect(TickerReadDiffEngine(defaults: defaults).open(first).isEmpty)

        let reopened = TickerReadDiffEngine(defaults: defaults)
        let next = TickerItem(text: "Service", details: "Stable", streamID: stream, dedupeKey: "db")
        #expect(first.id != next.id && TickerReadDiffEngine.logicalKey(for: first) == TickerReadDiffEngine.logicalKey(for: next))
        #expect(Set(reopened.open(next).map(\.label)) == ["Prioridade", "Detalhes"])
        #expect(reopened.open(next).isEmpty)
        #expect(reopened.open(TickerItem(text: "Other", streamID: UUID(), dedupeKey: "db")).isEmpty)
    }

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
        let handler = TickerMCPHandler(store: board, config: config, broker: broker)
        for session in ["alpha", nil] {
            var args: [String: Any] = ["text": "Ready?", "actions": [["id": "ok", "label": "OK"]], "wait_ms": 0]
            args["session_id"] = session
            let rpc: [String: Any] = ["jsonrpc": "2.0", "id": 1, "method": "tools/call",
                                      "params": ["name": "ticker_ask", "arguments": args]]
            _ = await handler.handleAsync(.init(method: "POST", path: "/mcp", body: try JSONSerialization.data(withJSONObject: rpc)))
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
