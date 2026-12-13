import Foundation
import MiniBoxCore
import Testing
import TickerTool

struct TickerConnectAnd41Tests {
    private typealias Installer = MiniBoxAgentSkillInstaller
    private let fm = FileManager.default

    private func withHome(_ run: (URL, Installer) throws -> Void) throws {
        let path = try #require(realpath(fm.temporaryDirectory.path, nil))
        defer { free(path) }
        let home = URL(fileURLWithPath: String(cString: path)).appendingPathComponent(UUID().uuidString)
        try fm.createDirectory(at: home, withIntermediateDirectories: false)
        defer { try? fm.removeItem(at: home) }
        try run(home, Installer(homeDirectory: home, serverPort: 5099))
    }

    @Test func connectAllPreservesBlockedConfigsAndInstallsSkills() throws {
        try withHome { home, installer in
            for folder in [".claude", ".codex", ".cursor", ".gemini/config", ".pi"] {
                try fm.createDirectory(at: home.appendingPathComponent(folder), withIntermediateDirectories: true)
            }
            let config = home.appendingPathComponent(".codex/config.toml")
            let inline = "mcp_servers = { other = { command = 'keep' } }"
            try Data(inline.utf8).write(to: config)
            let result = installer.installAndConfigureAllDetected(requiresToken: true)
            #expect(result.skillsInstalled == 5)
            #expect(result.mcpConfigured == 1)
            #expect(result.failures.count == 1 && result.failures.first?.contains("Codex") == true)
            #expect(try String(contentsOf: config, encoding: .utf8) == inline)
            #expect(installer.inspectMCPRegistration(for: .cursor) == .configured)
            let skill = home.appendingPathComponent(".gemini/config/skills/minibox-2way/SKILL.md")
            #expect(try String(contentsOf: skill, encoding: .utf8) == Installer.canonicalSkillMarkdown(serverPort: 5099))
            try fm.removeItem(at: config)
            let cursor = home.appendingPathComponent(".cursor/mcp.json")
            try fm.removeItem(at: cursor)
            try fm.createSymbolicLink(at: cursor, withDestinationURL: config)
            let retry = installer.installAndConfigureAllDetected(requiresToken: false)
            #expect(retry.skillsInstalled == 0 && retry.mcpConfigured == 1)
            #expect(retry.failures.count == 1 && retry.failures.first?.contains("Cursor") == true)
            #expect(installer.inspectMCPRegistration(for: .codex) == .configured)
            #expect(installer.inspectMCPRegistration(for: .cursor) == .symlinkRefused)
        }
    }

    // Run the actual skill examples off the server's main actor, without the user's shell or curl settings.
    @MainActor private func runCurl(_ command: String, in dir: URL) async throws -> [String: Any] {
        let task = Task.detached { () throws -> Data in
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/bin/sh")
            process.environment = ["PATH": "/usr/bin:/bin", "HOME": dir.path]
            process.arguments = ["-c", command.replacingOccurrences(of: "curl ", with: "curl -q --max-time 25 ")]
            let output = Pipe()
            process.standardOutput = output
            try process.run()
            let data = output.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            guard process.terminationStatus == 0 else { throw URLError(.badServerResponse) }
            return data
        }
        let data = try await task.value
        let object = try JSONSerialization.jsonObject(with: data)
        return try #require(object as? [String: Any])
    }

    @Test @MainActor func endToEndHTTPFallback2WayFlowMatchesSkillContract() async throws {
        typealias JSON = [String: Any]
        let suite = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(suite)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer {
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: dir)
        }
        let broker = TickerResponseBroker()
        let board = TickerStore(storageURL: dir.appendingPathComponent("board.json"), feedsStorageURL: dir.appendingPathComponent("feeds.json"))
        let handler = TickerMCPHandler(
            store: board, config: TickerConfigStore(defaults: defaults), broker: broker,
            templateStore: TickerTemplateStore(storageURL: dir.appendingPathComponent("templates.json")),
            principalStore: TickerPrincipalStore(defaults: defaults, secretStore: TickerInMemoryPrincipalSecretStore(), responseBroker: broker))
        // The server reports the requested port even for port zero. Only use a successfully bound listener.
        let server = TickerMCPServer(handler: handler)
        defer { server.stop() }
        for _ in 0..<3 {
            server.start(port: Int.random(in: 49152...65535), allowExternalBind: false)
            for _ in 0..<200 where server.status == .starting { try await Task.sleep(for: .milliseconds(10)) }
            if server.status.isRunning { break }
        }
        guard case .running(let port, false) = server.status else {
            Issue.record("Listener unavailable · \(server.status.summaryText)")
            return
        }
        let skill = Installer.canonicalSkillMarkdown(serverPort: port)
        for tool in ["ticker_ask", "ticker_post_interactive", "ticker_get_response", "ticker_inbox", "ticker_update"] {
            #expect(skill.contains(tool))
        }
        let commands = skill.components(separatedBy: "\n").filter { $0.hasPrefix("curl ") }
        try #require(commands.count == 5)
        #expect(commands[0].contains("http://127.0.0.1:\(port)/api/interactions"))
        #expect(commands[1].contains("/api/interactions/<interaction_id>?wait_ms=25000"))

        let created = try await runCurl(commands[0], in: dir)
        let id = try #require(created["interaction_id"] as? String)
        let item = try #require(created["item_id"] as? String)
        let note = "Só em staging, por favor."
        guard case .committed(let answer) = broker.commitResponse(
            interactionID: id, actionID: "approve", inputText: note, store: board
        ) else { Issue.record("Approval was not committed"); return }
        let poll = try await runCurl(commands[1].replacingOccurrences(of: "<interaction_id>", with: id)
            .replacingOccurrences(of: "wait_ms=25000", with: "wait_ms=1000"), in: dir)
        let response = try #require(poll["response"] as? JSON)
        #expect(response["action_id"] as? String == "approve")
        #expect(response["input_text"] as? String == note)
        let responseID = try #require(poll["response_id"] as? String)
        #expect(responseID == answer.id.uuidString)
        let inbox = try await runCurl(commands[2], in: dir)
        let row = try #require((inbox["responses"] as? [JSON])?.first)
        #expect(row["response_id"] as? String == responseID)
        #expect(row["action_id"] as? String == "approve")
        #expect(row["note"] as? String == note)
        for (command, phase) in zip(commands.suffix(2), ["received", "completed"]) {
            let patch = try await runCurl(command.replacingOccurrences(of: "<item_id>", with: item)
                .replacingOccurrences(of: "<response_id>", with: responseID)
                .replacingOccurrences(of: "<verified result>", with: "Simulated staging approval verified"), in: dir)
            let state = (patch["item"] as? JSON)?["interaction"] as? JSON
            let receipt = try #require(state?["agent_receipt"] as? JSON)
            #expect(receipt["declared_by_agent"] as? Bool == true)
            #expect(receipt["phase"] as? String == phase)
        }
        let drained = try await runCurl(commands[2], in: dir)
        #expect(drained["count"] as? Int == 0)
    }

    @Test func codexTableAndPort() throws {
        try withHome { _, installer in
            #expect(installer.inspectMCPRegistration(for: .codex) == .notConfigured)
            let file = try installer.configureMCPClient(for: .codex, requiresToken: false)
            #expect(installer.inspectMCPRegistration(for: .codex) == .configured)
            let prefix = "instructions = \"\"\"\n[mcp_servers.minibox]\nurl = 'example'\n\"\"\"\n[mcp_servers.other]\nurl = \"other\"\n\n"
            let suffix = "# keep\n[[profiles.demo.entries]]\nurl = 'unchanged'"
            let original = prefix + "[mcp_servers.minibox] # MiniBox\nurl = 'old' # retain this\nenabled = true\n" + suffix
            try Data(original.utf8).write(to: file)
            #expect(installer.inspectMCPRegistration(for: .codex) == .needsPortUpdate(currentURL: "old"))
            try installer.configureMCPClient(for: .codex, requiresToken: true)
            let updated = try String(contentsOf: file, encoding: .utf8)
            #expect(updated.hasPrefix(prefix) && updated.hasSuffix(suffix))
            #expect(updated.contains("enabled = true") && updated.contains("# retain this"))
            #expect(updated.contains("bearer_token_env_var = \"MINIBOX_TOKEN\""))
            #expect(installer.inspectMCPRegistration(for: .codex) == .configured)
            try installer.configureMCPClient(for: .codex, requiresToken: true)
            #expect(try String(contentsOf: file, encoding: .utf8) == updated)
            try installer.configureMCPClient(for: .codex, requiresToken: false)
            #expect(try !String(contentsOf: file, encoding: .utf8).contains("bearer_token_env_var"))

            // Inline top-level mcp_servers table must be rejected instead of producing invalid TOML.
            let inlineTable = "mcp_servers = { github = { command = \"github-mcp-server\" } }\n"
            try Data(inlineTable.utf8).write(to: file)
            #expect(throws: Installer.InstallationError.self) {
                try installer.configureMCPClient(for: .codex, requiresToken: false)
            }
            #expect(try String(contentsOf: file, encoding: .utf8) == inlineTable)
        }
    }

    @Test func cursorMergeAndClaudeInspection() throws {
        try withHome { home, installer in
            let file = try installer.configureMCPClient(for: .cursor, requiresToken: false)
            let original = #"{"mcpServers":{"other":{"command":"keep"},"minibox":{"url":"old"}},"enabled":true}"#
            try Data(original.utf8).write(to: file)
            #expect(installer.inspectMCPRegistration(for: .cursor) == .needsPortUpdate(currentURL: "old"))
            try installer.configureMCPClient(for: .cursor, requiresToken: true)
            let data = try Data(contentsOf: file)
            let root = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
            let servers = try #require(root["mcpServers"] as? [String: [String: Any]])
            #expect(root["enabled"] as? Bool == true)
            #expect(servers["other"]?["command"] as? String == "keep")
            #expect((servers["minibox"]?["headers"] as? [String: String])?["Authorization"] == "Bearer ${env:MINIBOX_TOKEN}")
            #expect(installer.inspectMCPRegistration(for: .cursor) == .configured)
            let claude = home.appendingPathComponent(".claude.json")
            try data.write(to: claude)
            #expect(installer.inspectMCPRegistration(for: .claude) == .configured)
            try Data("{".utf8).write(to: claude)
            #expect(installer.inspectMCPRegistration(for: .claude) == .notConfigured)
            try Data("{".utf8).write(to: file)
            #expect(throws: (any Error).self) { try installer.configureMCPClient(for: .cursor, requiresToken: false) }
            #expect(try Data(contentsOf: file) == Data("{".utf8))
        }
    }

    @Test func refusesLinkedDirectoriesAndFiles() throws {
        try withHome { home, installer in
            let outside = home.appendingPathComponent("outside")
            try fm.createDirectory(at: outside, withIntermediateDirectories: false)
            for target in [MiniBoxAgentTarget.codex, .cursor] {
                let path = try #require(target.mcpConfigPath)
                let file = home.appendingPathComponent(path)
                let parent = file.deletingLastPathComponent()
                func refuses() {
                    #expect(installer.inspectMCPRegistration(for: target) == .symlinkRefused)
                    #expect(throws: Installer.InstallationError.self) {
                        try installer.configureMCPClient(for: target, requiresToken: true)
                    }
                }
                try fm.createSymbolicLink(at: parent, withDestinationURL: outside)
                refuses()
                try fm.removeItem(at: parent)
                try fm.createDirectory(at: parent, withIntermediateDirectories: false)
                try fm.createSymbolicLink(at: file, withDestinationURL: outside.appendingPathComponent("missing"))
                refuses()
            }
            #expect(try fm.contentsOfDirectory(atPath: outside.path).isEmpty)
        }
    }

    @Test func instructionPacksAndPairing() throws {
        let base = "http://127.0.0.1:5099"
        let snapshot = TickerInstructionPackSnapshot(
            instructions: .init(), mcpEndpointURL: base + "/mcp", restEndpointURL: base + "/api/items",
            instructionsEndpointURL: base + "/api/v1/instructions", requireAuthToken: true, authToken: "test-secret")
        let universal = TickerInstructionPackBuilder.universalSystemPrompt(snapshot: snapshot)
        let curl = TickerInstructionPackBuilder.curlUrgentExample(snapshot: snapshot)
        let json = TickerInstructionPackBuilder.mcpConfigJSON(snapshot: snapshot)
        #expect(universal.hasPrefix(Installer.canonicalSkillMarkdown(serverPort: 5099)))
        #expect(curl.contains("/api/v1/verify-2way") && curl.contains("MINIBOX_TOKEN"))
        #expect(json.contains("${env:MINIBOX_TOKEN}"))
        _ = try JSONSerialization.jsonObject(with: Data(json.utf8))
        for pack in [TickerInstructionPackBuilder.claudeMarkdownSnippet(snapshot: snapshot), universal, curl, json] {
            #expect(pack.contains(base) && pack.contains("full_content"))
            #expect(pack.contains("ticker_inbox") || pack.contains("/api/inbox"))
            #expect(!pack.contains(snapshot.authToken))
        }
        let guide = Installer.remoteTailscalePairingGuide(tailscaleHost: "mac.tail.ts.net", serverPort: 5099)
        #expect(guide.contains("https://mac.tail.ts.net/mcp") && guide.contains("MINIBOX_TOKEN"))
        #expect(!guide.contains(base + "/mcp"))
    }

    @Test func cliUsageAndSyntax() throws {
        let script = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("scripts/minibox-cli.sh")
        #expect(fm.isExecutableFile(atPath: script.path))
        for args in [["-n", script.path], [script.path, "--help"]] {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/bin/bash")
            process.arguments = args
            process.standardOutput = FileHandle.nullDevice
            try process.run()
            process.waitUntilExit()
            #expect(process.terminationStatus == 0)
        }
    }
}
