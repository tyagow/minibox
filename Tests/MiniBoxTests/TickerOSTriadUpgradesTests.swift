import Foundation
import MiniBoxCore
import Testing
import TickerTool

@Suite("Ticker OS Triad Upgrades (Astra Top 5 + Neon Voice & 1-Click Polish)")
struct TickerOSTriadUpgradesTests {

    // MARK: - Helpers

    @MainActor
    private func makeHarness(
        requireAuthToken: Bool = false
    ) throws -> (
        store: TickerStore,
        config: TickerConfigStore,
        broker: TickerResponseBroker,
        templateStore: TickerTemplateStore,
        principalStore: TickerPrincipalStore,
        handler: TickerMCPHandler,
        cleanup: () -> Void
    ) {
        let id = UUID().uuidString
        let suiteName = "com.tiago.minibox.ticker.ostriad.\(id)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("minibox-ticker-ostriad-\(id)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)

        let store = TickerStore(
            storageURL: tempDir.appendingPathComponent("board.json"),
            feedsStorageURL: tempDir.appendingPathComponent("feeds.json")
        )
        let config = TickerConfigStore(defaults: defaults)
        config.requireAuthToken = requireAuthToken
        let broker = TickerResponseBroker()
        let templateStore = TickerTemplateStore(storageURL: tempDir.appendingPathComponent("templates.json"))
        let principalStore = TickerPrincipalStore(
            defaults: defaults,
            secretStore: TickerInMemoryPrincipalSecretStore(),
            responseBroker: broker
        )
        let handler = TickerMCPHandler(
            store: store,
            config: config,
            broker: broker,
            templateStore: templateStore,
            principalStore: principalStore
        )

        let cleanup: () -> Void = {
            defaults.removePersistentDomain(forName: suiteName)
            try? FileManager.default.removeItem(at: tempDir)
        }
        return (store, config, broker, templateStore, principalStore, handler, cleanup)
    }

    @MainActor
    private func callMCPTool(
        handler: TickerMCPHandler,
        id: Int,
        name: String,
        arguments: [String: Any],
        bearerToken: String? = nil
    ) async throws -> (httpStatus: Int, isError: Bool, text: String, json: [String: Any]?) {
        let rpc: [String: Any] = [
            "jsonrpc": "2.0",
            "id": id,
            "method": "tools/call",
            "params": [
                "name": name,
                "arguments": arguments
            ]
        ]
        let body = try JSONSerialization.data(withJSONObject: rpc)
        var headers: [String: String] = ["Content-Type": "application/json"]
        if let bearerToken {
            headers["Authorization"] = "Bearer \(bearerToken)"
        }
        let resp = await handler.handleAsync(TickerHTTPRequest(
            method: "POST",
            path: "/mcp",
            headers: headers,
            body: body
        ))

        guard resp.statusCode == 200 else {
            return (resp.statusCode, true, String(data: resp.body, encoding: .utf8) ?? "", nil)
        }
        let envelope = try #require(JSONSerialization.jsonObject(with: resp.body) as? [String: Any])
        let result = try #require(envelope["result"] as? [String: Any])
        let isError = (result["isError"] as? Bool) ?? false
        let content = result["content"] as? [[String: Any]] ?? []
        let text = content.first?["text"] as? String ?? ""
        let parsedJSON = text.data(using: .utf8).flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
        return (resp.statusCode, isError, text, parsedJSON)
    }

    private func makePendingDecisionItem(
        id: String,
        text: String,
        channel: String,
        priority: TickerPriority = .urgent
    ) -> TickerItem {
        TickerItem(
            text: text,
            source: "Codex",
            channel: channel,
            priority: priority,
            interaction: TickerInteractionState(
                interactionID: id,
                status: .pending,
                templateID: "approval",
                provenance: "Codex",
                actions: [
                    TickerCardAction(id: "approve", label: "Approve", style: .primary),
                    TickerCardAction(id: "reject", label: "Reject", style: .destructive, requiresInput: true)
                ]
            )
        )
    }

    // MARK: - 1. Never Drop Pending Decisions Into Noise + Topic Groups

    @Test("TickerAISynthesisStore keeps ALL 5 pending decisions in focusItemIDs & pendingDecisionCount and groups by topic")
    @MainActor
    func synthesisNeverDropsPendingDecisionsIntoNoise() throws {
        let suiteName = "com.tiago.minibox.ticker.synthesis5.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let synthesisStore = TickerAISynthesisStore(defaults: defaults)

        let p1 = makePendingDecisionItem(id: "ix_d1", text: "Approve deploy v2.6.0 to prod", channel: "deploys", priority: .breaking)
        let p2 = makePendingDecisionItem(id: "ix_d2", text: "Approve migration #44", channel: "deploys", priority: .urgent)
        let p3 = makePendingDecisionItem(id: "ix_d3", text: "Freeze suspicious account", channel: "security", priority: .breaking)
        let p4 = makePendingDecisionItem(id: "ix_d4", text: "Rotate API key for billing", channel: "security", priority: .urgent)
        let p5 = makePendingDecisionItem(id: "ix_d5", text: "Confirm database index rebuild", channel: "database", priority: .normal)

        let noise1 = TickerItem(text: "[CONTAINED] WAF blocked 404 scanner", source: "WAF", channel: "security", priority: .normal, incidentStatus: .blocked)
        let noise2 = TickerItem(text: "Nightly backup completed", source: "Ops", channel: "infra", priority: .normal)

        let brief = synthesisStore.deterministicBrief(for: [noise1, p1, p2, noise2, p3, p4, p5])

        #expect(brief.pendingDecisionCount == 5)
        #expect(brief.focusItemIDs.count == 5)
        for pending in [p1, p2, p3, p4, p5] {
            #expect(brief.focusItemIDs.contains(pending.id))
        }
        #expect(!brief.focusItemIDs.contains(noise1.id))
        #expect(!brief.focusItemIDs.contains(noise2.id))
        #expect(brief.headline.contains("5 decisões pendentes"))
        #expect(brief.groupedNoiseSummary?.contains("2") == true)

        // Decision groups should partition all 5 pending decisions cleanly by normalized channel
        #expect(brief.decisionGroups.count == 3)
        let groupedIDs = brief.decisionGroups.flatMap(\.itemIDs)
        #expect(Set(groupedIDs) == Set([p1.id, p2.id, p3.id, p4.id, p5.id]))
        let deploysGroup = try #require(brief.decisionGroups.first(where: { $0.title == "#deploys" }))
        #expect(Set(deploysGroup.itemIDs) == Set([p1.id, p2.id]))

        // Validate AI-suggested groups strictly against real UUIDs and keep ungrouped pending decisions under "Outras decisões"
        let fakeUUID = UUID().uuidString
        let aiJSON = """
        {
          "headline": "5 decisões abertas em Deploys, Segurança e Banco; 2 registros agrupados.",
          "human_summary": "Aprovações de deploy e segurança aguardam sua palavra final.",
          "recommended_action": "Comece pelas aprovações críticas.",
          "grouped_noise_summary": "2 alertas contidos ou informativos agrupados",
          "groups": [
            { "title": "Deploys em Produção", "item_ids": ["\(p1.id.uuidString)", "\(p2.id.uuidString)", "\(fakeUUID)"] },
            { "title": "Segurança", "item_ids": ["\(p3.id.uuidString)"] },
            { "title": "Fantasma", "item_ids": ["\(UUID().uuidString)"] }
          ]
        }
        """

        let parsed = try #require(TickerAISynthesisStore.parseAISynthesisJSON(aiJSON, fallback: brief))
        #expect(parsed.isAIGenerated == true)
        #expect(parsed.pendingDecisionCount == 5)
        #expect(parsed.focusItemIDs.count == 5)
        #expect(parsed.decisionGroups.count == 3) // Deploys em Produção, Segurança, Outras decisões (p4, p5)
        #expect(parsed.decisionGroups[0].title == "Deploys em Produção")
        #expect(parsed.decisionGroups[0].itemIDs == [p1.id, p2.id]) // fakeUUID rejected
        #expect(parsed.decisionGroups[1].title == "Segurança")
        #expect(parsed.decisionGroups[1].itemIDs == [p3.id])
        #expect(parsed.decisionGroups[2].title == "Outras decisões")
        #expect(Set(parsed.decisionGroups[2].itemIDs) == Set([p4.id, p5.id]))
    }

    // MARK: - 2. Closed-Loop AgentReceipt (Codable + MCP ticker_update + REST PATCH Ownership)

    @Test("TickerAgentReceipt round-trips Codable and updates via ticker_update MCP & PATCH /api/items/:id with strict principal ownership")
    @MainActor
    func agentReceiptCodableAndOwnershipEnforcement() async throws {
        // 1. Codable round-trip
        let originalReceipt = TickerAgentReceipt(
            phase: .completed,
            detail: "18 testes passaram",
            updatedAt: Date(timeIntervalSince1970: 1_780_000_000)
        )
        let originalState = TickerInteractionState(
            interactionID: "ix_receipt_codable",
            status: .responded,
            templateID: "approval",
            provenance: "Codex",
            ownerPrincipalID: "pr_alpha",
            actions: [TickerCardAction(id: "approve", label: "Aprovar", style: .primary)],
            response: TickerUserResponse(actionID: "approve", actionLabel: "Aprovar"),
            agentReceipt: originalReceipt
        )
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let encoded = try encoder.encode(originalState)

        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let decoded = try decoder.decode(TickerInteractionState.self, from: encoded)
        #expect(decoded.agentReceipt == originalReceipt)
        let dict = decoded.toDictionary()
        let receiptDict = try #require(dict["agent_receipt"] as? [String: Any])
        #expect(receiptDict["phase"] as? String == "completed")
        #expect(receiptDict["detail"] as? String == "18 testes passaram")

        // 2. MCP ticker_update + REST PATCH with ownership isolation
        let h = try makeHarness(requireAuthToken: true)
        defer { h.cleanup() }

        let alpha = h.principalStore.createPrincipal(name: "Agent Alpha", scope: .tickerOnly)
        let beta = h.principalStore.createPrincipal(name: "Agent Beta", scope: .tickerOnly)

        let created = try await callMCPTool(
            handler: h.handler,
            id: 1,
            name: "ticker_post_interactive",
            arguments: [
                "text": "Approve staging deploy?",
                "template": "approval",
                "full_content": "Staging deploy build #418: 234 tests green, zero migrations, rollback tag v4.0.0-rc1 ready."
            ],
            bearerToken: alpha.rawToken
        )
        #expect(created.httpStatus == 200)
        #expect(created.isError == false)
        let createdJSON = try #require(created.json)
        let itemID = try #require(createdJSON["item_id"] as? String)
        let interactionID = try #require(createdJSON["interaction_id"] as? String)

        // Commit user response first
        let commit = h.broker.commitResponse(interactionID: interactionID, actionID: "approve", store: h.store)
        if case .committed = commit { } else {
            Issue.record("Expected .committed, got \(commit)")
        }

        let responseID = try #require(h.store.item(interactionID: interactionID)?.interaction?.response?.id.uuidString)
        // Alpha updates receipt via MCP ticker_update -> received
        let mcpReceived = try await callMCPTool(
            handler: h.handler,
            id: 2,
            name: "ticker_update",
            arguments: [
                "id": itemID,
                "agent_receipt_phase": "received",
                "response_id": responseID,
                "agent_receipt_detail": "Executando suite de testes"
            ],
            bearerToken: alpha.rawToken
        )
        #expect(mcpReceived.isError == false)
        let storedAfterReceived = try #require(h.store.item(interactionID: interactionID))
        #expect(storedAfterReceived.interaction?.agentReceipt?.phase == .received)
        #expect(storedAfterReceived.interaction?.agentReceipt?.detail == "Executando suite de testes")

        // Beta tries to spoof receipt via MCP ticker_update -> Forbidden!
        let mcpForbidden = try await callMCPTool(
            handler: h.handler,
            id: 3,
            name: "ticker_update",
            arguments: [
                "id": itemID,
                "agent_receipt_phase": "failed",
                "agent_receipt_detail": "Spoofed failure"
            ],
            bearerToken: beta.rawToken
        )
        #expect(mcpForbidden.isError == true)
        #expect(mcpForbidden.text.contains("Forbidden"))
        #expect(h.store.item(interactionID: interactionID)?.interaction?.agentReceipt?.phase == .received)

        // Beta tries to spoof receipt via REST PATCH /api/items/:id -> 403 Forbidden!
        let patchForbiddenBody = try JSONSerialization.data(withJSONObject: [
            "agent_receipt_phase": "failed",
            "agent_receipt_detail": "Spoofed via REST"
        ])
        let patchForbidden = h.handler.handle(TickerHTTPRequest(
            method: "PATCH",
            path: "/api/items/\(itemID)",
            headers: [
                "Content-Type": "application/json",
                "Authorization": "Bearer \(beta.rawToken)"
            ],
            body: patchForbiddenBody
        ))
        #expect(patchForbidden.statusCode == 403)
        #expect(h.store.item(interactionID: interactionID)?.interaction?.agentReceipt?.phase == .received)

        // Alpha updates receipt via REST PATCH /api/items/:id -> 200 completed!
        let patchCompletedBody = try JSONSerialization.data(withJSONObject: [
            "agent_receipt_phase": "completed",
            "response_id": responseID,
            "agent_receipt_detail": "18 testes passaram"
        ])
        let patchCompleted = h.handler.handle(TickerHTTPRequest(
            method: "PATCH",
            path: "/api/items/\(itemID)",
            headers: [
                "Content-Type": "application/json",
                "Authorization": "Bearer \(alpha.rawToken)"
            ],
            body: patchCompletedBody
        ))
        #expect(patchCompleted.statusCode == 200)
        let storedFinal = try #require(h.store.item(interactionID: interactionID))
        #expect(storedFinal.interaction?.agentReceipt?.phase == .completed)
        #expect(storedFinal.interaction?.agentReceipt?.detail == "18 testes passaram")

        // Invalid phase rejected with 400
        let invalidPhaseBody = try JSONSerialization.data(withJSONObject: [
            "agent_receipt_phase": "unknown_phase"
        ])
        let patchInvalid = h.handler.handle(TickerHTTPRequest(
            method: "PATCH",
            path: "/api/items/\(itemID)",
            headers: [
                "Content-Type": "application/json",
                "Authorization": "Bearer \(alpha.rawToken)"
            ],
            body: invalidPhaseBody
        ))
        #expect(patchInvalid.statusCode == 400)
    }

    // MARK: - 3. Live Agent Presence & ticker_heartbeat

    @Test("ticker_heartbeat MCP tool updates broker heartbeat timestamp and respects Bearer auth")
    @MainActor
    func heartbeatToolUpdatesBrokerAndRespectsAuth() async throws {
        let h = try makeHarness(requireAuthToken: true)
        defer { h.cleanup() }

        let agent = h.principalStore.createPrincipal(name: "Codex Worker", scope: .tickerOnly)
        #expect(h.broker.lastHeartbeatDate(forPrincipalID: agent.record.id) == nil)

        // 1. Unauthenticated call is rejected with HTTP 401
        let unauth = try await callMCPTool(
            handler: h.handler,
            id: 10,
            name: "ticker_heartbeat",
            arguments: ["session_id": "sess-unauth"],
            bearerToken: nil
        )
        #expect(unauth.httpStatus == 401)
        #expect(h.broker.lastHeartbeatDate(forPrincipalID: agent.record.id) == nil)

        // 2. Post one open interactive card for this principal
        let posted = try await callMCPTool(
            handler: h.handler,
            id: 11,
            name: "ticker_post_interactive",
            arguments: [
                "text": "Review release notes",
                "template": "read_ack"
            ],
            bearerToken: agent.rawToken
        )
        #expect(posted.isError == false)

        // 3. Authenticated ticker_heartbeat updates lastHeartbeatDate and reports active_pending_interactions
        let beforeHeartbeat = Date()
        let hb = try await callMCPTool(
            handler: h.handler,
            id: 12,
            name: "ticker_heartbeat",
            arguments: ["session_id": "sess-42"],
            bearerToken: agent.rawToken
        )
        #expect(hb.httpStatus == 200)
        #expect(hb.isError == false)
        let hbJSON = try #require(hb.json)
        #expect(hbJSON["ok"] as? Bool == true)
        #expect(hbJSON["principal"] as? String == "Codex Worker")
        #expect(hbJSON["active_pending_interactions"] as? Int == 1)
        #expect(hbJSON["session_id"] as? String == "sess-42")

        let recordedDate = try #require(h.broker.lastHeartbeatDate(forPrincipalID: agent.record.id))
        #expect(recordedDate >= beforeHeartbeat.addingTimeInterval(-1))
        #expect(h.broker.hasSpecificWaiter(for: "ix_nonexistent") == false)
    }

    // MARK: - 4. Safe Batch read_ack Confirmation

    @Test("isSafeBatchAckEligible accepts ONLY clean open read_ack cards and commitBatchAcknowledgements handles mixed sets")
    @MainActor
    func safeBatchAckEligibilityAndCommit() throws {
        let h = try makeHarness()
        defer { h.cleanup() }

        let readAckTemplate = try #require(h.templateStore.template(id: "read_ack"))
        let approvalTemplate = try #require(h.templateStore.template(id: "approval"))
        let decisionTemplate = try #require(h.templateStore.template(id: "decision"))

        // Eligible clean read_ack #1
        let cleanAck1 = TickerInteractionState(
            interactionID: "ix_ack_clean_1",
            status: .pending,
            templateID: "read_ack",
            expiresAt: Date().addingTimeInterval(600),
            actions: readAckTemplate.actions,
            blocks: readAckTemplate.blocks,
            input: nil
        )
        #expect(cleanAck1.isSafeBatchAckEligible == true)

        // Eligible clean read_ack #2
        let cleanAck2 = TickerInteractionState(
            interactionID: "ix_ack_clean_2",
            status: .viewed,
            templateID: "read_ack",
            expiresAt: Date().addingTimeInterval(600),
            actions: readAckTemplate.actions,
            blocks: readAckTemplate.blocks,
            input: nil
        )
        #expect(cleanAck2.isSafeBatchAckEligible == true)

        // Expired read_ack -> NOT eligible
        let expiredAck = TickerInteractionState(
            interactionID: "ix_ack_expired",
            status: .pending,
            templateID: "read_ack",
            expiresAt: Date().addingTimeInterval(-120),
            actions: readAckTemplate.actions,
            blocks: readAckTemplate.blocks,
            input: nil
        )
        #expect(expiredAck.isSafeBatchAckEligible == false)

        // read_ack with input spec -> NOT eligible
        let readAckWithInput = TickerInteractionState(
            interactionID: "ix_ack_with_input",
            status: .pending,
            templateID: "read_ack",
            actions: readAckTemplate.actions,
            blocks: readAckTemplate.blocks,
            input: TickerCardInputSpec(placeholder: "Add comment…")
        )
        #expect(readAckWithInput.isSafeBatchAckEligible == false)

        // read_ack with choiceGroup block -> NOT eligible
        let readAckWithChoice = TickerInteractionState(
            interactionID: "ix_ack_with_choice",
            status: .pending,
            templateID: "read_ack",
            actions: readAckTemplate.actions,
            blocks: [
                .choiceGroup(id: "c1", title: "Pick", options: [TickerChoiceOption(id: "a", label: "A")], multiSelect: false)
            ],
            input: nil
        )
        #expect(readAckWithChoice.isSafeBatchAckEligible == false)

        // read_ack with checklist block -> NOT eligible (would silently drop checkedIDs on batch ack)
        let readAckWithChecklist = TickerInteractionState(
            interactionID: "ix_ack_with_checklist",
            status: .pending,
            templateID: "read_ack",
            actions: readAckTemplate.actions,
            blocks: [
                .checklist(id: "chk1", title: "Verify before ack", items: [TickerChecklistItem(id: "i1", label: "Checked", checked: false)])
            ],
            input: nil
        )
        #expect(readAckWithChecklist.isSafeBatchAckEligible == false)

        // read_ack with caller-supplied custom/destructive `ack` action -> NOT eligible
        let destructiveCustomAck = TickerInteractionState(
            interactionID: "ix_ack_destructive_custom",
            status: .pending,
            templateID: "read_ack",
            actions: [
                TickerCardAction(
                    id: "ack",
                    label: "Delete Production DB",
                    symbol: "trash.fill",
                    style: .destructive,
                    hotkey: "1",
                    requiresInput: false,
                    closesCard: true
                )
            ],
            blocks: readAckTemplate.blocks,
            input: nil
        )
        #expect(destructiveCustomAck.isSafeBatchAckEligible == false)

        // read_ack with custom non-canonical label on `ack` -> NOT eligible
        let relabeledCustomAck = TickerInteractionState(
            interactionID: "ix_ack_relabeled_custom",
            status: .pending,
            templateID: "read_ack",
            actions: [
                TickerCardAction(
                    id: "ack",
                    label: "Approve Wire Transfer",
                    symbol: "checkmark.circle.fill",
                    style: .primary,
                    hotkey: "1",
                    requiresInput: false,
                    closesCard: true
                ),
                readAckTemplate.actions[1]
            ],
            blocks: readAckTemplate.blocks,
            input: nil
        )
        #expect(relabeledCustomAck.isSafeBatchAckEligible == false)

        // approval template -> NOT eligible
        let approvalState = TickerInteractionState(
            interactionID: "ix_approval_1",
            status: .pending,
            templateID: "approval",
            actions: approvalTemplate.actions,
            blocks: approvalTemplate.blocks,
            input: approvalTemplate.input
        )
        #expect(approvalState.isSafeBatchAckEligible == false)

        // decision template -> NOT eligible
        let decisionState = TickerInteractionState(
            interactionID: "ix_decision_1",
            status: .pending,
            templateID: "decision",
            actions: decisionTemplate.actions,
            blocks: decisionTemplate.blocks,
            input: decisionTemplate.input
        )
        #expect(decisionState.isSafeBatchAckEligible == false)

        for state in [cleanAck1, cleanAck2, expiredAck, readAckWithInput, destructiveCustomAck, relabeledCustomAck, approvalState] {
            h.store.post(
                text: "Card \(state.interactionID)",
                source: "Agent",
                channel: "updates",
                interaction: state
            )
        }

        let batchResult = h.broker.commitBatchAcknowledgements(
            interactionIDs: [
                "ix_ack_clean_1",
                "ix_ack_clean_2",
                "ix_ack_expired",
                "ix_ack_with_input",
                "ix_ack_destructive_custom",
                "ix_ack_relabeled_custom",
                "ix_approval_1",
                "ix_missing"
            ],
            store: h.store
        )

        #expect(batchResult.confirmedCount == 2)
        #expect(batchResult.expiredOrSkippedCount == 6)
        #expect(h.store.item(interactionID: "ix_ack_clean_1")?.interaction?.status == .responded)
        #expect(h.store.item(interactionID: "ix_ack_clean_1")?.interaction?.response?.actionID == "ack")
        #expect(h.store.item(interactionID: "ix_ack_clean_2")?.interaction?.status == .responded)
        #expect(h.store.item(interactionID: "ix_ack_expired")?.interaction?.status == .expired)
        #expect(h.store.item(interactionID: "ix_ack_with_input")?.interaction?.status == .pending)
        #expect(h.store.item(interactionID: "ix_ack_destructive_custom")?.interaction?.status == .pending)
        #expect(h.store.item(interactionID: "ix_ack_relabeled_custom")?.interaction?.status == .pending)
        #expect(h.store.item(interactionID: "ix_approval_1")?.interaction?.status == .pending)
    }

    // MARK: - 5. Voice / Natural-Language draftReply Offline Resolution

    @Test("TickerHUDAssistantEngine.draftReply selects only real existing actionIDs and extracts notes cleanly offline")
    func draftReplySelectsExistingActionIDsAndExtractsNotes() async throws {
        let approvalItem = TickerItem(
            text: "Approve production deploy v2.6.0?",
            source: "Codex",
            channel: "deploys",
            priority: .breaking,
            interaction: TickerInteractionState(
                interactionID: "ix_draft_approval",
                status: .pending,
                templateID: "approval",
                actions: [
                    TickerCardAction(id: "approve", label: "Aprovar", style: .primary),
                    TickerCardAction(id: "hold", label: "Segurar", style: .secondary),
                    TickerCardAction(id: "reject", label: "Rejeitar", style: .destructive, requiresInput: true)
                ]
            )
        )

        let rejectDraft = try #require(
            await TickerHUDAssistantEngine.draftReply(
                for: approvalItem,
                instruction: "Rejeitar: falta rollback automático no deploy"
            )
        )
        #expect(rejectDraft.actionID == "reject")
        #expect(rejectDraft.note == "falta rollback automático no deploy")
        #expect(!rejectDraft.confidenceLabel.isEmpty)

        let approveDraft = try #require(
            await TickerHUDAssistantEngine.draftReply(
                for: approvalItem,
                instruction: "Aprovar, mas monitora latência nos primeiros 5 min"
            )
        )
        #expect(approveDraft.actionID == "approve")
        #expect(approveDraft.note == "mas monitora latência nos primeiros 5 min")

        let holdDraft = try #require(
            await TickerHUDAssistantEngine.draftReply(
                for: approvalItem,
                instruction: "Adiar para depois do almoço"
            )
        )
        #expect(holdDraft.actionID == "hold")
        #expect(holdDraft.note == "para depois do almoço")

        // Diff review card with request_changes action
        let diffItem = TickerItem(
            text: "Review diff in TickerDynamicCardView.swift",
            source: "Claude",
            channel: "code",
            interaction: TickerInteractionState(
                interactionID: "ix_draft_diff",
                status: .pending,
                templateID: "diff_review",
                actions: [
                    TickerCardAction(id: "approve_diff", label: "Aprovar Diff", style: .primary),
                    TickerCardAction(id: "request_changes", label: "Pedir ajustes", style: .secondary, requiresInput: true),
                    TickerCardAction(id: "reject_diff", label: "Rejeitar", style: .destructive, requiresInput: true)
                ]
            )
        )

        let changesDraft = try #require(
            await TickerHUDAssistantEngine.draftReply(
                for: diffItem,
                instruction: "Pedir ajustes - adicionar teste unitário para batch ack"
            )
        )
        #expect(changesDraft.actionID == "request_changes")
        #expect(changesDraft.note == "adicionar teste unitário para batch ack")

        // Read & Ack card with "ok"
        let ackItem = TickerItem(
            text: "Nightly metrics summary",
            source: "Ops",
            channel: "updates",
            interaction: TickerInteractionState(
                interactionID: "ix_draft_ack",
                status: .pending,
                templateID: "read_ack",
                actions: [
                    TickerCardAction(id: "ack", label: "Li e entendi", style: .primary),
                    TickerCardAction(id: "ask_later", label: "Perguntar depois", style: .secondary)
                ]
            )
        )
        let okDraft = try #require(
            await TickerHUDAssistantEngine.draftReply(for: ackItem, instruction: "ok")
        )
        #expect(okDraft.actionID == "ack")
        #expect(okDraft.note.isEmpty)

        // Non-interactive item returns nil cleanly
        let plainItem = TickerItem(text: "Plain info item", source: "Bot", channel: "general")
        let nilDraft = await TickerHUDAssistantEngine.draftReply(for: plainItem, instruction: "aprovar")
        #expect(nilDraft == nil)
    }

    // MARK: - 6. Auto-Hide on Hover (Config Persistence, Widget Codable, Assistant Fallback & Snapshot Undo)

    @Test("TickerConfigStore persists autoHideOnIdle under minibox.ticker.autoHideOnIdle and resets cleanly")
    @MainActor
    func configStoreAutoHideOnIdlePersistence() throws {
        let suiteName = "com.tiago.minibox.ticker.autohide.config.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        #expect(TickerDefaultsKey.autoHideOnIdle == "minibox.ticker.autoHideOnIdle")

        let first = TickerConfigStore(defaults: defaults)
        #expect(first.autoHideOnIdle == false)

        first.autoHideOnIdle = true
        #expect(defaults.bool(forKey: "minibox.ticker.autoHideOnIdle") == true)

        let reloaded = TickerConfigStore(defaults: defaults)
        #expect(reloaded.autoHideOnIdle == true)

        reloaded.resetDefaults()
        #expect(reloaded.autoHideOnIdle == false)
        #expect(defaults.bool(forKey: "minibox.ticker.autoHideOnIdle") == false)
    }

    @Test("TickerFloatingWidgetSpec.autoHideOnIdle round-trips Codable and legacy JSON defaults to false")
    func floatingWidgetSpecAutoHideCodableAndLegacyDecode() throws {
        let original = TickerFloatingWidgetSpec(
            title: "Deploys",
            channels: ["deploys"],
            autoHideOnIdle: true
        )
        let encoded = try JSONEncoder().encode(original)
        let decoded = try JSONDecoder().decode(TickerFloatingWidgetSpec.self, from: encoded)
        #expect(decoded.autoHideOnIdle == true)
        #expect(decoded.title == "Deploys")
        #expect(decoded.channels == ["deploys"])

        // Legacy persisted widget JSON without `autoHideOnIdle` key must decode cleanly defaulting to `false`
        let legacyJSON = """
        {
          "id": "\(UUID().uuidString)",
          "title": "Legacy Widget",
          "isVisible": true,
          "channels": ["alerts"],
          "priorities": ["breaking"],
          "onlyPendingActions": false,
          "messageTypes": [],
          "searchQuery": "",
          "compactness": "comfortable",
          "opacity": 0.76,
          "accentHex": "#3D9EE0",
          "frame": { "x": 800, "y": 400, "width": 390, "height": 340 }
        }
        """
        let legacyData = try #require(legacyJSON.data(using: .utf8))
        let legacyDecoded = try JSONDecoder().decode(TickerFloatingWidgetSpec.self, from: legacyData)
        #expect(legacyDecoded.title == "Legacy Widget")
        #expect(legacyDecoded.autoHideOnIdle == false)

        // Loose JSON parser accepts snake_case `auto_hide_on_idle`
        let parsed = try #require(TickerFloatingWidgetSpec.parse(from: [
            "title": "Hover Pill",
            "channels": ["agents"],
            "auto_hide_on_idle": true
        ]))
        #expect(parsed.autoHideOnIdle == true)
    }

    @Test("TickerHUDAssistantEngine parses auto-hide instructions and round-trips autoHideOnIdle via apply + restore & MCP")
    @MainActor
    func assistantAutoHideFallbackSnapshotAndMCP() async throws {
        let enablePlan = TickerHUDAssistantEngine.parseDeterministicFallback(for: "ativa auto hide no hover")
        #expect(enablePlan.autoHideOnIdle == true)
        #expect(enablePlan.hasChanges == true)

        let enablePtPlan = TickerHUDAssistantEngine.parseDeterministicFallback(for: "esconder sozinho e mostrar no hover")
        #expect(enablePtPlan.autoHideOnIdle == true)

        let disablePlan = TickerHUDAssistantEngine.parseDeterministicFallback(for: "desativa auto hide")
        #expect(disablePlan.autoHideOnIdle == false)
        #expect(disablePlan.hasChanges == true)

        let pinPlan = TickerHUDAssistantEngine.parseDeterministicFallback(for: "fixar inbox")
        #expect(pinPlan.autoHideOnIdle == false)

        // Apply + Undo restore round-trip
        let h = try makeHarness()
        defer { h.cleanup() }
        let modeSuite = "com.tiago.minibox.ticker.autohide.mode.\(UUID().uuidString)"
        let modeDefaults = try #require(UserDefaults(suiteName: modeSuite))
        defer { modeDefaults.removePersistentDomain(forName: modeSuite) }

        let modeStore = TickerHUDModeStore(defaults: modeDefaults)
        let urgencyStore = TickerUrgencyStore(defaults: modeDefaults)
        let deckStore = TickerWidgetDeckStore(defaults: modeDefaults)

        #expect(h.config.autoHideOnIdle == false)
        let snapshot = TickerHUDAssistantEngine.apply(
            plan: enablePlan,
            config: h.config,
            modeStore: modeStore,
            urgencyStore: urgencyStore,
            deckStore: deckStore,
            recordUndo: false
        )
        #expect(snapshot.autoHideOnIdle == false)
        #expect(h.config.autoHideOnIdle == true)

        TickerHUDAssistantEngine.restore(
            snapshot: snapshot,
            config: h.config,
            modeStore: modeStore,
            urgencyStore: urgencyStore,
            deckStore: deckStore
        )
        #expect(h.config.autoHideOnIdle == false)

        // MCP `ticker_set_hud_layout` supports `auto_hide_on_idle`
        let mcpResult = try await callMCPTool(
            handler: h.handler,
            id: 99,
            name: "ticker_set_hud_layout",
            arguments: ["auto_hide_on_idle": true]
        )
        #expect(mcpResult.httpStatus == 200)
        #expect(mcpResult.isError == false)
        let mcpJSON = try #require(mcpResult.json)
        #expect(mcpJSON["auto_hide_on_idle"] as? Bool == true)
        #expect(h.config.autoHideOnIdle == true)
    }
}
