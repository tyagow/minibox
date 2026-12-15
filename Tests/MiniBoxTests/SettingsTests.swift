import AppKit
import Foundation
import SwiftUI
import Testing
@testable import MiniBoxApp
@testable import MiniBoxCatalog
@testable import MiniBoxCore
@testable import PrismTool
@testable import SnapShotTool
@testable import TickerTool

private final class MemoryTokens: TickerTokenStoring {
    func token(forStreamID id: UUID) -> String? { nil }
    func setToken(_ token: String, forStreamID id: UUID) {}
    func removeToken(forStreamID id: UUID) {}
}

/// Settings over invented stores. Nothing here reads or writes the preferences, the agents or the network of this Mac.
@MainActor
final class SettingsDesk {
    /// The repo's scripts/, standing in for MiniBox.app's Resources.
    static let scripts = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("scripts")
    let defaults: UserDefaults
    let home: URL
    let navigation: SettingsNavigationModel
    var context: SettingsContext { navigation.context }
    private let suite = "minibox.test.settings.\(UUID())"

    init(denied: Set<SystemPermission> = [], taken: Set<String> = [],
         answers: @escaping AIJobs.Ask = { _ in }, run: @escaping AgentConnections.Run = { _, _ in "" },
         remoteAnswers: Bool = true) {
        defaults = UserDefaults(suiteName: suite)!
        // The installer refuses links, and the temporary folder of macOS is behind one.
        let temporary = realpath(FileManager.default.temporaryDirectory.path, nil)!
        home = URL(fileURLWithPath: String(cString: temporary)).appendingPathComponent(suite)
        free(temporary)
        try? FileManager.default.createDirectory(at: home.appendingPathComponent("Imagens/Capturas"), withIntermediateDirectories: true)
        let registry = MiniAppRegistry(defaults: defaults, registerSystemHotkeys: false)
        let config = TickerConfigStore(defaults: defaults)
        let store = TickerStore(storageURL: home.appendingPathComponent("board.json"))
        registry.registerSystemShortcut(.init(id: MiniAppRegistry.openHubActionID, title: "Hub", symbolName: "circle",
                                              defaultHotkey: MiniAppRegistry.defaultOpenHubHotkey) {})
        registry.registerSystemShortcut(.init(id: MiniBoxCommandSearch.openPaletteActionID, title: "Palette", symbolName: "circle", defaultHotkey: .cmdShiftK) {})
        registry.registerSystemShortcut(.init(id: MiniBoxCenterController.openActionID, title: "Central", symbolName: "circle",
                                              defaultHotkey: MiniBoxCenterController.defaultHotkey) {})
        registry.register(SnapShotMiniApp())
        registry.register(PrismMiniApp(audioConfig: AudioBriefConfigStore(defaults: defaults)))
        registry.register(TickerMiniApp(store: store, config: config, startServerAutomatically: false))
        let center = MiniBoxCenterController(defaults: defaults) { MiniBoxCatalog.centerActions(in: registry) }
        let local = MiniBoxSplashTierState(manager: .init(processRunner: { _, _ in 0 }, readinessProber: { $0.port == 8000 }, isInstalled: { _ in true }))
        let jobs = AIJobs(config: PrismConfigStore(defaults: defaults), backup: MiniBoxAIFallbackStore(defaults: defaults),
                          vault: MiniBoxAIKeyVault(defaults: defaults), local: local, environment: [:],
                          isInstalled: { $0 == "codex" }, ask: answers, probe: { _ in remoteAnswers ? "org/Qwen3.8-Flash-GGUF" : nil })
        navigation = .init(context: .init(
            registry: registry, center: center, defaults: defaults, jobs: jobs,
            agents: AgentConnections(config: config, home: home, resources: SettingsDesk.scripts, run: run, defaults: defaults),
            permissions: SystemPermissions { !denied.contains($0) },
            computers: TickerPrincipalStore(defaults: defaults),
            teamServers: TickerRemoteStreamManager(store: store, tokenStore: MemoryTokens(), storageURL: home.appendingPathComponent("streams.json")),
            urgency: TickerUrgencyStore(defaults: defaults),
            reader: TickerReader(cacheURL: home.appendingPathComponent("readings.json")),
            captures: SnapShotStorage(defaults: defaults, customFolder: home.appendingPathComponent("Imagens/Capturas")),
            scale: config.displayScale, updater: MiniBoxUpdater(defaults: defaults, currentVersion: .init(major: 5, minor: 2, patch: 0)),
            appearance: MiniBoxAppearance(defaults: defaults, reducesTransparency: false),
            loginItem: .init(isOn: { false }, set: { _ in }), shortcutWorks: { !taken.contains($0) }))
        context.undo.manager = undoManager
        context.edgeVoiceProbe = { true }
    }

    let undoManager = UndoManager()
    func saved(_ key: String) -> Any? { defaults.persistentDomain(forName: suite)?[key] }

    deinit {
        UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite)
        try? FileManager.default.removeItem(at: home)
    }

    func entry(_ id: String) throws -> SettingEntry { try #require(navigation.entries.first { $0.id == id }, "no entry \(id)") }

    func install(_ folder: String) throws {
        try FileManager.default.createDirectory(at: home.appendingPathComponent(folder), withIntermediateDirectories: true)
    }

    func press(_ title: String, in id: String) throws {
        let control = try entry(id).controls.first { if case .button(let button) = $0 { button.title == title } else { false } }
        guard case .button(let button) = control else { Issue.record("no button \(title)"); return }
        if let revert = button.perform() { context.undo.register(try entry(id).title) { _ = button.perform() } revert: { revert() } }
    }

    func flip(_ id: String) throws {
        for case .toggle(let isOn, let set) in try entry(id).controls {
            context.undo.perform(try entry(id).title) { set(!isOn) } revert: { set(isOn) }
        }
    }
}

@MainActor
@Suite("Settings: one list, one search, one reset")
struct SettingsTests {
    @Test("Every entry has its own id, a name, a sentence about now and words to find it")
    func entries() {
        let entries = SettingsDesk().navigation.entries
        #expect(Set(entries.map(\.id)).count == entries.count)
        for entry in entries {
            #expect(!entry.title.isEmpty && !entry.group.isEmpty, "\(entry.id)")
            #expect(!entry.state.text.isEmpty, "\(entry.id) has no state")
            #expect(entry.words.split(separator: " ").count >= 2, "\(entry.id) has no words")
        }
        #expect(Set(entries.map(\.pane)) == Set(SettingsPane.allCases))
    }

    @Test("The interface has no word of the code")
    func plainWords() {
        let banned = ["ticker", "prism", "hud", "mcp", "routing", "harness", "endpoint", "token", "L1", "L2"]
        for entry in SettingsDesk().navigation.entries {
            let shown = "\(entry.title) \(entry.group) \(entry.state.text)".split { !$0.isLetter && !$0.isNumber }.map(String.init)
            for word in banned { #expect(!shown.contains { $0.caseInsensitiveCompare(word) == .orderedSame }, "\(entry.id): \(word)") }
        }
    }

    @Test("Old names find the new place, with and without accents", arguments: [
        ("cli claude", "ai-cli-claude"), ("mcp higgsfield", "ai-mcp"), ("splash", "ai-local"), ("mcp porta", "server-port"), ("hud", "radar-appear"), ("token", "server-password"), ("harness", "ai-command"),
        ("rss", "radar-follow"), ("PERMISSAO microfone", "permission-microphone"), ("permissões", "permission-screen"), ("memoria", "chat-memory"),
        ("nao perturbe", "radar-quiet"), ("changelog", "version"), ("fallback", "ai-backup"), ("tailscale", "agents-pair"), ("bolinha", "center-dot")
    ])
    func search(query: String, id: String) {
        let found = SettingsDesk().navigation.results(query).map(\.id)
        #expect(found.contains(id), "\(query) found \(found)")
    }

    @Test func searchWithoutAnswer() {
        let desk = SettingsDesk()
        #expect(desk.navigation.results("xyzzy").isEmpty)
        #expect(desk.navigation.results("   ").isEmpty)
    }

    @Test("Problems are counted, and Resolver visits each one and starts again")
    func problems() async throws {
        let desk = SettingsDesk(denied: [.microphone], taken: [SnapShotMiniApp.pasteLastActionID])
        desk.context.jobs.config.routing.visual = .init(backend: .openRouter)
        let problems = desk.navigation.entries.filter(\.isProblem).map(\.id)
        #expect(problems == ["ai-diagrams", "shortcut-\(SnapShotMiniApp.pasteLastActionID)", "permission-microphone"])
        #expect(desk.navigation.problemCount == 3)
        // Each problem brings its own way out.
        for id in problems {
            let fixes = try desk.entry(id).controls.filter { if case .button(let button) = $0 { button.style == .fix } else { false } }
            #expect(fixes.count == 1, "\(id)")
        }
        for id in problems + problems.prefix(1) {
            desk.navigation.openNextProblem()
            #expect(desk.navigation.target == id)
        }
        try desk.press("Usar a da conversa", in: "ai-diagrams")
        #expect(desk.navigation.problemCount == 2)
    }

    @Test("A change is saved at once. ⌘Z and Desfazer both go back")
    func undo() throws {
        let desk = SettingsDesk()
        try desk.flip("radar-quiet")
        #expect(desk.context.urgency.dndEnabled)
        #expect(desk.context.undo.offered?.title == "Silêncio")
        desk.context.undo.undoOffered()
        #expect(!desk.context.urgency.dndEnabled && desk.context.undo.offered == nil)
        desk.undoManager.undo()
        #expect(!desk.context.urgency.dndEnabled, "the same change goes back one time only")

        try desk.flip("radar-quiet")
        desk.undoManager.undo()
        #expect(!desk.context.urgency.dndEnabled)
        desk.undoManager.redo()
        #expect(desk.context.urgency.dndEnabled)
    }

    @Test func undoOfferLeavesByItself() async throws {
        let undo = SettingsUndo(offerTime: .milliseconds(30))
        undo.perform("x") {} revert: {}
        #expect(undo.offered != nil)
        await undo.waitForOfferExpiry()
        #expect(undo.offered == nil)
    }

    @Test("The reset goes back with one undo and keeps keys and notes")
    func reset() throws {
        let desk = SettingsDesk(), context = desk.context
        context.jobs.vault.setSavedKey("invented-key-for-a-test", for: .gemini)
        context.ticker.agentInstructions.customNotes = "Fale português"
        context.urgency.dndEnabled = true
        context.scale.set(readingScale: 1.25)
        context.voice.speedPreset = .fast
        context.registry.setEnabled(false, for: "snapshot")
        context.registry.setHotkey(nil, for: "prism")
        context.setChannel("testes", "never")
        context.resetAll()
        #expect(!context.urgency.dndEnabled && context.scale.preference.readingScale == 1 && context.voice.speedPreset == .normal)
        #expect(context.registry.isEnabled("snapshot") && context.registry.clearedHotkeyIDs.isEmpty && context.ticker.mutedChannels.isEmpty)
        #expect(context.jobs.vault.savedKey(for: .gemini) == "invented-key-for-a-test")
        #expect(context.ticker.agentInstructions.customNotes == "Fale português")
        context.undo.undoOffered()
        #expect(context.urgency.dndEnabled && context.scale.preference.readingScale == 1.25 && context.voice.speedPreset == .fast)
        #expect(!context.registry.isEnabled("snapshot") && context.registry.clearedHotkeyIDs == ["prism"])
        #expect(context.ticker.mutedChannels == ["testes"])
    }

    @Test("Old values leave one time only")
    func migration() throws {
        let desk = SettingsDesk(), defaults = desk.defaults
        defaults.set("serif", forKey: "minibox.ticker.fontStyle")
        defaults.set(false, forKey: "minibox.snapshot.autoSaveEnabled")
        defaults.set("invented-voice-key", forKey: "minibox.audiobrief.openAIAPIKey")
        var rule = try #require(TickerUrgencyStore.defaultRules.first { $0.matchValue == "approval" })
        rule.sound = .submarine
        defaults.set(try JSONEncoder().encode([rule]), forKey: TickerUrgencyStore.rulesKey)

        SettingsMigration.run(defaults)
        // Defaults that an app registers are visible in every suite, so this reads only what is saved.
        let saved = defaults.dictionaryRepresentation().keys.filter { desk.saved($0) != nil }
        #expect(Set(saved).isDisjoint(with: SettingsMigration.retired))
        #expect(defaults.string(forKey: MiniBoxAIKeyProvider.openAI.storageKey) == "invented-voice-key")
        #expect(TickerUrgencyStore(defaults: defaults).needsYouSound == .submarine)

        defaults.set("mono", forKey: "minibox.ticker.fontStyle")
        SettingsMigration.run(defaults)
        #expect(defaults.string(forKey: "minibox.ticker.fontStyle") == "mono")
    }

    @Test func migrationKeepsTheKeyThatIsAlreadyThere() {
        let desk = SettingsDesk()
        desk.defaults.set("kept", forKey: MiniBoxAIKeyProvider.openAI.storageKey)
        desk.defaults.set("old", forKey: "minibox.audiobrief.openAIAPIKey")
        SettingsMigration.run(desk.defaults)
        #expect(desk.defaults.string(forKey: MiniBoxAIKeyProvider.openAI.storageKey) == "kept")
    }

    // MARK: AI

    @Test("The conversation takes its followers along, and only long work thinks for long")
    func picksAI() {
        let jobs = SettingsDesk().context.jobs
        let remote = MiniBoxAIProfile(backend: .openAICompatible, model: "org/Qwen3.8-Flash-GGUF", endpointURL: "http://100.64.0.12:8000/v1")
        jobs.config.routing = .init(summary: remote, visual: remote, agent: remote, audioBrief: .init(backend: .gemini))
        jobs.pick(.init(backend: .anthropic), for: .talk)
        #expect(jobs.profile(.talk).backend == .anthropic && jobs.profile(.diagrams).backend == .anthropic)
        #expect(jobs.profile(.speech).backend == .gemini && jobs.profile(.long).backend == .openAICompatible)
        jobs.pick(.init(backend: .codexCLI), for: .long)
        #expect(jobs.profile(.long).effort == .medium && jobs.profile(.talk).effort == .low)
        #expect(jobs.remote?.resolvedEndpointURL == remote.resolvedEndpointURL, "the other Mac stays in the list")
        #expect(AIJobs.name(remote) == "Qwen3.8 Flash")
        #expect(AIJobs.modelName("gemini-2.5-flash") == "Gemini 2.5 Flash")
        #expect(AIJobs.modelName("claude-sonnet-4-6") == "Claude Sonnet 4.6")
        #expect(AIJobs.modelName("gpt-5.2-mini") == "GPT 5.2 Mini")
    }

    @Test func testsEachAIOnce() async {
        let desk = SettingsDesk(answers: { if $0.backend == .codexCLI { throw URLError(.timedOut) } })
        let jobs = desk.context.jobs
        jobs.pick(.init(backend: .splashLocal), for: .talk)
        jobs.pick(.init(backend: .codexCLI), for: .long)
        await jobs.testAll()
        #expect(jobs.obstacle(jobs.profile(.long)) == "não respondeu ao teste")
        #expect(jobs.obstacle(jobs.profile(.talk)) == nil && !jobs.isTesting)
    }

    @Test func onlyPrivateAddresses() async {
        let jobs = SettingsDesk().context.jobs
        #expect(await jobs.useRemote("https://example.com") != nil)
        #expect(await jobs.useRemote("100.64.0.12:8000") == nil)
        #expect(jobs.profile(.talk).resolvedEndpointURL == "http://100.64.0.12:8000/v1")
        #expect(await SettingsDesk(remoteAnswers: false).context.jobs.useRemote("100.64.0.12:8000") != nil)
    }

    @Test("The key goes in a header, never in the address", arguments: MiniBoxAIKeyProvider.allCases)
    func keyCheck(account: MiniBoxAIKeyProvider) throws {
        let request = try #require(KeyCheck.request(account, key: "invented-key"))
        #expect(request.url?.scheme == "https" && request.url?.absoluteString.contains("invented-key") == false)
        #expect(request.allHTTPHeaderFields?.values.contains { $0.contains("invented-key") } == true)
    }

    // MARK: Agents

    @Test func agentLinks() {
        typealias A = AgentConnections
        #expect(A.link(isHere: true, skill: .installedCurrent, server: .configured) == .connected)
        #expect(A.link(isHere: true, skill: .installedCurrent, server: .unsupported) == .connected)
        #expect(A.link(isHere: true, skill: .installedCurrent, server: .needsPortUpdate(currentURL: "x")) == .outdated)
        #expect(A.link(isHere: true, skill: .needsUpdate, server: .configured) == .outdated)
        #expect(A.link(isHere: true, skill: .notInstalled, server: .notConfigured) == .available)
        #expect(A.link(isHere: false, skill: .notInstalled, server: .notConfigured) == .missing)
        guard case .blocked = A.link(isHere: true, skill: .unmanagedConflict, server: .configured) else {
            Issue.record("a file of the user must block"); return
        }
    }

    @Test("One click connects Codex, and Desligar takes it away")
    func connectsCodex() async throws {
        let desk = SettingsDesk(), agents = desk.context.agents
        try desk.install(".codex")
        agents.refresh()
        #expect(agents.links[.codex] == .available)
        await agents.connect(.codex)
        #expect(agents.links[.codex] == .connected && agents.failure == nil)
        desk.context.ticker.mcpPort = 4999
        agents.refresh()
        #expect(agents.links[.codex] == .outdated, "a new port needs a new connection")
        await agents.disconnect(.codex)
        #expect(agents.links[.codex] == .available)
    }

    @Test("Claude Code gets its command as separate words, and the password stays a variable")
    func connectsClaude() async throws {
        actor Log { var calls: [[String]] = []; func add(_ call: [String]) { calls.append(call) } }
        let log = Log()
        let desk = SettingsDesk(run: { program, arguments in await log.add([program] + arguments); return "" })
        try desk.install(".claude")
        desk.context.ticker.requireAuthToken = true
        await desk.context.agents.connect(.claude)
        let calls = await log.calls
        #expect(calls.last?.prefix(6) == ["claude", "mcp", "add", "--transport", "http", "minibox"])
        #expect(calls.last?.last == "Authorization: Bearer ${MINIBOX_TOKEN}")
        let password = desk.context.ticker.authToken
        #expect(!calls.joined().contains { $0.contains(password) })
    }

    @Test func roundTripSaysWhenItIsOff() async {
        let desk = SettingsDesk()
        desk.context.ticker.mcpEnabled = false
        await desk.context.agents.testRoundTrip()
        #expect(desk.context.agents.roundTrip == .failed("O recebimento está desligado."))
        #expect(desk.navigation.entries.first { $0.id == "agents-receive" }?.isProblem == true)
    }

    @Test("A single short code enrolls a scoped Mac and its credential is revocable")
    func pairs() async throws {
        let desk = SettingsDesk(run: { _, _ in #"{"Self":{"DNSName":"mac-da-sala.exemplo.ts.net."}}"# }), context = desk.context
        let host = try #require(await context.agents.privateNetworkName())
        let store = try #require(context.store)
        let handler = TickerMCPHandler(store: store, config: context.ticker, principalStore: context.computers)
        let machines = context.computers
        let initialAuth = context.ticker.requireAuthToken
        machines.beginPairing(name: "Notebook", host: host)
        let offer = try #require(machines.pairing)
        #expect(!offer.setup.contains(offer.code) && offer.setup.contains(":14789/mcp"))
        let headers = ["Host": "\(host):14789", "X-Forwarded-Proto": "https"]
        let body = try JSONEncoder().encode(["code": offer.code])
        let request = TickerHTTPRequest(method: "POST", path: "/api/v1/pair/mac", headers: headers, body: body)
        #expect(handler.handle(.init(method: "POST", path: request.path, body: body)).statusCode == 403)
        let result = handler.handle(request)
        #expect(result.statusCode == 200)
        #expect(handler.handle(request).statusCode == 403)
        let data = try JSONDecoder().decode([String:String].self, from: result.body)
        let token = try #require(data["token"])
        #expect(machines.authenticate(bearerToken: token)?.scope == .tickerOnly)
        #expect(context.ticker.requireAuthToken == initialAuth && machines.principals.first?.lastUsedAt != nil)
        let id = try #require(machines.principals.first?.id)
        let auth = headers.merging(["Authorization": "Bearer " + token]) { _, new in new }
        let instructions = handler.handle(.init(method: "GET", path: "/api/v1/instructions", headers: auth))
        let text = String(decoding: instructions.body, as: UTF8.self).replacingOccurrences(of: "\\/", with: "/")
        #expect(text.contains(offer.base + "/mcp") && !text.contains(token))
        try desk.press("Revogar", in: "computer-\(id)")
        #expect(machines.authenticate(bearerToken: token) == nil)
        machines.beginPairing(name: "Expirado", host: host, now: Date().addingTimeInterval(-301))
        let expired = try #require(machines.pairing)
        #expect(machines.redeem(code: expired.code, host: host) == nil)
    }

    // MARK: Radar, shortcuts and center

    @Test func channelExceptions() throws {
        let context = SettingsDesk().context
        context.setChannel("testes", "always")
        #expect(context.urgency.rules.contains { $0.matchKind == .channel && $0.wakeHUD })
        context.setChannel("testes", "never")
        #expect(context.ticker.isChannelMuted("testes") && !context.urgency.rules.contains { $0.matchKind == .channel })
        context.setChannel("testes", "normal")
        #expect(!context.ticker.isChannelMuted("testes"))
    }

    @Test func followsASite() throws {
        let context = SettingsDesk().context
        #expect(context.follow("isso não") != nil)
        #expect(context.follow("exemplo.invalid/feed") == nil)
        #expect(context.store?.feeds.map(\.urlString) == ["https://exemplo.invalid/feed"])
        context.undo.undoOffered()
        #expect(context.store?.feeds.isEmpty == true)
    }

    @Test("A taken shortcut offers keys that are free")
    func freeKeys() throws {
        let id = SnapShotMiniApp.pasteLastActionID
        let desk = SettingsDesk(taken: [id])
        let free = try #require(desk.context.freeKeys(near: .ctrlShiftV, for: id))
        #expect(free != .ctrlShiftV && desk.context.registry.conflictingActionTitle(for: free, excluding: id) == nil)
        try desk.press("Usar \(free.displayString)", in: "shortcut-\(id)")
        #expect(desk.context.registry.customHotkeys[id] == free)
        desk.context.undo.undoOffered()
        #expect(desk.context.registry.customHotkeys[id] == nil)
    }

    @Test func centerActionsHide() {
        let context = SettingsDesk().context
        func choices() -> [MiniBoxCenterController.Choice] { context.center.choices(from: MiniBoxCatalog.centerActions(in: context.registry)) }
        #expect(choices().allSatisfy(\.isShown) && choices().count == 7)
        context.center.show(false, actionID: "snapshot")
        #expect(choices().filter { !$0.isShown }.map(\.id) == ["snapshot"])
    }

    @Test("The palette finds a setting and opens it")
    func palette() throws {
        let desk = SettingsDesk()
        var shown = false
        desk.navigation.registerSearch { shown = true }
        defer { MiniBoxCommandSearch.shared.unregisterProvider(id: "settings") }
        let result = try #require(MiniBoxCommandSearch.shared.search(query: "tamanho do texto").first { $0.id == "setting.screen-text" })
        result.perform()
        #expect(shown && desk.navigation.pane == .display && desk.navigation.target == "screen-text")
    }

    @Test("Opening the window does not replace the measured time with the time of a ping")
    func refreshKeepsTheTime() async {
        let jobs = SettingsDesk().context.jobs
        jobs.config.routing.summary = .init(backend: .openAICompatible, model: "org/Qwen3.8-Flash-GGUF", endpointURL: "http://100.64.0.12:8000/v1")
        let talk = jobs.profile(.talk), key = AIJobs.key(talk)
        await jobs.refresh()
        #expect(jobs.answers[key] == .present)
        await jobs.test(talk)
        let measured = jobs.answers[key]
        await jobs.refresh()
        #expect(measured != .present && jobs.answers[key] == measured)
    }

    @Test func releaseNotesAreReadable() {
        #expect(ReleaseNotes.lines("## Novo\n- **Radar** abre com `⌥`\n* Outra\ntexto\n- https://example.com") == ["Radar abre com ⌥", "Outra"])
    }
}

/// `MINIBOX_PREVIEW_DIR=/tmp/x ./scripts/test.sh --filter SettingsPreview`
@MainActor @Suite(.serialized, .enabled(if: ProcessInfo.processInfo.environment["MINIBOX_PREVIEW_DIR"] != nil))
struct SettingsPreviewTests {
    static func desk() async throws -> SettingsDesk {
        let desk = SettingsDesk(denied: [.microphone], taken: [SnapShotMiniApp.pasteLastActionID], answers: { profile in
            try await Task.sleep(for: .milliseconds(profile.backend == .codexCLI ? 2400 : 700))
        }), context = desk.context
        let remote = MiniBoxAIProfile(backend: .openAICompatible, model: "org/Qwen3.8-Flash-GGUF", endpointURL: "http://100.64.0.12:8000/v1")
        context.jobs.config.routing = .init(summary: remote, visual: .init(backend: .openRouter), agent: .init(backend: .codexCLI, effort: .high), audioBrief: remote)
        context.jobs.vault.setSavedKey("invented-key-for-a-picture", for: .gemini)
        for folder in [".claude", ".codex", ".cursor"] { try desk.install(folder) }
        await context.agents.connect(.codex)
        try context.agents.installer.install(target: .claude)
        context.ticker.agentInstructions.customNotes = "Responda em português simples. Primeiro a conclusão, depois os detalhes."
        context.setChannel("deploys", "always")
        context.setChannel("rotina", "never")
        if let store = context.store {
            store.addFeed(.init(name: "Notícias de Swift", urlString: "https://exemplo.invalid/swift", channel: "notícias", lastFetchedAt: Date(timeIntervalSinceNow: -600), lastItemCount: 4))
            store.addFeed(.init(name: "Bicicletas", urlString: "https://exemplo.invalid/bike", channel: "notícias", isEnabled: false))
        }
        _ = context.computers.createPrincipal(name: "Notebook da sala", scope: .fullSuite)
        context.ticker.recordMCPActivity(toolName: "ticker_ask", summary: "Posso publicar a versão 2.4?")
        context.voice.speedPreset = .brisk
        await context.refresh()
        await context.jobs.testAll()
        return desk
    }

    private func picture(_ navigation: SettingsNavigationModel, _ scale: Double, _ size: NSSize, _ name: String) async throws {
        let view = SettingsHome(navigation: navigation).environment(\.miniboxScale, MiniBoxScaleMetrics(text: scale))
        try await SurfacePreviewTests.write(view, size, name)
    }

    @Test func panes() async throws {
        let desk = try await Self.desk(), navigation = desk.navigation
        for pane in SettingsPane.allCases {
            navigation.open(pane)
            try await picture(navigation, 1.25, NSSize(width: 1180, height: 820), "ajustes-125-\(pane.rawValue)")
        }
        for (scale, size, name) in [(1.0, NSSize(width: 980, height: 640), "100"), (1.44, NSSize(width: 900, height: 640), "144")] {
            for pane in [SettingsPane.ai, .radar, .voice, .display, .advanced, .shortcuts] {
                navigation.open(pane)
                try await picture(navigation, scale, size, "ajustes-\(name)-\(pane.rawValue)")
            }
        }
        navigation.open(.ai, entry: "ai-long", details: true)
        try await picture(navigation, 1.25, NSSize(width: 1180, height: 820), "ajustes-125-trocar")
        navigation.open(.agents, entry: "agents-pair", details: true)
        try await picture(navigation, 1.25, NSSize(width: 1180, height: 820), "ajustes-125-parear")
        navigation.open(.ai)
        navigation.query = "voz"
        try await picture(navigation, 1.25, NSSize(width: 1180, height: 820), "ajustes-125-busca")
        navigation.query = "xyzzy"
        try await picture(navigation, 1.25, NSSize(width: 1180, height: 820), "ajustes-125-nada")
        navigation.open(.radar)
        try desk.flip("radar-quiet")
        try await picture(navigation, 1.25, NSSize(width: 1180, height: 820), "ajustes-125-desfazer")
    }
}
