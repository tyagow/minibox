import Foundation
import Testing
@testable import TickerTool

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
            var request = URLRequest(url: try #require(URL(string: base + path)), timeoutInterval: 6)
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

        func until(_ condition: () -> Bool) async throws {
            let deadline = ContinuousClock.now + .seconds(2)
            while !condition(), ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(2)) }
            try #require(condition())
        }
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
