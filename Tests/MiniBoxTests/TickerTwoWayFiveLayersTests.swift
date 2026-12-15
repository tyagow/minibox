import Foundation
import Testing
@testable import TickerTool

let radarPostContext = """
The staging run finished on build 412. All 42 checks passed on both machines, and the event log shows no writes to production.
A second run would occupy the test queue for ten minutes. We can restore the previous build from the signed archive in under a minute.
Please review the results before we schedule the next run.
"""

@MainActor
struct TickerTwoWayFiveLayersTests {
    private typealias JSON = [String: Any]

    @MainActor private final class Fixture {
        let suite = UUID().uuidString
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let config: TickerConfigStore
        let principals: TickerPrincipalStore
        let owner: String
        let other: String
        var broker = TickerResponseBroker()
        var board: TickerStore
        var handler: TickerMCPHandler

        init() throws {
            let defaults = try #require(UserDefaults(suiteName: suite))
            config = TickerConfigStore(defaults: defaults)
            config.requireAuthToken = true
            principals = .init(defaults: defaults, secretStore: TickerInMemoryPrincipalSecretStore(), responseBroker: broker)
            owner = principals.createPrincipal(name: "Owner").rawToken
            other = principals.createPrincipal(name: "Other", scope: .fullSuite).rawToken
            board = .init(storageURL: dir.appendingPathComponent("ticker-board.json"))
            handler = .init(store: board, config: config, broker: broker, principalStore: principals)
        }

        func cleanup() {
            try? FileManager.default.removeItem(at: dir)
            UserDefaults.standard.removePersistentDomain(forName: suite)
        }

        func rest(_ method: String, _ path: String, _ body: JSON = [:],
                             other: Bool = false, local: Bool = true) throws -> TickerHTTPResponse {
            handler.handle(.init(method: method, path: path, headers: ["Authorization": "Bearer " + (other ? self.other : owner)],
                                 body: try JSONSerialization.data(withJSONObject: body), isLoopback: local))
        }

        func mcp(_ tool: String, _ args: JSON = [:], other: Bool = false, error: Bool = false) async throws -> JSON {
            let rpc: JSON = ["jsonrpc": "2.0", "id": 1, "method": "tools/call", "params": ["name": tool, "arguments": args]]
            let response = await handler.handleAsync(.init(
                method: "POST", path: "/mcp", headers: ["Authorization": "Bearer " + (other ? self.other : owner)],
                body: try JSONSerialization.data(withJSONObject: rpc)))
            let envelope = try #require(JSONSerialization.jsonObject(with: response.body) as? JSON)
            let result = try #require(envelope["result"] as? JSON)
            #expect(result["isError"] as? Bool == error)
            let content = try #require((result["content"] as? [JSON])?.first?["text"] as? String)
            return try #require(JSONSerialization.jsonObject(with: Data(content.utf8)) as? JSON)
        }
    }

    private func json(_ response: TickerHTTPResponse) throws -> JSON {
        try #require(JSONSerialization.jsonObject(with: response.body) as? JSON)
    }

    private func next(_ payload: JSON, _ tool: String) throws -> JSON {
        let step = try #require(payload["next"] as? JSON)
        #expect(step["tool"] as? String == tool)
        #expect(payload["guidance"] as? String != nil)
        return try #require(step["arguments"] as? JSON)
    }

    @Test func decisionsRequireExplicitEvidenceAcrossTransports() async throws {
        let f = try Fixture()
        defer { f.cleanup() }
        for template in ["decision", "diff_review"] {
            let args: JSON = ["template": template, "text": String(repeating: "Explain the choice. ", count: 20)]
            let rejected = try f.rest("POST", "/api/interactions", args)
            #expect(rejected.statusCode == 422)
            #expect(try json(rejected)["code"] as? String == "DECISION_REQUIRES_EVIDENCE")
            let error = try await f.mcp("ticker_post", args, error: true)
            #expect((error["guidance"] as? String)?.contains("full_content") == true)
        }
        #expect(f.board.items.isEmpty)
        let health = try json(f.rest("GET", "/api/v1/protocol-health"))
        #expect(health["strict_enforcement_active"] as? Bool == true)
        #expect(health["rejected_missing_evidence_count"] as? Int == 4)
        #expect(try await f.mcp("ticker_status", other: true)["rejected_missing_evidence_count"] as? Int == 0)
    }

    @Test func postsRequireFullProseBeforeCreatingCards() async throws {
        let f = try Fixture()
        defer { f.cleanup() }
        let missing = try await f.mcp("ticker_post", ["text": "Build ready"], error: true)
        let error = try #require(missing["error"] as? String)
        for term in ["headline", "text", "full_content", "what changed", "evidence", "cost", "what you need", "280", "80"] {
            #expect(error.contains(term))
        }
        _ = try await f.mcp("ticker_ask", ["text": "Ready?", "full_content": "All checks passed.", "wait_ms": 0], error: true)
        _ = try await f.mcp("ticker_post_interactive", ["template": "read_ack", "text": radarPostContext,
                                                         "full_content": radarPostContext], error: true)
        _ = try await f.mcp("ticker_post", ["text": "Build ready", "full_content": String(repeating: radarPostContext, count: 220)], error: true)
        #expect(f.board.items.isEmpty)
        _ = try await f.mcp("ticker_post", ["text": "Build ready", "full_content": radarPostContext])
        #expect(f.board.items.first?.fullContent == radarPostContext)
        _ = try await f.mcp("ticker_post", ["text": "50%", "template": "progress"])
        #expect(f.board.items.count == 2)
    }

    @Test func postingSurfacesOnlyOwnRepliesUntilReceipt() async throws {
        let f = try Fixture()
        defer { f.cleanup() }
        let args: JSON = ["text": "Read?", "full_content": radarPostContext, "actions": [["id": "ok", "label": "OK"]], "wait_ms": 0]
        let card = try await f.mcp("ticker_post_interactive", args)
        let id = try #require(card["interaction_id"] as? String)
        guard case .committed(let response) = f.broker.commitResponse(
            interactionID: id, actionID: "ok", inputText: "Only staging", store: f.board
        ) else { Issue.record("Response failed"); return }
        let info = ["text": "Progress", "full_content": radarPostContext]
        #expect(try await f.mcp("ticker_post", info, other: true)["pending_human_replies"] == nil)
        let posts = [
            try json(f.rest("POST", "/api/items", info)), try json(f.rest("POST", "/api/interactions", args)),
            try await f.mcp("ticker_post", info), try await f.mcp("ticker_post_interactive", args),
            try await f.mcp("ticker_ask", args)
        ]
        for post in posts {
            let row = try #require((post["pending_human_replies"] as? [JSON])?.first)
            #expect(row["response_id"] as? String == response.id.uuidString)
            #expect(row["input_text"] as? String == "Only staging")
            #expect((post["protocol_warning"] as? String)?.contains("ticker_update") == true)
        }
        #expect(try await f.mcp("ticker_status")["unacknowledged_human_replies"] as? Int == 1)
        let item = try #require(card["item_id"] as? String)
        _ = try await f.mcp("ticker_update", ["id": item, "response_id": response.id.uuidString, "agent_receipt_phase": "received"])
        let clean = try await f.mcp("ticker_post", info)
        #expect(clean["pending_human_replies"] == nil && clean["protocol_warning"] == nil)
        let health = try json(f.rest("GET", "/api/v1/protocol-health"))
        #expect(health["unacknowledged_human_replies"] as? Int == 0)
        #expect(health["confirmed_receipts_count"] as? Int == 1)
    }

    @Test func longHeadlinePreservesContextAndCoachesAgent() async throws {
        let f = try Fixture()
        defer { f.cleanup() }
        let dump = "Build ready\n" + String(repeating: "🚴", count: 321)
        let rejected = try await f.mcp("ticker_post", ["text": dump], error: true)
        #expect(rejected["accepted"] as? Bool == false && f.board.items.isEmpty)
        let post = try json(f.rest("POST", "/api/items", ["text": dump]))
        let advisory = try #require(post["protocol_advisory"] as? JSON)
        #expect((advisory["guidance"] as? String)?.contains("full_content") == true)
        #expect(f.board.items.first?.text == "Build ready")
        #expect(f.board.items.first?.fullContent == dump)
        #expect(try await f.mcp("ticker_status")["advisories_emitted_count"] as? Int == 2)
    }

    @Test func inboxSurvivesClearRestartAndOnlyDrainsOnBoundReceipt() async throws {
        let f = try Fixture()
        defer { f.cleanup() }
        let card = try await f.mcp("ticker_post_interactive", ["text": "Proceed?", "full_content": radarPostContext, "actions": [["id": "approve", "label": "Approve"]]])
        let poll = try next(card, "ticker_get_response")
        #expect(poll["wait_ms"] as? Int == 20000)
        let id = try #require(poll["interaction_id"] as? String)
        let item = try #require(card["item_id"] as? String)
        guard case .committed(let response) = f.broker.commitResponse(
            interactionID: id, actionID: "approve", inputText: "Owner only", checkedIDs: ["checks": ["test"]],
            selectedChoices: ["env": ["staging"]], store: f.board
        ) else { Issue.record("Response failed"); return }
        let answered = try await f.mcp("ticker_get_response", poll)
        let receipt = try next(answered, "ticker_update")
        #expect(receipt["id"] as? String == item)
        #expect(receipt["response_id"] as? String == response.id.uuidString)
        #expect(receipt["agent_receipt_phase"] as? String == "received")
        for index in 0..<TickerStore.maxStoredItems {
            f.board.post(text: "Board update \(index)")
            if index.isMultiple(of: 10) { await Task.yield() }
        }
        #expect(f.board.item(interactionID: id)?.interaction?.response?.id == response.id)
        #expect(f.board.clear() == TickerStore.maxStoredItems)
        f.board = TickerStore(storageURL: f.board.storageURL)
        f.broker = TickerResponseBroker()
        f.handler = .init(store: f.board, config: f.config, broker: f.broker, principalStore: f.principals)
        let empty = try await f.mcp("ticker_inbox", ["include_acknowledged": true], other: true)
        #expect(empty["count"] as? Int == 0)
        #expect((empty["diagnostics"] as? JSON)?["pending_unacknowledged"] as? Int == 0)
        #expect(try f.rest("PATCH", "/api/items/\(item)", receipt, other: true).statusCode == 404)
        let page = try f.rest("GET", "/api/inbox?limit=1")
        let body = try json(page)
        let row = try #require((body["responses"] as? [JSON])?.first)
        #expect(row["note"] as? String == "Owner only")
        #expect(row["delivered_at"] == nil)
        #expect(row["checked_ids"] as? [String: [String]] == ["checks": ["test"]])
        #expect(row["selected_option_ids"] as? [String: [String]] == ["env": ["staging"]])
        page.onTransportDelivered?()
        let pending = try await f.mcp("ticker_inbox")
        #expect((pending["responses"] as? [JSON])?.first?["delivered_via"] as? String == "rest_inbox")
        let acknowledged = try await f.mcp("ticker_update", next(pending, "ticker_update"))
        let complete = try next(acknowledged, "ticker_update")
        #expect(complete["agent_receipt_phase"] as? String == "completed")
        #expect(try json(f.rest("GET", "/api/inbox"))["count"] as? Int == 0)
        let closed = try json(f.rest("PATCH", "/api/items/\(item)", complete))
        #expect(closed["next"] is NSNull)
        #expect(f.board.items.isEmpty)
        let history = try json(f.rest("GET", "/api/inbox?include_acknowledged=true"))
        #expect((history["responses"] as? [JSON])?.first?["terminal_phase"] as? String == "completed")
        let stats = try json(f.rest("GET", "/api/v1/protocol-health"))
        #expect(stats["confirmed_receipts"] as? Int == 1)
        #expect(stats["terminal_completions"] as? Int == 1)
        #expect(stats["average_ack_latency_ms"] as? Double != nil)
    }

    @Test func approvalAndThreadGovernance() async throws {
        let f = try Fixture()
        defer { f.cleanup() }
        var args: JSON = ["text": "[NEEDS DECISION] inc_123", "template": "approval", "multi_turn": true, "wait_ms": 0,
                          "expires_in_seconds": 80_000]
        let rejected = try f.rest("POST", "/api/interactions", args)
        #expect(rejected.statusCode == 422)
        #expect(try json(rejected)["code"] as? String == "APPROVAL_REQUIRES_EVIDENCE")
        args["full_content"] = "placeholder"
        let invalid = try await f.mcp("ticker_ask", args, error: true)
        #expect(invalid["retryable"] as? Bool == true)
        #expect(f.board.items.isEmpty)
        args["full_content"] = "Add staging index. Risk of table locks. Dry run passed.\n" + radarPostContext
        let card = try await f.mcp("ticker_ask", args)
        #expect(card["warnings"] != nil)
        let id = try #require(next(card, "ticker_get_response")["interaction_id"] as? String)
        let action = try #require(f.board.item(interactionID: id)?.interaction?.actions.first?.id)
        guard case .committed(let first) = f.broker.commitResponse(interactionID: id, actionID: action, store: f.board)
        else { Issue.record("Response failed"); return }
        let answered = try json(f.rest("GET", "/api/interactions/\(id)"))
        let received = try await f.mcp("ticker_update", next(answered, "ticker_update"))
        var reply = try next(received, "ticker_reply")
        let answeredState = try #require(f.board.item(interactionID: id)?.interaction)
        for message in ["Received", "Checking", "Still working"] {
            reply["message"] = message
            _ = try await f.mcp("ticker_reply", reply)
        }
        let informed = try #require(f.board.item(interactionID: id)?.interaction)
        #expect(informed.status == .responded && informed.response == first)
        #expect(informed.agentReceipt == answeredState.agentReceipt && informed.deliveredToAgentAt == answeredState.deliveredToAgentAt)
        #expect(informed.threadMessages.count == answeredState.threadMessages.count + 3)
        reply["mode"] = "ask"
        reply["message"] = "Which environment?"
        #expect(reply["response_id"] as? String == first.id.uuidString)
        let before = try #require(f.board.item(interactionID: id)?.interaction?.expiresAt)
        let reopened = try await f.mcp("ticker_reply", reply)
        let current = try #require(f.board.item(interactionID: id))
        #expect(try #require(current.interaction?.expiresAt) >= before)
        #expect(TickerAILayerEngine.shared.cleanLayer1Title(for: current) == "Which environment?")
        _ = try next(reopened, "ticker_get_response")
        #expect(try json(f.rest("GET", "/api/inbox"))["count"] as? Int == 0)
        guard case .committed(let second) = f.broker.commitResponse(interactionID: id, actionID: action, store: f.board)
        else { Issue.record("Second response failed"); return }
        #expect(try f.rest("POST", "/api/interactions/\(id)/reply", reply).statusCode == 409)
        let conflict = try await f.mcp("ticker_reply", reply, error: true)
        #expect(conflict["conflict"] as? Bool == true)
        let page = try await f.mcp("ticker_inbox", ["include_acknowledged": true, "since": first.id.uuidString])
        #expect(page["count"] as? Int == 1)
        reply["response_id"] = second.id.uuidString
        reply["mode"] = "resolve"
        reply["message"] = "Closed as requested."
        let closed = try await f.mcp("ticker_reply", reply)
        #expect(closed["next"] is NSNull)
        #expect(try json(f.rest("GET", "/api/inbox"))["count"] as? Int == 0)
    }

    @Test func canonicalInstructionsHandshakeAndBreakingBurst() async throws {
        let f = try Fixture()
        defer { f.cleanup() }
        f.config.mcpPort = 4799
        let skill = try f.rest("GET", "/api/v1/skill.md")
        let canonical = TickerProtocolContract.skillMarkdown(serverPort: 4799)
        #expect(skill.body == Data(canonical.utf8))
        #expect(canonical.contains("127.0.0.1:4799"))
        let instructions = try await f.mcp("minibox_agent_instructions")
        #expect(instructions["skill_markdown"] as? String == canonical)
        #expect(try json(f.rest("GET", "/api/v1/instructions"))["skill_markdown"] as? String == canonical)
        let handshake = try json(f.rest("POST", "/api/v1/verify-2way", ["nonce": "abc"]))
        #expect(handshake["nonce"] as? String == "abc")
        #expect(handshake["authenticated"] as? Bool == true)
        #expect(try f.rest("GET", "/api/v1/protocol-health", local: false).statusCode == 403)
        #expect(f.handler.handle(.init(method: "POST", path: "/api/v1/verify-2way")).statusCode == 401)
        #expect(f.board.items.isEmpty)
        let info = ["text": "evt_123", "priority": "breaking", "full_content": radarPostContext]
        for _ in 1...3 { _ = try f.rest("POST", "/api/items", info) }
        let burst = try await f.mcp("ticker_post", info)
        #expect(burst["rate_limit_advisory"] != nil)
        #expect(burst["warnings"] != nil)
        #expect(try json(f.rest("POST", "/api/items", info, other: true))["rate_limit_advisory"] == nil)

        // Blanking full_content on a pending approval via ticker_update or REST PATCH must return 422!
        let approvalRes = try f.rest("POST", "/api/interactions", [
            "text": "Deploy release 4.0?",
            "template": "approval",
            "full_content": "Full release checklist: 241 tests green, rollback tag verified."
        ])
        #expect(approvalRes.statusCode == 201)
        let approvalItemID = try #require(json(approvalRes)["item_id"] as? String)
        #expect(try f.rest("PATCH", "/api/items/\(approvalItemID)", ["full_content": ""]).statusCode == 422)
        let mcpBlank = try await f.mcp("ticker_update", ["id": approvalItemID, "full_content": "TODO"], error: true)
        #expect(mcpBlank["code"] as? String == "APPROVAL_REQUIRES_EVIDENCE")

        // Explicit requires_evidence flag on a custom non-template card must also be enforced on subsequent updates!
        let customFlagRes = try f.rest("POST", "/api/interactions", [
            "text": "Custom gated check",
            "requires_evidence": true,
            "actions": [["id": "ok", "label": "OK"]],
            "full_content": "Complete custom verification report with metrics and rollback steps."
        ])
        #expect(customFlagRes.statusCode == 201)
        let customItemID = try #require(json(customFlagRes)["item_id"] as? String)
        #expect(try f.rest("PATCH", "/api/items/\(customItemID)", ["full_content": ""]).statusCode == 422)
        let mcpCustomBlank = try await f.mcp("ticker_update", ["id": customItemID, "full_content": ""], error: true)
        #expect(mcpCustomBlank["code"] as? String == "APPROVAL_REQUIRES_EVIDENCE")

        // Unacknowledged inbox entries are never silently evicted when count reaches 500.
        let ownerPrincipal = try #require(f.principals.authenticate(bearerToken: f.owner))
        let inboxStore = TickerResponseInboxStore(board: f.board)
        let firstRespID = UUID()
        let seedEntries: [TickerInboxResponseEntry] = (0..<500).map { i in
            let rid = (i == 0) ? firstRespID : UUID()
            let state = TickerInteractionState(
                interactionID: "ix_cap_\(i)",
                status: .responded,
                provenance: "Agent",
                ownerPrincipalID: ownerPrincipal.id,
                actions: [.init(id: "ok", label: "OK")]
            )
            let resp = TickerUserResponse(id: rid, actionID: "ok", actionLabel: "OK")
            return .init(itemID: UUID(), interaction: state, response: resp)
        }
        let inboxURL = f.board.storageURL.deletingLastPathComponent().appendingPathComponent("ticker-response-inbox.json")
        try JSONEncoder().encode(seedEntries).write(to: inboxURL, options: .atomic)
        let extraState = TickerInteractionState(
            interactionID: "ix_cap_500",
            status: .responded,
            provenance: "Agent",
            ownerPrincipalID: ownerPrincipal.id,
            actions: [.init(id: "ok", label: "OK")]
        )
        try inboxStore.record(.init(itemID: UUID(), interaction: extraState, response: .init(actionID: "ok", actionLabel: "OK")))
        let persisted = try inboxStore.entries(for: ownerPrincipal)
        #expect(persisted.count == 501)
        #expect(persisted.contains { $0.responseID == firstRespID })
    }
}
