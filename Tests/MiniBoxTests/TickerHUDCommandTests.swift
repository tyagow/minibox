import Foundation
import MiniBoxCore
import Testing
@testable import TickerTool

@Suite("Ticker window commands") @MainActor
struct TickerHUDCommandTests {
    @MainActor
    private final class Env {
        let suiteName: String
        let defaults: UserDefaults
        let tempDir: URL
        let config: TickerConfigStore
        let urgencyStore: TickerUrgencyStore
        let principalStore: TickerPrincipalStore
        private(set) var presented: [TickerHUDPresentation] = []
        private(set) var handler: TickerMCPHandler!

        init() throws {
            suiteName = "minibox.tests.hud-command.\(UUID().uuidString)"
            defaults = try #require(UserDefaults(suiteName: suiteName))
            tempDir = FileManager.default.temporaryDirectory.appendingPathComponent(suiteName, isDirectory: true)
            try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
            let store = TickerStore(storageURL: tempDir.appendingPathComponent("board.json"),
                                    feedsStorageURL: tempDir.appendingPathComponent("feeds.json"))
            config = TickerConfigStore(defaults: defaults)
            urgencyStore = TickerUrgencyStore(defaults: defaults)
            principalStore = TickerPrincipalStore(defaults: defaults)
            handler = TickerMCPHandler(
                store: store, config: config,
                templateStore: TickerTemplateStore(storageURL: tempDir.appendingPathComponent("templates.json")),
                principalStore: principalStore, urgencyStore: urgencyStore,
                onHUDCommand: { [weak self] command in
                    guard let self else { return }
                    command.applyPreferences(config: config, urgency: urgencyStore)
                    if let presentation = command.presentation { presented.append(presentation) }
                },
                hudPresentation: { [weak self] in self?.presented.last ?? .bar }
            )
        }

        func cleanup() {
            defaults.removePersistentDomain(forName: suiteName)
            try? FileManager.default.removeItem(at: tempDir)
        }
    }

    @Test("Complete PT-BR and English commands are understood offline")
    func exactCommands() throws {
        func parse(_ text: String) -> TickerHUDCommand? { .parse(text, currentScale: 1) }
        #expect(parse("Abre o inbox.")?.presentation == .list)
        #expect(parse("modo split")?.presentation == .columns)
        #expect(parse("pílula")?.presentation == .bar && parse("strip")?.presentation == .bar)
        #expect(parse("esconde o ticker")?.isVisible == false && parse("show ticker")?.isVisible == true)
        #expect(parse("ativar DND")?.dndEnabled == true && parse("unmute all")?.dndEnabled == false)
        #expect(parse("só urgentes")?.focusFilter == .breakingAndPinned)
        #expect(parse("mostra tudo")?.focusFilter == .all)
        #expect(parse("silencia o canal #news")?.muteChannels == ["news"])
        #expect(parse("unmute #news")?.unmuteChannels == ["news"])
    }

    @Test("A question or a longer sentence is never a command")
    func questionsGoToPrism() {
        for text in ["por que o inbox abriu?", "mostra o ticker de ontem", "silencia tudo que for do CI", "o que é DND?",
                     "muta news", "fonte da notícia", "fonte NaN%", ""] {
            #expect(TickerHUDCommand.parse(text, currentScale: 1) == nil, "\(text)")
        }
    }

    @Test("Text size commands stay inside the supported range")
    func sizing() {
        func parse(_ text: String, _ scale: Double = 1) -> TickerHUDCommand? { .parse(text, currentScale: scale) }
        #expect(parse("fonte 150%")?.readingScale == 1.5)
        #expect(parse("font size 230 percent")?.readingScale == 2)
        #expect(parse("diminui a fonte", 0.8)?.readingScale == 0.75)
        #expect(parse("aumenta a fonte", 1.95)?.readingScale == 2)
        #expect(parse("modo compacto")?.density == .compact && parse("mais espaçoso")?.density == .spacious)
        #expect(parse("tudo maior")?.readingScale == 1.2 && parse("tudo maior")?.density == .spacious)
        #expect(parse("tamanho normal", 1.85)?.readingScale == 1)
    }

    @Test("Agent arguments accept the old mode names and report each argument without effect")
    func agentArguments() {
        let (command, rejected) = TickerHUDCommand.parse(arguments: [
            "view_mode": "inbox_stack", "density": "slim", "focus_filter": "urgent", "reading_scale": 1e300,
            "mute_channels": ["#News", " "], "opacity": 0.5, "preset": "calm_focus", "dnd_enabled": "yes"
        ], currentScale: 1)
        #expect(command.presentation == .list && command.density == .compact)
        #expect(command.focusFilter == .breakingAndPinned && command.readingScale == 2)
        #expect(command.muteChannels == ["news"] && command.dndEnabled == nil)
        #expect(rejected == ["dnd_enabled", "opacity", "preset"])
        let instruction = TickerHUDCommand.parse(arguments: ["instruction": "abre o inbox"], currentScale: 1)
        #expect(instruction.command.presentation == .list && instruction.rejected.isEmpty)
        #expect(!TickerHUDCommand.parse(arguments: ["instruction": "faça algo"], currentScale: 1).command.hasChanges)
    }

    @Test("MCP ticker_set_hud_layout changes the window state and preferences, persists them and respects auth")
    func mcpSetHUDLayoutAndAuth() async throws {
        let env = try Env()
        defer { env.cleanup() }

        let definition = try #require(env.handler.allToolDefinitions().first { ($0["name"] as? String) == "ticker_set_hud_layout" })
        let schema = try #require((definition["inputSchema"] as? [String: Any])?["properties"] as? [String: Any])
        #expect((schema["view_mode"] as? [String: Any])?["enum"] as? [String] == TickerHUDPresentation.allCases.map(\.rawValue))

        // 1. Loopback call; unsupported arguments are named in the response.
        let firstBody = try JSONSerialization.data(withJSONObject: [
            "jsonrpc": "2.0",
            "id": 1,
            "method": "tools/call",
            "params": [
                "name": "ticker_set_hud_layout",
                "arguments": [
                    "view_mode": "calm_pill", "dnd_enabled": true, "reading_scale": 1.2,
                    "auto_promote_interactive_to_inbox": false, "upsert_widgets": [["title": "Deploys"]]
                ] as [String: Any]
            ] as [String: Any]
        ])
        let firstResp = await env.handler.handleAsync(
            TickerHTTPRequest(method: "POST", path: "/mcp", body: firstBody, isLoopback: true)
        )
        #expect(firstResp.statusCode == 200)
        #expect(String(decoding: firstResp.body, as: UTF8.self).contains("upsert_widgets"))
        #expect(env.presented == [.bar])
        #expect(env.urgencyStore.dndEnabled && env.config.readingScale == 1.2)
        #expect(!TickerConfigStore(defaults: env.defaults).autoPromoteInteractiveToInbox)

        // 2. Enable auth and verify unauthenticated remote call is rejected (401)
        env.config.requireAuthToken = true
        let tickerOnly = env.principalStore.createPrincipal(
            name: "Claude Remote",
            scope: .tickerOnly
        )

        let switchBody = try JSONSerialization.data(withJSONObject: [
            "jsonrpc": "2.0",
            "id": 2,
            "method": "tools/call",
            "params": [
                "name": "ticker_set_hud_layout",
                "arguments": [
                    "view_mode": "inbox",
                    "dnd_enabled": false,
                    "auto_promote_interactive_to_inbox": true
                ]
            ]
        ])

        let unauthResp = await env.handler.handleAsync(
            TickerHTTPRequest(method: "POST", path: "/mcp", body: switchBody, isLoopback: false)
        )
        #expect(unauthResp.statusCode == 401)
        #expect(env.presented.last == .bar) // unchanged!

        // 3. Remote .tickerOnly principal is FORBIDDEN from mutating global HUD settings
        let tickerOnlyResp = await env.handler.handleAsync(
            TickerHTTPRequest(
                method: "POST",
                path: "/mcp",
                headers: ["Authorization": "Bearer \(tickerOnly.rawToken)"],
                body: switchBody,
                isLoopback: false
            )
        )
        #expect(tickerOnlyResp.statusCode == 200)
        let tickerOnlyJSON = try #require(JSONSerialization.jsonObject(with: tickerOnlyResp.body) as? [String: Any])
        let tickerOnlyResult = try #require(tickerOnlyJSON["result"] as? [String: Any])
        #expect(tickerOnlyResult["isError"] as? Bool == true)
        #expect(env.presented.last == .bar) // unchanged!

        // 3b. Authenticated .fullSuite principal is allowed to call ticker_set_hud_layout
        let fullSuite = env.principalStore.createPrincipal(name: "Full Suite Director", scope: .fullSuite)
        let authResp = await env.handler.handleAsync(
            TickerHTTPRequest(
                method: "POST",
                path: "/mcp",
                headers: ["Authorization": "Bearer \(fullSuite.rawToken)"],
                body: switchBody,
                isLoopback: false
            )
        )
        #expect(authResp.statusCode == 200)
        #expect(env.presented.last == .list)
        #expect(env.urgencyStore.dndEnabled == false)
        #expect(env.config.autoPromoteInteractiveToInbox == true)
    }

    @Test("The voice controller keeps its language and never opens the microphone in tests")
    func voiceGuard() throws {
        let env = try Env()
        defer { env.cleanup() }
        let voice = TickerVoiceInputController(defaults: env.defaults)
        #expect(voice.language == .ptBR)
        voice.toggleLanguage()
        #expect(TickerVoiceInputController(defaults: env.defaults).language == .enUS)
        voice.startListening()
        #expect(!voice.state.isListening && voice.state.errorMessage != nil)
    }

    @Test("Values forced by a removed app profile are restored one time")
    func retiredProfileOverrides() throws {
        let env = try Env()
        defer { env.cleanup() }
        let key = "minibox.ticker.appContextBaseline"
        env.urgencyStore.dndEnabled = true
        env.config.isHUDVisible = false
        env.defaults.set(Data(#"{"dndEnabled":false,"lastAppliedDND":true,"isHUDVisible":true,"lastAppliedHUDVisible":false}"#.utf8), forKey: key)
        TickerMiniApp.restoreRetiredProfileOverrides(config: env.config, urgency: env.urgencyStore, defaults: env.defaults)
        #expect(!env.urgencyStore.dndEnabled && env.config.isHUDVisible)
        #expect(env.defaults.data(forKey: key) == nil)
        env.urgencyStore.dndEnabled = true
        TickerMiniApp.restoreRetiredProfileOverrides(config: env.config, urgency: env.urgencyStore, defaults: env.defaults)
        #expect(env.urgencyStore.dndEnabled)
    }
}
