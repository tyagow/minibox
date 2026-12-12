import SwiftUI
import Testing
@testable import MiniBoxCore
@testable import TickerTool

@MainActor @Suite("Unified surface 4.0 · Connected decisions", .serialized)
struct UnifiedSurfaceV4Wave3Tests {
    private func isolated(_ run: @MainActor (TickerStore, UserDefaults, TickerItem) async throws -> Void) async throws {
        let suite = "minibox.test.wave3.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        let root = FileManager.default.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent(suite)
        defer {
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: root)
        }
        let store = TickerStore(storageURL: root.appendingPathComponent("board.json"), defaults: defaults)
        let item = try #require(store.post(text: "Publicar?", source: "Codex", interaction: .init(actions: [
            .init(id: "go", label: "Publicar", style: .primary),
            .init(id: "edit", label: "Ajustar", requiresInput: true)
        ])))
        try await run(store, defaults, item)
    }

    @Test("Only selected, consented sources reach the byte-bounded local prompt")
    func context() async throws {
        final class Bridge: MiniBoxTickerSurfaceBridge, MiniBoxPrismSnippetProvider {
            var feedSnapshot = MiniBoxTickerFeedSnapshot(total: 0, pending: 0)
            var contextSnippets = [MiniBoxPrismSnippet(id: UUID(), title: "Resumo", preview: "revisão visual", pinned: true)]
            func setDetached(_ detached: Bool) {}
            func makeRail() -> AnyView { AnyView(EmptyView()) }
        }
        try await isolated { store, defaults, item in
            let bridge = Bridge()
            let bus = MiniBoxUnifiedSurfaceBus(defaults: defaults)
            bus.connect(bridge, snippets: bridge, reveal: {})
            let vault = MiniBoxContextVault(defaults: defaults)
            let dir = store.storageURL.deletingLastPathComponent()
            try "Conferir versão".write(to: dir.appendingPathComponent("SKILL.md"), atomically: true, encoding: .utf8)
            vault.setDirectories([dir.path])
            while vault.scanning { await Task.yield() }
            let skill = try #require(vault.entries.first)
            #expect(TickerContextSource(skill: skill) == nil)
            vault.toggle(skill)
            let card = try #require(store.post(text: "Instalação", details: String(repeating: "🚲", count: 5000),
                source: "Claude", urlString: "https://private.invalid", dedupeKey: "private-key",
                interaction: .init(ownerPrincipalID: "private-owner", callbackURL: "https://private.callback")))
            let draft = store.decisions.draft(for: item)
            draft.attach(TickerContextSource(card: card).id)
            draft.attach(try #require(vault.entries.compactMap(TickerContextSource.init(skill:)).first).id)
            draft.attach(TickerContextSource(snippet: bridge.contextSnippets[0]).id)
            let connected = TickerConnectedContext(references: draft.references, store: store, vault: vault, bus: bus)
            #expect(connected.snapshot.references.count == 3)
            #expect(connected.text.utf8.count <= MiniBoxContextVault.injectionByteLimit)
            let engine = TickerLocalObserverEngine { _, prompt in
                #expect(prompt.contains("[1 · Prism") && prompt.contains("revisão visual"))
                #expect(prompt.contains("Conferir versão") && prompt.contains("Instalação"))
                #expect(!prompt.contains("private") && !prompt.contains("�"))
                return #"{"intent":"Verifique [3]","draft":"Pode validar?"}"#
            }
            engine.observe(item, context: connected.text, refine: true)
            await engine.refinement?.value
            #expect(engine.brief(for: item, context: connected.text).refined)
            #expect(TickerLocalObserverEngine.localRequest(model: "Qwen")?.allowFallback == false)
            #expect(draft.inputText.isEmpty && store.items.first(where: { $0.id == item.id })?.interaction?.response == nil)
            let consent = TickerInferenceConsent(vault: vault, draft: draft, store: store, bus: bus)
            let queued = TickerLocalObserverEngine { _, _ in
                Issue.record("Revoked context reached inference")
                return nil
            }
            let pilot = TickerAILayerEngine(cacheURL: nil)
            await TickerLocalInferenceGate.shared.withPermit {
                queued.observe(item, context: connected.text, refine: true, consent: consent)
                pilot.askCoPilot(about: item, question: "Resumo?", context: connected.text, consent: consent)
                await Task.yield()
                vault.toggle(skill)
                #expect(!consent.isCurrent)
            }
            await queued.refinement?.value
            while pilot.isCoPilotBusy(for: item, context: connected.text) { await Task.yield() }
            #expect(queued.pending.isEmpty && pilot.coPilotTurns(for: item, context: connected.text).count == 1)
            let selected = TickerInferenceConsent(vault: vault, draft: draft, store: store, bus: bus)
            bridge.contextSnippets = []
            #expect(!selected.isCurrent)
            let attached = TickerInferenceConsent(vault: vault, draft: draft, store: store, bus: bus)
            draft.references.removeAll { $0.source == "prism" }
            #expect(!attached.isCurrent)
            let reduced = TickerConnectedContext(references: draft.references, store: store, vault: vault, bus: bus)
            #expect(reduced.snapshot.references.map(\.itemID) == [card.id])
            #expect(TickerAILayerEngine.coPilotKey(for: item, context: connected.text) != TickerAILayerEngine.coPilotKey(for: item, context: reduced.text))
        }
    }

    @Test("Waiting survives restart, ignores nonmatches, and attaches the live trigger through open and reload")
    func waitAndReturn() async throws {
        try await isolated { store, defaults, item in
            let evidence = try #require(store.post(text: "Iniciando", source: "Claude", channel: "qa",
                                                  messageType: "result", dedupeKey: "build"))
            let match = TickerReturnConditionEngine.Matcher(sourceContains: "Claude", channel: "qa", dedupeKey: "build",
                linkedItemID: evidence.id, requiredText: "validado", revisionToken: "r42", kind: .agentResult)
            #expect(store.returns.wait(for: item, matching: match))
            let live = TickerStore(storageURL: store.storageURL, defaults: defaults)
            let hud = TickerHUDController(store: live, config: .init(defaults: defaults), deckStore: .init(defaults: defaults),
                                          state: .init(defaults: defaults), defaults: defaults)
            live.updateItem(id: evidence.id, text: "validado r420")
            live.post(text: "validado r42", source: "Claude", channel: "qa", messageType: "result")
            #expect(live.waitingItems.map(\.id) == [item.id] && hud.outside.isEmpty)
            #expect(!hud.visibleItems.contains { $0.id == item.id })
            #expect(live.decisions.commit(live.decisions.draft(for: item), actionID: "go", explicitClick: true, store: live) == nil)
            live.updateItem(id: evidence.id, text: "validado r42")
            #expect(hud.visibleItems.first?.id == item.id && live.waitingItems.isEmpty)
            hud.open(item)
            let viewed = try #require(live.items.first { $0.id == item.id })
            #expect(live.decisions.draft(for: viewed).references.first?.itemID == evidence.id)
            let reopened = TickerStore(storageURL: store.storageURL, defaults: defaults)
            #expect(reopened.returns.condition(for: viewed)?.triggerSource == "Claude")
            #expect(reopened.decisions.draft(for: viewed).references.first?.itemID == evidence.id)
            #expect(reopened.foregroundDecisions.first?.interaction?.response == nil)
            #expect(reopened.returns.wait(for: viewed, matching: match))
            reopened.returns.cancel(viewed.id)
            #expect(reopened.waitingItems.isEmpty && reopened.foregroundDecisions.count == 1)
            let clear = TickerReturnConditionEngine.Matcher(sourceContains: "Claude", kind: .noPendingErrors)
            let result = TickerItem(text: "OK", source: "Claude", incidentStatus: .resolved)
            #expect(clear.matches(result, items: [result]))
            #expect(!clear.matches(result, items: [result, .init(text: "Erro", source: "Claude", incidentStatus: .detected)]))
        }
    }

    @Test("Dictation accepts real actions only and stays editable until an explicit click")
    func voice() async throws {
        try await isolated { store, _, item in
            let draft = store.decisions.draft(for: item)
            draft.prepare(.init(actionID: "invented", note: "?", confidenceLabel: ""), for: item)
            #expect(draft.preparedActionID == nil)
            draft.prepareVoice("pede para ele validar a instalação antes de publicar", for: item)
            #expect(draft.preparedActionID == "edit" && draft.inputText.contains("instalação"))
            draft.inputText = "Valide a instalação."
            #expect(store.decisions.commit(draft, actionID: "edit", explicitClick: false, store: store) == nil)
            #expect(store.decisions.commit(draft, actionID: "go", explicitClick: true, store: store) == nil)
            #expect(store.foregroundDecisions.first?.interaction?.response == nil)
            draft.discard()
            #expect(draft.inputText.isEmpty && draft.preparedActionID == nil)
        }
    }

    @Test("Only an explicit owner report for the active response moves transport to agent confirmation")
    func receipts() async throws {
        try await isolated { store, defaults, _ in
            let config = TickerConfigStore(defaults: defaults)
            config.requireAuthToken = true
            let broker = TickerResponseBroker()
            let principals = TickerPrincipalStore(defaults: defaults, secretStore: TickerInMemoryPrincipalSecretStore(), responseBroker: broker)
            let owner = principals.createPrincipal(name: "Codex", scope: .tickerOnly)
            let handler = TickerMCPHandler(store: store, config: config, broker: broker, principalStore: principals)
            let interaction = TickerInteractionState(ownerPrincipalID: owner.record.id, actions: [.init(id: "ok", label: "OK")])
            let item = try #require(store.post(text: "Confirmar?", interaction: interaction))
            let id = interaction.interactionID
            guard case .committed(let response) = broker.commitResponse(interactionID: id, actionID: "ok", store: store) else {
                Issue.record("Expected saved response"); return
            }
            #expect(store.item(interactionID: id)?.interaction?.deliveredToAgentAt == nil)
            broker.markDeliveredToAgent(interactionID: id, expectedResponseID: response.id, via: "sse", store: store)
            let sent = try #require(store.item(interactionID: id)?.interaction)
            #expect(sent.deliveredToAgentAt != nil && sent.deliveredVia == "sse" && sent.agentReceipt == nil)
            let headers = ["Authorization": "Bearer \(owner.rawToken)", "Content-Type": "application/json"]
            var args = ["id": item.id.uuidString, "agent_receipt_phase": "received"]
            let missing = handler.handle(.init(method: "PATCH", path: "/api/items/\(item.id)", headers: headers,
                                                body: try JSONSerialization.data(withJSONObject: args)))
            #expect(missing.statusCode == 409)
            args["response_id"] = response.id.uuidString
            let rpc: [String: Any] = ["jsonrpc": "2.0", "id": 1, "method": "tools/call",
                                      "params": ["name": "ticker_update", "arguments": args]]
            _ = await handler.handleAsync(.init(method: "POST", path: "/mcp", headers: headers,
                                                body: try JSONSerialization.data(withJSONObject: rpc)))
            #expect(store.item(interactionID: id)?.interaction?.agentReceipt?.phase == .received)
            args["agent_receipt_phase"] = "completed"
            let done = handler.handle(.init(method: "PATCH", path: "/api/items/\(item.id)", headers: headers,
                                             body: try JSONSerialization.data(withJSONObject: args)))
            let receipt = try #require(store.item(interactionID: id)?.interaction?.agentReceipt)
            #expect(done.statusCode == 200 && receipt.phase == .completed && receipt.declaredByAgent)
            let legacy = try JSONDecoder().decode(TickerAgentReceipt.self, from: Data(#"{"phase":"received"}"#.utf8))
            #expect(!legacy.declaredByAgent)
            let legacyAgentInteraction = try JSONDecoder().decode(
                TickerInteractionState.self,
                from: Data(#"{"interactionID":"leg-1","status":"responded","agentReceipt":{"phase":"received"}}"#.utf8)
            )
            #expect(legacyAgentInteraction.agentReceipt?.declaredByAgent == true)
            let legacyTransportInteraction = try JSONDecoder().decode(
                TickerInteractionState.self,
                from: Data(#"{"interactionID":"leg-2","status":"responded","deliveredToAgentAt":0,"agentReceipt":{"phase":"received","detail":"Agente recebeu ao vivo (SSE)","updatedAt":0}}"#.utf8)
            )
            #expect(legacyTransportInteraction.agentReceipt?.declaredByAgent == false)
            let legacyPostDeliveryAgentReceipt = try JSONDecoder().decode(
                TickerInteractionState.self,
                from: Data(#"{"interactionID":"leg-3","status":"responded","deliveredToAgentAt":0,"agentReceipt":{"phase":"received","detail":"Confirmado pelo agente","updatedAt":5}}"#.utf8)
            )
            #expect(legacyPostDeliveryAgentReceipt.agentReceipt?.declaredByAgent == true)
            let legacyPostDeliveryMinimalReceipt = try JSONDecoder().decode(
                TickerInteractionState.self,
                from: Data(#"{"interactionID":"leg-4","status":"responded","deliveredToAgentAt":0,"agentReceipt":{"phase":"received","updatedAt":1}}"#.utf8)
            )
            #expect(legacyPostDeliveryMinimalReceipt.agentReceipt?.declaredByAgent == true)
            #expect(!TickerAgentReceipt(phase: .failed).allows(.received))
            args["agent_receipt_phase"] = "received"
            let late = handler.handle(.init(method: "PATCH", path: "/api/items/\(item.id)", headers: headers,
                                             body: try JSONSerialization.data(withJSONObject: args)))
            #expect(late.statusCode == 409)
            let replay = await handler.handleAsync(.init(method: "POST", path: "/mcp", headers: headers,
                                                         body: try JSONSerialization.data(withJSONObject: rpc)))
            let envelope = try #require(JSONSerialization.jsonObject(with: replay.body) as? [String: Any])
            #expect((envelope["result"] as? [String: Any])?["isError"] as? Bool == true)
            #expect(store.item(interactionID: id)?.interaction?.agentReceipt == receipt)
        }
    }

    @Test("Waits and reply destinations use the authenticated owner and require fresh evidence")
    func verifiedEvents() async throws {
        try await isolated { store, defaults, target in
            let config = TickerConfigStore(defaults: defaults)
            config.requireAuthToken = true
            let principals = TickerPrincipalStore(defaults: defaults, secretStore: TickerInMemoryPrincipalSecretStore())
            let owner = principals.createPrincipal(name: "Atlas", scope: .tickerOnly)
            let handler = TickerMCPHandler(store: store, config: config, principalStore: principals)
            let headers = ["Authorization": "Bearer \(owner.rawToken)", "Content-Type": "application/json"]
            #expect(store.returns.wait(for: target, matching: .init(sourceContains: "Claude", kind: .agentResult)))
            let result = handler.handle(.init(method: "POST", path: "/api/items", headers: headers,
                body: Data(#"{"text":"Pronto","source":"Claude","message_type":"result"}"#.utf8)))
            let event = try #require(store.items.first)
            #expect(result.statusCode == 201 && store.returns.isWaiting(target))
            #expect(event.source == "Claude" && event.authenticatedPrincipalID == owner.record.id)
            #expect(TickerStore(storageURL: store.storageURL).items.first?.authenticatedSource == "Atlas")
            let posted = handler.handle(.init(method: "POST", path: "/api/interactions", headers: headers,
                body: Data(#"{"text":"Revisar?","source":"Claude","actions":[{"id":"ok","label":"OK"}]}"#.utf8)))
            let card = try #require(store.items.first)
            #expect(posted.statusCode == 201 && card.interaction?.provenance == "Atlas" && card.source == "Claude")
            #expect(store.returns.wait(for: target, matching: .init(sourceContains: "Atlas", kind: .agentResult)))
            store.returns.reconcile(store.items, event: event, decisions: store.decisions)
            store.updateItem(id: event.id, priority: .urgent)
            store.updateItem(id: event.id, details: "Apenas detalhes no resultado antigo")
            #expect(store.returns.isWaiting(target))
            store.updateItem(id: event.id, text: "Novo resultado")
            #expect(store.returns.condition(for: target)?.triggerSource == "Atlas")
            let noErrPost = handler.handle(.init(method: "POST", path: "/api/items", headers: headers,
                body: Data(#"{"text":"Tudo limpo","source":"Claude","message_type":"no_pending_errors"}"#.utf8)))
            let noErrEvent = try #require(store.items.first)
            #expect(noErrPost.statusCode == 201)
            #expect(store.returns.wait(for: target, matching: .init(sourceContains: "Atlas", kind: .noPendingErrors)))
            store.updateItem(id: noErrEvent.id, details: "Apenas edição")
            store.updateItem(id: noErrEvent.id, text: "Edição de texto sem novo status")
            #expect(store.returns.isWaiting(target))
            store.updateItem(id: card.id, receipt: .init(phase: .completed, declaredByAgent: true))
            #expect(store.returns.wait(for: target, matching: .init(sourceContains: "Atlas", kind: .agentResult)))
            store.updateItem(id: card.id, details: "Apenas edição")
            #expect(store.returns.isWaiting(target))
        }
    }

    @Test("Local evidence and attached text strip credentials before truncation")
    func redaction() async throws {
        try await isolated { store, _, item in
            let secrets = """
            Bearer sensitive sk-sensitive ghp_sensitive github_pat_sensitive AKIAsensitive
            api_key=sensitive password="sensitive phrase" token=sensitive access_token=Bearer sensitive
            client_secret="sensitive_oauth" Authorization: Basic c2Vuc2l0aXZlOnNlY3JldA==
            https://admin:sensitive@example.com/hook
            -----BEGIN RSA PRIVATE KEY-----
            sensitive
            -----END RSA PRIVATE KEY-----
            """
            let blockInteraction = TickerInteractionState(
                actions: [.init(id: "ok", label: "OK")],
                blocks: [
                    .callout(id: "b1", tone: .info, title: "OAuth", body: "{\"client_secret\":\n\"sensitive_multiline\", \"secret\": {\"nested\": \"sensitive_nested_obj\"}} \"{\\\"secret\\\":{\\\"a\\\":\\\"end\\\\\\\\\\\" ,\\\"b\\\":\\\"sensitive}tail_secret\\\"}}\" client_secret=\"sensitive_block\""),
                    .keyValue(id: "b2", title: "Config", rows: [.init(label: "client_secret", value: "sensitive_kv")])
                ],
                threadMessages: [
                    .init(role: .agent, author: "Agent", text: "{\"client_secret\":\n\"sensitive_msg\", \"credentials\": [\"sensitive_array_item\"]} Authorization: Basic c2Vuc2l0aXZlOnNlY3JldA==")
                ]
            )
            let card = try #require(store.post(text: "Evidência", details: secrets, source: "Bearer sensitive", interaction: blockInteraction))
            let context = TickerConnectedContext(references: [TickerContextSource(card: card).id], store: store)
            #expect(!card.observerEvidence.contains("sensitive") && !card.observerEvidence.contains("tail_secret") && !card.observerEvidence.contains("c2Vuc2l0aXZl"))
            #expect(!context.text.contains("sensitive") && !context.text.contains("tail_secret") && !context.text.contains("c2Vuc2l0aXZl") && context.text.contains("Evidência"))
            #expect(!TickerLocalObserverEngine.prompt(card, context: secrets).contains("sensitive") && !TickerLocalObserverEngine.prompt(card, context: secrets).contains("tail_secret"))
            #expect(!TickerLocalObserverEngine.prompt(card, context: secrets).contains("c2Vuc2l0aXZl"))
        }
    }

    @Test("Opening a decision invalidates delayed commands, protects edits from hide and freezes obsolete forms")
    func editing() async throws {
        try await isolated { store, defaults, item in
            let state = MiniBoxSurfaceState(defaults: defaults)
            let config = TickerConfigStore(defaults: defaults)
            config.isHUDVisible = true
            config.requireAuthToken = false
            let hud = TickerHUDController(store: store, config: config, deckStore: .init(defaults: defaults),
                                          state: state, defaults: defaults)
            let generation = hud.selectionGeneration
            hud.open(item)
            let draft = store.decisions.draft(for: item)
            draft.inputText = "Manter"
            let handler = TickerMCPHandler(store: store, config: config, surfaceState: state,
                                           onSetHUDVisible: { _ in Issue.record("Interrupted editing") })
            let rpc = #"{"jsonrpc":"2.0","id":1,"method":"tools/call","params":{"name":"ticker_set_visible","arguments":{"visible":false}}}"#
            let response = await handler.handleAsync(.init(method: "POST", path: "/mcp",
                headers: ["Content-Type": "application/json"], body: Data(rpc.utf8)))
            #expect(String(decoding: response.body, as: UTF8.self).contains("suppressed_while_editing"))
            #expect(config.isHUDVisible && state.isUserEditing && !hud.canApplyCommand(generation))
            hud.hideHUD()
            #expect(!state.isUserEditing && !hud.canApplyCommand(generation))
            #expect(store.decisions.draft(for: item).inputText == "Manter")
            hud.open(item)
            let updated = try #require(store.updateItem(id: item.id, text: "Novo pedido"))
            #expect(draft.isSuperseded && hud.frozenItems?.first?.text == item.text)
            #expect(store.decisions.commit(draft, actionID: "go", explicitClick: true, store: store) == nil)
            hud.open(item)
            let fresh = store.decisions.draft(for: updated)
            #expect(!fresh.isSuperseded && fresh.inputText.isEmpty)
            store.updateInteraction(interactionID: try #require(updated.interaction?.interactionID)) { $0.status = .cancelled }
            #expect(fresh.isSuperseded)
        }
    }

    @Test("A question sent while an item is open reaches Prism, and an undeliverable one comes back")
    func commandWithOpenItem() async throws {
        try await isolated { store, defaults, item in
            let hud = TickerHUDController(store: store, config: .init(defaults: defaults), deckStore: .init(defaults: defaults),
                                          state: MiniBoxSurfaceState(defaults: defaults), defaults: defaults)
            hud.open(item)
            hud.openCommand()
            hud.command = "Por que isso falhou?"
            hud.sendCommand()
            #expect(hud.command == "Por que isso falhou?" && hud.commandOpen)

            let (sent, continuation) = AsyncStream<(String, UUID?, Bool)>.makeStream()
            hud.routeCommand = { [weak hud] text, item, generation in
                continuation.yield((text, item?.id, hud?.canApplyCommand(generation) == true))
                continuation.finish()
            }
            hud.sendCommand()
            #expect(hud.command.isEmpty && hud.state.isUserEditing && hud.state.selectedItemID == item.id)
            var received: [(String, UUID?, Bool)] = []
            for await value in sent { received.append(value) }
            #expect(received.count == 1 && received.first?.0 == "Por que isso falhou?")
            #expect(received.first?.1 == item.id && received.first?.2 == true)
        }
    }

    @Test("With automatic switching off, an app profile never changes the Ticker layout, filters or channels")
    func profileWithAutoSwitchOff() async throws {
        try await isolated { store, defaults, _ in
            let config = TickerConfigStore(defaults: defaults)
            let mode = TickerHUDModeStore(defaults: defaults)
            let app = TickerMiniApp(store: store, config: config, startServerAutomatically: false)
            let hud = app.hudController
            let original = hud.rule
            let originalMode = mode.viewMode
            config.isHUDVisible = true
            var profile = MiniBoxAppProfile(bundleIdentifier: "com.google.Chrome", appName: "Chrome", tickerBehavior: .hidden,
                                             focusChannels: ["qa"])
            profile.surfaceRule = .init(frame: .init(x: 10, y: 20, width: 510, height: 300), filters: [.pending], mute: true)
            @MainActor func activate(autoSwitch: Bool) {
                app.applyAppContextSnapshot(.init(bundleIdentifier: "com.google.Chrome", appName: "Chrome", appPath: nil,
                    profile: profile, isContextEngineEnabled: true, autoSwitchTickerLayout: autoSwitch),
                    urgencyStore: TickerUrgencyStore(defaults: defaults), modeStore: mode)
            }
            activate(autoSwitch: false)
            #expect(hud.rule == original && !hud.hasProfileFrame && mode.viewMode == originalMode)
            #expect(config.appContextFocusChannels.isEmpty && config.isHUDVisible && !app.isHUDSuppressedByAppProfile)
            activate(autoSwitch: true)
            #expect(hud.rule == profile.surfaceRule && config.appContextFocusChannels == ["qa"] && !config.isHUDVisible)
            activate(autoSwitch: false)
            #expect(hud.rule == original && config.appContextFocusChannels.isEmpty && config.isHUDVisible)
        }
    }

    @Test("A whole app transition waits for the editor and restores the docked baseline")
    func profileTransition() async throws {
        try await isolated { store, defaults, item in
            let config = TickerConfigStore(defaults: defaults)
            let urgency = TickerUrgencyStore(defaults: defaults)
            let mode = TickerHUDModeStore(defaults: defaults)
            let app = TickerMiniApp(store: store, config: config, startServerAutomatically: false)
            let hud = app.hudController
            let original = hud.rule
            #expect(original.frame != nil)
            config.isHUDVisible = true
            urgency.dndEnabled = false
            var profile = MiniBoxAppProfile(bundleIdentifier: "test.app", appName: "Test", tickerBehavior: .hidden,
                                             enableDND: true, focusChannels: ["qa"])
            profile.surfaceRule = .init(frame: .init(x: 10, y: 20, width: 510, height: 300), filters: [.pending], mute: true)
            @MainActor func apply(_ value: MiniBoxAppProfile?) {
                app.applyAppContextSnapshot(.init(bundleIdentifier: "test.app", appName: "Test", appPath: nil,
                    profile: value, isContextEngineEnabled: true), urgencyStore: urgency, modeStore: mode)
            }
            hud.open(item)
            apply(profile)
            #expect(config.isHUDVisible && !urgency.dndEnabled && hud.rule == original && config.appContextFocusChannels.isEmpty)
            hud.closeDetail()
            #expect(!config.isHUDVisible && urgency.dndEnabled && hud.rule == profile.surfaceRule)
            #expect(config.appContextFocusChannels == ["qa"])
            apply(nil)
            #expect(config.isHUDVisible && !urgency.dndEnabled && hud.rule == original)

            // Docking mid-edit must keep editing state and defer the pending app profile until editing finishes.
            let wasDetached = MiniBoxUnifiedSurfaceBus.shared.detached
            defer {
                if wasDetached { MiniBoxUnifiedSurfaceBus.shared.detach() }
                else { MiniBoxUnifiedSurfaceBus.shared.dock(reveal: false) }
            }
            hud.open(item)
            apply(profile)
            MiniBoxUnifiedSurfaceBus.shared.dock(reveal: false)
            app.setDetached(false)
            #expect(hud.state.isUserEditing && !urgency.dndEnabled && hud.rule == original && config.appContextFocusChannels.isEmpty)
            hud.closeDetail()
            #expect(urgency.dndEnabled && hud.rule == profile.surfaceRule && config.appContextFocusChannels == ["qa"])
            apply(nil)
            #expect(!urgency.dndEnabled && hud.rule == original)

            // Frame-only rules must preserve unrelated live filters/mute, including changes made while active before switching to a fuller profile.
            hud.state.pinnedFilters = [.source("Codex")]
            hud.state.muteInformational = true
            var frameOnly = MiniBoxAppProfile(bundleIdentifier: "test.frame", appName: "FrameOnly")
            frameOnly.surfaceRule = .init(frame: .init(x: 30, y: 40, width: 520, height: 340))
            #expect(frameOnly.surfaceRule?.filters == nil && frameOnly.surfaceRule?.mute == nil)
            apply(frameOnly)
            #expect(hud.state.pinnedFilters == [.source("Codex")] && hud.state.muteInformational)
            hud.state.pinnedFilters = [.source("Claude")]
            hud.state.muteInformational = false
            apply(profile)
            #expect(hud.state.pinnedFilters == [.pending] && hud.state.muteInformational)
            apply(nil)
            #expect(hud.state.pinnedFilters == [.source("Claude")] && !hud.state.muteInformational)
        }
    }

    @Test("Example edits merge and undo against the live app profile")
    func mergeExample() async throws {
        try await isolated { _, defaults, _ in
            let apps = MiniBoxAppContextStore(defaults: defaults, observeWorkspace: false)
            apps.handleAppActivation(bundleIdentifier: "test.example", appName: "Test", appPath: nil)
            let before = MiniBoxSurfaceRule(frame: nil, filters: [], mute: false)
            let after = MiniBoxSurfaceRule(frame: nil, filters: [.pending], mute: false)
            apps.suggestSurface(before: before, after: after)
            apps.acceptSurface()
            var live = try #require(apps.activeProfile)
            live.notes = "Manter"
            apps.upsertProfile(live)
            _ = apps.undoSurface()
            #expect(apps.activeProfile?.notes == "Manter" && apps.activeProfile?.pinnedFilters == nil)
            apps.suggestSurface(before: before, after: after)
            live = try #require(apps.activeProfile)
            live.muteInformational = true
            live.enableDND = true
            apps.upsertProfile(live)
            apps.acceptSurface()
            #expect(apps.activeProfile?.enableDND == true && apps.activeProfile?.muteInformational == true)
            _ = apps.undoSurface()
            #expect(apps.activeProfile == live)
        }
    }

    @Test("All pending items are reachable, deep changes are reported and removed checkpoints disappear")
    func filtersAndReads() async throws {
        try await isolated { store, defaults, item in
            let state = MiniBoxSurfaceState(defaults: defaults)
            let hud = TickerHUDController(store: store, config: .init(defaults: defaults), deckStore: .init(defaults: defaults),
                                          state: state, defaults: defaults)
            let body = String(repeating: "x", count: 1500)
            let other = try #require(store.post(text: "Outro", fullContent: body, interaction: .init(actions: [.init(id: "ok", label: "OK")])))
            state.pinnedFilters = [.search("Publicar"), .search("Outro")]
            #expect(hud.visibleItems.count == 2)
            state.pinnedFilters = [.search("ausente")]
            #expect(hud.outside.count == 2)
            hud.revealOutside()
            #expect(state.selectedItemID == nil && hud.visibleItems.count == 2 && hud.reads.count == 0)
            hud.open(other)
            store.updateItem(id: other.id, fullContent: body + "fim", priority: .breaking)
            hud.open(other)
            #expect(hud.detailChanges.contains { $0.label == "Conteúdo" })
            store.dismiss(id: other.id)
            #expect(hud.reads.count == 0)
            hud.open(item)
            store.clear()
            #expect(TickerReadDiffEngine(defaults: defaults).count == 0)
        }
    }

    @Test("Wait input and persistence are bounded and failed board writes cannot publish a post")
    func boundsAndRollback() async throws {
        try await isolated { store, defaults, item in
            #expect(!store.returns.wait(for: item, matching: .init(sourceContains: "A", requiredText: String(repeating: "a", count: 161))))
            for _ in 0..<64 {
                let target = TickerItem(text: "A", interaction: item.interaction)
                #expect(store.returns.wait(for: target, matching: .init(sourceContains: "A")))
            }
            #expect(!TickerReturnConditionEngine(defaults: defaults).wait(for: item, matching: .init(sourceContains: "A")))
            let original = store.items
            store.onItemPosted = { _, _ in Issue.record("Unsaved event") }
            try FileManager.default.removeItem(at: store.storageURL)
            try FileManager.default.createDirectory(at: store.storageURL, withIntermediateDirectories: false)
            #expect(store.post(text: "Falha") == nil && store.items == original)
        }
    }

    @Test("Live Splash discovery reads active loopback lock files and ignores dead PIDs or remote hosts")
    func splashDiscovery() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("splash-rt-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let livePID = ProcessInfo.processInfo.processIdentifier
        try Data(#"{"pid":\#(livePID),"port":8001,"host":"127.0.0.1"}"#.utf8)
            .write(to: dir.appendingPathComponent("serve-8001.lock"))
        try Data(#"{"pid":999999,"port":8000,"host":"127.0.0.1"}"#.utf8)
            .write(to: dir.appendingPathComponent("serve-8000.lock"))
        try Data(#"{"pid":\#(livePID),"port":8002,"host":"0.0.0.0"}"#.utf8)
            .write(to: dir.appendingPathComponent("serve-8002.lock"))
        try Data(#"{"pid":\#(livePID),"port":8003,"host":"::1"}"#.utf8)
            .write(to: dir.appendingPathComponent("serve-8003.lock"))
        try Data(#"{"pid":99999999999999,"port":8004,"host":"127.0.0.1"}"#.utf8)
            .write(to: dir.appendingPathComponent("serve-8004.lock"))

        let endpoints = MiniBoxAIBackend.discoveredSplashEndpoints(runtimeDirectory: dir)
        #expect(endpoints.contains("http://127.0.0.1:8001/v1"))
        #expect(endpoints.contains("http://[::1]:8003/v1"))
        #expect(!endpoints.contains("http://127.0.0.1:8000/v1"))
        #expect(!endpoints.contains("http://0.0.0.0:8002/v1"))
        #expect(!endpoints.contains("http://127.0.0.1:8004/v1"))
    }
}
