import Foundation
import MiniBoxCore
import Testing
import TickerTool

@Suite("Ticker Quick Chat Handoff & Safe Webhook Callbacks")
struct TickerCallbackTests {

    // MARK: - 1. Strict SSRF-Safe Callback URL Validator

    @Test("TickerInteractionState.validatedSafeCallbackURL allows loopback & https Tailscale, rejects external/metadata/insecure URLs")
    func validatedSafeCallbackURLSSRFProtection() {
        // Allowed
        #expect(TickerInteractionState.validatedSafeCallbackURL("http://127.0.0.1:9000/hook")?.absoluteString == "http://127.0.0.1:9000/hook")
        #expect(TickerInteractionState.validatedSafeCallbackURL("http://localhost:3000/cb")?.absoluteString == "http://localhost:3000/cb")
        #expect(TickerInteractionState.validatedSafeCallbackURL("https://localhost:8443/cb")?.absoluteString == "https://localhost:8443/cb")
        #expect(TickerInteractionState.validatedSafeCallbackURL("http://[::1]:9000/hook") != nil)
        #expect(TickerInteractionState.validatedSafeCallbackURL("https://macbook.tailnet.ts.net/hook")?.absoluteString == "https://macbook.tailnet.ts.net/hook")

        // Rejected
        #expect(TickerInteractionState.validatedSafeCallbackURL("http://evil.com/steal") == nil)
        #expect(TickerInteractionState.validatedSafeCallbackURL("https://evil.com/steal") == nil)
        #expect(TickerInteractionState.validatedSafeCallbackURL("https://169.254.169.254/latest") == nil)
        #expect(TickerInteractionState.validatedSafeCallbackURL("http://macbook.tailnet.ts.net/hook") == nil)
        #expect(TickerInteractionState.validatedSafeCallbackURL("file:///etc/passwd") == nil)
        #expect(TickerInteractionState.validatedSafeCallbackURL("https://.ts.net/hook") == nil)
        #expect(TickerInteractionState.validatedSafeCallbackURL("https://user:pass@macbook.tailnet.ts.net/hook") == nil)
        #expect(TickerInteractionState.validatedSafeCallbackURL("http://user@127.0.0.1:9000/hook") == nil)
        #expect(TickerInteractionState.validatedSafeCallbackURL("") == nil)
        #expect(TickerInteractionState.validatedSafeCallbackURL(nil) == nil)
    }

    // MARK: - 2. Response Broker Callback Dispatch & Live Listeners

    @Test("TickerResponseBroker.submitResponse triggers injected callbackDispatcher with exact event JSON and interaction ID")
    @MainActor
    func brokerSubmitResponseDispatchesCallbackAndTracksListeners() async throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("minibox-ticker-cb-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let store = TickerStore(
            storageURL: tempDir.appendingPathComponent("board.json"),
            feedsStorageURL: tempDir.appendingPathComponent("feeds.json")
        )
        let broker = TickerResponseBroker()

        struct DispatchedCallback: Sendable {
            let url: URL
            let data: Data
            let interactionID: String
        }
        let collector = CallbackLockedBox<DispatchedCallback>()
        broker.callbackDispatcher = { url, data, interactionID in
            collector.set(DispatchedCallback(url: url, data: data, interactionID: interactionID))
        }

        let interaction = TickerInteractionState(
            interactionID: "ix_cb_dispatch_1",
            status: .pending,
            provenance: "Pi Agent",
            ownerPrincipalID: "pr_pi",
            actions: [
                TickerCardAction(id: "approve", label: "Aprovar", style: .primary),
                TickerCardAction(id: "deny", label: "Recusar", style: .destructive)
            ],
            callbackURL: "http://127.0.0.1:9000/hook"
        )

        store.post(
            text: "Approve production migration?",
            source: "Pi Agent",
            channel: "deploys",
            priority: .breaking,
            interaction: interaction
        )

        // Verify live listener detection (SSE subscriber)
        #expect(broker.hasActiveListeners(for: "ix_cb_dispatch_1", ownerPrincipalID: "pr_pi") == false)
        let subID = broker.subscribeSSE(principalID: "pr_pi") { _ in }
        #expect(broker.hasActiveListeners(for: "ix_cb_dispatch_1", ownerPrincipalID: "pr_pi") == true)
        #expect(broker.hasActiveListeners(for: "ix_cb_dispatch_1", ownerPrincipalID: "pr_other") == false)
        broker.unsubscribeSSE(subID)
        #expect(broker.hasActiveListeners(for: "ix_cb_dispatch_1", ownerPrincipalID: "pr_pi") == false)

        // Submit response and await async dispatcher
        let result = broker.submitResponse(
            interactionID: "ix_cb_dispatch_1",
            actionID: "approve",
            inputText: "Pode seguir!",
            store: store
        )
        guard case .committed(let committedResponse) = result else {
            Issue.record("Expected .committed, got \(result)")
            return
        }
        #expect(committedResponse.actionID == "approve")

        // Poll briefly for async Task dispatch completion
        for _ in 0..<40 {
            if collector.get() != nil { break }
            try await Task.sleep(for: .milliseconds(15))
        }

        let dispatched = try #require(collector.get())
        #expect(dispatched.url.absoluteString == "http://127.0.0.1:9000/hook")
        #expect(dispatched.interactionID == "ix_cb_dispatch_1")

        let json = try #require(JSONSerialization.jsonObject(with: dispatched.data) as? [String: Any])
        #expect(json["event"] as? String == "interaction.responded")
        #expect(json["interaction_id"] as? String == "ix_cb_dispatch_1")
        #expect(json["status"] as? String == "responded")
        let respObj = try #require(json["response"] as? [String: Any])
        #expect(respObj["action_id"] as? String == "approve")
        #expect(respObj["input_text"] as? String == "Pode seguir!")
    }

    // MARK: - 3. MCP Handler callback_url Validation & Idempotency Conflict (409)

    @Test("TickerMCPHandler accepts safe callback_url, rejects unsafe callback_url with 400, and detects idempotency conflict with 409")
    @MainActor
    func mcpHandlerCallbackURLValidationAndIdempotency() throws {
        let id = UUID().uuidString
        let suiteName = "com.tiago.minibox.ticker.cbhandler.\(id)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("minibox-ticker-cbhandler-\(id)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer {
            defaults.removePersistentDomain(forName: suiteName)
            try? FileManager.default.removeItem(at: tempDir)
        }

        let store = TickerStore(
            storageURL: tempDir.appendingPathComponent("board.json"),
            feedsStorageURL: tempDir.appendingPathComponent("feeds.json")
        )
        let config = TickerConfigStore(defaults: defaults)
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

        func postInteraction(_ body: [String: Any]) throws -> TickerHTTPResponse {
            let data = try JSONSerialization.data(withJSONObject: body)
            return handler.handle(TickerHTTPRequest(
                method: "POST",
                path: "/api/interactions",
                headers: ["Content-Type": "application/json"],
                body: data
            ))
        }

        // 1. Unsafe callback_url is rejected with HTTP 400
        let unsafeResp = try postInteraction([
            "text": "Unsafe webhook test",
            "template": "approval",
            "full_content": "Canary rollout evidence: all health checks green and rollback verified.",
            "callback_url": "http://evil.com/steal"
        ])
        #expect(unsafeResp.statusCode == 400)

        let insecureRemoteResp = try postInteraction([
            "text": "Insecure tailscale webhook test",
            "template": "approval",
            "full_content": "Canary rollout evidence: all health checks green and rollback verified.",
            "callback_url": "http://macbook.tailnet.ts.net/hook"
        ])
        #expect(insecureRemoteResp.statusCode == 400)

        // 2. Valid loopback callback_url succeeds (201) and persists on TickerInteractionState
        let validBody: [String: Any] = [
            "text": "Approve Canary Rollout",
            "template": "approval",
            "full_content": "Canary rollout evidence: latency steady at 18ms, error rate 0%, instant rollback script ready.",
            "idempotency_key": "idem-cb-001",
            "callback_url": "http://127.0.0.1:9000/hook"
        ]
        let createdResp = try postInteraction(validBody)
        #expect(createdResp.statusCode == 201)

        let createdJSON = try #require(JSONSerialization.jsonObject(with: createdResp.body) as? [String: Any])
        let createdID = try #require(createdJSON["interaction_id"] as? String)
        let storedItem = try #require(store.item(interactionID: createdID))
        #expect(storedItem.interaction?.callbackURL == "http://127.0.0.1:9000/hook")

        // 3. Exact replay with same idempotency_key & callback_url returns 200 idempotent replay
        let replayResp = try postInteraction(validBody)
        #expect(replayResp.statusCode == 200)

        // 4. Changing callback_url with the same idempotency_key returns 409 Conflict
        var changedCallbackBody = validBody
        changedCallbackBody["callback_url"] = "https://macbook.tailnet.ts.net/hook"
        let conflictResp = try postInteraction(changedCallbackBody)
        #expect(conflictResp.statusCode == 409)
    }

    // MARK: - 4. Quick Chat Prompt

    @Test("TickerItem.quickChatInvestigationPrompt includes context cleanly")
    func quickChatPromptIncludesContext() {
        let item = TickerItem(
            text: "Approve schema migration v42",
            details: "Adds index on orders(created_at)",
            source: "Codex",
            channel: "database",
            priority: .breaking
        )
        let prompt = item.quickChatInvestigationPrompt()
        #expect(prompt.contains("Approve schema migration v42"))
        #expect(prompt.contains("#database"))
        #expect(prompt.contains("Adds index on orders(created_at)"))
        #expect(prompt.contains("PT-BR"))
    }
}

private final class CallbackLockedBox<Value: Sendable>: @unchecked Sendable {
    private let lock = NSLock()
    private var value: Value?

    func set(_ newValue: Value) {
        lock.lock()
        value = newValue
        lock.unlock()
    }

    func get() -> Value? {
        lock.lock()
        defer { lock.unlock() }
        return value
    }
}
