import Foundation
import MiniBoxCore
import Testing
import TickerTool

@Suite("Ticker Receipts, Heartbeat, Batch Ack & Reply Drafts")
struct TickerReceiptAndReplyDraftTests {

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

    // MARK: - 1. Closed-Loop AgentReceipt (Codable + MCP ticker_update + REST PATCH Ownership)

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
                "full_content": "Staging deploy build #418: 234 tests green, zero migrations, rollback tag v4.0.0-rc1 ready.\n" + radarPostContext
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

    // MARK: - 2. Live Agent Presence & ticker_heartbeat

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
                "text": "Review release notes", "full_content": radarPostContext,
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

    // MARK: - 3. Safe Batch read_ack Confirmation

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

    // MARK: - 4. Voice / Natural-Language draftReply Offline Resolution

    @Test("TickerReplyDrafter.draftReply selects only real existing actionIDs and extracts notes cleanly offline")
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
            await TickerReplyDrafter.draftReply(
                for: approvalItem,
                instruction: "Rejeitar: falta rollback automático no deploy"
            )
        )
        #expect(rejectDraft.actionID == "reject")
        #expect(rejectDraft.note == "falta rollback automático no deploy")
        #expect(!rejectDraft.confidenceLabel.isEmpty)

        let approveDraft = try #require(
            await TickerReplyDrafter.draftReply(
                for: approvalItem,
                instruction: "Aprovar, mas monitora latência nos primeiros 5 min"
            )
        )
        #expect(approveDraft.actionID == "approve")
        #expect(approveDraft.note == "mas monitora latência nos primeiros 5 min")

        let holdDraft = try #require(
            await TickerReplyDrafter.draftReply(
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
            await TickerReplyDrafter.draftReply(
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
            await TickerReplyDrafter.draftReply(for: ackItem, instruction: "ok")
        )
        #expect(okDraft.actionID == "ack")
        #expect(okDraft.note.isEmpty)

        // Non-interactive item returns nil cleanly
        let plainItem = TickerItem(text: "Plain info item", source: "Bot", channel: "general")
        let nilDraft = await TickerReplyDrafter.draftReply(for: plainItem, instruction: "aprovar")
        #expect(nilDraft == nil)
    }
}
