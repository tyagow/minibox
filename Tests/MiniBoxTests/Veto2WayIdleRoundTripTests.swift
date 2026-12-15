import Darwin
import Foundation
import Testing
@testable import TickerTool

/// Release gate 1 (spec 2026-12-14 generation 5.1, section 4.9.1): a real `minibox-listen`
/// process waits on an in-process server bound to an ephemeral loopback port, the agent's turn
/// has ended, Tiago answers, the listener exits with the full decision, and the test posts the
/// receipt. Data lives in temporary directories only; HOME for the scripts is a temporary folder.
@Suite(.serialized)
@MainActor
struct Veto2WayIdleRoundTripTests {
    private typealias JSON = [String: Any]
    private static let scripts = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("scripts")

    /// Same construction as `Veto2WayDeliveryE2ETests.Fixture`, plus a temporary HOME and run folder.
    @MainActor private final class Fixture {
        let suite = UUID().uuidString
        let dir: URL
        let defaults: UserDefaults
        let board: TickerStore
        let broker = TickerResponseBroker()
        let handler: TickerMCPHandler
        let server: TickerMCPServer
        let client = URLSession(configuration: .ephemeral)
        var base = ""
        var children: [Process] = []
        /// Session keys the server issued (generation 5.1 returns one with the first post).
        var keys: [String: String] = [:]

        var home: URL { dir.appendingPathComponent("home") }
        var runDir: URL { dir.appendingPathComponent("run") }

        init() throws {
            defaults = try #require(UserDefaults(suiteName: suite))
            let temporary = try #require(realpath(FileManager.default.temporaryDirectory.path, nil))
            defer { free(temporary) }
            dir = URL(fileURLWithPath: String(cString: temporary)).appendingPathComponent(UUID().uuidString)
            try FileManager.default.createDirectory(at: dir.appendingPathComponent("home"), withIntermediateDirectories: true)
            board = TickerStore(storageURL: dir.appendingPathComponent("board.json"))
            handler = TickerMCPHandler(store: board, config: .init(defaults: defaults), broker: broker,
                templateStore: .init(storageURL: dir.appendingPathComponent("templates.json")),
                principalStore: .init(defaults: defaults, secretStore: TickerInMemoryPrincipalSecretStore(), responseBroker: broker))
            let home = dir.appendingPathComponent("home")
            handler.listenerCommand = { TickerMCPHandler.resolveListenerCommand(home: home, resources: Veto2WayIdleRoundTripTests.scripts) }
            server = TickerMCPServer(handler: handler)
        }

        func start() async throws {
            for _ in 0..<3 {
                // 49152...65535 never includes MiniBox's own ports (4789, 4790, 14789, 8443).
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
            for child in children where child.isRunning { child.terminate() }
            client.invalidateAndCancel()
            server.stop()
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: dir)
        }

        func http(_ path: String, _ method: String = "GET", _ body: JSON = [:], status: Int = 200,
                  key: String? = nil) async throws -> JSON {
            var request = URLRequest(url: try #require(URL(string: base + path)))
            request.httpMethod = method
            if let key { request.setValue(key, forHTTPHeaderField: "X-MiniBox-Session-Key") }
            if !body.isEmpty {
                request.httpBody = try JSONSerialization.data(withJSONObject: body)
                request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            }
            let (data, response) = try await client.data(for: request)
            try #require((response as? HTTPURLResponse)?.statusCode == status)
            return try #require(JSONSerialization.jsonObject(with: data) as? JSON)
        }

        /// Sends the session's key once the server has issued one, as every later call must.
        func mcp(_ name: String, _ args: JSON) async throws -> JSON {
            let key = (args["session_id"] as? String).flatMap { keys[$0] }
            let reply = try await http("/mcp", "POST", ["jsonrpc": "2.0", "id": 1, "method": "tools/call",
                "params": ["name": name, "arguments": args]], key: key)
            let result = try #require(reply["result"] as? JSON)
            let text = try #require((result["content"] as? [JSON])?.first?["text"] as? String)
            try #require(result["isError"] as? Bool != true, "\(text)")
            return try #require(JSONSerialization.jsonObject(with: Data(text.utf8)) as? JSON)
        }

        /// An invented two-variant visual review, posted the way an agent posts before ending its turn.
        func postVisualReview(session: String = "asker") async throws -> JSON {
            let result = try await mcp("ticker_post_interactive", [
                "session_id": session, "text": "Revisar layout do card \(UUID().uuidString.prefix(8))",
                "template": "visual_review", "full_content": radarPostContext,
                "visual_mock": ["viewport": ["width": 960, "height": 600], "variants": [
                    ["id": "a", "label": "Variante A",
                     "html": "<!doctype html><main style='font:14px system-ui;padding:24px'><h2>Hero A</h2><button>Continuar</button></main>"],
                    ["id": "b", "label": "Variante B",
                     "svg": "<svg xmlns='http://www.w3.org/2000/svg' viewBox='0 0 320 180'><rect width='320' height='180' fill='#111827'/></svg>"]
                ]]
            ])
            if let key = result["session_key"] as? String { keys[session] = key }
            return result
        }

        func environment(session: String? = nil) -> [String: String] {
            var environment = ["HOME": home.path, "MINIBOX_RUN_DIR": runDir.path,
                               "PATH": "/usr/bin:/bin:/usr/sbin:/sbin", "LANG": "C",
                               // The hook's 3 s HTTP limit protects a real host; under the full parallel suite the
                               // in-process server can take longer, which made the hook exit quietly with no output.
                               "MINIBOX_HOOK_HTTP_MAX_S": "60"]
            if let session, let key = keys[session] { environment["MINIBOX_SESSION_KEY"] = key }
            return environment
        }

        func launch(_ executable: String, _ arguments: [String], session: String? = nil,
                    input: Data? = nil, captureStderr: Bool = false) throws -> ChildRun {
            let run = ChildRun(input: input, captureStderr: captureStderr)
            run.process.executableURL = URL(fileURLWithPath: executable)
            run.process.arguments = arguments
            run.process.environment = environment(session: session)
            try run.start()
            children.append(run.process)
            return run
        }

        func listen(session: String = "asker") throws -> ChildRun {
            try launch("/bin/bash", [Veto2WayIdleRoundTripTests.scripts.appendingPathComponent("minibox-listen.sh").path,
                                     "--session-id", session, "--url", base, "--timeout-s", "60"], session: session)
        }

        func pidfile(_ session: String) -> String? {
            (try? String(contentsOf: runDir.appendingPathComponent("listen-\(session).pid"), encoding: .utf8))?
                .trimmingCharacters(in: .whitespacesAndNewlines)
        }

        // Returns as soon as the condition holds. The long ceiling only matters when the full parallel suite
        // loads the machine; latency is measured by `idleRoundTripBenchmark()`, never by a wall-clock bound here.
        func until(timeout: Duration = .seconds(60), _ condition: () -> Bool) async throws {
            let deadline = ContinuousClock.now + timeout
            while !condition(), ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(2)) }
            try #require(condition())
        }
    }

    /// A child process whose exit time is recorded by its termination handler, and whose stdout
    /// is drained on a background thread so a large reply can never block it.
    private final class ChildRun: @unchecked Sendable {
        let process = Process()
        private let pipe = Pipe()
        private let lock = NSLock()
        private var exit: (at: ContinuousClock.Instant, status: Int32)?
        private var data = Data()
        private var drained = false
        private let input: Data?
        private let captureStderr: Bool

        init(input: Data? = nil, captureStderr: Bool = false) {
            self.input = input
            self.captureStderr = captureStderr
        }

        func start() throws {
            process.standardOutput = pipe
            process.standardError = captureStderr ? pipe : FileHandle.nullDevice
            let stdin = Pipe()
            process.standardInput = input == nil ? FileHandle.nullDevice : stdin
            process.terminationHandler = { [weak self] process in
                let now = ContinuousClock.now
                self?.lock.withLock { self?.exit = (now, process.terminationStatus) }
            }
            try process.run()
            if let input {
                try stdin.fileHandleForWriting.write(contentsOf: input)
                try stdin.fileHandleForWriting.close()
            }
            let handle = pipe.fileHandleForReading
            Thread.detachNewThread { [weak self] in
                let all = handle.readDataToEndOfFile()
                self?.lock.withLock {
                    self?.data = all
                    self?.drained = true
                }
            }
        }

        var exited: (at: ContinuousClock.Instant, status: Int32)? { lock.withLock { exit } }
        var finished: Bool { lock.withLock { exit != nil && drained } }
        var output: String { lock.withLock { String(decoding: data, as: UTF8.self) } }
    }

    private static func milliseconds(_ duration: Duration) -> Double {
        Double(duration.components.seconds) * 1000 + Double(duration.components.attoseconds) / 1e15
    }

    /// One idle round trip. Returns answer-to-listener-exit and answer-to-receipt, in milliseconds.
    private func idleRound(_ f: Fixture) async throws -> (transport: Double, receipt: Double) {
        let card = try await f.postVisualReview()
        let id = try #require(card["interaction_id"] as? String)
        let item = try #require(card["item_id"] as? String)
        let listener = try f.listen()
        // The agent's turn is over: nothing but the listener process is waiting.
        try await f.until { f.broker.activeWaiterCount == 1 }
        #expect(f.board.item(interactionID: id)?.interaction?.response == nil)

        let answeredAt = ContinuousClock.now
        guard case .committed(let answer) = f.broker.commitResponse(interactionID: id, actionID: "approve",
                selectedVariantID: "a", store: f.board) else { throw URLError(.badServerResponse) }
        try await f.until { listener.finished }
        let exit = try #require(listener.exited)
        let transport = answeredAt.duration(to: exit.at)
        #expect(exit.status == 0)

        let reply = try #require(JSONSerialization.jsonObject(with: Data(listener.output.utf8)) as? JSON)
        #expect(reply["timed_out"] as? Bool == false)
        let row = try #require((reply["responses"] as? [JSON])?.first { $0["response_id"] as? String == answer.id.uuidString })
        #expect(row["interaction_id"] as? String == id)
        #expect(row["item_id"] as? String == item)
        #expect(row["action_id"] as? String == "approve")
        #expect(row["selected_variant_id"] as? String == "a", "the listener must print the full decision")
        #expect(f.pidfile("asker") == nil)

        _ = try await f.http("/api/items/\(item)", "PATCH", ["session_id": "asker", "response_id": answer.id.uuidString,
                                                           "agent_receipt_phase": "received"], key: f.keys["asker"])
        let receipt = answeredAt.duration(to: .now)
        let state = try #require(f.board.item(interactionID: id)?.interaction)
        #expect(state.agentReceipt?.phase == .received)
        #expect(state.deliveredVia == "inbox_wait")
        return (Self.milliseconds(transport), Self.milliseconds(receipt))
    }

    @Test func idleListenerWakesWithFullDecision() async throws {
        let f = try Fixture()
        defer { f.cleanup() }
        try await f.start()
        _ = try await idleRound(f)
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["VETO_BENCH"] == "1"))
    func idleRoundTripBenchmark() async throws {
        let f = try Fixture()
        defer { f.cleanup() }
        try await f.start()
        var transport: [Double] = []
        var receipt: [Double] = []
        for _ in 0..<50 {
            let round = try await idleRound(f)
            transport.append(round.transport)
            receipt.append(round.receipt)
        }
        transport.sort()
        receipt.sort()
        print(String(format: "VETO_BENCH idle n=50 answer->listener exit p50=%.1f p95=%.1f max=%.1f ms",
                     transport[24], transport[47], transport[49]))
        print(String(format: "VETO_BENCH idle n=50 answer->receipt received p50=%.1f p95=%.1f max=%.1f ms",
                     receipt[24], receipt[47], receipt[49]))
        // The latency claim: a real idle listener exits with the answer within 2 s in 95 of 100 rounds.
        #expect(transport[47] < 2_000)
    }

    @Test func listenerExitsWhenItsParentDies() async throws {
        let f = try Fixture()
        defer { f.cleanup() }
        try await f.start()
        let script = Self.scripts.appendingPathComponent("minibox-listen.sh").path
        // A parent shell that prints its child's pid, then waits. Killing it orphans the listener.
        let parent = try f.launch("/bin/bash", ["-c", "/bin/bash \"$@\" & echo $!; wait", "parent",
                                                script, "--session-id", "orphan", "--url", f.base, "--timeout-s", "60"])
        try await f.until { f.broker.activeWaiterCount == 1 && f.pidfile("orphan") != nil }
        let pid = try #require(f.pidfile("orphan").flatMap { pid_t($0) })
        #expect(kill(pid, 0) == 0)
        kill(parent.process.processIdentifier, SIGKILL)
        try await f.until { kill(pid, 0) != 0 }
        try await f.until { f.pidfile("orphan") == nil }
    }

    @Test func secondListenerForTheSameSessionReplacesTheFirst() async throws {
        let f = try Fixture()
        defer { f.cleanup() }
        try await f.start()
        let card = try await f.postVisualReview()
        let id = try #require(card["interaction_id"] as? String)
        let first = try f.listen()
        try await f.until { f.broker.activeWaiterCount == 1 && f.pidfile("asker") != nil }
        let firstPID = f.pidfile("asker")
        #expect(firstPID == String(first.process.processIdentifier))

        let second = try f.listen()
        try await f.until { first.finished }
        #expect(first.exited?.status == 75)
        #expect(first.output.isEmpty)
        #expect(f.pidfile("asker") == String(second.process.processIdentifier))
        try await f.until { f.broker.activeWaiterCount == 1 }
        #expect(second.exited == nil)

        guard case .committed(let answer) = f.broker.commitResponse(interactionID: id, actionID: "approve",
                selectedVariantID: "b", store: f.board) else { throw URLError(.badServerResponse) }
        try await f.until { second.finished }
        #expect(second.exited?.status == 0)
        #expect(second.output.contains(answer.id.uuidString))
    }

    @Test func supersededReplyExitsQuietly() async throws {
        // A stand-in server that answers every wait the way a superseding server does.
        let f = try Fixture()
        defer { f.cleanup() }
        let socket = Darwin.socket(AF_INET, SOCK_STREAM, 0)
        try #require(socket >= 0)
        defer { close(socket) }
        var address = sockaddr_in()
        address.sin_family = sa_family_t(AF_INET)
        address.sin_addr.s_addr = inet_addr("127.0.0.1")
        address.sin_port = 0
        let bound = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(socket, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) }
        }
        try #require(bound == 0 && Darwin.listen(socket, 4) == 0)
        var length = socklen_t(MemoryLayout<sockaddr_in>.size)
        _ = withUnsafeMutablePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { getsockname(socket, $0, &length) }
        }
        f.base = "http://127.0.0.1:\(UInt16(bigEndian: address.sin_port))"
        let serve = Thread {
            let client = accept(socket, nil, nil)
            guard client >= 0 else { return }
            var buffer = [UInt8](repeating: 0, count: 4096)
            _ = read(client, &buffer, buffer.count)
            let body = #"{"superseded": true, "timed_out": false, "responses": [], "questions_for_you": [], "count": 0}"#
            let reply = "HTTP/1.1 200 OK\r\nContent-Type: application/json\r\nContent-Length: \(body.utf8.count)\r\nConnection: close\r\n\r\n\(body)"
            _ = reply.withCString { write(client, $0, strlen($0)) }
            close(client)
        }
        serve.start()
        let listener = try f.listen(session: "replaced")
        try await f.until { listener.finished }
        #expect(listener.exited?.status == 75)
        #expect(listener.output.isEmpty)
        #expect(f.pidfile("replaced") == nil)
    }

    /// The installed hook script against the same server: Stop blocks once, rewake exits 2 with
    /// the answer so an idle Claude Code session wakes, context injects unreceipted answers.
    @Test func hookScriptAgainstRealServer() async throws {
        let f = try Fixture()
        defer { f.cleanup() }
        try await f.start()
        let card = try await f.postVisualReview(session: "hooked")
        let id = try #require(card["interaction_id"] as? String)
        let item = try #require(card["item_id"] as? String)
        // A transcript line the way a host records an MCP tool result: the result JSON inside a string.
        let resultText = String(decoding: try JSONSerialization.data(withJSONObject: card), as: UTF8.self)
        let line = try JSONSerialization.data(withJSONObject: ["type": "tool_result", "content": resultText])
        let transcript = f.dir.appendingPathComponent("transcript.jsonl")
        try (line + Data("\n".utf8)).write(to: transcript)
        let hook = Self.scripts.appendingPathComponent("minibox-hook.sh").path
        func input(_ event: String, _ extra: JSON = [:]) throws -> Data {
            try JSONSerialization.data(withJSONObject: ["session_id": "host-session", "hook_event_name": event,
                                                        "transcript_path": transcript.path].merging(extra) { _, new in new })
        }
        func runHook(_ arguments: [String], _ stdin: Data, stderr: Bool = false) async throws -> ChildRun {
            let run = try f.launch("/bin/bash", [hook] + arguments + ["--url", f.base], input: stdin, captureStderr: stderr)
            try await f.until { run.finished }
            return run
        }

        // 1. The turn ends with an open card, no listener and no origin: block once.
        let stop = try await runHook(["stop", "--agent", "codex"], input("Stop", ["stop_hook_active": false]))
        #expect(stop.exited?.status == 0)
        let block = try #require(JSONSerialization.jsonObject(with: Data(stop.output.utf8)) as? JSON)
        #expect(block["decision"] as? String == "block")
        #expect((block["reason"] as? String)?.contains("session hooked") == true)
        let again = try await runHook(["stop", "--agent", "codex"], input("Stop", ["stop_hook_active": true]))
        #expect(again.exited?.status == 0 && again.output.isEmpty)
        // Nothing waiting yet: no context.
        let quiet = try await runHook(["context"], input("UserPromptSubmit", ["prompt": "status?"]))
        #expect(quiet.exited?.status == 0 && quiet.output.isEmpty)

        // 2. The asyncRewake hook listens; Tiago answers; the hook exits 2 with the decision.
        let rewake = try f.launch("/bin/bash", [hook, "rewake", "--url", f.base], input: try input("Stop"), captureStderr: true)
        try await f.until { f.broker.activeWaiterCount == 1 && f.pidfile("hooked") != nil }
        let listening = try await runHook(["stop", "--agent", "claude"], input("Stop", ["stop_hook_active": false]))
        #expect(listening.output.isEmpty, "a live listener means the Stop check stays quiet")
        guard case .committed(let answer) = f.broker.commitResponse(interactionID: id, actionID: "approve",
                selectedVariantID: "a", store: f.board) else { throw URLError(.badServerResponse) }
        try await f.until { rewake.finished }
        #expect(rewake.exited?.status == 2)
        #expect(rewake.output.contains("MiniBox Veto: an answer arrived for MiniBox session hooked"))
        #expect(rewake.output.contains(answer.id.uuidString))

        // 3. Until the receipt, every prompt carries the answer as additionalContext.
        let context = try await runHook(["context"], input("UserPromptSubmit", ["prompt": "status?"]))
        let output = try #require(JSONSerialization.jsonObject(with: Data(context.output.utf8)) as? JSON)
        let specific = try #require(output["hookSpecificOutput"] as? JSON)
        #expect(specific["hookEventName"] as? String == "UserPromptSubmit")
        let text = try #require(specific["additionalContext"] as? String)
        #expect(text.contains(answer.id.uuidString) && text.count <= 10_000)
        let start = try await runHook(["context"], input("SessionStart", ["source": "resume"]))
        #expect(start.output.contains("\"hookEventName\":\"SessionStart\""))

        _ = try await f.http("/api/items/\(item)", "PATCH", ["session_id": "hooked", "response_id": answer.id.uuidString,
                                                           "agent_receipt_phase": "received"], key: f.keys["hooked"])
        let after = try await runHook(["context"], input("UserPromptSubmit", ["prompt": "next"]))
        #expect(after.output.isEmpty)
        let done = try await runHook(["stop", "--agent", "claude"], input("Stop", ["stop_hook_active": false]))
        #expect(done.output.isEmpty, "the answered card is no longer open")
    }
}
