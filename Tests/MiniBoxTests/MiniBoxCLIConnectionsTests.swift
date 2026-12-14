import Foundation
@testable import MiniBoxCore
import Testing

struct MiniBoxCLIConnectionsTests {
    private func script(_ file: URL, _ source: String) throws {
        try ("#!/bin/sh\n" + source).write(to: file, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: file.path)
    }

    @Test func statusLoginRoutingAndStream() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: dir) }
        try script(dir.appendingPathComponent("claude"), #"""
        case "$1" in
          --version) echo '2.1.3 (Claude Code)' ;;
          auth)
            if test -f "$0.ready"; then echo '{"loggedIn":true}'; else echo '{"loggedIn":false}'; exit 1; fi ;;
          -p)
            cat >/dev/null
            echo '{"type":"stream_event","event":{"delta":{"type":"text_delta","text":"olá"}}}'
            echo '{"type":"result","result":"olá!"}' ;;
        esac
        """#)
        try script(dir.appendingPathComponent("codex"), #"""
        if test "$1" = "--version"; then echo "codex-cli 1.2.3"; else echo "Logged in using ChatGPT" >&2; fi
        """#)
        #expect(await MiniBoxCLI.codex.probe(path: dir.path).state == .connected)
        #expect(await MiniBoxCLI.cursor.probe(path: dir.path).state == .missing)
        let profile = MiniBoxAIProfile(backend: .anthropic, apiKey: "fixture")
        #expect(await MiniBoxCLI.preferred(profile, path: dir.path) == profile)
        try Data().write(to: dir.appendingPathComponent("claude.ready"))
        let status = try await MiniBoxCLI.claude.waitForLogin(path: dir.path, attempts: 1)
        #expect(status.state == .connected && status.version == "2.1.3")
        let routed = await MiniBoxCLI.preferred(profile, path: dir.path)
        #expect(routed.backend == .claudeCLI && routed.apiKey.isEmpty)
        let (stream, sink) = AsyncStream<String>.makeStream()
        let (answer, _) = try await MiniBoxCLI.complete(routed, system: "", prompt: "Oi", path: dir.path,
                                                      onPartial: { sink.yield($0) })
        sink.finish()
        var parts: [String] = []
        for await partial in stream { parts.append(partial) }
        #expect(parts == ["olá", "olá!"] && answer == "olá!")
        let task = Task { try await CLIProcess("/bin/sleep").run(["5"], timeout: 10) }
        try await Task.sleep(for: .milliseconds(80))
        task.cancel()
        await #expect(throws: CancellationError.self) { _ = try await task.value }
        await #expect(throws: URLError(.timedOut)) {
            _ = try await CLIProcess("/bin/sleep").run(["5"], timeout: 1)
        }
    }

    @Test func piAsksItsOwnDefaultProviderFirst() {
        let local = Data(#"{"defaultProvider":"splash","defaultModel":"qwen"}"#.utf8)
        #expect(MiniBoxCLI.piProviders(settings: local) == ["splash", "openai-codex", "anthropic", "google-gemini-cli", "github-copilot"])
        let cloud = Data(#"{"defaultProvider":"anthropic"}"#.utf8)
        #expect(MiniBoxCLI.piProviders(settings: cloud) == ["anthropic", "openai-codex", "google-gemini-cli", "github-copilot"])
        #expect(MiniBoxCLI.piProviders(settings: nil).first == "openai-codex")
        #expect(MiniBoxCLI.piProviders(settings: Data(#"{"defaultProvider":"x; rm -rf"}"#.utf8)).first == "openai-codex")
    }

    @Test func antigravityEdit() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = MiniBoxImageProviderStore(secretStorage: InMemoryMiniBoxImageSecretStorage(), antigravitySearchPath: dir.path)
        let engine = MiniBoxImageGenerationEngine(store: store, antigravityBrain: dir)
        let model = try #require(MiniBoxImageModel.models(for: .antigravity).first)
        let png = try #require(Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII="))
        let request = MiniBoxImageEditRequest(prompt: "Uma lua", model: model, aspectRatio: .landscape16x9, sourceImageData: png)
        #expect(!store.isConfigured(.antigravity))
        try script(dir.appendingPathComponent("agy"), #"""
        set -e
        root=$(dirname "$0")
        test -f reference-0.png
        case "$2" in *generate_image*"horizontal landscape 16:9"*reference-0.png*"Uma lua"*) ;; *) exit 1;; esac
        echo '{"event":"init","conversation_id":"main","init":{"tools":["generate_image"]}}'
        echo '{"event":"step_update","step_update":{"state":"ACTIVE","subagent_info":{"subagents":[{"type_name":"image-generator","conversation_id":"child"}]}}}'
        mkdir -p "$root/main" "$root/child"
        test -f "$root/child/new.png" || cp reference-0.png "$root/child/new.png"
        echo '{"event":"step_update","step_update":{"state":"ERROR","tool_name":"run_command"}}'
        echo '{"event":"result","result":{"status":"SUCCESS","denied_actions":[{"action":"command"}]}}'
        """#)
        #expect(store.isConfigured(.antigravity) && store.resolveCredentials(for: .antigravity) == nil)
        let (events, sink) = AsyncStream<MiniBoxImageProgress.Phase>.makeStream()
        let result = try await engine.generateOrEdit(request) { sink.yield($0.phase) }
        sink.finish()
        var phases: [MiniBoxImageProgress.Phase] = []
        for await phase in events { phases.append(phase) }
        #expect(phases == [.submitting, .queued, .rendering, .downloading, .completed])
        #expect(result.imageData == png && result.mimeType == "image/png" && result.provider == .antigravity)

        // A second success with no new file must never return the previous edit.
        do {
            _ = try await engine.generateOrEdit(request)
            Issue.record("Reused an old image")
        } catch MiniBoxImageGenerationError.noImageReturned { }
    }

    @Test func externalServer() async throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: file) }
        try script(file, #"""
        IFS= read -r init
        echo '{"jsonrpc":"2.0","id":1,"result":{"capabilities":{}}}'
        IFS= read -r ready
        IFS= read -r request
        case "$request" in
        *list*) echo '{"jsonrpc":"2.0","id":2,"result":{"tools":[{"name":"generate_image","inputSchema":{"type":"object"}}]}}' ;;
        *generate_image*) echo '{"jsonrpc":"2.0","id":2,"result":{"content":[{"type":"text","text":"https://example.org/image.png"}]}}' ;;
        esac
        """#)
        let client = MiniBoxMCPClient(.init(file.path))
        let list = try await client.tools()
        let tool = try #require(list.first)
        #expect(tool.id == "generate_image" && tool.schema.contains("object"))
        let data = try await client.call(tool, arguments: "{}")
        #expect(try MiniBoxImageGenerationEngine.mcpImage(data).url?.lastPathComponent == "image.png")
    }
}
