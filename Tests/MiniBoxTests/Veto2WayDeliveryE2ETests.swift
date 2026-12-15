import Foundation
import Testing
@testable import TickerTool

@Suite(.serialized)
@MainActor
struct Veto2WayDeliveryE2ETests {
    private typealias JSON = [String: Any]
    private static let scripts = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("scripts")
    /// The listener the fixture advertises: no harness in the temporary home, so the bundled copy.
    private static let listen = scripts.appendingPathComponent("minibox-listen.sh").path + " --session-id asker"

    @MainActor private final class Fixture {
        let suite = UUID().uuidString
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let defaults: UserDefaults
        let board: TickerStore
        let broker = TickerResponseBroker()
        let config: TickerConfigStore
        let handler: TickerMCPHandler
        let server: TickerMCPServer
        let client = URLSession(configuration: .ephemeral)
        var base = ""
        var keys: [String: String] = [:]

        init() throws {
            defaults = try #require(UserDefaults(suiteName: suite))
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            board = TickerStore(storageURL: dir.appendingPathComponent("board.json"))
            config = TickerConfigStore(defaults: defaults)
            handler = TickerMCPHandler(store: board, config: config, broker: broker,
                templateStore: .init(storageURL: dir.appendingPathComponent("templates.json")),
                principalStore: .init(defaults: defaults, secretStore: TickerInMemoryPrincipalSecretStore(), responseBroker: broker))
            let home = dir.appendingPathComponent("home")
            handler.listenerCommand = { TickerMCPHandler.resolveListenerCommand(home: home, resources: Veto2WayDeliveryE2ETests.scripts) }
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

        func http(_ path: String, _ method: String = "GET", _ body: JSON = [:], status: Int = 200, authenticated: Bool = true) async throws -> JSON {
            var request = URLRequest(url: try #require(URL(string: base + path)))
            request.httpMethod = method
            let args = (body["params"] as? JSON)?["arguments"] as? JSON ?? body
            let session = args["session_id"] as? String ?? args["agent_id"] as? String
                ?? URLComponents(string: path)?.queryItems?.first(where: { $0.name == "session_id" })?.value
            if authenticated, let session, let key = keys[session] {
                request.setValue(key, forHTTPHeaderField: "X-MiniBox-Session-Key")
            }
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
            let resultJSON = try #require(JSONSerialization.jsonObject(with: Data(text.utf8)) as? JSON)
            if let key = resultJSON["session_key"] as? String, let session = args["session_id"] as? String {
                keys[session] = key
            }
            return resultJSON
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

        // Returns as soon as the condition holds. The long ceiling only matters when the full parallel suite
        // loads the machine; latency is measured by `benchmark()`, never by a wall-clock bound here.
        func until(timeout: Duration = .seconds(60), _ condition: () -> Bool) async throws {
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

    private func listenerRound(_ f: Fixture) async throws -> (Double, Double) {
        let card = try await f.post(["text": "Review \(UUID().uuidString)?", "request_session_key": true])
        let id = try #require(card["interaction_id"] as? String)
        #expect((card["next"] as? JSON)?["listen"] as? String == Self.listen)
        let url = try #require(URL(string: f.base + "/api/inbox/wait?session_id=asker&wait_ms=55000"))
        var request = URLRequest(url: url)
        request.setValue(f.keys["asker"], forHTTPHeaderField: "X-MiniBox-Session-Key")
        let wait = Task { try await f.client.data(for: request) }
        defer { wait.cancel() }
        try await f.until(timeout: .seconds(55)) { f.broker.activeWaiterCount == 1 }
        #expect(f.broker.hasActiveListeners(for: id, ownerPrincipalID: "local:asker"))
        let start = ContinuousClock.now
        let answer = try f.commit(id)
        let (data, response) = try await wait.value
        let elapsed = start.duration(to: .now)
        #expect((response as? HTTPURLResponse)?.statusCode == 200)
        let result = try #require(JSONSerialization.jsonObject(with: data) as? JSON)
        let row = try #require((result["responses"] as? [JSON])?.first)
        #expect(row["response_id"] as? String == answer.id.uuidString)
        try await receive(f, card: card, responseID: answer.id.uuidString)
        let receipted = start.duration(to: .now)
        #expect(f.broker.activeWaiterCount == 0)
        let state = try #require(f.board.item(interactionID: id)?.interaction)
        #expect(!f.broker.hasLiveListener(for: state))
        #expect(f.broker.liveSessions().contains { $0.principalID == "local:asker" })
        func ms(_ d: Duration) -> Double { Double(d.components.seconds) * 1000 + Double(d.components.attoseconds) / 1e15 }
        return (ms(elapsed), ms(receipted))
    }

    /// next.listen never names a file that is not there: the installed harness first, then the app's
    /// bundled copy, otherwise no command and a hint that says how to wait without one.
    @Test func advertisedListenerExistsOrFallsBack() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let home = root.appendingPathComponent("home"), resources = root.appendingPathComponent("My Resources")
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: resources, withIntermediateDirectories: true)
        #expect(TickerMCPHandler.resolveListenerCommand(home: home, resources: resources) == nil)
        #expect(TickerMCPHandler.resolveListenerCommand(home: home, resources: nil) == nil)

        func script(_ url: URL) throws {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data("#!/bin/bash\n".utf8).write(to: url)
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
        }
        let bundled = resources.appendingPathComponent("minibox-listen.sh")
        try script(bundled)
        // A path with a space is quoted; the hook's transcript pattern accepts the closing quote.
        #expect(TickerMCPHandler.resolveListenerCommand(home: home, resources: resources) == "'\(bundled.path)'")
        let installed = home.appendingPathComponent(".minibox/bin/minibox-listen")
        try script(installed)
        #expect(TickerMCPHandler.resolveListenerCommand(home: home, resources: resources) == installed.path)
        try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: installed.path)
        #expect(TickerMCPHandler.resolveListenerCommand(home: home, resources: resources) == "'\(bundled.path)'")

        let f = try Fixture()
        defer { f.cleanup() }
        f.handler.listenerCommand = { nil }
        try await f.start()
        let card = try await f.post()
        let next = try #require(card["next"] as? JSON)
        #expect(next["listen"] == nil)
        #expect((next["listen_unavailable"] as? String)?.contains("/api/inbox/wait?session_id=asker") == true)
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
        var rounds: [(Double, Double)] = []
        for _ in 0..<50 { rounds.append(try await listenerRound(f)) }
        for (name, times) in [("transport", rounds.map(\.0).sorted()), ("commit_to_receipt", rounds.map(\.1).sorted())] {
            print(String(format: "VETO_BENCH \(name) n=50 p50=%.2f p95=%.2f max=%.2f ms", times[24], times[47], times[49]))
        }
        // The latency claim: an idle listener gets the answer within 2 s in 95 of 100 rounds.
        #expect(rounds.map(\.0).sorted()[47] < 2_000)
    }

    @Test func deliveryRequiresSuccessfulWrite() async throws {
        let f = try Fixture()
        defer { f.cleanup() }
        try await f.start()
        let card = try await f.post(["wait_ms": 1, "request_session_key": true], tool: "ticker_ask")
        #expect((card["next"] as? JSON)?["listen"] as? String == Self.listen)
        let id = try #require(card["interaction_id"] as? String)
        let answer = try f.commit(id)
        let pending = await f.handler.handleAsync(.init(method: "GET", path: "/api/inbox/wait?session_id=asker&wait_ms=1", headers: ["X-MiniBox-Session-Key": f.keys["asker"] ?? ""]))
        #expect(pending.onTransportDelivered != nil)
        let registration = "/api/inbox/wait?session_id=asker&request_session_key=1&wait_ms=1"
        _ = try await f.http(registration, status: 403, authenticated: false)
        pending.onTransportFailed?()
        #expect(f.board.item(interactionID: id)?.interaction?.deliveredToAgentAt == nil)
        let retry = try await f.mcp("ticker_wait", ["agent_id": "asker", "wait_ms": 100])
        #expect((retry["responses"] as? [JSON])?.first?["response_id"] as? String == answer.id.uuidString)
        try await f.until { f.board.item(interactionID: id)?.interaction?.deliveredVia == "inbox_wait" }
        let note = try await f.mcp("ticker_reply", ["session_id": "asker", "interaction_id": id,
                                                     "response_id": answer.id.uuidString, "mode": "inform", "message": "Checking"])
        #expect(note["status"] as? String == "responded")
        #expect((note["next"] as? JSON)?["listen"] as? String == Self.listen)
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
        let again = try await f.mcp("ticker_wait", ["session_id": "reviewer", "wait_ms": 5])
        #expect(again["timed_out"] as? Bool == true)
        args["question_revision"] = "stale"
        _ = try await f.mcp("ticker_answer", args, status: 409)
        args["question_revision"] = try #require(question["question_revision"] as? String)
        let answer = try await f.mcp("ticker_answer", args)
        let responseID = try #require(answer["response_id"] as? String)
        let result = try await f.mcp("ticker_wait", ["session_id": "asker", "wait_ms": 100])
        let row = try #require((result["responses"] as? [JSON])?.first)
        #expect(row["response_id"] as? String == responseID && row["note"] as? String == "Test reviewed")
        #expect(row["responder"] as? String == "reviewer")
        #expect(row["responder_kind"] as? String == "agent")
        #expect(f.board.item(interactionID: id)?.interaction?.threadMessages.last?.role == .agent)
        try await receive(f, card: card, responseID: responseID)
    }


    @Test func supersededWaitAndNoLeaseOrCallback() async throws {
        let f = try Fixture()
        defer { f.cleanup() }
        try await f.start()
        let path = "/api/inbox/wait?session_id=idle&wait_ms="
        let old = Task { @MainActor in try await f.http(path + "1500")["superseded"] as? Bool }
        try await f.until { f.broker.activeWaiterCount == 1 }
        _ = try await f.http(path + "10")
        #expect(try await old.value == true)
        let state = TickerInteractionState(ownerPrincipalID: "local:idle")
        #expect(!f.broker.hasLiveListener(for: state))
        #expect(f.broker.liveSessions().isEmpty)
        #expect(!f.broker.hasLiveListener(for: .init(callbackURL: "https://localhost/callback")))
    }

    @Test func gate2ConsumerGoneAfterHandoff() async throws {
        let f = try Fixture()
        defer { f.cleanup() }
        try await f.start()
        let origin = ["app": "t3code", "environment_id": "test", "thread_id": "mock"]
        let card = try await f.post(["origin": origin, "request_session_key": true])
        let id = try #require(card["interaction_id"] as? String)
        // Pause after the actual HTTP hand-off. Kill only this fixture's consumer before it can acknowledge.
        let consumer = Process(), headers = Pipe()
        let output = f.dir.appendingPathComponent("consumer.json")
        consumer.executableURL = URL(fileURLWithPath: "/bin/sh")
        consumer.arguments = ["-c", #"/usr/bin/curl -q -fsS --max-time 60 -H @- "$1" > "$2" && exec /bin/sleep 60"#,
                              "consumer", f.base + "/api/inbox/wait?session_id=asker&wait_ms=55000", output.path]
        consumer.standardInput = headers
        try consumer.run()
        defer { if consumer.isRunning { consumer.terminate() } }
        let key = try #require(f.keys["asker"])
        try headers.fileHandleForWriting.write(contentsOf: Data("X-MiniBox-Session-Key: \(key)\n".utf8))
        try headers.fileHandleForWriting.close()
        try await f.until { f.broker.activeWaiterCount == 1 }
        let answer = try f.commit(id)
        try await f.until {
            f.board.items.first?.interaction?.deliveredToAgentAt != nil &&
                (try? String(contentsOf: output, encoding: .utf8))?.contains(answer.id.uuidString) == true
        }
        consumer.terminate()
        try await f.until { !consumer.isRunning }
        f.server.stop()
        let inbox = TickerResponseInboxStore(board: f.board)
        var row = try #require(inbox.entries(owner: "local:asker").first)
        row.deliveredAt = Date().addingTimeInterval(-31)
        try inbox.record(row)
        #expect(f.board.items.first?.interaction?.nextRecoveryAt != nil)
        f.board.updateInteraction(interactionID: id) { $0.nextRecoveryAt = Date().addingTimeInterval(-1) }
        let restarted = TickerStore(storageURL: f.board.storageURL)
        restarted.wake = TickerReplyWake { args, _ in
            if args[1] == "show" {
                return Data(#"{"thread":{"threadId":"mock","link":"<t3-thread://v2/test/mock>","pendingRequestCount":0}}"#.utf8)
            }
            return Data(#"{"threadId":"mock","messageId":"sample","delivery":"queued"}"#.utf8)
        }
        let broker = TickerResponseBroker()
        let handler = TickerMCPHandler(store: restarted, config: .init(defaults: f.defaults), broker: broker,
            principalStore: .init(defaults: f.defaults, secretStore: TickerInMemoryPrincipalSecretStore(), responseBroker: broker))
        let request = TickerHTTPRequest(method: "GET", path: "/api/inbox/wait?session_id=asker&wait_ms=5",
                                        headers: ["X-MiniBox-Session-Key": f.keys["asker"] ?? ""])
        let result = await handler.handleAsync(request)
        let payload = try #require(JSONSerialization.jsonObject(with: result.body) as? JSON)
        let delivery = (payload["responses"] as? [JSON])?.first
        #expect(delivery?["response_id"] as? String == answer.id.uuidString)
        #expect(delivery?["redelivery_count"] as? Int == 1)
        result.onTransportDelivered?()
        try await f.until { restarted.items.first?.interaction?.wakeResult == "queued" }
        let state = try #require(restarted.items.first?.interaction)
        #expect(state.redeliveryCount == 1 && state.wakeAttempts == 1)
        #expect(abs((state.nextRecoveryAt ?? .distantPast).timeIntervalSince(answer.respondedAt) - 300) < 2)
    }

    @Test func fullAnswerReconcilesAndReroutes() async throws {
        let f = try Fixture()
        defer { f.cleanup() }
        try await f.start()
        let card = try await f.post()
        let id = try #require(card["interaction_id"] as? String)
        guard case .committed(let answer) = f.broker.commitResponse(interactionID: id, actionID: "ok",
            selectedVariantID: "b", visualPins: [.init(number: 1, variantID: "b", xPct: 0.5, yPct: 0.1, comment: "sample")],
            decisionAnswers: ["d": .init(choice: .accept, note: nil)], store: f.board) else {
            Issue.record("commit failed")
            return
        }
        let inbox = TickerResponseInboxStore(board: f.board)
        let entry = try #require(inbox.entries(owner: "local:asker").first)
        let row = entry.dictionary(canReply: true)
        #expect(row["selected_variant_id"] as? String == "b")
        #expect(row["visual_pins"] != nil && row["decision_answers"] != nil)
        #expect(row["responder_kind"] as? String == "human")
        try FileManager.default.removeItem(at: inbox.url)
        let restarted = TickerStore(storageURL: f.board.storageURL)
        let broker = TickerResponseBroker()
        let handler = TickerMCPHandler(store: restarted, config: .init(defaults: f.defaults), broker: broker,
            principalStore: .init(defaults: f.defaults, secretStore: TickerInMemoryPrincipalSecretStore(), responseBroker: broker))
        #expect(try inbox.entries(owner: "local:asker").count == 1)
        broker.noteHeartbeat(principalID: "local:target")
        let request = TickerHTTPRequest(method: "POST", path: "/api/interactions/\(id)/reroute",
            headers: ["X-MiniBox-Session-Key": f.keys["asker"] ?? ""],
            body: try JSONSerialization.data(withJSONObject: ["session_id": "asker", "response_id": answer.id.uuidString, "to_session_id": "target"]))
        #expect(handler.handle(request).statusCode == 200)
        let copy = try #require(inbox.entries(owner: "local:target").first)
        #expect(copy.responseID != answer.id && copy.dictionary(canReply: false)["rerouted_from"] as? String == answer.id.uuidString)
        #expect(copy.dictionary(canReply: false)["selected_variant_id"] as? String == "b")
        let receipt = TickerHTTPRequest(method: "PATCH", path: "/api/items/\(copy.itemID.uuidString)",
            body: try JSONSerialization.data(withJSONObject: ["session_id": "target", "response_id": copy.responseID.uuidString,
                                                            "agent_receipt_phase": "received"]))
        #expect(handler.handle(receipt).statusCode == 200)
        #expect(try inbox.entries(owner: "local:target").first?.acknowledgedAt != nil)
        #expect(try inbox.entries(owner: "local:asker").first?.acknowledgedAt == nil)
        #expect(restarted.item(interactionID: id)?.interaction?.agentReceipt == nil)
    }

    @Test func compatibilityAcrossTurnsWithoutKeys() async throws {
        let f = try Fixture()
        defer { f.cleanup() }
        try await f.start()
        for index in 1...3 {
            let card = try await f.post(["text": "Turn \(index)?"])
            #expect(card["session_key"] == nil)
            f.keys.removeAll()
            let id = try #require(card["interaction_id"] as? String)
            let item = try #require(card["item_id"] as? String)
            let response = try f.commit(id).id.uuidString
            let inbox = try await f.mcp("ticker_inbox", ["agent_id": "asker"])
            #expect((inbox["responses"] as? [JSON])?.first?["response_id"] as? String == response)
            _ = try await f.mcp("ticker_update", ["session_id": "asker", "id": item,
                "response_id": response, "agent_receipt_phase": "received"])
            if index == 3 {
                _ = try await f.mcp("ticker_reply", ["agent_id": "asker", "interaction_id": id,
                    "response_id": response, "mode": "inform", "message": "Finished checking"])
            }
        }
    }

    @Test func recoverKeyOnlyWhenIdle() async throws {
        let f = try Fixture()
        defer { f.cleanup() }
        try await f.start()
        let path = "/api/inbox/wait?session_id=asker&request_session_key=1&wait_ms=1"
        let registration = try await f.http(path)
        let first = try #require(registration["session_key"] as? String)
        let beat: JSON = ["session_id": "asker", "request_session_key": true]
        let recovered = try await f.mcp("ticker_heartbeat", beat)
        let key = try #require(recovered["session_key"] as? String)
        #expect(key != first)
        #expect(f.config.recentMCPActivity.contains { $0.summary.contains("local:asker") && $0.summary.contains("reissued") })
        f.keys["asker"] = first
        _ = try await f.mcp("ticker_heartbeat", beat, status: 403)
        f.keys["asker"] = key
        let card = try await f.post()
        let id = try #require(card["interaction_id"] as? String)
        let waiting = Task { @MainActor in try await f.http("/api/inbox/wait?session_id=asker&wait_ms=55000")["count"] as? Int }
        defer { waiting.cancel() }
        try await f.until { f.broker.activeWaiterCount == 1 }
        f.keys.removeAll()
        let blocked = try await f.mcp("ticker_heartbeat", beat, status: 403)
        #expect((blocked["error"] as? String)?.contains("Ajustes → Agentes → Sessões das IAs") == true)
        _ = try f.commit(id)
        #expect(try await waiting.value == 1)
        try await f.until { f.board.items.first?.interaction?.deliveredToAgentAt != nil }
        _ = try await f.http(path, status: 403)
        _ = try await f.http("/api/inbox?session_id=asker", status: 403)
        _ = try await f.http("/api/sessions/asker/reset-key", "POST", ["human_confirmed": true], status: 403)
        _ = try await f.mcp("ticker_heartbeat", beat, status: 403)
        #expect(f.handler.handle(.radarResetKey(sessionID: "asker")).statusCode == 200)
        let inbox = try await f.mcp("ticker_inbox", ["session_id": "asker"])
        #expect((inbox["responses"] as? [JSON])?.first?["interaction_id"] as? String == id)
        let optedIn = try await f.mcp("ticker_heartbeat", beat)
        #expect(optedIn["session_key"] != nil)
    }

    @Test func originCanRebindAfterRestartAndRename() async throws {
        let f = try Fixture()
        defer { f.cleanup() }
        try await f.start()
        let origin = ["app": "t3code", "environment_id": "fixture", "thread_id": "rebind"]
        let card = try await f.post(["origin": origin])
        let id = try #require(card["interaction_id"] as? String)
        let restarted = TickerStore(storageURL: f.board.storageURL)
        let broker = TickerResponseBroker()
        let handler = TickerMCPHandler(store: restarted, config: f.config, broker: broker,
            principalStore: .init(defaults: f.defaults, secretStore: TickerInMemoryPrincipalSecretStore(), responseBroker: broker))
        func post(_ name: String) throws -> TickerHTTPResponse {
            let args: JSON = ["text": "Reconnected", "full_content": radarPostContext, "session_id": name, "origin": origin]
            return handler.handle(.init(method: "POST", path: "/api/items", body: try JSONSerialization.data(withJSONObject: args)))
        }
        let blocked = try post("renamed")
        #expect(blocked.statusCode == 403 && String(decoding: blocked.body, as: UTF8.self).contains("Ajustes → Agentes → Sessões das IAs"))
        _ = broker.cancelInteraction(interactionID: id, principalID: "local:asker", store: restarted)
        #expect(try post("renamed").statusCode == 201)
        broker.resetSessionKey(principalID: "local:renamed")
        #expect(try post("after-reset").statusCode == 201)
    }

    @Test func gate3SpoofRefused() async throws {
        let f = try Fixture()
        defer { f.cleanup() }
        try await f.start()
        f.board.wake = TickerReplyWake(defaults: f.defaults) { _, _ in Data() }
        let origin = ["app": "t3code", "environment_id": "sample", "thread_id": "owner"]
        let card = try await f.post(["origin": origin, "request_session_key": true])
        let id = try #require(card["interaction_id"] as? String)
        let item = try #require(card["item_id"] as? String)
        let answer = try f.commit(id)
        #expect(f.keys["asker"] != nil)
        _ = try await f.http("/api/items", "POST", ["session_id": "other", "text": "Example", "origin": origin], status: 403)
        _ = try await f.http("/api/inbox?session_id=asker", status: 403, authenticated: false)
        _ = try await f.http("/api/inbox/wait?session_id=asker&wait_ms=1", status: 403, authenticated: false)
        _ = try await f.http("/api/items/\(item)", "PATCH", ["session_id": "asker", "response_id": answer.id.uuidString,
            "agent_receipt_phase": "received"], status: 403, authenticated: false)
        let beat = try await f.mcp("ticker_heartbeat", ["session_id": "reviewer", "request_session_key": true])
        let key = try #require(beat["session_key"] as? String)
        let question = try await f.post(["to_session_id": "reviewer"])
        f.keys["reviewer"] = nil
        let questionID = try #require(question["interaction_id"] as? String)
        let revision = try #require(question["question_revision"] as? String)
        _ = try await f.mcp("ticker_answer", ["session_id": "reviewer", "interaction_id": questionID,
            "question_revision": revision, "action_id": "ok"], status: 403)
        let second = try await f.mcp("ticker_heartbeat", ["session_id": "reviewer", "session_key": key])
        #expect(second["session_key"] == nil)
    }

    @Test func replyModesRequireIntentAndIndexInform() async throws {
        let f = try Fixture()
        defer { f.cleanup() }
        try await f.start()
        let card = try await f.post()
        let id = try #require(card["interaction_id"] as? String)
        let answer = try f.commit(id)
        _ = try await f.mcp("ticker_wait", ["session_id": "asker", "wait_ms": 10])
        try await f.until { f.board.items.first?.interaction?.deliveredToAgentAt != nil }
        let path = "/api/interactions/\(id)/reply"
        var args: JSON = ["session_id": "asker", "response_id": answer.id.uuidString, "message": "Analysing indicators"]
        _ = try await f.http(path, "POST", args, status: 400)
        try await receive(f, card: card, responseID: answer.id.uuidString)
        _ = try await f.http(path, "POST", args)
        #expect(f.board.items.first?.isRead == false)
        #expect(!f.board.history.search("indicators").isEmpty)
        args["actions"] = [["id": "ok", "label": "Continue"]]
        args["mode"] = "inform"
        _ = try await f.http(path, "POST", args, status: 400)
        args["mode"] = nil
        _ = try await f.http(path, "POST", args)
        #expect(f.board.items.first?.interaction?.status == .pending)
        _ = try await f.http(path, "POST", args, status: 409)
    }


    @Test func gate3PinnedSurvivesCapacityAndRemovalsAreLogged() async throws {
        let f = try Fixture()
        defer { f.cleanup() }
        try await f.start()
        let posted = try await f.post(["pinned": true, "message_type": "report"], tool: "ticker_post")
        let pinned = try #require((posted["item"] as? JSON)?["id"] as? String)
        let card = try await f.post()
        let id = try #require(card["interaction_id"] as? String)
        _ = try f.commit(id)
        let fillers = (0..<TickerStore.maxStoredItems).map { TickerItem(text: "sample \($0)", source: "example") }
        f.board.restoreItems(fillers)
        _ = f.board.post(text: "last", source: "example")
        #expect(f.board.items.contains { $0.id.uuidString == pinned && $0.isPinned })
        #expect(f.board.item(interactionID: id) != nil)
        #expect(!f.board.archivedItems.isEmpty)
        _ = try await f.mcp("ticker_clear", ["session_id": "asker"])
        _ = try await f.http("/api/items?session_id=asker", "DELETE")
        _ = try await f.http("/api/items/\(pinned)?session_id=asker", "DELETE", status: 403)
        _ = try await f.mcp("ticker_clear", ["session_id": "other", "include_pinned": true])
        #expect(f.board.items.contains { $0.id.uuidString == pinned })
        _ = try await f.mcp("ticker_dismiss", ["id": pinned, "session_id": "asker", "include_pinned": true])
        #expect(!f.board.items.contains { $0.id.uuidString == pinned })
        #expect(f.config.recentMCPActivity.contains { $0.summary.contains(pinned) && $0.summary.contains("local:asker") })
    }

    @Test func amendmentCreatesNewRevision() async throws {
        let f = try Fixture()
        defer { f.cleanup() }
        try await f.start()
        _ = try await f.post()
        let item = try #require(f.board.items.first)
        guard case .committed(let first) = f.broker.say("first", itemID: item.id, store: f.board),
              case .committed(let second) = f.broker.say("second", itemID: item.id, store: f.board) else {
            Issue.record("amendment failed")
            return
        }
        #expect(first.id != second.id)
        let id = try #require(item.interaction?.interactionID)
        f.broker.markDeliveredToAgent(interactionID: id, expectedResponseID: first.id, via: "old", store: f.board)
        #expect(f.board.items.first?.interaction?.deliveredToAgentAt == nil)
    }


    @Test func recipientWakeHumanEscalationAndExpiry() async throws {
        let f = try Fixture()
        defer { f.cleanup() }
        try await f.start()
        let (stream, sends) = AsyncStream<String>.makeStream()
        f.board.wake = TickerReplyWake(defaults: f.defaults) { args, text in
            if args[1] == "show" {
                return Data(#"{"thread":{"threadId":"review","link":"<t3-thread://v2/test/review>","pendingRequestCount":0}}"#.utf8)
            }
            sends.yield(text ?? "")
            return Data(#"{"threadId":"review","messageId":"sample","delivery":"started"}"#.utf8)
        }
        var messages: [String] = []
        let collect = Task { @MainActor in for await text in stream { messages.append(text) } }
        defer { collect.cancel() }
        let origin = ["app": "t3code", "environment_id": "test", "thread_id": "review"]
        let card = try await f.post(["to_session_id": "reviewer", "to_origin": origin])
        let id = try #require(card["interaction_id"] as? String)
        try await f.until { !messages.isEmpty }
        #expect(messages[0].contains("session_id=reviewer") && messages[0].contains(id))
        let due = try #require(f.board.updateInteraction(interactionID: id) { $0.questionEscalatesAt = .distantPast })
        f.broker.routeQuestion(due, store: f.board, resuming: true)
        try await f.until { f.board.items.first?.interaction?.escalatedToHumanAt != nil }
        let answer = try f.commit(id)
        #expect(answer.toDictionary()["responder_kind"] as? String == "human")
        let next = try await f.post(["to_session_id": "reviewer"])
        let otherID = try #require(next["interaction_id"] as? String)
        let expiring = try #require(f.board.updateInteraction(interactionID: otherID) {
            $0.questionEscalatesAt = .distantPast
            $0.expiresAt = Date().addingTimeInterval(0.1)
        })
        f.broker.routeQuestion(expiring, store: f.board, resuming: true)
        try await f.until { f.board.item(interactionID: otherID)?.interaction?.status == .expired }
        let inbox = try await f.mcp("ticker_inbox", ["session_id": "asker"])
        #expect((inbox["expired_questions"] as? [JSON])?.first?["interaction_id"] as? String == otherID)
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
        let answer = try f.commit(id)
        try await f.until { !messages.isEmpty }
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
