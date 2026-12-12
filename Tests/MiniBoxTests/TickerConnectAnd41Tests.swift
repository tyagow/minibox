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
