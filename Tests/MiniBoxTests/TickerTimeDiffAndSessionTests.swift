import AppKit
import Testing
@testable import TickerTool

@MainActor
struct TickerTimeDiffAndSessionTests {
    @Test func streamHistorySurvivesReplacementAndRestart() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appendingPathComponent("board.json")
        let stream = UUID()
        let board = TickerStore(storageURL: url)
        let first = try #require(board.post(text: "Service", details: "Stable", priority: .urgent,
                                            incidentStatus: .mitigating, streamID: stream, dedupeKey: "stream:\(stream.uuidString):db"))
        #expect(board.dismiss(id: first.id))
        let reopened = TickerStore(storageURL: url)
        let next = try #require(reopened.post(text: "Service", details: "Stable", priority: .normal,
                                              incidentStatus: .advisory, streamID: stream, dedupeKey: "db"))
        #expect(first.id != next.id)
        let seal = try #require(reopened.seal(for: next))
        #expect(seal.previousSnapshot?.payloadFingerprint.incident == .mitigating)
        #expect(seal.difference == .changed([.status, .priority]))
        let unrelated = try #require(reopened.post(text: "Other", streamID: UUID(), dedupeKey: "db"))
        #expect(reopened.seal(for: unrelated)?.difference == .initial)
        #expect(reopened.dismiss(id: next.id))
        let replay = try #require(reopened.post(text: "Service", details: "Stable", incidentStatus: .advisory,
                                                streamID: stream, dedupeKey: "db"))
        #expect(replay.id != next.id)
        #expect(reopened.seal(for: replay)?.difference == .unchanged)
        let edited = try #require(reopened.post(text: "Ready", details: "OK", fullContent: "Log",
            visual: .init(metrics: [.init(label: "Errors", value: "0")]), streamID: stream, dedupeKey: "db"))
        #expect(edited.id == replay.id)
        #expect(reopened.seal(for: edited)?.difference == .changed([.text, .details, .fullContent, .metrics]))
    }

    @Test func recoveredSpikeExpiresAfterEightHours() {
        typealias Seal = TickerReadDiffEngine.Seal
        let start = Date()
        let normal = TickerItem(text: "Healthy", dedupeKey: "api")
        let initial = Seal(normal, after: nil, now: start)
        let spike = Seal(.init(text: "Down", priority: .breaking, dedupeKey: "api"),
                         after: initial, now: start.addingTimeInterval(10))
        let recovered = Seal(normal, after: spike, now: start.addingTimeInterval(20))
        #expect(recovered.worstIntermediateSnapshot(at: start.addingTimeInterval(20))?.payloadFingerprint.priority == .breaking)
        let repeatEvent = Seal(normal, after: recovered, now: start.addingTimeInterval(30))
        #expect(repeatEvent.difference == .unchanged)
        #expect(repeatEvent.worstIntermediateSnapshot(at: start.addingTimeInterval(8 * 3600))?.payloadFingerprint.text == "Down")
        #expect(repeatEvent.worstIntermediateSnapshot(at: start.addingTimeInterval(8 * 3600 + 11)) == nil)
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

    @Test func spaceNeverInterceptsTextEditing() {
        let editor = NSTextView()
        editor.isEditable = true
        _ = NSApplication.shared
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 200, height: 80),
                              styleMask: .titled, backing: .buffered, defer: true)
        window.contentView = editor
        #expect(window.makeFirstResponder(editor))
        #expect(!TickerTimeScrub.allowsSpace(firstResponder: window.firstResponder))
        #expect(!TickerTimeScrub.allowsSpace(firstResponder: NSTextField()))
        #expect(TickerTimeScrub.allowsSpace(firstResponder: NSView()))
    }
}
