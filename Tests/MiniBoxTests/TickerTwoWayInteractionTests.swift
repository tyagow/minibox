import Foundation
import MiniBoxCore
import Network
import Testing
import TickerTool

@Suite("Ticker Two-Way AI Command Center & Urgency Tests")
struct TickerTwoWayInteractionTests {

    // MARK: - 1. Declarative Widgets & Backwards-Compatible TickerItem Decoding

    @Test("Declarative TickerWidgetBlock parses all 7 flat-JSON block types, round-trips Codable, and preserves backwards-compatible TickerItem decoding")
    func declarativeWidgetBlocksAndLegacyItemDecoding() throws {
        let rawBlocks: [[String: Any]] = [
            [
                "id": "blk-callout",
                "type": "callout",
                "tone": "warning",
                "title": "Production Canary Gate",
                "body": "Error rate rose 0.2% on us-east-1 after v2.14.0."
            ],
            [
                "id": "blk-kv",
                "type": "key_value",
                "title": "Deployment Metadata",
                "rows": [
                    ["label": "Release", "value": "v2.14.0", "badge": "canary"],
                    ["Branch", "main"],
                    ["Status", "healthy", "ok"]
                ]
            ],
            [
                "id": "blk-diff",
                "type": "code_diff",
                "title": "Router Guard",
                "language": "swift",
                "snippet": "- let requireAuth = false\n+ let requireAuth = isRemote || config.requireAuthToken"
            ],
            [
                "id": "blk-progress",
                "type": "progress",
                "label": "Rollout Progress",
                "value": 0.65,
                "detail": "13 of 20 nodes updated"
            ],
            [
                "id": "blk-checklist",
                "type": "checklist",
                "title": "Pre-flight Checks",
                "items": [
                    ["id": "chk-tests", "label": "Unit tests green", "checked": true],
                    "Canary telemetry reviewed"
                ]
            ],
            [
                "id": "blk-choices",
                "type": "choice_group",
                "title": "Rollout Strategy",
                "multi_select": true,
                "options": [
                    ["id": "promote", "label": "Promote 100%", "detail": "Roll out to all regions"],
                    "Hold at 25%"
                ]
            ],
            [
                "id": "blk-input",
                "type": "text_input",
                "label": "Release Note",
                "placeholder": "Optional rationale…",
                "multiline": true,
                "default_value": "Verified on staging"
            ]
        ]

        let parsed = TickerWidgetBlock.parseArray(from: rawBlocks)
        #expect(parsed.count == 7)
        #expect(parsed.map(\.blockType) == [
            "callout",
            "key_value",
            "code_diff",
            "progress",
            "checklist",
            "choice_group",
            "text_input"
        ])

        // Verify key_value parsed both object row and ["k","v"] / ["k","v","badge"] pairs
        if case .keyValue(let id, let title, let rows) = parsed[1] {
            #expect(id == "blk-kv")
            #expect(title == "Deployment Metadata")
            #expect(rows.count == 3)
            #expect(rows[0] == TickerKeyValueRow(label: "Release", value: "v2.14.0", badge: "canary"))
            #expect(rows[1] == TickerKeyValueRow(label: "Branch", value: "main", badge: nil))
            #expect(rows[2] == TickerKeyValueRow(label: "Status", value: "healthy", badge: "ok"))
        } else {
            Issue.record("Expected .keyValue block at index 1")
        }

        // Verify Codable decoding of raw flat JSON (including compact ["k","v"] tuple rows)
        let flatJSONData = try JSONSerialization.data(withJSONObject: rawBlocks)
        let decodedFromFlat = try JSONDecoder().decode([TickerWidgetBlock].self, from: flatJSONData)
        #expect(decodedFromFlat.count == 7)
        if case .keyValue(_, _, let decodedRows) = decodedFromFlat[1] {
            #expect(decodedRows.count == 3)
            #expect(decodedRows[0].label == "Release")
            #expect(decodedRows[0].badge == "canary")
            #expect(decodedRows[1] == TickerKeyValueRow(label: "Branch", value: "main"))
            #expect(decodedRows[2] == TickerKeyValueRow(label: "Status", value: "healthy", badge: "ok"))
        } else {
            Issue.record("Expected decoded .keyValue block at index 1")
        }

        // Verify Codable round-trip across all 7 block types
        let encoded = try JSONEncoder().encode(parsed)
        let roundTripped = try JSONDecoder().decode([TickerWidgetBlock].self, from: encoded)
        #expect(roundTripped == parsed)

        // Progress clamping & percent alias check
        let clampedProgress = try #require(TickerWidgetBlock.parse(from: [
            "type": "progress",
            "label": "Over-100",
            "value": 1.8
        ]))
        if case .progress(_, _, let value, _) = clampedProgress {
            #expect(value == 1.0)
        } else {
            Issue.record("Expected .progress block")
        }

        let percentProgress = try #require(TickerWidgetBlock.parse(from: [
            "type": "progress",
            "label": "Pct",
            "percent": 42
        ]))
        if case .progress(_, _, let value, _) = percentProgress {
            #expect(abs(value - 0.42) < 0.0001)
        } else {
            Issue.record("Expected .progress block from percent")
        }

        // Backwards-compatible TickerItem decoding without `interaction` or `messageType`
        let legacyID = UUID()
        let legacyJSON = """
        {
          "id": "\(legacyID.uuidString)",
          "text": "Legacy v1 board headline",
          "source": "CI",
          "channel": "builds",
          "priority": "urgent",
          "createdAt": "2026-12-01T12:00:00Z",
          "updatedAt": "2026-12-01T12:05:00Z",
          "isPinned": false,
          "isRead": true
        }
        """
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let legacyItem = try decoder.decode(TickerItem.self, from: Data(legacyJSON.utf8))
        #expect(legacyItem.id == legacyID)
        #expect(legacyItem.text == "Legacy v1 board headline")
        #expect(legacyItem.source == "CI")
        #expect(legacyItem.channel == "builds")
        #expect(legacyItem.priority == .urgent)
        #expect(legacyItem.isRead == true)
        #expect(legacyItem.interaction == nil)
        #expect(legacyItem.messageType == nil)
        #expect(legacyItem.visual == nil)
        #expect(legacyItem.hasPendingInteraction == false)
    }

    // MARK: - 2. Templates & TickerTemplateStore

    @Test("All 7 built-in templates compile cleanly, caller overrides merge, and custom templates persist/reload/delete")
    @MainActor
    func templatesBuiltInOverridesAndPersistence() throws {
        let env = try makeIsolatedEnvironment(tag: "templates")
        defer { env.cleanup() }

        let builtInIDs = ["decision_sheet", "approval", "visual_review", "decision", "read_ack", "diff_review", "progress"]
        #expect(Set(TickerCardTemplate.builtInTemplates.map(\.id)) == Set(builtInIDs))

        for templateID in builtInIDs {
            let compiled = TickerTemplateCompiler.resolve(
                templateID: templateID,
                store: env.templateStore
            )
            #expect(compiled.templateID == templateID)
            #expect(compiled.defaultPriority != nil)
            if templateID != "visual_review" && templateID != "decision_sheet" {
                #expect(!compiled.blocks.isEmpty)
            }
            #expect(!compiled.actions.isEmpty)
        }

        // Caller overrides merge: custom blocks keep template actions & input
        let customBlocks: [TickerWidgetBlock] = [
            .keyValue(id: "override-kv", title: "Target", rows: [TickerKeyValueRow(label: "Env", value: "prod")])
        ]
        let blockOverride = TickerTemplateCompiler.resolve(
            templateID: "approval",
            explicitBlocks: customBlocks,
            store: env.templateStore
        )
        #expect(blockOverride.templateID == "approval")
        #expect(blockOverride.defaultPriority == .breaking)
        #expect(blockOverride.blocks == customBlocks)
        #expect(blockOverride.actions.map(\.id) == ["approve", "hold", "reject"])
        #expect(blockOverride.input != nil)

        // Caller overrides merge: custom actions + input keep template blocks
        let customActions = [
            TickerCardAction(id: "ship_now", label: "Ship Now", style: .primary, hotkey: "1")
        ]
        let customInput = TickerCardInputSpec(placeholder: "Deploy note…", multiline: true, submitLabel: "Go")
        let actionOverride = TickerTemplateCompiler.resolve(
            templateID: "diff_review",
            explicitActions: customActions,
            explicitInput: customInput,
            store: env.templateStore
        )
        #expect(actionOverride.blocks.count == 1)
        #expect(actionOverride.blocks.first?.blockType == "code_diff")
        #expect(actionOverride.actions == customActions)
        #expect(actionOverride.input == customInput)

        // Custom template save -> persist -> reload -> compile -> delete -> reload
        let customTemplate = TickerCardTemplate(
            id: "release_checklist",
            name: "Release Checklist",
            description: "Custom release readiness verification card",
            category: "deploy",
            defaultPriority: .urgent,
            blocks: [
                .checklist(
                    id: "rel-chk",
                    title: "Checks",
                    items: [TickerChecklistItem(id: "c1", label: "Changelog updated")]
                )
            ],
            actions: [
                TickerCardAction(id: "ship", label: "Ship", style: .primary),
                TickerCardAction(id: "abort", label: "Abort", style: .destructive)
            ],
            input: TickerCardInputSpec(placeholder: "Tag version…")
        )
        let saved = env.templateStore.saveCustomTemplate(customTemplate)
        #expect(saved.id == "release_checklist")
        #expect(saved.isBuiltIn == false)
        #expect(env.templateStore.allTemplates.count == 8)

        // Built-in ID collision gets safely suffixed instead of overwriting built-in
        let colliding = env.templateStore.saveCustomTemplate(
            TickerCardTemplate(id: "approval", name: "My Custom Approval")
        )
        #expect(colliding.id == "approval_custom")
        #expect(colliding.isBuiltIn == false)

        // Reload from disk in fresh TickerTemplateStore
        let reloaded = TickerTemplateStore(storageURL: env.templatesURL)
        #expect(reloaded.customTemplates.count == 2)
        #expect(reloaded.template(id: "release_checklist")?.name == "Release Checklist")

        let compiledCustom = TickerTemplateCompiler.resolve(
            templateID: "release_checklist",
            store: reloaded
        )
        #expect(compiledCustom.templateID == "release_checklist")
        #expect(compiledCustom.defaultPriority == .urgent)
        #expect(compiledCustom.actions.map(\.id) == ["ship", "abort"])

        // Delete custom templates & verify persistence
        #expect(reloaded.deleteCustomTemplate(id: "release_checklist") == true)
        #expect(reloaded.deleteCustomTemplate(id: "approval_custom") == true)
        #expect(reloaded.deleteCustomTemplate(id: "nonexistent") == false)

        let reloadedAfterDelete = TickerTemplateStore(storageURL: env.templatesURL)
        #expect(reloadedAfterDelete.customTemplates.isEmpty)
        #expect(reloadedAfterDelete.allTemplates.count == 7)
    }

    // MARK: - 3. Atomic State Machine & TickerStore Upsert Guard

    @Test("Atomic interaction state machine enforces pending -> viewed -> responded, rejects duplicates/conflicts/closed, and guards dedupeKey upsert")
    @MainActor
    func atomicStateMachineAndUpsertGuard() throws {
        let env = try makeIsolatedEnvironment(tag: "state-machine")
        defer { env.cleanup() }

        // 1. pending -> viewed -> responded
        let state = TickerInteractionState(
            interactionID: "ix_atomic_001",
            status: .pending,
            templateID: "approval",
            provenance: "Release Bot",
            ownerPrincipalID: "pr_release",
            expiresAt: Date().addingTimeInterval(600),
            actions: [
                TickerCardAction(id: "approve", label: "Approve", style: .primary),
                TickerCardAction(id: "reject", label: "Reject", style: .destructive)
            ]
        )
        let posted = try #require(env.store.postWithOutcome(
            text: "Approve v2.15 deploy?",
            source: "Release Bot",
            channel: "deploys",
            priority: .breaking,
            dedupeKey: "deploy-v2-15",
            interaction: state
        ))
        #expect(posted.item.interaction?.status == .pending)
        #expect(posted.item.interaction?.viewedAt == nil)

        env.broker.markViewed(interactionID: "ix_atomic_001", store: env.store)
        let afterView = try #require(env.store.item(interactionID: "ix_atomic_001")?.interaction)
        #expect(afterView.status == .viewed)
        #expect(afterView.viewedAt != nil)

        // Invalid action is rejected before commit
        let invalidResult = env.broker.commitResponse(
            interactionID: "ix_atomic_001",
            actionID: "unknown_action",
            store: env.store
        )
        #expect(invalidResult == .invalidAction)

        // First valid click commits atomically
        let firstCommit = env.broker.commitResponse(
            interactionID: "ix_atomic_001",
            actionID: "approve",
            inputText: "Ship it",
            formValues: ["note": "LGTM"],
            store: env.store
        )
        guard case .committed(let receipt) = firstCommit else {
            Issue.record("Expected .committed, got \(firstCommit)")
            return
        }
        #expect(receipt.actionID == "approve")
        #expect(receipt.actionLabel == "Approve")
        #expect(receipt.inputText == "Ship it")
        #expect(receipt.formValues == ["note": "LGTM"])
        #expect(env.store.item(interactionID: "ix_atomic_001")?.isRead == true)
        #expect(env.store.item(interactionID: "ix_atomic_001")?.interaction?.status == .responded)

        // Duplicate click with same actionID -> .alreadyResponded with exact same receipt ID
        let duplicateCommit = env.broker.commitResponse(
            interactionID: "ix_atomic_001",
            actionID: "approve",
            store: env.store
        )
        guard case .alreadyResponded(let dupReceipt) = duplicateCommit else {
            Issue.record("Expected .alreadyResponded, got \(duplicateCommit)")
            return
        }
        #expect(dupReceipt.id == receipt.id)
        #expect(dupReceipt == receipt)

        // Conflicting click with different actionID -> .conflict with original receipt
        let conflictCommit = env.broker.commitResponse(
            interactionID: "ix_atomic_001",
            actionID: "reject",
            store: env.store
        )
        guard case .conflict(let existingReceipt) = conflictCommit else {
            Issue.record("Expected .conflict, got \(conflictCommit)")
            return
        }
        #expect(existingReceipt.id == receipt.id)
        #expect(existingReceipt.actionID == "approve")

        // Unknown interaction -> .notFound
        #expect(env.broker.commitResponse(interactionID: "ix_missing", actionID: "approve", store: env.store) == .notFound)

        // 2. TickerStore.postWithOutcome with matching dedupeKey NEVER overwrites an already-responded interaction
        let replacementPending = TickerInteractionState(
            interactionID: "ix_replacement_should_not_overwrite",
            status: .pending,
            templateID: "approval",
            provenance: "Release Bot",
            ownerPrincipalID: "pr_release",
            expiresAt: Date().addingTimeInterval(600),
            actions: [TickerCardAction(id: "approve", label: "Approve", style: .primary)]
        )
        let upserted = try #require(env.store.postWithOutcome(
            text: "Approve v2.15 deploy? (re-posted)",
            source: "Release Bot",
            channel: "deploys",
            priority: .breaking,
            dedupeKey: "deploy-v2-15",
            interaction: replacementPending
        ))
        #expect(upserted.wasUpdated == true)
        #expect(upserted.item.interaction?.interactionID == "ix_atomic_001")
        #expect(upserted.item.interaction?.status == .responded)
        #expect(upserted.item.interaction?.response?.id == receipt.id)

        // 3. Expired interaction rejects late clicks with .closed(.expired)
        let expiredState = TickerInteractionState(
            interactionID: "ix_expired_001",
            status: .pending,
            expiresAt: Date().addingTimeInterval(-10),
            actions: [TickerCardAction(id: "approve", label: "Approve", style: .primary)]
        )
        env.store.post(text: "Expired gate", interaction: expiredState)
        let expiredCommit = env.broker.commitResponse(
            interactionID: "ix_expired_001",
            actionID: "approve",
            store: env.store
        )
        #expect(expiredCommit == .closed(.expired))
        #expect(env.store.item(interactionID: "ix_expired_001")?.interaction?.status == .expired)

        // 4. Cancelled interaction rejects late clicks with .closed(.cancelled)
        let cancelState = TickerInteractionState(
            interactionID: "ix_cancelled_001",
            status: .pending,
            ownerPrincipalID: "pr_owner",
            expiresAt: Date().addingTimeInterval(300),
            actions: [TickerCardAction(id: "approve", label: "Approve", style: .primary)]
        )
        env.store.post(text: "Cancelled gate", interaction: cancelState)
        let cancelOutcome = env.broker.cancelInteraction(
            interactionID: "ix_cancelled_001",
            principalID: "pr_owner",
            store: env.store
        )
        #expect(cancelOutcome.status == .cancelled)

        let lateCommitAfterCancel = env.broker.commitResponse(
            interactionID: "ix_cancelled_001",
            actionID: "approve",
            store: env.store
        )
        #expect(lateCommitAfterCancel == .closed(.cancelled))
    }

    // MARK: - 4. TickerResponseBroker Async Waiters, Cancellation & SSE Fan-Out

    @Test("TickerResponseBroker handles immediate already-responded return, async wake-up, short timeout, task cancellation cleanup, and SSE fan-out")
    @MainActor
    func responseBrokerAsyncWaitersCancellationAndSSE() async throws {
        let env = try makeIsolatedEnvironment(tag: "broker")
        defer { env.cleanup() }

        // 1. Already-responded interaction returns immediately
        let doneState = TickerInteractionState(
            interactionID: "ix_already_done",
            status: .pending,
            expiresAt: Date().addingTimeInterval(600),
            actions: [TickerCardAction(id: "ok", label: "OK", style: .primary)]
        )
        env.store.post(text: "Already answered card", interaction: doneState)
        let committed = env.broker.commitResponse(interactionID: "ix_already_done", actionID: "ok", store: env.store)
        guard case .committed(let doneReceipt) = committed else {
            Issue.record("Expected initial commit to succeed")
            return
        }

        let immediateOutcome = await env.broker.waitForResponse(
            interactionID: "ix_already_done",
            waitMs: 5_000,
            store: env.store
        )
        #expect(immediateOutcome.status == .responded)
        #expect(immediateOutcome.timedOut == false)
        #expect(immediateOutcome.response?.id == doneReceipt.id)
        #expect(env.broker.activeWaiterCount == 0)

        // 2. Async waitForResponse(waitMs: 20000) wakes up immediately on concurrent commitResponse + SSE receives live events
        let liveState = TickerInteractionState(
            interactionID: "ix_live_wake",
            status: .pending,
            expiresAt: Date().addingTimeInterval(600),
            actions: [TickerCardAction(id: "approve", label: "Approve", style: .primary)]
        )
        env.store.post(text: "Live wake-up card", interaction: liveState)

        let sseEvents = LockedCollector<TickerResponseStreamEvent>()
        let subID = env.broker.subscribeSSE { event in
            sseEvents.append(event)
        }
        #expect(env.broker.sseSubscriberCount == 1)

        let commitTask = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(30))
            env.broker.markViewed(interactionID: "ix_live_wake", store: env.store)
            env.broker.commitResponse(
                interactionID: "ix_live_wake",
                actionID: "approve",
                inputText: "Fast wake",
                store: env.store
            )
        }

        let wokenOutcome = await env.broker.waitForResponse(
            interactionID: "ix_live_wake",
            // A long ceiling: the waiter returns as soon as the commit lands, so this only matters on a starved machine.
            waitMs: 120_000,
            store: env.store
        )
        await commitTask.value

        #expect(wokenOutcome.status == .responded)
        // Not timing out proves the commit woke the waiter; a wall-clock bound only measured machine load.
        #expect(wokenOutcome.timedOut == false)
        #expect(wokenOutcome.response?.actionID == "approve")
        #expect(wokenOutcome.response?.inputText == "Fast wake")
        #expect(env.broker.activeWaiterCount == 0)

        // SSE subscriber received both viewed and responded events, then stops after unsubscribe
        let recordedBeforeUnsub = sseEvents.snapshot()
        let sawViewed = recordedBeforeUnsub.contains {
            $0.event == "interaction.viewed" && $0.interactionID == "ix_live_wake"
        }
        let sawResponded = recordedBeforeUnsub.contains {
            $0.event == "interaction.responded" && $0.interactionID == "ix_live_wake" && $0.status == .responded
        }
        #expect(sawViewed)
        #expect(sawResponded)

        env.broker.unsubscribeSSE(subID)
        #expect(env.broker.sseSubscriberCount == 0)
        let countAtUnsub = sseEvents.snapshot().count

        let afterUnsubState = TickerInteractionState(
            interactionID: "ix_after_unsub",
            status: .pending,
            expiresAt: Date().addingTimeInterval(600),
            actions: [TickerCardAction(id: "ok", label: "OK", style: .primary)]
        )
        env.store.post(text: "Post-unsubscribe card", interaction: afterUnsubState)
        env.broker.commitResponse(interactionID: "ix_after_unsub", actionID: "ok", store: env.store)
        #expect(sseEvents.snapshot().count == countAtUnsub)

        // 3. Bounded short timeout (waitMs: 40) returns timedOut == true, status == .pending, activeWaiterCount == 0
        let timeoutState = TickerInteractionState(
            interactionID: "ix_short_timeout",
            status: .pending,
            expiresAt: Date().addingTimeInterval(600),
            actions: [TickerCardAction(id: "ok", label: "OK", style: .primary)]
        )
        env.store.post(text: "Short timeout card", interaction: timeoutState)

        let timedOutOutcome = await env.broker.waitForResponse(
            interactionID: "ix_short_timeout",
            waitMs: 40,
            store: env.store
        )
        #expect(timedOutOutcome.timedOut == true)
        #expect(timedOutOutcome.status == .pending)
        #expect(timedOutOutcome.response == nil)
        #expect(env.broker.activeWaiterCount == 0)

        // 4. Cancelling a waiting Task cleans up activeWaiterCount == 0 immediately
        let cancelWaitState = TickerInteractionState(
            interactionID: "ix_cancel_waiter",
            status: .pending,
            expiresAt: Date().addingTimeInterval(600),
            actions: [TickerCardAction(id: "ok", label: "OK", style: .primary)]
        )
        env.store.post(text: "Cancel waiter card", interaction: cancelWaitState)

        let waiterTask = Task { @MainActor in
            await env.broker.waitForResponse(
                interactionID: "ix_cancel_waiter",
                waitMs: 5_000,
                store: env.store
            )
        }
        // Yield until waiter is registered
        for _ in 0..<20 where env.broker.activeWaiterCount == 0 {
            try? await Task.sleep(for: .milliseconds(5))
        }
        #expect(env.broker.activeWaiterCount == 1)

        waiterTask.cancel()
        let cancelledWaitOutcome = await waiterTask.value
        #expect(cancelledWaitOutcome.status == .pending)
        #expect(env.broker.activeWaiterCount == 0)
    }

    // MARK: - 5. MCP JSON-RPC 2-Way End-to-End (TickerMCPHandler)

    @Test("MCP JSON-RPC 2-way lifecycle covers ticker_post_interactive, ticker_get_response, ticker_cancel_interaction, ticker_templates, and extended ticker_post")
    @MainActor
    func mcpTwoWayEndToEndLifecycle() async throws {
        let env = try makeIsolatedEnvironment(tag: "mcp-2way")
        defer { env.cleanup() }

        let owner = env.principalStore.createPrincipal(name: "Deploy Agent", scope: .fullSuite)
        let other = env.principalStore.createPrincipal(name: "Other Agent", scope: .fullSuite)
        let ownerHeaders = ["Authorization": "Bearer \(owner.rawToken)"]
        let otherHeaders = ["Authorization": "Bearer \(other.rawToken)"]

        // 1. ticker_post_interactive: creates card, idempotent replay, conflict on different payload
        let interactiveArgs: [String: Any] = [
            "text": "Approve staging migration #88?",
            "details": "Adds index on events(created_at)",
            "full_content": "Migration #88 creates CONCURRENTLY index on events(created_at); estimated 4s lock-free run, reversible via DROP INDEX.\n" + radarPostContext,
            "channel": "deploys",
            "template": "approval",
            "idempotency_key": "mig-88-key",
            "blocks": [
                [
                    "id": "chk-mig",
                    "type": "checklist",
                    "title": "Verification",
                    "items": [
                        ["id": "backup", "label": "Snapshot verified", "checked": false],
                        ["id": "dryrun", "label": "Dry-run clean", "checked": false]
                    ]
                ],
                [
                    "id": "choice-region",
                    "type": "choice_group",
                    "title": "Target Region",
                    "options": [
                        ["id": "us_east", "label": "us-east-1"],
                        ["id": "eu_west", "label": "eu-west-1"]
                    ]
                ],
                [
                    "id": "inp-ticket",
                    "type": "text_input",
                    "label": "Change Ticket",
                    "placeholder": "CHG-000"
                ]
            ]
        ]

        let post1 = try await callMCPToolAsync(
            handler: env.handler,
            id: 1,
            name: "ticker_post_interactive",
            arguments: interactiveArgs,
            headers: ownerHeaders
        )
        #expect(post1.isError == false)
        let interactionID = try #require(post1.payload["interaction_id"] as? String)
        let itemID = try #require(post1.payload["item_id"] as? String)
        #expect(post1.payload["status"] as? String == "pending")
        #expect(post1.payload["idempotent_replay"] as? Bool == false)
        #expect(post1.payload["provenance"] as? String == "Deploy Agent")

        // Identical idempotency_key + payload replays existing interaction_id
        let postReplay = try await callMCPToolAsync(
            handler: env.handler,
            id: 2,
            name: "ticker_post_interactive",
            arguments: interactiveArgs,
            headers: ownerHeaders
        )
        #expect(postReplay.isError == false)
        #expect(postReplay.payload["interaction_id"] as? String == interactionID)
        #expect(postReplay.payload["item_id"] as? String == itemID)
        #expect(postReplay.payload["idempotent_replay"] as? Bool == true)
        #expect(env.store.activeItems.count == 1)

        // Same idempotency_key + different payload returns error
        var conflictingArgs = interactiveArgs
        conflictingArgs["text"] = "Different migration payload!"
        let postConflict = try await callMCPToolAsync(
            handler: env.handler,
            id: 3,
            name: "ticker_post_interactive",
            arguments: conflictingArgs,
            headers: ownerHeaders
        )
        #expect(postConflict.isError == true)

        // 2. ticker_get_response: wait_ms: 0 returns pending; different principal gets forbidden; async wait returns rich receipt
        let pollNow = try await callMCPToolAsync(
            handler: env.handler,
            id: 4,
            name: "ticker_get_response",
            arguments: ["interaction_id": interactionID, "wait_ms": 0],
            headers: ownerHeaders
        )
        #expect(pollNow.isError == false)
        #expect(pollNow.payload["status"] as? String == "pending")
        #expect(pollNow.payload["timed_out"] as? Bool == false)

        let otherPoll = try await callMCPToolAsync(
            handler: env.handler,
            id: 5,
            name: "ticker_get_response",
            arguments: ["interaction_id": interactionID, "wait_ms": 0],
            headers: otherHeaders
        )
        #expect(otherPoll.isError == true)
        #expect(otherPoll.payload["forbidden"] as? Bool == true)

        let commitTask = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(30))
            env.broker.commitResponse(
                interactionID: interactionID,
                actionID: "approve",
                inputText: "Proceed after backup",
                formValues: ["inp-ticket": "CHG-409"],
                checkedIDs: ["chk-mig": ["backup", "dryrun"]],
                selectedChoices: ["choice-region": ["us_east"]],
                responder: "Tiago",
                store: env.store
            )
        }

        let longPoll = try await callMCPToolAsync(
            handler: env.handler,
            id: 6,
            name: "ticker_get_response",
            arguments: ["interaction_id": interactionID, "wait_ms": 5_000],
            headers: ownerHeaders
        )
        await commitTask.value

        #expect(longPoll.isError == false)
        #expect(longPoll.payload["status"] as? String == "responded")
        #expect(longPoll.payload["timed_out"] as? Bool == false)
        let responseDict = try #require(longPoll.payload["response"] as? [String: Any])
        #expect(responseDict["action_id"] as? String == "approve")
        #expect(responseDict["input_text"] as? String == "Proceed after backup")
        #expect((responseDict["form_values"] as? [String: String]) == ["inp-ticket": "CHG-409"])
        #expect((responseDict["checked_ids"] as? [String: [String]]) == ["chk-mig": ["backup", "dryrun"]])
        #expect((responseDict["selected_choices"] as? [String: [String]]) == ["choice-region": ["us_east"]])

        // 3. ticker_cancel_interaction: other principal forbidden, owner cancels, repeat cancel is idempotent
        let toCancelPost = try await callMCPToolAsync(
            handler: env.handler,
            id: 7,
            name: "ticker_post_interactive",
            arguments: [
                "text": "Cancellable request", "full_content": radarPostContext,
                "template": "read_ack"
            ],
            headers: ownerHeaders
        )
        #expect(toCancelPost.isError == false)
        let cancelID = try #require(toCancelPost.payload["interaction_id"] as? String)

        let forbiddenCancel = try await callMCPToolAsync(
            handler: env.handler,
            id: 8,
            name: "ticker_cancel_interaction",
            arguments: ["interaction_id": cancelID],
            headers: otherHeaders
        )
        #expect(forbiddenCancel.isError == true)
        #expect(forbiddenCancel.payload["forbidden"] as? Bool == true)
        #expect(env.store.item(interactionID: cancelID)?.interaction?.status == .pending)

        let ownerCancel1 = try await callMCPToolAsync(
            handler: env.handler,
            id: 9,
            name: "ticker_cancel_interaction",
            arguments: ["interaction_id": cancelID],
            headers: ownerHeaders
        )
        #expect(ownerCancel1.isError == false)
        #expect(ownerCancel1.payload["cancelled"] as? Bool == true)
        #expect(ownerCancel1.payload["status"] as? String == "cancelled")

        let ownerCancel2 = try await callMCPToolAsync(
            handler: env.handler,
            id: 10,
            name: "ticker_cancel_interaction",
            arguments: ["interaction_id": cancelID],
            headers: ownerHeaders
        )
        #expect(ownerCancel2.isError == false)
        #expect(ownerCancel2.payload["cancelled"] as? Bool == true)
        #expect(ownerCancel2.payload["status"] as? String == "cancelled")

        // 4. ticker_templates: list (5 built-ins), save custom, delete custom
        let listTpl = try await callMCPToolAsync(
            handler: env.handler,
            id: 11,
            name: "ticker_templates",
            arguments: ["action": "list"],
            headers: ownerHeaders
        )
        #expect(listTpl.isError == false)
        #expect(listTpl.payload["built_in_count"] as? Int == 7)
        let listedTemplates = try #require(listTpl.payload["templates"] as? [[String: Any]])
        let listedIDs = Set(listedTemplates.compactMap { $0["id"] as? String })
        #expect(listedIDs.isSuperset(of: ["decision_sheet", "approval", "visual_review", "decision", "read_ack", "diff_review", "progress"]))

        let saveTpl = try await callMCPToolAsync(
            handler: env.handler,
            id: 12,
            name: "ticker_templates",
            arguments: [
                "action": "save",
                "id": "incident_triage",
                "name": "Incident Triage",
                "description": "Fast triage card",
                "default_priority": "breaking",
                "actions": [
                    ["id": "ack_inc", "label": "Acknowledge", "style": "primary"]
                ]
            ],
            headers: ownerHeaders
        )
        #expect(saveTpl.isError == false)
        #expect(saveTpl.payload["saved"] as? Bool == true)
        #expect(saveTpl.payload["count"] as? Int == 8)

        let deleteBuiltIn = try await callMCPToolAsync(
            handler: env.handler,
            id: 13,
            name: "ticker_templates",
            arguments: ["action": "delete", "id": "approval"],
            headers: ownerHeaders
        )
        #expect(deleteBuiltIn.isError == true)

        let deleteCustom = try await callMCPToolAsync(
            handler: env.handler,
            id: 14,
            name: "ticker_templates",
            arguments: ["action": "delete", "id": "incident_triage"],
            headers: ownerHeaders
        )
        #expect(deleteCustom.isError == false)
        #expect(deleteCustom.payload["deleted"] as? Bool == true)
        #expect(deleteCustom.payload["count"] as? Int == 7)

        // 5. ticker_post extended: accepts visual + message_type + actions cleanly
        let extPost = try await callMCPToolAsync(
            handler: env.handler,
            id: 15,
            name: "ticker_post",
            arguments: [
                "text": "API p99 latency spike detected",
                "channel": "alerts",
                "priority": "urgent",
                "message_type": "incident",
                "visual": [
                    "metrics": [
                        ["label": "p99", "value": "842ms", "delta": "+310ms", "tone": "critical"]
                    ],
                    "series": [
                        "title": "Latency",
                        "unit": "ms",
                        "chart_type": "sparkline",
                        "points": [
                            ["label": "10:00", "value": 210],
                            ["label": "10:05", "value": 842]
                        ]
                    ],
                    "timeline": [
                        ["timestamp": "10:05", "actor": "Monitor", "summary": "Threshold breached", "status": "detected"]
                    ],
                    "tags": ["api", "us-east-1"]
                ],
                "full_content": "API us-east-1 latency spiked from 210ms to 842ms p99 after release #412; rollback reverts image tag safely in 30s.\n" + radarPostContext,
                "actions": [
                    ["id": "rollback", "label": "Rollback", "style": "destructive"],
                    ["id": "investigate", "label": "Investigate", "style": "primary"]
                ]
            ],
            headers: ownerHeaders
        )
        #expect(extPost.isError == false)
        #expect(extPost.payload["posted"] as? Bool == true)
        let extInteractionID = try #require(extPost.payload["interaction_id"] as? String)
        let extItem = try #require(env.store.item(interactionID: extInteractionID))
        #expect(extItem.messageType == "incident")
        #expect(extItem.visual?.metrics.count == 1)
        #expect(extItem.visual?.series?.points.count == 2)
        #expect(extItem.visual?.timeline.count == 1)
        #expect(extItem.visual?.tags == ["api", "us-east-1"])
        #expect(extItem.interaction?.actions.map(\.id) == ["rollback", "investigate"])
    }

    @Test("MCP ticker_ask posts interactive card and waits for concurrent click receipt")
    @MainActor
    func mcpTickerAskPostsAndWaitsForConcurrentResponse() async throws {
        let env = try makeIsolatedEnvironment(tag: "mcp-ask")
        defer { env.cleanup() }

        let broker = env.broker
        let store = env.store
        let handler = TickerMCPHandler(
            store: store,
            config: env.config,
            broker: broker,
            templateStore: env.templateStore,
            principalStore: env.principalStore,
            onIncomingItem: { incoming in
                guard let ixID = incoming.interaction?.interactionID else { return }
                Task { @MainActor in
                    try? await Task.sleep(for: .milliseconds(25))
                    broker.commitResponse(
                        interactionID: ixID,
                        actionID: "confirm",
                        inputText: "Option B looks safer",
                        selectedChoices: ["decision-options": ["option_b"]],
                        store: store
                    )
                }
            }
        )

        let askResult = try await callMCPToolAsync(
            handler: handler,
            id: 42,
            name: "ticker_ask",
            arguments: [
                "text": "Which rollout plan should we execute?",
                "template": "decision",
                "full_content": "Option A rolls out to 100% immediately. Option B runs a 15-minute 10% canary with automatic rollback if 5xx exceeds 0.5%.\n" + radarPostContext,
                "wait_ms": 5_000
            ]
        )
        #expect(askResult.isError == false)
        #expect(askResult.payload["status"] as? String == "responded")
        #expect(askResult.payload["timed_out"] as? Bool == false)
        #expect((askResult.payload["interaction_id"] as? String)?.hasPrefix("ix_") == true)
        let receipt = try #require(askResult.payload["response"] as? [String: Any])
        #expect(receipt["action_id"] as? String == "confirm")
        #expect(receipt["input_text"] as? String == "Option B looks safer")
        #expect((receipt["selected_choices"] as? [String: [String]]) == ["decision-options": ["option_b"]])
        #expect(broker.activeWaiterCount == 0)
    }

    // MARK: - 6. REST & SSE Endpoints

    @Test("REST interaction, template, and live SSE endpoints work end-to-end")
    @MainActor
    func restAndSSEEndpoints() async throws {
        let env = try makeIsolatedEnvironment(tag: "rest-sse")
        defer { env.cleanup() }

        // 1. POST /api/interactions
        let createReq = try makeJSONRequest(method: "POST", path: "/api/interactions", body: [
            "text": "Confirm nightly backup restore test",
            "template": "approval",
            "full_content": "Nightly backup snapshot 2026-12-11 verified checksum OK; restore targets isolated staging DB only.",
            "idempotency_key": "rest-backup-01"
        ])
        let createResp = env.handler.handle(createReq)
        #expect(createResp.statusCode == 201)
        let createJSON = try decodeJSONObject(createResp.body)
        let ixID = try #require(createJSON["interaction_id"] as? String)
        #expect(createJSON["status"] as? String == "pending")
        #expect(createJSON["idempotent_replay"] as? Bool == false)

        // Idempotent replay via REST returns 200 OK
        let replayResp = env.handler.handle(createReq)
        #expect(replayResp.statusCode == 200)
        let replayJSON = try decodeJSONObject(replayResp.body)
        #expect(replayJSON["interaction_id"] as? String == ixID)
        #expect(replayJSON["idempotent_replay"] as? Bool == true)

        // 2. GET /api/interactions/<id>?wait_ms=0
        let getResp = env.handler.handle(TickerHTTPRequest(method: "GET", path: "/api/interactions/\(ixID)?wait_ms=0"))
        #expect(getResp.statusCode == 200)
        let getJSON = try decodeJSONObject(getResp.body)
        #expect(getJSON["interaction_id"] as? String == ixID)
        #expect(getJSON["status"] as? String == "pending")
        #expect(getJSON["timed_out"] as? Bool == false)

        // 3. POST /api/interactions/<id>/cancel
        let cancelResp = env.handler.handle(TickerHTTPRequest(method: "POST", path: "/api/interactions/\(ixID)/cancel"))
        #expect(cancelResp.statusCode == 200)
        let cancelJSON = try decodeJSONObject(cancelResp.body)
        #expect(cancelJSON["status"] as? String == "cancelled")

        // 4. GET /api/templates (+ POST & DELETE custom template)
        let templatesResp = env.handler.handle(TickerHTTPRequest(method: "GET", path: "/api/templates"))
        #expect(templatesResp.statusCode == 200)
        let templatesJSON = try decodeJSONObject(templatesResp.body)
        #expect(templatesJSON["count"] as? Int == 7)
        let supportedTypes = try #require(templatesJSON["supported_block_types"] as? [String])
        #expect(supportedTypes.count == 7)

        // 5. GET /api/responses/stream returns SSE starter and streams committed interaction frames
        let sseResp = await env.handler.handleAsync(TickerHTTPRequest(method: "GET", path: "/api/responses/stream"))
        #expect(sseResp.statusCode == 200)
        #expect(sseResp.contentType == "text/event-stream")
        let sseStarter = try #require(sseResp.sseStream)

        let rawSSEHeaders = try #require(String(data: sseResp.serializedSSEHeaders(), encoding: .utf8))
        #expect(rawSSEHeaders.contains("Content-Type: text/event-stream"))
        #expect(rawSSEHeaders.contains("Cache-Control: no-cache"))

        let frames = LockedCollector<String>()
        let teardown = sseStarter({ frame in
            frames.append(frame)
        }, {})
        #expect(env.broker.sseSubscriberCount == 1)
        #expect(frames.snapshot().first == ": connected\n\n")

        // Create and commit a live interaction -> SSE stream receives event frame
        let liveCreate = env.handler.handle(try makeJSONRequest(method: "POST", path: "/api/interactions", body: [
            "text": "SSE stream test card",
            "template": "read_ack"
        ]))
        let liveID = try #require(try decodeJSONObject(liveCreate.body)["interaction_id"] as? String)
        env.broker.commitResponse(interactionID: liveID, actionID: "ack", store: env.store)

        let allFrames = frames.snapshot()
        let sawLiveFrame = allFrames.contains {
            $0.contains("event: interaction_response") && $0.contains(liveID)
        }
        #expect(sawLiveFrame)

        teardown()
        #expect(env.broker.sseSubscriberCount == 0)
    }

    // MARK: - 7. Tailscale / Remote Security Hardening

    @Test("Security hardening enforces fail-closed Bearer auth, strict localhost-only Origin validation, and scoped tickerOnly principals")
    @MainActor
    func tailscaleSecurityHardeningAndScopedPrincipals() async throws {
        let env = try makeIsolatedEnvironment(tag: "security")
        defer { env.cleanup() }

        // Configure legacy token EMPTY and requireAuthToken FALSE to prove remote auth STILL fails closed!
        env.config.requireAuthToken = false
        env.config.authToken = ""
        env.config.strictRemoteAuth = true

        // 1. Fail-closed Bearer auth on non-loopback or proxy headers even when legacyToken is empty
        let remoteNoToken = TickerHTTPRequest(
            method: "GET",
            path: "/api/items",
            isLoopback: false
        )
        #expect(env.handler.handle(remoteNoToken).statusCode == 401)

        let remoteEmptyBearer = TickerHTTPRequest(
            method: "GET",
            path: "/api/items",
            headers: ["Authorization": "Bearer   "],
            isLoopback: false
        )
        #expect(env.handler.handle(remoteEmptyBearer).statusCode == 401)

        let xffNoToken = TickerHTTPRequest(
            method: "GET",
            path: "/api/items",
            headers: ["X-Forwarded-For": "100.64.0.19"],
            isLoopback: true
        )
        #expect(env.handler.handle(xffNoToken).statusCode == 401)

        let tailscaleHeaderNoToken = TickerHTTPRequest(
            method: "GET",
            path: "/api/items",
            headers: ["Tailscale-User-Login": "ops@example.ts.net"],
            isLoopback: true
        )
        #expect(env.handler.handle(tailscaleHeaderNoToken).statusCode == 401)

        // Verify loopback host classifier helper
        #expect(TickerMCPServer.isLoopbackHost(.ipv4(.loopback)) == true)
        #expect(TickerMCPServer.isLoopbackHost(.ipv6(.loopback)) == true)
        #expect(TickerMCPServer.isLoopbackHost(.name("100.64.0.19", nil)) == false)

        // 2. Strict Origin validation (403 on evil origin, allowed on 127.0.0.1, never wildcard `*`)
        let evilOriginResp = env.handler.handle(TickerHTTPRequest(
            method: "GET",
            path: "/health",
            headers: ["Origin": "https://evil.example.com"],
            isLoopback: true
        ))
        #expect(evilOriginResp.statusCode == 403)

        let localOriginResp = env.handler.handle(TickerHTTPRequest(
            method: "GET",
            path: "/health",
            headers: ["Origin": "http://127.0.0.1:3000"],
            isLoopback: true
        ))
        #expect(localOriginResp.statusCode == 200)
        #expect(localOriginResp.extraHeaders["Access-Control-Allow-Origin"] == "http://127.0.0.1:3000")
        #expect(localOriginResp.extraHeaders["Vary"] == "Origin")

        let serializedWithOrigin = try #require(String(data: localOriginResp.serializedHTTP(), encoding: .utf8))
        #expect(!serializedWithOrigin.contains("Access-Control-Allow-Origin: *"))

        let noOriginResp = env.handler.handle(TickerHTTPRequest(method: "GET", path: "/health"))
        let serializedNoOrigin = try #require(String(data: noOriginResp.serializedHTTP(), encoding: .utf8))
        #expect(!serializedNoOrigin.contains("Access-Control-Allow-Origin: *"))

        // 3. Scoped .tickerOnly principal: verified provenance (ignores spoofed source) & blocked from bridged tools
        let bridgedToolName = "synthetic_bridged_sec_\(UUID().uuidString.prefix(8).lowercased())"
        MiniBoxMCPRegistry.shared.register(
            MiniBoxMCPTool(
                name: bridgedToolName,
                ownerAppID: "prism",
                description: "Synthetic bridged tool for scope enforcement test",
                inputSchemaJSON: #"{"type":"object","properties":{"msg":{"type":"string"}}}"#
            ) { _ in
                (#"{"ok":true,"bridged":true}"#, false)
            }
        )
        defer { MiniBoxMCPRegistry.shared.unregister(name: bridgedToolName) }

        let tickerOnly = env.principalStore.createPrincipal(name: "Remote Ops Bot", scope: .tickerOnly)
        let fullSuite = env.principalStore.createPrincipal(name: "Trusted Admin", scope: .fullSuite)
        let tickerOnlyHeaders = ["Authorization": "Bearer \(tickerOnly.rawToken)"]
        let fullSuiteHeaders = ["Authorization": "Bearer \(fullSuite.rawToken)"]

        // tickerOnly principal can post interactive card remotely; provenance MUST equal principal name (ignoring spoofed source)
        let scopedPost = try await callMCPToolAsync(
            handler: env.handler,
            id: 50,
            name: "ticker_post_interactive",
            arguments: [
                "text": "Remote approval gate",
                "source": "Spoofed Root Admin",
                "template": "approval",
                "full_content": "Remote ops verification: all pre-flight health checks passed with zero downtime impact.\n" + radarPostContext
            ],
            headers: tickerOnlyHeaders,
            isLoopback: false
        )
        #expect(scopedPost.isError == false)
        #expect(scopedPost.payload["provenance"] as? String == "Remote Ops Bot")
        let scopedIxID = try #require(scopedPost.payload["interaction_id"] as? String)
        let storedScopedItem = try #require(env.store.item(interactionID: scopedIxID))
        #expect(storedScopedItem.interaction?.provenance == "Remote Ops Bot")
        #expect(storedScopedItem.interaction?.ownerPrincipalID == tickerOnly.record.id)

        // tickerOnly tools/list omits bridged tools
        let scopedListResp = await env.handler.handleAsync(try makeJSONRequest(
            method: "POST",
            path: "/mcp",
            headers: tickerOnlyHeaders,
            body: ["jsonrpc": "2.0", "id": 51, "method": "tools/list"],
            isLoopback: false
        ))
        #expect(scopedListResp.statusCode == 200)
        let scopedListJSON = try decodeJSONObject(scopedListResp.body)
        let scopedListResult = try #require(scopedListJSON["result"] as? [String: Any])
        let scopedTools = try #require(scopedListResult["tools"] as? [[String: Any]])
        let scopedToolNames = Set(scopedTools.compactMap { $0["name"] as? String })
        #expect(scopedToolNames.contains("ticker_post_interactive"))
        #expect(!scopedToolNames.contains(bridgedToolName))

        // tickerOnly tools/call on bridged tool is blocked
        let blockedBridgeCall = try await callMCPToolAsync(
            handler: env.handler,
            id: 52,
            name: bridgedToolName,
            arguments: ["msg": "should-be-blocked"],
            headers: tickerOnlyHeaders,
            isLoopback: false
        )
        #expect(blockedBridgeCall.isError == true)
        let blockedRaw = (blockedBridgeCall.payload["raw"] as? String) ?? ""
        #expect(blockedRaw.lowercased().contains("forbidden"))

        // Contrast: fullSuite principal sees & can invoke bridged tool
        let fullListResp = await env.handler.handleAsync(try makeJSONRequest(
            method: "POST",
            path: "/mcp",
            headers: fullSuiteHeaders,
            body: ["jsonrpc": "2.0", "id": 53, "method": "tools/list"],
            isLoopback: false
        ))
        let fullListJSON = try decodeJSONObject(fullListResp.body)
        let fullListResult = try #require(fullListJSON["result"] as? [String: Any])
        let fullTools = try #require(fullListResult["tools"] as? [[String: Any]])
        let fullToolNames = Set(fullTools.compactMap { $0["name"] as? String })
        #expect(fullToolNames.contains(bridgedToolName))

        let allowedBridgeCall = try await callMCPToolAsync(
            handler: env.handler,
            id: 54,
            name: bridgedToolName,
            arguments: ["msg": "allowed"],
            headers: fullSuiteHeaders,
            isLoopback: false
        )
        #expect(allowedBridgeCall.isError == false)
        #expect(allowedBridgeCall.payload["bridged"] as? Bool == true)
    }

    // MARK: - 8. Editable Urgency Rules (TickerUrgencyStore)

    @Test("TickerUrgencyStore enforces specificity priority, persists custom rules, and suppresses alerts on DND or muted channels")
    @MainActor
    func editableUrgencyRulesSpecificityPersistenceAndSuppression() throws {
        let suiteName = "com.tiago.minibox.ticker.urgency.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let urgencyStore = TickerUrgencyStore(defaults: defaults)
        let config = TickerConfigStore(defaults: defaults)

        // Add channel and messageType rules to test full specificity hierarchy:
        // template (0) > messageType (1) > channel (2) > priority (3)
        let channelRule = TickerUrgencyRule(
            name: "Deploys Channel",
            matchKind: .channel,
            matchValue: "deploys",
            sound: .submarine,
            wakeHUD: true,
            promoteToFocus: false
        )
        let messageTypeRule = TickerUrgencyRule(
            name: "Incident Type",
            matchKind: .messageType,
            matchValue: "incident",
            sound: .basso,
            wakeHUD: true,
            promoteToFocus: true
        )
        urgencyStore.addRule(channelRule)
        urgencyStore.addRule(messageTypeRule)

        // Item matching ALL FOUR (template=approval, messageType=incident, channel=deploys, priority=breaking) -> template wins
        let allFourItem = TickerItem(
            text: "Approve emergency rollback",
            channel: "deploys",
            messageType: "incident",
            priority: .breaking,
            interaction: TickerInteractionState(templateID: "approval")
        )
        let templateDecision = urgencyStore.evaluate(allFourItem)
        #expect(templateDecision.sound == .glass)
        #expect(templateDecision.wakeHUD == true)
        #expect(templateDecision.promoteToFocus == true)

        // Item matching messageType + channel + priority -> messageType wins
        let msgTypeItem = TickerItem(
            text: "Database failover triggered",
            channel: "deploys",
            messageType: "incident",
            priority: .breaking
        )
        let msgTypeDecision = urgencyStore.evaluate(msgTypeItem)
        #expect(msgTypeDecision.matchedRuleName == "Incident Type")
        #expect(msgTypeDecision.sound == .basso)
        #expect(msgTypeDecision.wakeHUD == true)

        // Item matching channel + priority -> channel wins over priority
        let channelItem = TickerItem(
            text: "Production build finished",
            channel: "deploys",
            priority: .breaking
        )
        let channelDecision = urgencyStore.evaluate(channelItem)
        #expect(channelDecision.matchedRuleName == "Deploys Channel")
        #expect(channelDecision.sound == .submarine)
        #expect(channelDecision.wakeHUD == true)
        #expect(channelDecision.promoteToFocus == false)

        // Item matching only priority -> priority rule applies
        let priorityOnlyItem = TickerItem(
            text: "General breaking alert",
            channel: "general",
            priority: .breaking
        )
        let priorityDecision = urgencyStore.evaluate(priorityOnlyItem)
        #expect(priorityDecision.sound == .hero)
        #expect(priorityDecision.wakeHUD == true)

        // Persistence & reload of custom rules
        let reloaded = TickerUrgencyStore(defaults: defaults)
        #expect(reloaded.rules.contains(where: { $0.id == channelRule.id }))
        #expect(reloaded.rules.contains(where: { $0.id == messageTypeRule.id }))
        #expect(reloaded.evaluate(channelItem).sound == .submarine)

        // Delete custom rule & verify reload reflects deletion
        reloaded.deleteRule(id: channelRule.id)
        let reloadedAfterDelete = TickerUrgencyStore(defaults: defaults)
        #expect(!reloadedAfterDelete.rules.contains(where: { $0.id == channelRule.id }))
        // Now channelItem falls through to breaking priority rule (.hero)
        #expect(reloadedAfterDelete.evaluate(channelItem).sound == .hero)

        // Muted channel suppresses sound and wakeHUD
        config.setChannelMuted("deploys", muted: true)
        let mutedDecision = reloadedAfterDelete.evaluate(allFourItem, mutedChannels: config.mutedChannels)
        #expect(mutedDecision == .silent)
        #expect(mutedDecision.sound == .none)
        #expect(mutedDecision.wakeHUD == false)

        // Unmuted channel triggers wakeHUD
        let unmutedDecision = reloadedAfterDelete.evaluate(priorityOnlyItem, mutedChannels: config.mutedChannels)
        #expect(unmutedDecision.sound == .hero)
        #expect(unmutedDecision.wakeHUD == true)

        // DND enabled suppresses sound and wakeHUD even for unmuted breaking approval cards, and persists
        reloadedAfterDelete.dndEnabled = true
        let dndDecision = reloadedAfterDelete.evaluate(priorityOnlyItem, mutedChannels: config.mutedChannels)
        #expect(dndDecision == .silent)
        #expect(dndDecision.sound == .none)
        #expect(dndDecision.wakeHUD == false)

        let reloadedWithDND = TickerUrgencyStore(defaults: defaults)
        #expect(reloadedWithDND.dndEnabled == true)
        #expect(reloadedWithDND.evaluate(priorityOnlyItem) == .silent)
    }

    // MARK: - Isolated Test Harness Helpers

    @MainActor
    private struct IsolatedTickerEnvironment {
        let suiteName: String
        let defaults: UserDefaults
        let tempDir: URL
        let boardURL: URL
        let feedsURL: URL
        let templatesURL: URL
        let store: TickerStore
        let config: TickerConfigStore
        let broker: TickerResponseBroker
        let templateStore: TickerTemplateStore
        let principalStore: TickerPrincipalStore
        let handler: TickerMCPHandler

        func cleanup() {
            defaults.removePersistentDomain(forName: suiteName)
            try? FileManager.default.removeItem(at: tempDir)
        }
    }

    @MainActor
    private func makeIsolatedEnvironment(tag: String) throws -> IsolatedTickerEnvironment {
        let id = UUID().uuidString
        let suiteName = "com.tiago.minibox.ticker.twoway.\(tag).\(id)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("minibox-ticker-twoway-\(tag)-\(id)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)

        let boardURL = tempDir.appendingPathComponent("board.json")
        let feedsURL = tempDir.appendingPathComponent("feeds.json")
        let templatesURL = tempDir.appendingPathComponent("templates.json")

        let store = TickerStore(storageURL: boardURL, feedsStorageURL: feedsURL)
        let config = TickerConfigStore(defaults: defaults)
        let broker = TickerResponseBroker()
        let templateStore = TickerTemplateStore(storageURL: templatesURL)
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

        return IsolatedTickerEnvironment(
            suiteName: suiteName,
            defaults: defaults,
            tempDir: tempDir,
            boardURL: boardURL,
            feedsURL: feedsURL,
            templatesURL: templatesURL,
            store: store,
            config: config,
            broker: broker,
            templateStore: templateStore,
            principalStore: principalStore,
            handler: handler
        )
    }

    @MainActor
    private func callMCPToolAsync(
        handler: TickerMCPHandler,
        id: Int,
        name: String,
        arguments: [String: Any],
        headers: [String: String] = [:],
        isLoopback: Bool = true
    ) async throws -> (isError: Bool, payload: [String: Any]) {
        let req = try makeJSONRequest(
            method: "POST",
            path: "/mcp",
            headers: headers,
            body: [
                "jsonrpc": "2.0",
                "id": id,
                "method": "tools/call",
                "params": [
                    "name": name,
                    "arguments": arguments
                ]
            ],
            isLoopback: isLoopback
        )
        let resp = await handler.handleAsync(req)
        #expect(resp.statusCode == 200)
        let rpcJSON = try decodeJSONObject(resp.body)
        let result = try #require(rpcJSON["result"] as? [String: Any])
        let isError = (result["isError"] as? Bool) ?? false
        let content = try #require(result["content"] as? [[String: Any]])
        let text = try #require(content.first?["text"] as? String)
        let payload = (try? JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any]) ?? ["raw": text]
        return (isError, payload)
    }

    private func makeJSONRequest(
        method: String,
        path: String,
        headers: [String: String] = [:],
        body: [String: Any],
        isLoopback: Bool = true
    ) throws -> TickerHTTPRequest {
        let data = try JSONSerialization.data(withJSONObject: body)
        var allHeaders = headers
        allHeaders["Content-Type"] = "application/json"
        return TickerHTTPRequest(
            method: method,
            path: path,
            headers: allHeaders,
            body: data,
            isLoopback: isLoopback
        )
    }

    @Test("Security regressions: redacted instructions, board ownership, Host validation, SSE revocation, malformed framing & GET /mcp 405")
    @MainActor
    func adversarialSecurityRegressions() async throws {
        let env = try makeIsolatedEnvironment(tag: "sec-regressions")
        defer { env.cleanup() }

        env.config.requireAuthToken = true
        env.config.authToken = "mbt_super_secret_legacy_full_suite_token"

        let pA = env.principalStore.createPrincipal(name: "Agent A", scope: .tickerOnly)
        let pB = env.principalStore.createPrincipal(name: "Agent B", scope: .tickerOnly)
        let authA = ["Authorization": "Bearer \(pA.rawToken)"]
        let authB = ["Authorization": "Bearer \(pB.rawToken)"]

        // P0-1: Server-rendered instructions MUST NEVER leak legacy full-suite token
        let instrResp = env.handler.handle(TickerHTTPRequest(method: "GET", path: "/api/v1/instructions", headers: authA))
        #expect(instrResp.statusCode == 200)
        let instrText = String(data: instrResp.body, encoding: .utf8) ?? ""
        #expect(!instrText.contains("mbt_super_secret_legacy_full_suite_token"))
        #expect(instrText.contains("<MINIBOX_BEARER_TOKEN>"))

        // P0-2: Board routes enforce interaction ownership
        let created = env.handler.handle(try makeJSONRequest(method: "POST", path: "/api/interactions", headers: authA, body: [
            "text": "Approve secret transfer",
            "template": "approval",
            "full_content": "Key rotation audit: scoped vault token verified, zero production service disruption expected.",
            "dedupe_key": "shared-dedupe-1"
        ]))
        #expect(created.statusCode == 201)
        let createdObj = try decodeJSONObject(created.body)
        let itemID = try #require(createdObj["item_id"] as? String)
        let interactionID = try #require(createdObj["interaction_id"] as? String)

        // Agent B cannot see Agent A's interaction in GET /api/items
        let listB = env.handler.handle(TickerHTTPRequest(method: "GET", path: "/api/items", headers: authB))
        #expect(listB.statusCode == 200)
        let listBText = String(data: listB.body, encoding: .utf8) ?? ""
        #expect(!listBText.contains(interactionID))

        // Agent B cannot DELETE or PATCH Agent A's interaction item
        let delB = env.handler.handle(TickerHTTPRequest(method: "DELETE", path: "/api/items/\(itemID)", headers: authB))
        #expect(delB.statusCode == 403)
        let patchB = env.handler.handle(try makeJSONRequest(method: "PATCH", path: "/api/items/\(itemID)", headers: authB, body: ["text": "Hijacked"]))
        #expect(patchB.statusCode == 403)

        // Agent B cannot overwrite via dedupe_key or wipe via DELETE /api/items
        let dedupeB = env.handler.handle(try makeJSONRequest(method: "POST", path: "/api/items", headers: authB, body: [
            "text": "Overwrite attempt",
            "dedupe_key": "shared-dedupe-1"
        ]))
        #expect(dedupeB.statusCode == 403)
        _ = env.handler.handle(TickerHTTPRequest(method: "DELETE", path: "/api/items", headers: authB))
        #expect(env.store.item(interactionID: interactionID) != nil)

        // P0-3: Host header DNS rebinding rejected with 403
        let badHost = env.handler.handle(TickerHTTPRequest(method: "GET", path: "/api/items", headers: [
            "Host": "evil.attacker.com:4789",
            "Authorization": "Bearer \(pA.rawToken)"
        ]))
        #expect(badHost.statusCode == 403)

        // P0-4: SSE stream force-closes when principal is revoked
        let sseResp = await env.handler.handleAsync(TickerHTTPRequest(method: "GET", path: "/api/responses/stream", headers: authA))
        #expect(sseResp.statusCode == 200)
        let starter = try #require(sseResp.sseStream)
        let closedFlag = LockedCollector<Bool>()
        let teardown = starter({ _ in }, {
            closedFlag.append(true)
        })
        #expect(env.broker.sseSubscriberCount == 1)
        env.principalStore.revokePrincipal(id: pA.record.id)
        #expect(closedFlag.snapshot() == [true])
        teardown()

        // P0-5: Negative Content-Length rejected cleanly without crashing, NaN progress clamped
        let malformedRaw = Data("POST /mcp HTTP/1.1\r\nHost: 127.0.0.1\r\nContent-Length: -5\r\n\r\nhello".utf8)
        #expect(TickerMCPServer.tryParseHTTPRequest(from: malformedRaw) == nil)
        let nanBlock = TickerWidgetBlock.parse(from: ["type": "progress", "label": "Load", "value": Double.nan])
        if case .progress(_, _, let v, _) = nanBlock {
            #expect(v.isFinite && v == 0.0)
        } else {
            Issue.record("Expected progress block")
        }

        // P1-5: GET /mcp with Accept: text/event-stream returns 405 Method Not Allowed
        let sseMCP = env.handler.handle(TickerHTTPRequest(method: "GET", path: "/mcp", headers: [
            "Accept": "text/event-stream",
            "Authorization": "Bearer \(pB.rawToken)"
        ]))
        #expect(sseMCP.statusCode == 405)
    }

    @Test("Pass-2 security regressions: ownerless records, remote auth with flags off, SSE revoke window, duplicate CL, idempotency fields, DND HUD gate")
    @MainActor
    func pass2SecurityAndUrgencyRegressions() async throws {
        let env = try makeIsolatedEnvironment(tag: "pass2")
        defer { env.cleanup() }

        let pRemote = env.principalStore.createPrincipal(name: "Remote Laptop", scope: .tickerOnly)

        // 1. P0-2: Missing ownerPrincipalID decodes as "local", and explicit empty owner is denied to non-local principals
        let legacyJSON = Data("""
        {
          "interactionID": "ix_legacy_ownerless",
          "status": "pending",
          "provenance": "Legacy",
          "actions": [],
          "blocks": []
        }
        """.utf8)
        let decodedLegacy = try JSONDecoder().decode(TickerInteractionState.self, from: legacyJSON)
        #expect(decodedLegacy.ownerPrincipalID == "local")

        let emptyOwnerState = TickerInteractionState(
            interactionID: "ix_empty_owner",
            status: .pending,
            provenance: "Legacy",
            ownerPrincipalID: ""
        )
        let remoteAuthPrincipal = TickerAuthenticatedPrincipal(
            id: pRemote.record.id,
            displayName: pRemote.record.name,
            scope: .tickerOnly,
            isLegacyToken: false
        )
        let localFullPrincipal = TickerAuthenticatedPrincipal(
            id: "local",
            displayName: "Local Agent",
            scope: .fullSuite,
            isLegacyToken: false
        )
        #expect(!remoteAuthPrincipal.canAccessInteraction(emptyOwnerState))
        #expect(!remoteAuthPrincipal.canAccessInteraction(decodedLegacy))
        #expect(localFullPrincipal.canAccessInteraction(emptyOwnerState))

        // 2. P0-3: Remote/forwarded ingress ALWAYS requires Bearer auth even when requireAuthToken and strictRemoteAuth are BOTH false
        env.config.requireAuthToken = false
        env.config.strictRemoteAuth = false
        let nonLoopbackResp = env.handler.handle(TickerHTTPRequest(
            method: "GET",
            path: "/api/items",
            headers: ["Host": "127.0.0.1:4789"],
            isLoopback: false
        ))
        #expect(nonLoopbackResp.statusCode == 401)
        let forwardedResp = env.handler.handle(TickerHTTPRequest(
            method: "GET",
            path: "/api/items",
            headers: [
                "Host": "127.0.0.1:4789",
                "X-Forwarded-For": "100.64.0.9"
            ],
            isLoopback: true
        ))
        #expect(forwardedResp.statusCode == 401)

        // 3. P0-4: Revoking a principal between response creation and sseStream invocation immediately closes without subscribing
        env.config.requireAuthToken = true
        let pRace = env.principalStore.createPrincipal(name: "Race Client", scope: .tickerOnly)
        let sseResp = await env.handler.handleAsync(TickerHTTPRequest(
            method: "GET",
            path: "/api/responses/stream",
            headers: ["Authorization": "Bearer \(pRace.rawToken)"]
        ))
        #expect(sseResp.statusCode == 200)
        let starter = try #require(sseResp.sseStream)
        env.principalStore.revokePrincipal(id: pRace.record.id)
        let raceClosed = LockedCollector<Bool>()
        let raceTeardown = starter({ _ in }, {
            raceClosed.append(true)
        })
        #expect(raceClosed.snapshot() == [true])
        #expect(env.broker.sseSubscriberCount == 0)
        raceTeardown()

        // 4. P0-5: Duplicate Content-Length and Transfer-Encoding headers are rejected as malformed
        let dupCL = Data("POST /mcp HTTP/1.1\r\nHost: 127.0.0.1\r\nContent-Length: 5\r\nContent-Length: 5\r\n\r\nhello".utf8)
        #expect(TickerMCPServer.tryParseHTTPRequest(from: dupCL) == nil)
        let teReq = Data("POST /mcp HTTP/1.1\r\nHost: 127.0.0.1\r\nTransfer-Encoding: chunked\r\n\r\n0\r\n\r\n".utf8)
        #expect(TickerMCPServer.tryParseHTTPRequest(from: teReq) == nil)

        // 5. P1-1: Idempotency fingerprint detects mutations to url, pinned, ttl_minutes, and visual
        let authRemote = ["Authorization": "Bearer \(pRemote.rawToken)"]
        let baseBody: [String: Any] = [
            "text": "Deploy check",
            "template": "approval",
            "full_content": "Deploy check PR #1: 234 tests green, binary size within budget, rollback tag prepared.",
            "idempotency_key": "idem-p1-fields",
            "url": "https://example.com/pr/1",
            "pinned": false,
            "ttl_minutes": 30
        ]
        let firstPost = env.handler.handle(try makeJSONRequest(method: "POST", path: "/api/interactions", headers: authRemote, body: baseBody))
        #expect(firstPost.statusCode == 201)

        var changedURL = baseBody
        changedURL["url"] = "https://example.com/pr/2"
        #expect(env.handler.handle(try makeJSONRequest(method: "POST", path: "/api/interactions", headers: authRemote, body: changedURL)).statusCode == 409)

        var changedPinned = baseBody
        changedPinned["pinned"] = true
        #expect(env.handler.handle(try makeJSONRequest(method: "POST", path: "/api/interactions", headers: authRemote, body: changedPinned)).statusCode == 409)

        var changedTTL = baseBody
        changedTTL["ttl_minutes"] = 60
        #expect(env.handler.handle(try makeJSONRequest(method: "POST", path: "/api/interactions", headers: authRemote, body: changedTTL)).statusCode == 409)

        // 6. P1-4: Post paths respect TickerUrgencyStore DND and muted channels when waking HUD
        let urgencyDefaults = try #require(UserDefaults(suiteName: "com.tiago.minibox.ticker.p1-4.\(UUID().uuidString)"))
        let isolatedUrgency = TickerUrgencyStore(defaults: urgencyDefaults)
        var hudWakes: [Bool] = []
        let gatedHandler = TickerMCPHandler(
            store: env.store,
            config: env.config,
            broker: env.broker,
            templateStore: env.templateStore,
            principalStore: env.principalStore,
            urgencyStore: isolatedUrgency,
            onSetHUDVisible: { hudWakes.append($0) }
        )
        env.config.autoShowOnIncoming = true

        // DND enabled -> breaking post and interactive post MUST NOT wake HUD
        isolatedUrgency.dndEnabled = true
        _ = gatedHandler.handle(try makeJSONRequest(method: "POST", path: "/api/items", headers: authRemote, body: [
            "text": "Breaking under DND",
            "priority": "breaking"
        ]))
        _ = gatedHandler.handle(try makeJSONRequest(method: "POST", path: "/api/interactions", headers: authRemote, body: [
            "text": "Approval under DND",
            "template": "approval",
            "full_content": "Approval under DND test evidence: all checks passed and rollback ready."
        ]))
        #expect(hudWakes.isEmpty)

        // DND disabled, channel muted -> MUST NOT wake HUD
        isolatedUrgency.dndEnabled = false
        env.config.mutedChannels.insert("noisy")
        _ = gatedHandler.handle(try makeJSONRequest(method: "POST", path: "/api/items", headers: authRemote, body: [
            "text": "Breaking on muted channel",
            "channel": "noisy",
            "priority": "breaking"
        ]))
        #expect(hudWakes.isEmpty)

        // Even with everything on, the handler never opens the window. Only the private reading does (TickerReaderTests).
        _ = gatedHandler.handle(try makeJSONRequest(method: "POST", path: "/api/items", headers: authRemote, body: [
            "text": "Breaking live alert",
            "channel": "deploys",
            "priority": "breaking"
        ]))
        #expect(hudWakes.isEmpty)

        // 7. Pass-3 P0-2: Broker waitForResponse and cancelInteraction deny empty-owner interaction for non-local principals
        let ownerlessItem = env.store.post(
            text: "Legacy ownerless card",
            interaction: TickerInteractionState(
                interactionID: "ix_broker_ownerless",
                status: .pending,
                provenance: "Legacy",
                ownerPrincipalID: ""
            )
        )
        #expect(ownerlessItem != nil)
        let brokerWait = await env.broker.waitForResponse(
            interactionID: "ix_broker_ownerless",
            principalID: pRemote.record.id,
            waitMs: 0,
            store: env.store
        )
        #expect(brokerWait.forbidden == true)
        let brokerCancel = env.broker.cancelInteraction(
            interactionID: "ix_broker_ownerless",
            principalID: pRemote.record.id,
            store: env.store
        )
        #expect(brokerCancel.forbidden == true)

        // 8. Pass-3 P0-4: Rotating legacy authToken immediately closes open legacy SSE streams
        let legacyToken = env.config.authToken
        let legacySSEResp = await env.handler.handleAsync(TickerHTTPRequest(
            method: "GET",
            path: "/api/responses/stream",
            headers: ["Authorization": "Bearer \(legacyToken)"]
        ))
        #expect(legacySSEResp.statusCode == 200)
        let legacyStarter = try #require(legacySSEResp.sseStream)
        let legacyClosed = LockedCollector<Bool>()
        let legacyTeardown = legacyStarter({ _ in }, {
            legacyClosed.append(true)
        })
        #expect(env.broker.sseSubscriberCount == 1)
        env.config.regenerateToken()
        #expect(legacyClosed.snapshot() == [true])
        #expect(env.broker.sseSubscriberCount == 0)
        legacyTeardown()

        // 9. Pass-3 P1-1: Changing incident_status, source, category, or symbol with same idempotency_key returns 409
        var changedIncident = baseBody
        changedIncident["incident_status"] = "mitigated"
        #expect(env.handler.handle(try makeJSONRequest(method: "POST", path: "/api/interactions", headers: authRemote, body: changedIncident)).statusCode == 409)

        var changedSource = baseBody
        changedSource["source"] = "Different Agent"
        #expect(env.handler.handle(try makeJSONRequest(method: "POST", path: "/api/interactions", headers: authRemote, body: changedSource)).statusCode == 409)
    }

    private func decodeJSONObject(_ data: Data) throws -> [String: Any] {
        try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
    }
}

private final class LockedCollector<Element: Sendable>: @unchecked Sendable {
    private let lock = NSLock()
    private var items: [Element] = []

    func append(_ element: Element) {
        lock.lock()
        items.append(element)
        lock.unlock()
    }

    func snapshot() -> [Element] {
        lock.lock()
        let copy = items
        lock.unlock()
        return copy
    }
}
