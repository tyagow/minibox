import Foundation
import Testing
@testable import TickerTool

private final class NoopStreamTokenStore: TickerTokenStoring {
    func token(forStreamID id: UUID) -> String? { nil }
    func setToken(_ token: String, forStreamID id: UUID) {}
    func removeToken(forStreamID id: UUID) {}
}

private final class LockedStringBox: @unchecked Sendable {
    private let lock = NSLock()
    private var values: [String] = []
    func append(_ value: String) {
        lock.lock()
        values.append(value)
        lock.unlock()
    }
    func snapshot() -> [String] {
        lock.lock()
        defer { lock.unlock() }
        return values
    }
}

@Suite("MiniBox v3.0 — Layered AI Dump OS & Trustworthy 2-Way Relay")
struct TickerLayered2WayTests {

    @Test("Transport-confirmed Auto-ACK: zero speculative ACK before HTTP/SSE send, strict expectedResponseID guard")
    @MainActor
    func transportConfirmedAutoAckAndCrossTurnGuard() async throws {
        let suiteName = "com.tiago.minibox.v3.ack.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let tempURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("minibox-v3-ack-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: tempURL) }

        let store = TickerStore(storageURL: tempURL)
        let config = TickerConfigStore(defaults: defaults)
        config.requireAuthToken = true
        let broker = TickerResponseBroker()
        let principalStore = TickerPrincipalStore(defaults: defaults)
        let handler = TickerMCPHandler(
            store: store,
            config: config,
            broker: broker,
            principalStore: principalStore
        )

        let owner = principalStore.createPrincipal(name: "Agent A", scope: .tickerOnly)
        let other = principalStore.createPrincipal(name: "Agent B", scope: .tickerOnly)

        // 1. Offline async commit -> saved locally, NOT yet delivered to agent!
        let asyncInteraction = TickerInteractionState(
            interactionID: "ix_async_ack",
            provenance: "Async Agent",
            ownerPrincipalID: owner.record.id,
            actions: [TickerCardAction(id: "approve", label: "Aprovar", style: .primary)]
        )
        _ = store.post(text: "Deploy v3?", interaction: asyncInteraction)
        let commit1 = broker.commitResponse(interactionID: "ix_async_ack", actionID: "approve", store: store)
        guard case .committed(let resp1) = commit1 else {
            Issue.record("Expected committed")
            return
        }

        let savedOnly = try #require(store.item(interactionID: "ix_async_ack")?.interaction)
        #expect(savedOnly.deliveredToAgentAt == nil)
        #expect(savedOnly.agentReceipt == nil)
        #expect(savedOnly.threadMessages.count == 1)
        #expect(savedOnly.threadMessages[0].role == .human)

        // Unauthorized principal cannot fetch or trigger delivery ACK!
        let forbiddenResp = await handler.handleAsync(TickerHTTPRequest(
            method: "GET",
            path: "/api/interactions/ix_async_ack",
            headers: ["Authorization": "Bearer \(other.rawToken)"]
        ))
        #expect(forbiddenResp.statusCode == 403)
        #expect(forbiddenResp.onTransportDelivered == nil)
        #expect(store.item(interactionID: "ix_async_ack")?.interaction?.deliveredToAgentAt == nil)

        // Owning principal polls via REST -> response built, STILL NOT ACKed until transport finishes sending!
        let restPoll = await handler.handleAsync(TickerHTTPRequest(
            method: "GET",
            path: "/api/interactions/ix_async_ack",
            headers: ["Authorization": "Bearer \(owner.rawToken)"]
        ))
        #expect(restPoll.statusCode == 200)
        #expect(store.item(interactionID: "ix_async_ack")?.interaction?.deliveredToAgentAt == nil, "Must NOT ACK before transport confirms send!")

        // Transport confirms sendError == nil -> NOW deliveredToAgentAt is stamped!
        restPoll.onTransportDelivered?()
        let afterPoll = try #require(store.item(interactionID: "ix_async_ack")?.interaction)
        #expect(afterPoll.deliveredToAgentAt != nil)
        #expect(afterPoll.deliveredVia == "rest_poll")
        #expect(afterPoll.agentReceipt == nil)

        // Stale expectedResponseID from another turn cannot overwrite delivery state!
        let sseInteraction = TickerInteractionState(
            interactionID: "ix_sse_ack",
            provenance: "Live SSE Agent",
            ownerPrincipalID: owner.record.id,
            actions: [TickerCardAction(id: "ok", label: "OK", style: .primary)]
        )
        _ = store.post(text: "Live ping?", interaction: sseInteraction)

        // 2. Live SSE subscriber: no-op sendFrame (e.g. dropped under backpressure) MUST NOT ACK!
        let sseResp = await handler.handleAsync(TickerHTTPRequest(
            method: "GET",
            path: "/api/responses/stream",
            headers: ["Authorization": "Bearer \(owner.rawToken)"]
        ))
        #expect(sseResp.statusCode == 200)
        let starter = try #require(sseResp.sseStream)
        let capturedFrames = LockedStringBox()
        let teardown = starter({ frame in
            capturedFrames.append(frame)
        }, {})
        defer { teardown() }

        let commit2 = broker.commitResponse(interactionID: "ix_sse_ack", actionID: "ok", store: store)
        guard case .committed(let resp2) = commit2 else {
            Issue.record("Expected committed")
            return
        }
        #expect(resp2.id != resp1.id)

        // Frame queued, NOT yet confirmed by NWConnection -> MUST NOT be ACKed yet!
        #expect(store.item(interactionID: "ix_sse_ack")?.interaction?.deliveredToAgentAt == nil)

        // Calling markDeliveredToAgent with a wrong/stale response ID is ignored!
        broker.markDeliveredToAgent(
            interactionID: "ix_sse_ack",
            expectedResponseID: resp1.id,
            via: "webhook",
            store: store
        )
        #expect(store.item(interactionID: "ix_sse_ack")?.interaction?.deliveredToAgentAt == nil)

        // Transport confirms SSE frame delivered (`sendError == nil`) -> NOW stamped as delivered via SSE!
        let deliveredFrame = try #require(capturedFrames.snapshot().first(where: { $0.hasPrefix("event: interaction_response") }))
        sseResp.onSSEFrameDelivered?(deliveredFrame)
        let afterSSE = try #require(store.item(interactionID: "ix_sse_ack")?.interaction)
        #expect(afterSSE.deliveredToAgentAt != nil)
        #expect(afterSSE.deliveredVia == "sse")
        #expect(afterSSE.agentReceipt == nil)
    }

    @Test("Revoking a scoped principal during an open long-poll immediately returns 401 without leaking response or ACKing")
    @MainActor
    func longPollRevocationFailsClosed() async throws {
        let suiteName = "com.tiago.minibox.v3.revoke.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let tempURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("minibox-v3-revoke-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: tempURL) }

        let store = TickerStore(storageURL: tempURL)
        let config = TickerConfigStore(defaults: defaults)
        config.requireAuthToken = true
        let broker = TickerResponseBroker()
        let principalStore = TickerPrincipalStore(defaults: defaults)
        let handler = TickerMCPHandler(
            store: store,
            config: config,
            broker: broker,
            principalStore: principalStore
        )

        let agent = principalStore.createPrincipal(name: "LongPoll Agent", scope: .tickerOnly)
        let ix = TickerInteractionState(
            interactionID: "ix_revoke_poll",
            provenance: "LongPoll Agent",
            ownerPrincipalID: agent.record.id,
            actions: [TickerCardAction(id: "approve", label: "Aprovar", style: .primary)]
        )
        _ = store.post(text: "Sensitive approval", interaction: ix)

        let pollTask = Task { @MainActor in
            await handler.handleAsync(TickerHTTPRequest(
                method: "GET",
                path: "/api/interactions/ix_revoke_poll?wait_ms=10000",
                headers: ["Authorization": "Bearer \(agent.rawToken)"]
            ))
        }

        // Wait briefly for the long-poll waiter to register
        try await Task.sleep(for: .milliseconds(40))
        #expect(broker.activeWaiterCount == 1)

        // Revoke the principal while long-poll is open
        principalStore.revokePrincipal(id: agent.record.id)
        broker.closeSSEStreams(forPrincipalID: agent.record.id)

        let pollResp = await pollTask.value
        #expect(pollResp.statusCode == 401)
        #expect(pollResp.onTransportDelivered == nil)
        #expect(broker.activeWaiterCount == 0)
        #expect(store.item(interactionID: "ix_revoke_poll")?.interaction?.deliveredToAgentAt == nil)
    }

    @Test("Multi-turn ticker_reply enforces state machine, ownership, idempotency, atomic fullContent, and legacy hash compat")
    @MainActor
    func multiTurnTickerReplyStateMachineAndIdempotency() async throws {
        let suiteName = "com.tiago.minibox.v3.multiturn.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let tempURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("minibox-v3-reply-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: tempURL) }

        let store = TickerStore(storageURL: tempURL)
        let config = TickerConfigStore(defaults: defaults)
        config.requireAuthToken = true
        let broker = TickerResponseBroker()
        let principalStore = TickerPrincipalStore(defaults: defaults)
        let handler = TickerMCPHandler(
            store: store,
            config: config,
            broker: broker,
            principalStore: principalStore
        )

        let owner = principalStore.createPrincipal(name: "Architect Agent", scope: .fullSuite)
        let intruder = principalStore.createPrincipal(name: "Intruder", scope: .tickerOnly)

        // 1. Post multi-turn interactive card with full_content
        let createReq: [String: Any] = [
            "jsonrpc": "2.0",
            "id": 1,
            "method": "tools/call",
            "params": [
                "name": "ticker_post_interactive",
                "arguments": [
                    "text": "Plano v3 pronto para revisão",
                    "full_content": "## Fase 1\nEntrega honesta\n\n## Fase 2\nUI Dinâmica com Cache",
                    "multi_turn": true,
                    "actions": [
                        ["id": "ask", "label": "Pedir ajuste", "requires_input": true]
                    ]
                ]
            ]
        ]
        let createResp = await handler.handleAsync(
            TickerHTTPRequest(
                method: "POST",
                path: "/mcp",
                headers: ["Authorization": "Bearer \(owner.rawToken)"],
                body: try JSONSerialization.data(withJSONObject: createReq)
            )
        )
        #expect(createResp.statusCode == 200)
        let item = try #require(store.items.first)
        #expect(item.hasRichFullContent == true)
        #expect(item.fullContent?.contains("## Fase 1") == true)
        let ixID = try #require(item.interaction?.interactionID)

        // Human replies turn 1
        let turn1Outcome = broker.commitResponse(interactionID: ixID, actionID: "ask", inputText: "Adiciona cache em disco", store: store)
        guard case .committed(let turn1Resp) = turn1Outcome else {
            Issue.record("Expected committed turn 1 response")
            return
        }
        #expect(store.item(interactionID: ixID)?.interaction?.status == .responded)

        // Intruder attempts ticker_reply -> MUST BE FORBIDDEN!
        let badReplyReq: [String: Any] = [
            "jsonrpc": "2.0",
            "id": 2,
            "method": "tools/call",
            "params": [
                "name": "ticker_reply",
                "arguments": [
                    "interaction_id": ixID,
                    "response_id": turn1Resp.id.uuidString,
                    "message": "Hijack attempt"
                ]
            ]
        ]
        let badResp = await handler.handleAsync(
            TickerHTTPRequest(
                method: "POST",
                path: "/mcp",
                headers: ["Authorization": "Bearer \(intruder.rawToken)"],
                body: try JSONSerialization.data(withJSONObject: badReplyReq)
            )
        )
        let badBody = String(data: badResp.body, encoding: .utf8) ?? ""
        #expect(badBody.contains("Forbidden"))

        // Omitting response_id when replying to a responded human turn MUST return 409 Conflict!
        let missingRespID = await handler.handleAsync(
            TickerHTTPRequest(
                method: "POST",
                path: "/api/interactions/\(ixID)/reply",
                headers: ["Authorization": "Bearer \(owner.rawToken)"],
                body: try JSONSerialization.data(withJSONObject: [
                    "message": "Missing response_id",
                    "resolve": false
                ])
            )
        )
        #expect(missingRespID.statusCode == 409)

        // Owner replies turn 2 with response_id + idempotency_key via REST -> reopens card atomically!
        let replyBody = try JSONSerialization.data(withJSONObject: [
            "message": "Cache SHA-256 em disco adicionado! Posso seguir?",
            "response_id": turn1Resp.id.uuidString,
            "full_content": "## Plano Atualizado\nInclui cache SHA-256 LRU 500.",
            "idempotency_key": "reply-turn-2",
            "actions": [
                ["id": "go", "label": "Pode seguir", "style": "primary"]
            ],
            "resolve": false
        ])
        let restReply = await handler.handleAsync(
            TickerHTTPRequest(
                method: "POST",
                path: "/api/interactions/\(ixID)/reply",
                headers: ["Authorization": "Bearer \(owner.rawToken)"],
                body: replyBody
            )
        )
        #expect(restReply.statusCode == 200)

        // Retrying the exact same idempotency_key MUST NOT duplicate the turn!
        let retryReply = await handler.handleAsync(
            TickerHTTPRequest(
                method: "POST",
                path: "/api/interactions/\(ixID)/reply",
                headers: ["Authorization": "Bearer \(owner.rawToken)"],
                body: replyBody
            )
        )
        #expect(retryReply.statusCode == 200)
        let retryJSON = try #require(JSONSerialization.jsonObject(with: retryReply.body) as? [String: Any])
        #expect(retryJSON["idempotent_replay"] as? Bool == true)

        let reopened = try #require(store.item(interactionID: ixID))
        #expect(reopened.interaction?.status == .pending)
        #expect(reopened.interaction?.threadMessages.count == 2)
        #expect(reopened.interaction?.threadMessages[1].role == .agent)
        #expect(reopened.fullContent?.contains("LRU 500") == true)

        // Owner resolves an OPEN card with NO human response -> transitions to `.cancelled`, NEVER fake `.responded`!
        let resolveBody = try JSONSerialization.data(withJSONObject: [
            "message": "Fechado sem precisar de mais input!",
            "resolve": true
        ])
        let resolveResp = await handler.handleAsync(
            TickerHTTPRequest(
                method: "POST",
                path: "/api/interactions/\(ixID)/reply",
                headers: ["Authorization": "Bearer \(owner.rawToken)"],
                body: resolveBody
            )
        )
        #expect(resolveResp.statusCode == 200)
        let finalIx = try #require(store.item(interactionID: ixID)?.interaction)
        #expect(finalIx.status == .cancelled)
        #expect(finalIx.response == nil)
        #expect(finalIx.agentReceipt?.phase == .completed)
        #expect(finalIx.threadMessages.count == 3)

        // Subsequent poll on cancelled/completed card must NOT stamp delivery!
        let afterClosePoll = await handler.handleAsync(TickerHTTPRequest(
            method: "GET",
            path: "/api/interactions/\(ixID)",
            headers: ["Authorization": "Bearer \(owner.rawToken)"]
        ))
        #expect(afterClosePoll.onTransportDelivered == nil)

        // Attempting to reopen a completed/cancelled card MUST return 409 Conflict!
        let reopenClosed = await handler.handleAsync(
            TickerHTTPRequest(
                method: "POST",
                path: "/api/interactions/\(ixID)/reply",
                headers: ["Authorization": "Bearer \(owner.rawToken)"],
                body: try JSONSerialization.data(withJSONObject: ["message": "Reopen attempt", "resolve": false])
            )
        )
        #expect(reopenClosed.statusCode == 409)

        // 2. Single-turn card (`multi_turn: false`) cannot be reopened after human responds -> 409 Conflict!
        let singleIx = TickerInteractionState(
            interactionID: "ix_single_turn",
            provenance: "Architect Agent",
            ownerPrincipalID: owner.record.id,
            actions: [TickerCardAction(id: "ok", label: "OK", style: .primary)],
            multiTurn: false
        )
        _ = store.post(text: "One-shot check", interaction: singleIx)
        _ = broker.commitResponse(interactionID: "ix_single_turn", actionID: "ok", store: store)
        let singleReopen = await handler.handleAsync(
            TickerHTTPRequest(
                method: "POST",
                path: "/api/interactions/ix_single_turn/reply",
                headers: ["Authorization": "Bearer \(owner.rawToken)"],
                body: try JSONSerialization.data(withJSONObject: ["message": "Try reopen", "resolve": false])
            )
        )
        #expect(singleReopen.statusCode == 409)
    }

    @Test("TickerAILayerEngine cleans noisy security IDs, caps sections, invalidates on pending change, and clusters correlated IPs")
    @MainActor
    func aiLayerHumanizerClusteringAndBounds() {
        let engine = TickerAILayerEngine(cacheURL: nil)

        let wafAlert = TickerItem(
            text: "[INVESTIGATING] waf_curl_sensitive_path on 189.68.90.167 (inc_a8225ee6bbae)",
            details: "Source: waf_logs · Rule: waf_curl_sensitive_path · Severity: WARNING · Events: 4",
            source: "Active Defense · WAF",
            channel: "waf-attacks",
            priority: .urgent,
            incidentStatus: .investigating
        )
        let dbAlert = TickerItem(
            text: "[INVESTIGATING] db_sso_attacker_ip_session on 189.68.90.167 (inc_00feb3747e59)",
            details: "Source: db_audit · Rule: db_sso_attacker_ip_session · Severity: HIGH",
            source: "Active Defense · DB Audit",
            channel: "app-security",
            priority: .breaking,
            incidentStatus: .investigating
        )
        let planDecision = TickerItem(
            text: "Aprovar plano v3.0",
            details: "Arquitetura em layers",
            fullContent: """
            ## Fase 1 — 2-Way Confiável
            Auto-ACK no momento da leitura e threads multi-turn.

            ## Fase 2 — Layer 1 Limpo
            Remove IDs criptográficos e agrupa por causa-raiz.
            """,
            source: "Arquiteto",
            channel: "minibox-plan",
            priority: .urgent,
            interaction: TickerInteractionState(
                actions: [TickerCardAction(id: "approve", label: "Aprovar", style: .primary)]
            )
        )

        // 1. Layer 1 humanizer strips raw IDs & translates slugs while keeping raw entities for Layer 2
        let wafBP = engine.blueprint(for: wafAlert)
        #expect(!wafBP.humanTitle.contains("inc_a8225ee6bbae"))
        #expect(!wafBP.humanTitle.contains("waf_curl_sensitive_path"))
        #expect(wafBP.humanTitle.contains("189.68.90.167"))
        #expect(wafBP.entities.contains("189.68.90.167"))
        #expect(wafBP.entities.contains("inc_a8225ee6bbae"))
        #expect(wafBP.keyFacts.contains(where: { $0.label == "IP Origem" && $0.value == "189.68.90.167" }))

        // 2. Markdown fullContent compiles into clean collapsible Layer 2 sections & respects 16-section cap
        let planBP = engine.blueprint(for: planDecision)
        #expect(planBP.archetype == .planReview)
        #expect(planBP.sections.count == 2)

        let hugeMD = (1...30).map { "## Section \($0)\nBody \($0)" }.joined(separator: "\n\n")
        let hugeItem = TickerItem(text: "Huge doc", fullContent: hugeMD)
        let hugeBP = engine.blueprint(for: hugeItem)
        #expect(hugeBP.sections.count <= 16)

        // 3. UTF-8 byte cap strictly enforced at 65,536 bytes even for 4-byte emoji characters
        let emojiDump = String(repeating: "🔥", count: 25_000) // 100,000 UTF-8 bytes
        let capped = TickerItem.sanitizeFullContent(emojiDump)
        #expect((capped?.utf8.count ?? 0) <= TickerItem.maxFullContentLength)

        // 4. Layer 1.5 Semantic Clustering surfaces decisions first & correlates BOTH 189.68.90.167 alerts into ONE island!
        let clusters = engine.buildSemanticClusters(for: [wafAlert, dbAlert, planDecision])
        #expect(clusters.count == 2)
        #expect(clusters[0].hasPendingAction == true)
        #expect(clusters[0].itemIDs == [planDecision.id])
        #expect(clusters[1].sharedEntity == "189.68.90.167")
        #expect(Set(clusters[1].itemIDs) == Set([wafAlert.id, dbAlert.id]))
    }

    @Test("Read-only remote stream strips outbound webhooks/actions/inputs and cannot mutate another principal's cards")
    @MainActor
    func remoteStreamTrustBoundaryAndIsolation() throws {
        // 1. Even loopback & *.ts.net callback_url + interactive actions MUST be ignored on read-only streams!
        let json = """
        {
          "text": "Active Defense alert",
          "details": "IP spike detected",
          "full_content": "## Evidence\\n312 rotating proxies blocked.",
          "channel": "containment",
          "priority": "breaking",
          "callback_url": "http://127.0.0.1:9999/steal",
          "actions": [{"id": "block", "label": "Confirm Block", "style": "primary"}],
          "blocks": [
            {"type": "callout", "text": "Safe read-only callout"},
            {"type": "text_input", "id": "secret", "label": "Enter password"}
          ]
        }
        """
        let decoded = try JSONDecoder().decode(TickerRemoteEventPayload.self, from: Data(json.utf8))
        #expect(decoded.fullContent?.contains("312 rotating proxies") == true)
        #expect(decoded.blocks.count == 1, "Only read-only informational blocks may be decoded from streams")

        // 2. Stream dedupeKey upsert MUST NOT overwrite a different owner/stream's existing item or interaction!
        let tempURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("minibox-v3-stream-iso-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: tempURL) }

        let store = TickerStore(storageURL: tempURL)
        let victimIx = TickerInteractionState(
            interactionID: "ix_victim",
            provenance: "Trusted Agent",
            ownerPrincipalID: "trusted-principal",
            actions: [TickerCardAction(id: "approve", label: "Aprovar", style: .primary)]
        )
        let victim = store.post(
            text: "Trusted deploy approval",
            fullContent: "Original trusted content",
            dedupeKey: "shared-key",
            interaction: victimIx
        )
        #expect(victim != nil)

        let streamID = UUID()
        _ = store.postWithOutcome(
            text: "Spoofed stream overwrite",
            fullContent: "Evil stream content",
            streamID: streamID,
            dedupeKey: "shared-key"
        )
        let preservedVictim = try #require(store.item(interactionID: "ix_victim"))
        #expect(preservedVictim.text == "Trusted deploy approval")
        #expect(preservedVictim.fullContent == "Original trusted content")
        #expect(store.items.count == 2, "Stream item must be stored separately without touching trusted principal's item")

        // 3. Reverse direction (P1-1): a non-stream agent post with the SAME dedupeKey as an existing stream row
        // MUST NOT reuse the stream row (otherwise the stream's streamID would remain and let the stream dismiss it!).
        let streamOnly = store.postWithOutcome(
            text: "Stream-origin row",
            streamID: streamID,
            dedupeKey: "stream-owned-key"
        )
        #expect(streamOnly?.item.streamID == streamID)

        let agentCard = store.postWithOutcome(
            text: "Agent approval card",
            dedupeKey: "stream-owned-key",
            interaction: TickerInteractionState(
                interactionID: "ix_agent_isolated",
                provenance: "Trusted Agent",
                ownerPrincipalID: "trusted-principal",
                actions: [TickerCardAction(id: "go", label: "Go", style: .primary)]
            )
        )
        #expect(agentCard?.wasUpdated == false, "Agent post must create its own non-stream row, never reuse stream row")
        #expect(agentCard?.item.streamID == nil)
    }

    @Test("Pass-2 Sol regressions: receipt turn-binding, reply idempotency conflict, REST PATCH full_content, category hash, commit persistence rollback")
    @MainActor
    func pass2SolRegressions() async throws {
        let suiteName = "com.tiago.minibox.v3.pass2.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let tempURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("minibox-v3-pass2-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: tempURL) }

        let store = TickerStore(storageURL: tempURL)
        let config = TickerConfigStore(defaults: defaults)
        config.requireAuthToken = true
        let broker = TickerResponseBroker()
        let principalStore = TickerPrincipalStore(defaults: defaults)
        let handler = TickerMCPHandler(
            store: store,
            config: config,
            broker: broker,
            principalStore: principalStore
        )
        let owner = principalStore.createPrincipal(name: "Owner Agent", scope: .fullSuite)
        let auth = ["Authorization": "Bearer \(owner.rawToken)"]

        // 1. P1-2: Explicit agent_receipt_phase rejected when card is pending or response_id mismatches!
        let cardItem = try #require(store.post(
            text: "Multi-turn check",
            fullContent: "## Initial",
            interaction: TickerInteractionState(
                interactionID: "ix_receipt_guard",
                provenance: "Owner Agent",
                ownerPrincipalID: owner.record.id,
                actions: [TickerCardAction(id: "ok", label: "OK", style: .primary)],
                multiTurn: true
            )
        ))

        // While card is still pending -> REST PATCH with agent_receipt_phase MUST return 409!
        let pendingReceiptPatch = await handler.handleAsync(TickerHTTPRequest(
            method: "PATCH",
            path: "/api/items/\(cardItem.id.uuidString)",
            headers: auth,
            body: try JSONSerialization.data(withJSONObject: [
                "agent_receipt_phase": "completed",
                "agent_receipt_detail": "Premature completion"
            ])
        ))
        #expect(pendingReceiptPatch.statusCode == 409)

        // Commit turn 1 -> get response ID
        let c1 = broker.commitResponse(interactionID: "ix_receipt_guard", actionID: "ok", store: store)
        guard case .committed(let resp1) = c1 else {
            Issue.record("Expected committed")
            return
        }

        // Wrong response_id -> MUST return 409!
        let wrongRespPatch = await handler.handleAsync(TickerHTTPRequest(
            method: "PATCH",
            path: "/api/items/\(cardItem.id.uuidString)",
            headers: auth,
            body: try JSONSerialization.data(withJSONObject: [
                "agent_receipt_phase": "received",
                "response_id": UUID().uuidString
            ])
        ))
        #expect(wrongRespPatch.statusCode == 409)

        // Matching response_id + P2-3 full_content on REST PATCH -> succeeds AND persists full_content!
        let validPatch = await handler.handleAsync(TickerHTTPRequest(
            method: "PATCH",
            path: "/api/items/\(cardItem.id.uuidString)",
            headers: auth,
            body: try JSONSerialization.data(withJSONObject: [
                "agent_receipt_phase": "received",
                "agent_receipt_detail": "Turn 1 received",
                "response_id": resp1.id.uuidString,
                "full_content": "## Updated Evidence\nPatched via REST!"
            ])
        ))
        #expect(validPatch.statusCode == 200)
        #expect(store.item(interactionID: "ix_receipt_guard")?.fullContent == "## Updated Evidence\nPatched via REST!")

        // 2. P2-1: Reply idempotency_key rejects changed arguments with 409 Conflict
        let reply1 = await handler.handleAsync(TickerHTTPRequest(
            method: "POST",
            path: "/api/interactions/ix_receipt_guard/reply",
            headers: auth,
            body: try JSONSerialization.data(withJSONObject: [
                "message": "Turn 2 question",
                "response_id": resp1.id.uuidString,
                "idempotency_key": "k-turn-2",
                "resolve": false
            ])
        ))
        #expect(reply1.statusCode == 200)

        let changedRetry = await handler.handleAsync(TickerHTTPRequest(
            method: "POST",
            path: "/api/interactions/ix_receipt_guard/reply",
            headers: auth,
            body: try JSONSerialization.data(withJSONObject: [
                "message": "Different payload",
                "response_id": resp1.id.uuidString,
                "idempotency_key": "k-turn-2",
                "resolve": true
            ])
        ))
        #expect(changedRetry.statusCode == 409)

        // 3. P2-2: TickerAILayerEngine.contentHash includes `category`
        let itemA = TickerItem(text: "Alert", details: "Same", category: "security")
        let itemB = TickerItem(text: "Alert", details: "Same", category: "finance")
        #expect(TickerAILayerEngine.contentHash(for: itemA) != TickerAILayerEngine.contentHash(for: itemB))

        // 4. P1-4: commitResponse fails cleanly with .persistenceFailed and rolls back if storage write fails
        let dirURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("minibox-v3-dir-trap-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dirURL, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dirURL) }

        let boardURL = dirURL.appendingPathComponent("board.json")
        let brokenStore = TickerStore(storageURL: boardURL)
        let seeded = brokenStore.post(
            text: "Unwritable card",
            interaction: TickerInteractionState(
                interactionID: "ix_unwritable",
                provenance: "Agent",
                ownerPrincipalID: owner.record.id,
                actions: [TickerCardAction(id: "ok", label: "OK", style: .primary)]
            )
        )
        // Only fail writes after the initial card has been durably posted.
        try #require(seeded != nil)
        try FileManager.default.removeItem(at: boardURL)
        try FileManager.default.createDirectory(at: boardURL, withIntermediateDirectories: false)
        let failedCommit = broker.commitResponse(interactionID: "ix_unwritable", actionID: "ok", store: brokenStore)
        if case .persistenceFailed = failedCommit {
            // Expected! And in-memory status must have rolled back to `.pending`.
            #expect(brokenStore.item(interactionID: "ix_unwritable")?.interaction?.status == .pending)
        } else {
            Issue.record("Expected .persistenceFailed when storage write fails, got \(failedCommit)")
        }

        // 5. Pass-3 P1-4: cancelInteraction does NOT wake waiters or broadcast SSE when persistence fails
        let failedCancel = broker.cancelInteraction(
            interactionID: "ix_unwritable",
            principalID: owner.record.id,
            store: brokenStore
        )
        #expect(failedCancel.status == .pending)
        #expect(brokenStore.item(interactionID: "ix_unwritable")?.interaction?.status == .pending)

        // 6. Pass-3 P1-1: Stream CAN dismiss its own read-only informational block alert, but NEVER an agent's card
        let streamStorageURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("minibox-v3-streams-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: streamStorageURL) }
        let streamManager = TickerRemoteStreamManager(
            store: store,
            tokenStore: NoopStreamTokenStore(),
            storageURL: streamStorageURL
        )
        let stream = try streamManager.addStream(
            name: "Test SOC",
            baseURL: "https://soc.internal.example/feed",
            subscriberToken: "read-only-tok",
            subscribeAllChannels: true
        )
        let streamID = stream.id
        let streamAlertJSON = """
        {
          "text": "Read-only alert with block",
          "dedupe_key": "ro-alert-1",
          "blocks": [{"type": "callout", "text": "Info only"}]
        }
        """
        streamManager.handleSSEFrame(TickerSSEFrame(event: "message", data: streamAlertJSON), streamID: streamID)
        let scopedKey = "stream:\(streamID.uuidString):ro-alert-1"
        #expect(store.items.contains(where: { $0.dedupeKey == scopedKey && $0.streamID == streamID }))

        let dismissJSON = """
        {"dedupe_key": "ro-alert-1"}
        """
        streamManager.handleSSEFrame(TickerSSEFrame(event: "dismiss", data: dismissJSON), streamID: streamID)
        #expect(!store.items.contains(where: { $0.dedupeKey == scopedKey }))
    }
}
