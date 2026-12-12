import Foundation
import MiniBoxCore
import Testing
import TickerTool

@Suite("Ticker HUD Assistant & Layout Director Tests")
struct TickerHUDAssistantTests {

    @MainActor
    private struct IsolatedEnv {
        let suiteName: String
        let defaults: UserDefaults
        let tempDir: URL
        let store: TickerStore
        let config: TickerConfigStore
        let modeStore: TickerHUDModeStore
        let urgencyStore: TickerUrgencyStore
        let deckStore: TickerWidgetDeckStore
        let principalStore: TickerPrincipalStore
        let handler: TickerMCPHandler

        func cleanup() {
            defaults.removePersistentDomain(forName: suiteName)
            try? FileManager.default.removeItem(at: tempDir)
        }
    }

    @MainActor
    private func makeIsolatedEnvironment(tag: String) throws -> IsolatedEnv {
        let suiteName = "minibox.tests.hud-assistant.\(tag).\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defaults.removePersistentDomain(forName: suiteName)

        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("minibox-hud-assistant-\(tag)-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)

        let boardURL = tempDir.appendingPathComponent("ticker-board.json")
        let feedsURL = tempDir.appendingPathComponent("ticker-feeds.json")
        let store = TickerStore(storageURL: boardURL, feedsStorageURL: feedsURL)
        let config = TickerConfigStore(defaults: defaults)
        let modeStore = TickerHUDModeStore(defaults: defaults)
        let urgencyStore = TickerUrgencyStore(defaults: defaults)
        let deckStore = TickerWidgetDeckStore(defaults: defaults)
        let principalStore = TickerPrincipalStore(defaults: defaults)
        let templateStore = TickerTemplateStore(storageURL: tempDir.appendingPathComponent("templates.json"))

        let handler = TickerMCPHandler(
            store: store,
            config: config,
            templateStore: templateStore,
            principalStore: principalStore,
            urgencyStore: urgencyStore,
            modeStore: modeStore,
            deckStore: deckStore
        )

        return IsolatedEnv(
            suiteName: suiteName,
            defaults: defaults,
            tempDir: tempDir,
            store: store,
            config: config,
            modeStore: modeStore,
            urgencyStore: urgencyStore,
            deckStore: deckStore,
            principalStore: principalStore,
            handler: handler
        )
    }

    // MARK: - 1. All 4 Built-In Presets + Full Snapshot Undo Rollback

    @Test("All 4 built-in presets apply cleanly and restore(snapshot:) rolls back every HUD field")
    @MainActor
    func presetsApplyAndRestoreSnapshot() throws {
        let env = try makeIsolatedEnvironment(tag: "presets")
        defer { env.cleanup() }

        // Establish a custom non-default baseline to ensure every field restores accurately
        env.modeStore.viewMode = .strip
        env.config.focusFilter = .unreadOnly
        env.urgencyStore.dndEnabled = false
        env.config.mutedChannels = ["noisy-feed"]
        env.config.pinnedChannels = ["deploys"]
        env.config.density = .editorial
        env.config.autoPromoteInteractiveToInbox = false
        env.config.fontSize = 14.5
        let baselineRules = env.urgencyStore.rules

        // 1. AI Inbox preset
        let snap1 = TickerHUDAssistantEngine.apply(
            plan: TickerHUDPreset.aiInbox.layoutPlan,
            config: env.config,
            modeStore: env.modeStore,
            urgencyStore: env.urgencyStore,
            recordUndo: false
        )
        #expect(env.modeStore.viewMode == .inboxStack)
        #expect(env.config.focusFilter == .all)
        #expect(env.urgencyStore.dndEnabled == false)
        #expect(env.config.autoPromoteInteractiveToInbox == true)
        #expect(env.urgencyStore.rules.first(where: { $0.matchKind == .template && $0.matchValue == "approval" })?.sound == .glass)
        #expect(env.urgencyStore.rules.first(where: { $0.matchKind == .template && $0.matchValue == "decision" })?.sound == .pop)
        #expect(env.urgencyStore.rules.first(where: { $0.matchKind == .priority && $0.matchValue == "breaking" })?.sound == .hero)

        TickerHUDAssistantEngine.restore(
            snapshot: snap1,
            config: env.config,
            modeStore: env.modeStore,
            urgencyStore: env.urgencyStore
        )
        #expect(env.modeStore.viewMode == .strip)
        #expect(env.config.focusFilter == .unreadOnly)
        #expect(env.urgencyStore.dndEnabled == false)
        #expect(env.config.mutedChannels == ["noisy-feed"])
        #expect(env.config.pinnedChannels == ["deploys"])
        #expect(env.config.density == .editorial)
        #expect(env.config.autoPromoteInteractiveToInbox == false)
        #expect(env.config.fontSize == 14.5)
        #expect(env.urgencyStore.rules == baselineRules)

        // 2. Calm Focus preset
        let snap2 = TickerHUDAssistantEngine.apply(
            plan: TickerHUDPreset.calmFocus.layoutPlan,
            config: env.config,
            modeStore: env.modeStore,
            urgencyStore: env.urgencyStore,
            recordUndo: false
        )
        #expect(env.modeStore.viewMode == .calmPill)
        #expect(env.config.focusFilter == .breakingAndPinned)
        #expect(env.urgencyStore.dndEnabled == false)
        #expect(env.urgencyStore.rules.first(where: { $0.matchKind == .priority && $0.matchValue == "breaking" })?.sound == .tink)
        #expect(env.urgencyStore.rules.first(where: { $0.matchKind == .priority && $0.matchValue == "urgent" })?.wakeHUD == false)
        TickerHUDAssistantEngine.restore(snapshot: snap2, config: env.config, modeStore: env.modeStore, urgencyStore: env.urgencyStore)
        #expect(env.modeStore.viewMode == .strip)
        #expect(env.urgencyStore.rules == baselineRules)

        // 3. DevOps Radar preset
        let snap3 = TickerHUDAssistantEngine.apply(
            plan: TickerHUDPreset.devopsRadar.layoutPlan,
            config: env.config,
            modeStore: env.modeStore,
            urgencyStore: env.urgencyStore,
            recordUndo: false
        )
        #expect(env.modeStore.viewMode == .strip)
        #expect(env.config.focusFilter == .all)
        #expect(env.config.density == .compact)
        #expect(env.urgencyStore.dndEnabled == false)
        #expect(env.urgencyStore.rules.first(where: { $0.matchKind == .priority && $0.matchValue == "urgent" })?.sound == .ping)
        TickerHUDAssistantEngine.restore(snapshot: snap3, config: env.config, modeStore: env.modeStore, urgencyStore: env.urgencyStore)
        #expect(env.config.density == .editorial)

        // 4. Meeting / Silent preset
        let snap4 = TickerHUDAssistantEngine.apply(
            plan: TickerHUDPreset.meetingSilent.layoutPlan,
            config: env.config,
            modeStore: env.modeStore,
            urgencyStore: env.urgencyStore,
            recordUndo: false
        )
        #expect(env.modeStore.viewMode == .calmPill)
        #expect(env.urgencyStore.dndEnabled == true)
        TickerHUDAssistantEngine.restore(snapshot: snap4, config: env.config, modeStore: env.modeStore, urgencyStore: env.urgencyStore)
        #expect(env.modeStore.viewMode == .strip)
        #expect(env.urgencyStore.dndEnabled == false)
    }

    // MARK: - 2. JSON Plan Parsing (<think> + markdown fences + rule upsert merging)

    @Test("TickerHUDLayoutPlan strips <think> tags and code fences, parses partial fields, and upserts rules without duplicating")
    @MainActor
    func jsonParsingAndRuleUpsertMerging() throws {
        let env = try makeIsolatedEnvironment(tag: "json-parse")
        defer { env.cleanup() }

        let rawModelOutput = """
        <think>
        The user wants inbox stack, mute #news, and Glass sound for approval plus Submarine for deploys.
        </think>
        ```json
        {
          "summary": "AI Inbox ativo com som Glass para aprovações e Submarine para deploys",
          "view_mode": "inbox_stack",
          "focus_filter": "urgent",
          "dnd_enabled": false,
          "mute_channels": ["#news", "marketing"],
          "auto_promote_interactive_to_inbox": true,
          "upsert_urgency_rules": [
            {
              "name": "Aprovações VIP",
              "match_kind": "template",
              "match_value": "approval",
              "sound": "glass",
              "wake_hud": true,
              "promote_to_focus": true
            },
            {
              "name": "Deploys Prod",
              "match_kind": "channel",
              "match_value": "#deploys",
              "sound": "Submarine",
              "wake_hud": true,
              "promote_to_focus": true
            }
          ]
        }
        ```
        """

        let plan = try #require(TickerHUDLayoutPlan.parse(from: rawModelOutput))
        #expect(plan.viewMode == .inboxStack)
        #expect(plan.focusFilter == .breakingAndPinned)
        #expect(plan.dndEnabled == false)
        #expect(plan.muteChannels == ["news", "marketing"])
        #expect(plan.autoPromoteInteractiveToInbox == true)
        #expect(plan.upsertUrgencyRules?.count == 2)

        let initialRuleCount = env.urgencyStore.rules.count
        let initialApprovalID = env.urgencyStore.rules.first(where: { $0.matchKind == .template && $0.matchValue == "approval" })?.id

        TickerHUDAssistantEngine.apply(
            plan: plan,
            config: env.config,
            modeStore: env.modeStore,
            urgencyStore: env.urgencyStore,
            recordUndo: false
        )

        #expect(env.modeStore.viewMode == .inboxStack)
        #expect(env.config.focusFilter == .breakingAndPinned)
        #expect(env.config.mutedChannels.contains("news"))
        #expect(env.config.mutedChannels.contains("marketing"))

        // Existing `approval` rule updated in place (same ID, no duplicate), new `deploys` rule inserted (+1 total)
        #expect(env.urgencyStore.rules.count == initialRuleCount + 1)
        let approvalRules = env.urgencyStore.rules.filter { $0.matchKind == .template && $0.matchValue.lowercased() == "approval" }
        #expect(approvalRules.count == 1)
        #expect(approvalRules.first?.id == initialApprovalID)
        #expect(approvalRules.first?.name == "Aprovações VIP")
        #expect(approvalRules.first?.sound == .glass)

        let deployRule = env.urgencyStore.rules.first(where: { $0.matchKind == .channel && $0.matchValue.lowercased() == "deploys" })
        #expect(deployRule?.sound == .submarine)
    }

    // MARK: - 3. Deterministic Offline Parser (PT-BR & English)

    @Test("Deterministic offline parser understands PT-BR and EN layout commands")
    func deterministicOfflineParserCommands() {
        let calmSilent = TickerHUDAssistantEngine.parseDeterministicFallback(for: "modo calmo silencioso")
        #expect(calmSilent.viewMode == .calmPill)
        #expect(calmSilent.dndEnabled == true)

        let inboxCmd = TickerHUDAssistantEngine.parseDeterministicFallback(for: "muda pro inbox stack")
        #expect(inboxCmd.viewMode == .inboxStack)

        let dndCmd = TickerHUDAssistantEngine.parseDeterministicFallback(for: "ativar DND")
        #expect(dndCmd.dndEnabled == true)

        let approvalGlassCmd = TickerHUDAssistantEngine.parseDeterministicFallback(
            for: "só mostra aprovações com som glass, silencia o resto"
        )
        #expect(approvalGlassCmd.focusFilter == .breakingAndPinned)
        #expect(approvalGlassCmd.upsertUrgencyRules?.contains(where: {
            $0.matchKind == .template && $0.matchValue == "approval" && $0.sound == .glass
        }) == true)
        #expect(approvalGlassCmd.upsertUrgencyRules?.contains(where: {
            $0.matchKind == .priority && $0.matchValue == "normal" && $0.sound == .none && !$0.wakeHUD
        }) == true)

        let devopsCmd = TickerHUDAssistantEngine.parseDeterministicFallback(for: "radar devops no strip")
        #expect(devopsCmd.viewMode == .strip)
        #expect(devopsCmd.density == .compact)
    }

    // MARK: - 4. Context-Aware Preset Suggestions

    @Test("suggestPreset recommends AI Inbox when pending actions exist and Calm Focus when quiet")
    @MainActor
    func contextAwareSuggestions() throws {
        let env = try makeIsolatedEnvironment(tag: "suggest")
        defer { env.cleanup() }

        // Quiet board -> Calm Focus
        let quietSuggestion = TickerHUDAssistantEngine.suggestPreset(
            store: env.store,
            modeStore: env.modeStore,
            urgencyStore: env.urgencyStore
        )
        #expect(quietSuggestion.preset == .calmFocus)

        // Breaking alert (no interactive card) -> DevOps Radar
        env.store.post(
            text: "API latency spike on us-east-1",
            source: "Alertmanager",
            channel: "incidents",
            priority: .breaking
        )
        let breakingSuggestion = TickerHUDAssistantEngine.suggestPreset(
            store: env.store,
            modeStore: env.modeStore,
            urgencyStore: env.urgencyStore
        )
        #expect(breakingSuggestion.preset == .devopsRadar)

        // Pending 2-way interactive card -> AI Inbox (highest precedence)
        let interaction = TickerInteractionState(
            interactionID: "int-suggest-1",
            status: .pending,
            templateID: "approval",
            provenance: "Claude · local",
            ownerPrincipalID: "local",
            actions: [TickerCardAction(id: "approve", label: "Approve", style: .primary)]
        )
        env.store.post(
            text: "Approve production deploy v2.6.0?",
            source: "Claude",
            channel: "deploys",
            priority: .breaking,
            interaction: interaction
        )
        let actionSuggestion = TickerHUDAssistantEngine.suggestPreset(
            store: env.store,
            modeStore: env.modeStore,
            urgencyStore: env.urgencyStore
        )
        #expect(actionSuggestion.preset == .aiInbox)
        #expect(actionSuggestion.reason.contains("1 ação"))
    }

    // MARK: - 5. MCP Tool `ticker_set_hud_layout` + Auth Scope Enforcement + Persistence

    @Test("MCP ticker_set_hud_layout updates mode/DND/preset cleanly, persists autoPromote, and respects auth")
    @MainActor
    func mcpSetHUDLayoutAndAuth() async throws {
        let env = try makeIsolatedEnvironment(tag: "mcp-layout")
        defer { env.cleanup() }

        // Verify tool is advertised in tools/list
        let defs = env.handler.allToolDefinitions()
        #expect(defs.contains(where: { ($0["name"] as? String) == "ticker_set_hud_layout" }))

        // 1. Apply preset via loopback MCP JSON-RPC
        let presetBody = try JSONSerialization.data(withJSONObject: [
            "jsonrpc": "2.0",
            "id": 1,
            "method": "tools/call",
            "params": [
                "name": "ticker_set_hud_layout",
                "arguments": [
                    "preset": "meeting_silent"
                ]
            ]
        ])
        let presetResp = await env.handler.handleAsync(
            TickerHTTPRequest(method: "POST", path: "/mcp", body: presetBody, isLoopback: true)
        )
        #expect(presetResp.statusCode == 200)
        #expect(env.modeStore.viewMode == .calmPill)
        #expect(env.urgencyStore.dndEnabled == true)
        #expect(env.config.autoPromoteInteractiveToInbox == false)

        // Verify persistence under minibox.ticker.autoPromoteInteractiveToInbox (Rule R06)
        let reloadedConfig = TickerConfigStore(defaults: env.defaults)
        #expect(reloadedConfig.autoPromoteInteractiveToInbox == false)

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
                    "view_mode": "inbox_stack",
                    "dnd_enabled": false,
                    "auto_promote_interactive_to_inbox": true
                ]
            ]
        ])

        let unauthResp = await env.handler.handleAsync(
            TickerHTTPRequest(method: "POST", path: "/mcp", body: switchBody, isLoopback: false)
        )
        #expect(unauthResp.statusCode == 401)
        #expect(env.modeStore.viewMode == .calmPill) // unchanged!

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
        #expect(env.modeStore.viewMode == .calmPill) // unchanged!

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
        #expect(env.modeStore.viewMode == .inboxStack)
        #expect(env.urgencyStore.dndEnabled == false)
        #expect(env.config.autoPromoteInteractiveToInbox == true)

        // 4. MCP tool creates a floating widget and sets reading_scale (and clamps extreme values safely)
        let widgetBody = try JSONSerialization.data(withJSONObject: [
            "jsonrpc": "2.0",
            "id": 3,
            "method": "tools/call",
            "params": [
                "name": "ticker_set_hud_layout",
                "arguments": [
                    "reading_scale": 1.2,
                    "upsert_widgets": [
                        [
                            "title": "Deploys Prod",
                            "channels": ["deploys"],
                            "priorities": ["breaking", "urgent"],
                            "opacity": 0.96
                        ]
                    ]
                ]
            ]
        ])
        let widgetResp = await env.handler.handleAsync(
            TickerHTTPRequest(
                method: "POST",
                path: "/mcp",
                headers: ["Authorization": "Bearer \(fullSuite.rawToken)"],
                body: widgetBody,
                isLoopback: false
            )
        )
        #expect(widgetResp.statusCode == 200)
        #expect(abs(env.config.readingScale - 1.2) < 0.001)
        #expect(env.deckStore.widgets.count == 1)
        #expect(env.deckStore.widgets.first?.title == "Deploys Prod")
        #expect(env.deckStore.widgets.first?.channels == ["deploys"])

        // 5. Out-of-range readingScale/opacity clamp safely without Int overflow trap
        let extremePlan = TickerHUDLayoutPlan(
            summary: "Extreme clamp test",
            readingScale: 1e300,
            opacity: -50.0
        )
        #expect(extremePlan.readingScale == 2)
        #expect(extremePlan.opacity == 0.15)
        #expect(extremePlan.changeBadges.contains("Leitura: 200%"))
        #expect(extremePlan.changeBadges.contains("Opacidade: 15%"))
    }

    // MARK: - 6. Independent Floating Widgets Deck & Filtering

    @Test("TickerFloatingWidgetSpec filters accurately and TickerWidgetDeckStore persists, upserts, hides, and removes")
    @MainActor
    func floatingWidgetsFilteringAndPersistence() throws {
        let env = try makeIsolatedEnvironment(tag: "widgets")
        defer { env.cleanup() }

        let deployAction = TickerInteractionState(
            interactionID: "int-w-1",
            status: .pending,
            templateID: "approval",
            provenance: "Codex",
            ownerPrincipalID: "local",
            actions: [TickerCardAction(id: "ok", label: "Aprovar", style: .primary)]
        )
        let itemDeploy = try #require(env.store.post(
            text: "Release v2.6.0 canary gate",
            source: "Codex",
            channel: "deploys",
            messageType: "deploy",
            priority: .breaking,
            interaction: deployAction
        ))
        let itemNews = try #require(env.store.post(
            text: "Swift 6.1 release notes",
            source: "HN",
            channel: "tech-news",
            priority: .normal
        ))

        let deployWidget = TickerFloatingWidgetSpec(
            title: "Deploys",
            channels: ["deploys"],
            priorities: [.breaking],
            onlyPendingActions: true,
            messageTypes: ["deploy"],
            searchQuery: "canary"
        )
        #expect(deployWidget.matches(itemDeploy) == true)
        #expect(deployWidget.matches(itemNews) == false)

        env.deckStore.addWidget(deployWidget)
        #expect(env.deckStore.matchingItems(for: deployWidget, in: env.store).map(\.id) == [itemDeploy.id])

        // Verify persistence under minibox.ticker.floatingWidgets
        let reloadedDeck = TickerWidgetDeckStore(defaults: env.defaults)
        #expect(reloadedDeck.widgets.count == 1)
        #expect(reloadedDeck.widgets.first?.title == "Deploys")

        // Upsert by title updates filter without duplicating
        let updatedSpec = TickerFloatingWidgetSpec(
            title: "Deploys",
            channels: ["deploys", "alerts"],
            onlyPendingActions: false
        )
        reloadedDeck.upsertWidget(updatedSpec)
        #expect(reloadedDeck.widgets.count == 1)
        #expect(reloadedDeck.widgets.first?.channels == ["deploys", "alerts"])

        // Hide & remove by title
        reloadedDeck.setAllVisible(false)
        #expect(reloadedDeck.visibleWidgets.isEmpty)
        let removed = reloadedDeck.removeWidgets(matchingTitle: "deploys")
        #expect(removed == 1)
        #expect(reloadedDeck.widgets.isEmpty)
    }

    // MARK: - 7. Voice/Text Commands for Widgets, Reading Scale, Undo Rollback & Voice Guard

    @Test("Voice/text parser creates/hides widgets, tunes readingScale/opacity, rolls back via Undo, and voice controller guards tests")
    @MainActor
    func voiceWidgetPlansUndoAndTestGuard() throws {
        let env = try makeIsolatedEnvironment(tag: "voice-widgets")
        defer { env.cleanup() }

        // Parse voice command: create deploy widget
        let createPlan = TickerHUDAssistantEngine.parseDeterministicFallback(for: "cria um widget só para deploys")
        #expect(createPlan.upsertWidgets?.count == 1)
        #expect(createPlan.upsertWidgets?.first?.channels == ["deploys"])

        // Parse voice command: reading scale & opacity
        let fontPlan = TickerHUDAssistantEngine.parseDeterministicFallback(for: "aumenta a fonte e deixa mais opaco")
        #expect(fontPlan.readingScale == 1.2)
        #expect(fontPlan.opacity == 0.96)

        let parse = TickerHUDAssistantEngine.parseDeterministicFallback(for:current:)
        #expect(parse("fonte 150%", 1).readingScale == 1.5)
        #expect(parse("font size 230 percent", 1).readingScale == 2)
        #expect(parse("diminui a fonte", 0.8).readingScale == 0.75)
        #expect(parse("aumenta a fonte", 1.95).readingScale == 2)
        #expect(parse("modo compacto", 1).visualDensity == .compact)
        #expect(parse("mais espaçoso", 1).visualDensity == .spacious)
        #expect(parse("tamanho normal", 1.85).readingScale == 1)
        #expect(!parse("fonte NaN%", 1).hasChanges)
        let previous = TickerHUDAssistantEngine.apply(plan: parse("tudo maior", 1), config: env.config,
            modeStore: env.modeStore, urgencyStore: env.urgencyStore, deckStore: env.deckStore, recordUndo: false)
        #expect(env.config.displayScale.metrics(.ticker) == .init(text: 1.2, density: .spacious))
        TickerHUDAssistantEngine.restore(snapshot: previous, config: env.config, modeStore: env.modeStore,
                                         urgencyStore: env.urgencyStore, deckStore: env.deckStore)
        #expect(env.config.displayScale.local(.ticker) == .init())

        // Apply both and verify Undo snapshot restores widgets + readingScale cleanly
        let snap = TickerHUDAssistantEngine.apply(
            plan: createPlan,
            config: env.config,
            modeStore: env.modeStore,
            urgencyStore: env.urgencyStore,
            deckStore: env.deckStore,
            recordUndo: false
        )
        #expect(env.deckStore.widgets.count == 1)

        TickerHUDAssistantEngine.restore(
            snapshot: snap,
            config: env.config,
            modeStore: env.modeStore,
            urgencyStore: env.urgencyStore,
            deckStore: env.deckStore
        )
        #expect(env.deckStore.widgets.isEmpty)

        // Parse hide widgets command
        let hidePlan = TickerHUDAssistantEngine.parseDeterministicFallback(for: "esconde widgets")
        #expect(hidePlan.hideAllWidgets == true)

        // Voice controller persists language & never touches mic hardware in tests
        let voice = TickerVoiceInputController(defaults: env.defaults)
        #expect(voice.language == .ptBR)
        voice.toggleLanguage()
        #expect(voice.language == .enUS)
        let reloadedVoice = TickerVoiceInputController(defaults: env.defaults)
        #expect(reloadedVoice.language == .enUS)

        voice.startListening()
        #expect(voice.state.isListening == false)
        #expect(voice.state.errorMessage != nil)
    }

    @Test("TickerHUDController.toggleHUD breaks out of Living Capsule calmPill deadlock and selectViewMode switches all 3 modes cleanly")
    @MainActor
    func tickerHUDToggleAndModeSwitchNoDeadlock() throws {
        let env = try makeIsolatedEnvironment(tag: "hud-toggle-mode")
        defer { env.cleanup() }

        let priorWidgetEnabled = MiniBoxAppContextStore.shared.universalWidgetEnabled
        MiniBoxAppContextStore.shared.universalWidgetEnabled = true
        defer { MiniBoxAppContextStore.shared.universalWidgetEnabled = priorWidgetEnabled }

        // Start stuck in calmPill while Living Capsule is enabled (exact deadlock scenario)
        env.modeStore.viewMode = .calmPill
        let controller = TickerHUDController(
            store: env.store,
            config: env.config,
            modeStore: env.modeStore,
            deckStore: env.deckStore
        )
        #expect(controller.isDelegatedToLivingCapsule == true)

        // Explicit toggleHUD() MUST promote out of delegated calmPill into a visible mode
        controller.toggleHUD()
        #expect(env.modeStore.viewMode != .calmPill)
        #expect(controller.isDelegatedToLivingCapsule == false)
        #expect(env.config.isHUDVisible == true)

        // Explicit user mode switches inside open Ticker work for Strip, Inbox, AND standalone Pill
        controller.selectViewMode(.strip, userInitiated: true)
        #expect(env.modeStore.viewMode == .strip)
        #expect(controller.isDelegatedToLivingCapsule == false)

        controller.selectViewMode(.calmPill, userInitiated: true)
        #expect(env.modeStore.viewMode == .calmPill)
        #expect(controller.isDelegatedToLivingCapsule == false)

        // Hiding resets standalone Pill override back to Living Capsule delegation
        controller.hideHUD()
        #expect(env.config.isHUDVisible == false)
        #expect(controller.isDelegatedToLivingCapsule == true)

        // Re-opening via toggleHUD() promotes back to last visible mode (.strip)
        controller.toggleHUD()
        #expect(env.modeStore.viewMode == .strip)
        #expect(controller.isDelegatedToLivingCapsule == false)
    }

    @Test("All 5 Ticker HUD views (Strip, Inbox, Board, Focus, Pill) parse via NL, expose cognitive rationale, and persist independent frames")
    @MainActor
    func fiveTickerViewsAndIndependentFrames() throws {
        let env = try makeIsolatedEnvironment(tag: "five-views")
        defer { env.cleanup() }

        #expect(TickerHUDViewMode.allCases == [.strip, .inboxStack, .board, .focus, .calmPill])
        for mode in TickerHUDViewMode.allCases {
            #expect(!mode.cognitiveRole.isEmpty)
            #expect(!mode.rationale.isEmpty)
        }

        // Natural language parsing for Board and Zen Focus
        let boardPlan = TickerHUDAssistantEngine.parseDeterministicFallback(for: "abre modo board com colunas")
        #expect(boardPlan.viewMode == .board)

        let focusPlan = TickerHUDAssistantEngine.parseDeterministicFallback(for: "quero foco 1 por vez")
        #expect(focusPlan.viewMode == .focus)

        #expect(TickerHUDLayoutPlan.parseViewMode("kanban") == .board)
        #expect(TickerHUDLayoutPlan.parseViewMode("zen_focus") == .focus)

        // Independent frame + compact card persistence
        env.config.saveBoardFrame(NSRect(x: 120, y: 80, width: 920, height: 560))
        env.config.saveFocusFrame(NSRect(x: 420, y: 200, width: 490, height: 380))
        env.config.inboxCompactCards = true

        let reloaded = TickerConfigStore(defaults: env.defaults)
        #expect(reloaded.boardFrame == NSRect(x: 120, y: 80, width: 920, height: 560))
        #expect(reloaded.focusFrame == NSRect(x: 420, y: 200, width: 490, height: 380))
        #expect(reloaded.inboxCompactCards == true)
    }
}
