import Foundation
import Testing
@testable import TickerTool

@Suite(.serialized)
@MainActor
struct Veto2WayDeliveryE2ETests {
    private typealias JSON = [String: Any]

    @MainActor private final class Fixture {
        let suite = UUID().uuidString
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let defaults: UserDefaults
        let board: TickerStore
        let broker = TickerResponseBroker()
        let handler: TickerMCPHandler
        let server: TickerMCPServer
        let client = URLSession(configuration: .ephemeral)
        var base = ""

        init() throws {
            defaults = try #require(UserDefaults(suiteName: suite))
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            board = TickerStore(storageURL: dir.appendingPathComponent("board.json"))
            handler = TickerMCPHandler(store: board, config: .init(defaults: defaults), broker: broker,
                templateStore: .init(storageURL: dir.appendingPathComponent("templates.json")),
                principalStore: .init(defaults: defaults, secretStore: TickerInMemoryPrincipalSecretStore(), responseBroker: broker))
            server = TickerMCPServer(handler: handler)
        }

        func start() async throws {
            for _ in 0..<3 {
                server.start(port: Int.random(in: 49152...65535), allowExternalBind: false)
                for _ in 0..<200 where server.status == .starting { try await Task.sleep(for: .milliseconds(10)) }
                if case .running(let port, false) = server.status {
                    base = "http://127.0.0.1:\(port)"
                    return
                }
            }
            throw URLError(.cannotConnectToHost)
        }

        func cleanup() {
            client.invalidateAndCancel()
            server.stop()
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: dir)
        }

        func http(_ path: String, _ method: String = "GET", _ body: JSON = [:], status: Int = 200) async throws -> JSON {
            var request = URLRequest(url: try #require(URL(string: base + path)))
            request.httpMethod = method
            if !body.isEmpty {
                request.httpBody = try JSONSerialization.data(withJSONObject: body)
                request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            }
            let (data, response) = try await client.data(for: request)
            try #require((response as? HTTPURLResponse)?.statusCode == status)
            return try #require(JSONSerialization.jsonObject(with: data) as? JSON)
        }

        func mcp(_ name: String, _ args: JSON, status: Int = 200) async throws -> JSON {
            let reply = try await http("/mcp", "POST", ["jsonrpc": "2.0", "id": 1, "method": "tools/call",
                "params": ["name": name, "arguments": args]], status: status)
            if status != 200 { return reply }
            let result = try #require(reply["result"] as? JSON)
            let text = try #require((result["content"] as? [JSON])?.first?["text"] as? String)
            try #require(result["isError"] as? Bool != true, "\(text)")
            return try #require(JSONSerialization.jsonObject(with: Data(text.utf8)) as? JSON)
        }

        func post(_ extra: JSON = [:], tool: String = "ticker_post_interactive") async throws -> JSON {
            let args: JSON = ["session_id": "asker", "text": "Review this test?", "full_content": radarPostContext,
                              "multi_turn": true, "actions": [["id": "ok", "label": "Reviewed"]]]
            return try await mcp(tool, args.merging(extra) { _, new in new })
        }

        func commit(_ id: String) throws -> TickerUserResponse {
            guard case .committed(let answer) = broker.commitResponse(interactionID: id, actionID: "ok",
                    inputText: "invented private note", store: board) else { throw URLError(.badServerResponse) }
            return answer
        }

        func until(timeout: Duration = .seconds(2), _ condition: () -> Bool) async throws {
            let deadline = ContinuousClock.now + timeout
            while !condition(), ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(2)) }
            try #require(condition())
        }
    }

    private func receive(_ f: Fixture, card: JSON, responseID: String) async throws {
        let id = try #require(card["interaction_id"] as? String)
        let item = try #require(card["item_id"] as? String)
        try await f.until { f.board.item(interactionID: id)?.interaction?.deliveredToAgentAt != nil }
        #expect(f.board.item(interactionID: id)?.interaction?.deliveredVia == "inbox_wait")
        _ = try await f.http("/api/items/\(item)", "PATCH", ["session_id": "asker", "response_id": responseID,
                                                           "agent_receipt_phase": "received"])
        #expect(f.board.item(interactionID: id)?.interaction?.agentReceipt?.phase == .received)
    }

    private func listenerRound(_ f: Fixture) async throws -> Double {
        let card = try await f.post(["text": "Review \(UUID().uuidString)?"])
        let id = try #require(card["interaction_id"] as? String)
        #expect((card["next"] as? JSON)?["listen"] as? String == "scripts/minibox-listen.sh --session-id asker")
        let url = try #require(URL(string: f.base + "/api/inbox/wait?session_id=asker&wait_ms=55000"))
        let wait = Task { try await f.client.data(from: url) }
        defer { wait.cancel() }
        try await f.until(timeout: .seconds(55)) { f.broker.activeWaiterCount == 1 }
        #expect(f.broker.hasActiveListeners(for: id, ownerPrincipalID: "local:asker"))
        let start = ContinuousClock.now
        let answer = try f.commit(id)
        let (data, response) = try await wait.value
        let elapsed = start.duration(to: .now)
        #expect(elapsed < .seconds(2))
        #expect((response as? HTTPURLResponse)?.statusCode == 200)
        let result = try #require(JSONSerialization.jsonObject(with: data) as? JSON)
        let row = try #require((result["responses"] as? [JSON])?.first)
        #expect(row["response_id"] as? String == answer.id.uuidString)
        try await receive(f, card: card, responseID: answer.id.uuidString)
        #expect(f.broker.activeWaiterCount == 0)
        let state = try #require(f.board.item(interactionID: id)?.interaction)
        #expect(f.broker.hasLiveListener(for: state))
        #expect(f.broker.liveSessions().contains { $0.principalID == "local:asker" })
        return Double(elapsed.components.seconds) * 1000 + Double(elapsed.components.attoseconds) / 1e15
    }

    @Test func idleListener() async throws {
        let f = try Fixture()
        defer { f.cleanup() }
        try await f.start()
        _ = try await listenerRound(f)
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["VETO_BENCH"] == "1"))
    func benchmark() async throws {
        let f = try Fixture()
        defer { f.cleanup() }
        try await f.start()
        var times: [Double] = []
        for _ in 0..<50 { times.append(try await listenerRound(f)) }
        times.sort()
        print(String(format: "VETO_BENCH n=50 p50=%.2f p95=%.2f max=%.2f ms", times[24], times[47], times[49]))
    }

    @Test func deliveryRequiresSuccessfulWrite() async throws {
        let f = try Fixture()
        defer { f.cleanup() }
        try await f.start()
        let card = try await f.post(["wait_ms": 1], tool: "ticker_ask")
        #expect((card["next"] as? JSON)?["listen"] as? String == "scripts/minibox-listen.sh --session-id asker")
        let id = try #require(card["interaction_id"] as? String)
        let answer = try f.commit(id)
        let pending = await f.handler.handleAsync(.init(method: "GET", path: "/api/inbox/wait?session_id=asker&wait_ms=1"))
        #expect(pending.onTransportDelivered != nil)
        #expect(f.board.item(interactionID: id)?.interaction?.deliveredToAgentAt == nil)
        let retry = try await f.mcp("ticker_wait", ["agent_id": "asker", "wait_ms": 100])
        #expect((retry["responses"] as? [JSON])?.first?["response_id"] as? String == answer.id.uuidString)
        try await f.until { f.board.item(interactionID: id)?.interaction?.deliveredVia == "inbox_wait" }
        let note = try await f.mcp("ticker_reply", ["session_id": "asker", "interaction_id": id,
                                                     "response_id": answer.id.uuidString, "message": "Checking"])
        #expect(note["status"] as? String == "responded")
        #expect((note["next"] as? JSON)?["listen"] as? String == "scripts/minibox-listen.sh --session-id asker")
        let timeout = try await f.mcp("ticker_wait", ["session_id": "asker", "wait_ms": 1])
        #expect(timeout["timed_out"] as? Bool == true)
    }

    @Test func addressedQuestion() async throws {
        let f = try Fixture()
        defer { f.cleanup() }
        try await f.start()
        let waiting = Task { @MainActor in
            let result = try await f.mcp("ticker_wait", ["session_id": "reviewer", "wait_ms": 55000])
            return (result["questions_for_you"] as? [JSON])?.first?["interaction_id"] as? String
        }
        defer { waiting.cancel() }
        try await f.until(timeout: .seconds(55)) { f.broker.activeWaiterCount == 1 }
        let card = try await f.post(["to_session_id": "reviewer"])
        let id = try #require(card["interaction_id"] as? String)
        #expect(try await waiting.value == id)
        let inbox = try await f.mcp("ticker_inbox", ["session_id": "reviewer"])
        let question = try #require((inbox["questions_for_you"] as? [JSON])?.first)
        #expect(question["interaction_id"] as? String == id && question["full_content"] as? String == radarPostContext)
        let other = try await f.mcp("ticker_inbox", ["session_id": "other"])
        #expect((other["questions_for_you"] as? [JSON])?.isEmpty == true)
        var args: JSON = ["interaction_id": id, "action_id": "ok", "note": "Test reviewed", "agent_id": "other"]
        _ = try await f.mcp("ticker_answer", args, status: 403)
        #expect(f.board.item(interactionID: id)?.interaction?.response == nil)
        args["agent_id"] = "reviewer"
        let answer = try await f.mcp("ticker_answer", args)
        let responseID = try #require(answer["response_id"] as? String)
        let result = try await f.mcp("ticker_wait", ["session_id": "asker", "wait_ms": 100])
        let row = try #require((result["responses"] as? [JSON])?.first)
        #expect(row["response_id"] as? String == responseID && row["note"] as? String == "Test reviewed")
        #expect(row["responder"] as? String == "reviewer")
        #expect(f.board.item(interactionID: id)?.interaction?.threadMessages.last?.role == .agent)
        try await receive(f, card: card, responseID: responseID)
    }

    @Test func defaultWakeAndEscalation() async throws {
        let f = try Fixture()
        defer { f.cleanup() }
        try await f.start()
        let origin = ["app": "t3code", "environment_id": "test", "thread_id": "mock"]
        let card = try await f.post(["origin": origin])
        let id = try #require(card["interaction_id"] as? String)
        let key = try #require(f.board.item(interactionID: id)?.wakeKey)
        #expect(f.defaults.object(forKey: key) == nil)
        let (stream, sends) = AsyncStream<String>.makeStream()
        f.board.wake = TickerReplyWake(defaults: f.defaults, escalation: .milliseconds(100)) { args, text in
            if args[1] == "show" {
                return Data(#"{"thread":{"threadId":"mock","link":"<t3-thread://v2/test/mock>","pendingRequestCount":0}}"#.utf8)
            }
            #expect(args == ["thread", "send", "mock", "-", "--json"])
            sends.yield(text ?? "")
            return Data(#"{"threadId":"mock","messageId":"sample","delivery":"queued"}"#.utf8)
        }
        var messages: [String] = []
        let collect = Task { @MainActor in for await text in stream { messages.append(text) } }
        defer { collect.cancel() }
        let start = ContinuousClock.now
        let answer = try f.commit(id)
        try await f.until { !messages.isEmpty }
        #expect(start.duration(to: .now) < .seconds(2))
        try await f.until { messages.count == 2 }
        #expect(messages.allSatisfy { $0.contains(answer.id.uuidString) && $0.contains("session_id=asker")
            && $0.contains("approves nothing") && !$0.contains("invented private note") })
        let reloaded = TickerStore(storageURL: f.board.storageURL)
        let state = try #require(reloaded.item(interactionID: id)?.interaction)
        #expect(state.toDictionary()["wake_requested_at"] != nil && state.wakeResult == "queued")
        #expect(state.deliveredToAgentAt == nil)
        f.defaults.set(true, forKey: key)
        let muted = try await f.post(["origin": origin])
        _ = try f.commit(#require(muted["interaction_id"] as? String))
        try await Task.sleep(for: .milliseconds(150))
        #expect(messages.count == 2)
    }
}
