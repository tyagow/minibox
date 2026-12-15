import AppKit
import Carbon.HIToolbox
import Foundation
import MiniBoxCore
import Testing
@testable import TickerTool

@Suite("Ticker HUD & MCP Board Tests")
struct TickerTests {
    @Test("A listener retries indefinitely at eight seconds and resets after recovery")
    func listenerBackoff() {
        var backoff = TickerListenerBackoff()
        let delays = (0..<7).map { _ in backoff.nextDelay() }
        #expect(delays == [500, 1000, 2000, 4000, 8000, 8000, 8000].map { Duration.milliseconds($0) })
        backoff.reset()
        let first = backoff.nextDelay()
        #expect(first == .milliseconds(500))
    }

    @Test("TickerMiniApp satisfies MiniBox contract invariants and metadata")
    @MainActor
    func contractValidation() throws {
        let suiteName = "com.tiago.minibox.ticker.contract.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let tempURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("minibox-ticker-contract-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: tempURL) }

        let app = TickerMiniApp(
            store: TickerStore(storageURL: tempURL),
            config: TickerConfigStore(defaults: defaults)
        )
        #expect(app.mcpServer.status == .stopped && !app.hudController.isVisible)
        app.restartServer()
        #expect(app.mcpServer.status == .stopped)
        let violations = MiniAppContractValidator.validate([app])
        #expect(violations.isEmpty, "Violations: \(violations)")

        #expect(app.id == "ticker")
        #expect(app.name == "Radar")
        #expect(app.symbolName == "dot.radiowaves.left.and.right")
        #expect(app.category == .productivity)
        #expect(app.supportsStandaloneWindow == false)
        #expect(app.defaultHotkey == HotkeyDescriptor(
            keyCode: UInt32(kVK_ANSI_T),
            carbonModifiers: UInt32(cmdKey | optionKey | shiftKey)
        ))
        #expect(app.additionalShortcuts.contains(where: { $0.id == TickerMiniApp.quickPostActionID }))
        #expect(app.makeMainView() != nil)
    }

    @Test("TickerStore persists items, orders pinned/breaking first, and prunes expired entries")
    @MainActor
    func storePersistenceOrderingAndExpiry() throws {
        let tempURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("minibox-ticker-store-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: tempURL) }

        let store = TickerStore(storageURL: tempURL)
        let normal = try #require(store.post(text: "Normal update", source: "CI", priority: .normal))
        let breaking = try #require(store.post(text: "Breaking deploy alert", source: "Ops", priority: .breaking))
        let pinned = try #require(store.post(text: "Pinned daily focus", source: "Tiago", priority: .normal, pinned: true))

        #expect(store.activeItems.map(\.id) == [pinned.id, breaking.id, normal.id])

        // Reload from disk into a fresh store
        let reloaded = TickerStore(storageURL: tempURL)
        #expect(reloaded.activeItems.count == 3)
        #expect(reloaded.activeItems.first?.id == pinned.id)
        #expect(reloaded.activeItems[1].priority == .breaking)

        // Clear keeping pinned preserves only pinned item
        let removed = reloaded.clear(keepPinned: true)
        #expect(removed == 2)
        #expect(reloaded.activeItems.count == 1)
        #expect(reloaded.activeItems.first?.id == pinned.id)
    }

    @Test("TickerMCPHandler handles JSON-RPC 2.0 MCP initialize, tools/list, and tools/call lifecycle")
    @MainActor
    func mcpJSONRPCLifecycle() throws {
        let suiteName = "com.tiago.minibox.ticker.mcp.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let tempURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("minibox-ticker-mcp-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: tempURL) }

        let config = TickerConfigStore(defaults: defaults)
        let store = TickerStore(storageURL: tempURL)
        var hudVisibleUpdates: [Bool] = []
        let handler = TickerMCPHandler(
            store: store,
            config: config,
            onSetHUDVisible: { hudVisibleUpdates.append($0) }
        )

        // 1. initialize
        let initReq = try makeJSONRequest(method: "POST", path: "/mcp", body: [
            "jsonrpc": "2.0",
            "id": 1,
            "method": "initialize",
            "params": ["protocolVersion": "2025-03-26", "clientInfo": ["name": "test-agent"]]
        ])
        let initResp = handler.handle(initReq)
        #expect(initResp.statusCode == 200)
        let initJSON = try #require(JSONSerialization.jsonObject(with: initResp.body) as? [String: Any])
        let initResult = try #require(initJSON["result"] as? [String: Any])
        #expect(initResult["protocolVersion"] as? String == "2025-03-26")

        // 2. tools/list
        let listReq = try makeJSONRequest(method: "POST", path: "/mcp", body: [
            "jsonrpc": "2.0",
            "id": 2,
            "method": "tools/list"
        ])
        let listResp = handler.handle(listReq)
        let listJSON = try #require(JSONSerialization.jsonObject(with: listResp.body) as? [String: Any])
        let listResult = try #require(listJSON["result"] as? [String: Any])
        let tools = try #require(listResult["tools"] as? [[String: Any]])
        let toolNames = Set(tools.compactMap { $0["name"] as? String })
        #expect(toolNames.contains("ticker_post"))
        #expect(toolNames.contains("ticker_list"))
        #expect(toolNames.contains("ticker_dismiss"))
        #expect(toolNames.contains("ticker_clear"))
        #expect(toolNames.contains("ticker_set_visible"))
        #expect(toolNames.contains("ticker_status"))

        // 3. tools/call -> ticker_post
        let postReq = try makeJSONRequest(method: "POST", path: "/mcp", body: [
            "jsonrpc": "2.0",
            "id": 3,
            "method": "tools/call",
            "params": [
                "name": "ticker_post",
                "arguments": [
                    "text": "PR #42 merged cleanly — staging deploy live",
                    "full_content": radarPostContext,
                    "source": "Claude Code",
                    "priority": "breaking",
                    "url": "https://github.com/tyagow/minibox"
                ]
            ]
        ])
        let postResp = handler.handle(postReq)
        #expect(postResp.statusCode == 200)
        #expect(store.activeItems.count == 1)
        #expect(store.activeItems.first?.source == "Claude Code")
        #expect(store.activeItems.first?.priority == .breaking)
        // A sender cannot open the window by calling its own post "breaking". The reading decides.
        #expect(hudVisibleUpdates.isEmpty)

        // 4. tools/call -> ticker_dismiss
        let itemID = try #require(store.activeItems.first?.id.uuidString)
        let dismissReq = try makeJSONRequest(method: "POST", path: "/mcp", body: [
            "jsonrpc": "2.0",
            "id": 4,
            "method": "tools/call",
            "params": [
                "name": "ticker_dismiss",
                "arguments": ["id": itemID]
            ]
        ])
        let dismissResp = handler.handle(dismissReq)
        #expect(dismissResp.statusCode == 200)
        #expect(store.activeItems.isEmpty)
    }

    @Test("TickerMCPHandler enforces Bearer token authentication when enabled and serves REST endpoints")
    @MainActor
    func bearerAuthAndRESTEndpoints() throws {
        let suiteName = "com.tiago.minibox.ticker.auth.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let tempURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("minibox-ticker-auth-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: tempURL) }

        let config = TickerConfigStore(defaults: defaults)
        config.requireAuthToken = true
        let token = config.authToken
        #expect(token.hasPrefix("mbt_"))

        let store = TickerStore(storageURL: tempURL)
        let handler = TickerMCPHandler(store: store, config: config)

        // Health endpoint stays accessible without auth
        let healthResp = handler.handle(TickerHTTPRequest(method: "GET", path: "/health"))
        #expect(healthResp.statusCode == 200)

        // Unauthenticated POST is rejected with 401
        let unauthReq = try makeJSONRequest(method: "POST", path: "/api/items", body: [
            "text": "Should be blocked"
        ])
        #expect(handler.handle(unauthReq).statusCode == 401)
        #expect(store.activeItems.isEmpty)

        // Authenticated POST succeeds with 201
        let authReq = try makeJSONRequest(
            method: "POST",
            path: "/api/items",
            headers: ["Authorization": "Bearer \(token)"],
            body: ["text": "External agent alert", "source": "Midas", "priority": "urgent"]
        )
        let authResp = handler.handle(authReq)
        #expect(authResp.statusCode == 201)
        #expect(store.activeItems.count == 1)
        #expect(store.activeItems.first?.source == "Midas")
        #expect(store.activeItems.first?.priority == .urgent)
    }

    @Test("TickerMCPServer.tryParseHTTPRequest parses raw HTTP/1.1 POST payloads accurately")
    func httpRequestParsing() throws {
        let jsonBody = #"{"jsonrpc":"2.0","id":1,"method":"ping"}"#
        let raw = "POST /mcp HTTP/1.1\r\nHost: 127.0.0.1:4789\r\nContent-Type: application/json\r\nContent-Length: \(jsonBody.utf8.count)\r\n\r\n\(jsonBody)"
        let parsed = try #require(TickerMCPServer.tryParseHTTPRequest(from: Data(raw.utf8)))
        #expect(parsed.method == "POST")
        #expect(parsed.path == "/mcp")
        #expect(parsed.headers["content-type"] == "application/json")
        #expect(String(data: parsed.body, encoding: .utf8) == jsonBody)

        // Incomplete body returns nil until remaining bytes arrive
        let partial = "POST /mcp HTTP/1.1\r\nContent-Length: 50\r\n\r\n{\"short\":true}"
        #expect(TickerMCPServer.tryParseHTTPRequest(from: Data(partial.utf8)) == nil)
    }

    @Test("TickerStore & MCP v2 support dedupeKey upsert, ticker_update, ticker_dismiss by dedupe_key, and REST v2 routes")
    @MainActor
    func dedupeUpsertUpdateDismissAndRESTv2() throws {
        let suiteName = "com.tiago.minibox.ticker.v2.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let tempURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("minibox-ticker-v2-\(UUID().uuidString).json")
        let feedsURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("minibox-ticker-v2-feeds-\(UUID().uuidString).json")
        defer {
            try? FileManager.default.removeItem(at: tempURL)
            try? FileManager.default.removeItem(at: feedsURL)
        }

        let config = TickerConfigStore(defaults: defaults)
        let store = TickerStore(storageURL: tempURL, feedsStorageURL: feedsURL)
        let handler = TickerMCPHandler(store: store, config: config)

        // 1. Direct store.postWithOutcome upsert by dedupeKey
        let first = try #require(store.postWithOutcome(
            text: "Build #101 running",
            details: "Compiling Swift 6 targets",
            source: "CI",
            channel: "Deploys",
            priority: .normal,
            dedupeKey: "build-101",
            symbolName: "hammer"
        ))
        #expect(first.wasUpdated == false)
        #expect(first.item.channel == "deploys")
        #expect(first.item.symbolName == "hammer")

        let second = try #require(store.postWithOutcome(
            text: "Build #101 green",
            details: "All 42 unit tests passed",
            source: "CI",
            channel: "deploys",
            priority: .urgent,
            dedupeKey: "build-101"
        ))
        #expect(second.wasUpdated == true)
        #expect(second.item.id == first.item.id)
        #expect(second.item.text == "Build #101 green")
        #expect(second.item.details == "All 42 unit tests passed")
        #expect(second.item.priority == .urgent)
        #expect(store.activeItems.count == 1)

        // 2. MCP tools/list exposes v2 tools
        let listToolsResp = handler.handle(try makeJSONRequest(method: "POST", path: "/mcp", body: [
            "jsonrpc": "2.0",
            "id": 10,
            "method": "tools/list"
        ]))
        let listToolsJSON = try #require(JSONSerialization.jsonObject(with: listToolsResp.body) as? [String: Any])
        let listToolsResult = try #require(listToolsJSON["result"] as? [String: Any])
        let tools = try #require(listToolsResult["tools"] as? [[String: Any]])
        let toolNames = Set(tools.compactMap { $0["name"] as? String })
        #expect(toolNames.contains("ticker_update"))
        #expect(toolNames.contains("ticker_channels"))
        #expect(toolNames.contains("ticker_subscribe_feed"))

        // 3. MCP ticker_post creates then upserts in place with dedupe_key
        let mcpPost1 = try callMCPTool(handler: handler, id: 11, name: "ticker_post", arguments: [
            "text": "Deploy #412 canary at 25%", "full_content": radarPostContext,
            "details": "Zero 5xx on us-east-1",
            "source": "Claude",
            "channel": "deploys",
            "dedupe_key": "deploy-412",
            "symbol": "shippingbox"
        ])
        #expect(mcpPost1.isError == false)
        #expect(mcpPost1.payload["posted"] as? Bool == true)
        #expect(mcpPost1.payload["updated"] as? Bool == false)

        let mcpPost2 = try callMCPTool(handler: handler, id: 12, name: "ticker_post", arguments: [
            "text": "Deploy #412 live at 100%", "full_content": radarPostContext,
            "details": "Canary complete — p99 down 38%",
            "source": "Claude",
            "channel": "deploys",
            "priority": "breaking",
            "dedupe_key": "deploy-412"
        ])
        #expect(mcpPost2.isError == false)
        #expect(mcpPost2.payload["updated"] as? Bool == true)
        #expect(store.activeItems.count == 2)

        // 4. MCP ticker_update mutates existing item by dedupe_key
        let mcpUpdate = try callMCPTool(handler: handler, id: 13, name: "ticker_update", arguments: [
            "dedupe_key": "deploy-412",
            "text": "Deploy #412 verified",
            "pinned": true,
            "read": true
        ])
        #expect(mcpUpdate.isError == false)
        let updatedDict = try #require(mcpUpdate.payload["item"] as? [String: Any])
        #expect(updatedDict["text"] as? String == "Deploy #412 verified")
        #expect(updatedDict["pinned"] as? Bool == true)
        #expect(updatedDict["read"] as? Bool == false) // New agent text must be visible.
        #expect(updatedDict["priority"] as? String == "breaking")

        // Missing item returns isError == true
        let missingUpdate = try callMCPTool(handler: handler, id: 14, name: "ticker_update", arguments: [
            "dedupe_key": "nonexistent-key",
            "text": "Should fail"
        ])
        #expect(missingUpdate.isError == true)

        // 5. Even the owner must explicitly include pinned cards when dismissing by dedupe_key.
        let skipped = try callMCPTool(handler: handler, id: 15, name: "ticker_dismiss", arguments: [
            "dedupe_key": "deploy-412"
        ])
        #expect(skipped.isError && store.activeItems.count == 2)
        let mcpDismiss = try callMCPTool(handler: handler, id: 16, name: "ticker_dismiss", arguments: [
            "dedupe_key": "deploy-412", "include_pinned": true
        ])
        #expect(mcpDismiss.isError == false)
        #expect(mcpDismiss.payload["dismissed"] as? Bool == true)
        #expect(store.activeItems.count == 1)

        // 6. REST POST /api/items upsert & PATCH /api/items/<id>
        let restPost1 = handler.handle(try makeJSONRequest(method: "POST", path: "/api/items", body: [
            "text": "BTC alert",
            "details": "Spot crossed target",
            "channel": "market",
            "dedupe_key": "btc-spot",
            "symbol": "chart.line.uptrend.xyaxis"
        ]))
        #expect(restPost1.statusCode == 201)
        let restPost1JSON = try #require(JSONSerialization.jsonObject(with: restPost1.body) as? [String: Any])
        #expect(restPost1JSON["updated"] as? Bool == false)
        let restItem = try #require(restPost1JSON["item"] as? [String: Any])
        let restItemID = try #require(restItem["id"] as? String)

        let restPost2 = handler.handle(try makeJSONRequest(method: "POST", path: "/api/items", body: [
            "text": "BTC alert updated",
            "channel": "market",
            "dedupe_key": "btc-spot"
        ]))
        #expect(restPost2.statusCode == 200)
        let restPost2JSON = try #require(JSONSerialization.jsonObject(with: restPost2.body) as? [String: Any])
        #expect(restPost2JSON["updated"] as? Bool == true)

        let restPatch = handler.handle(try makeJSONRequest(method: "PATCH", path: "/api/items/\(restItemID)", body: [
            "text": "BTC alert patched",
            "priority": "urgent",
            "read": true
        ]))
        #expect(restPatch.statusCode == 200)
        let restPatchJSON = try #require(JSONSerialization.jsonObject(with: restPatch.body) as? [String: Any])
        let patchedItem = try #require(restPatchJSON["item"] as? [String: Any])
        #expect(patchedItem["text"] as? String == "BTC alert patched")
        #expect(patchedItem["priority"] as? String == "urgent")
        #expect(patchedItem["read"] as? Bool == false)

        // 7. REST GET /api/channels & POST/GET /api/feeds
        let restChannels = handler.handle(TickerHTTPRequest(method: "GET", path: "/api/channels"))
        #expect(restChannels.statusCode == 200)
        let restChannelsJSON = try #require(JSONSerialization.jsonObject(with: restChannels.body) as? [String: Any])
        let channelsArr = try #require(restChannelsJSON["channels"] as? [[String: Any]])
        #expect(channelsArr.contains(where: { $0["name"] as? String == "market" }))

        let restAddFeed = handler.handle(try makeJSONRequest(method: "POST", path: "/api/feeds", body: [
            "name": "Swift.org",
            "url": "https://www.swift.org/atom.xml",
            "channel": "swift",
            "refresh_minutes": 30,
            "max_items": 4
        ]))
        #expect(restAddFeed.statusCode == 201)

        let restGetFeeds = handler.handle(TickerHTTPRequest(method: "GET", path: "/api/feeds"))
        #expect(restGetFeeds.statusCode == 200)
        let restFeedsJSON = try #require(JSONSerialization.jsonObject(with: restGetFeeds.body) as? [String: Any])
        #expect(restFeedsJSON["count"] as? Int == 1)
    }

    @Test("TickerStore dedupeKey upsert is idempotent for identical content and only resets read state on substantive change")
    @MainActor
    func dedupeUpsertIdempotency() throws {
        let tempURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("minibox-ticker-idempotent-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: tempURL) }

        let store = TickerStore(storageURL: tempURL)
        let posted = try #require(store.postWithOutcome(
            text: "RSS: Swift 6.1 released",
            details: "Compiler and toolchain improvements",
            source: "Hacker News",
            channel: "tech-news",
            priority: .normal,
            dedupeKey: "rss-swift-6-1",
            ttlMinutes: 60
        ))
        #expect(posted.wasUpdated == false)
        store.markRead(id: posted.item.id, isRead: true)
        let originalUpdatedAt = try #require(store.items.first(where: { $0.id == posted.item.id })?.updatedAt)
        let originalExpiresAt = try #require(store.items.first(where: { $0.id == posted.item.id })?.expiresAt)

        // Identical re-post (e.g. an RSS poll re-delivering the same item): keeps read state and age.
        let identical = try #require(store.postWithOutcome(
            text: "RSS: Swift 6.1 released",
            details: "Compiler and toolchain improvements",
            source: "Hacker News",
            channel: "tech-news",
            priority: .normal,
            dedupeKey: "rss-swift-6-1",
            ttlMinutes: 60
        ))
        #expect(identical.wasUpdated == true)
        #expect(identical.item.isRead == true)
        #expect(identical.item.updatedAt == originalUpdatedAt)
        // TTL refresh only moves the expiry forward; it never resurrects the item.
        #expect(identical.item.expiresAt != nil)
        #expect(identical.item.expiresAt! >= originalExpiresAt)

        // Changed text with the same dedupeKey: substantive update flips it back to unread.
        let changedText = try #require(store.postWithOutcome(
            text: "RSS: Swift 6.1.1 released",
            details: "Compiler and toolchain improvements",
            source: "Hacker News",
            channel: "tech-news",
            priority: .normal,
            dedupeKey: "rss-swift-6-1"
        ))
        #expect(changedText.wasUpdated == true)
        #expect(changedText.item.isRead == false)
        #expect(changedText.item.updatedAt >= originalUpdatedAt)

        // Changed priority also counts as a substantive update.
        store.markRead(id: changedText.item.id, isRead: true)
        let changedPriority = try #require(store.postWithOutcome(
            text: "RSS: Swift 6.1.1 released",
            details: "Compiler and toolchain improvements",
            source: "Hacker News",
            channel: "tech-news",
            priority: .urgent,
            dedupeKey: "rss-swift-6-1"
        ))
        #expect(changedPriority.wasUpdated == true)
        #expect(changedPriority.item.priority == .urgent)
        #expect(changedPriority.item.isRead == false)

        // Identical re-post after the change is again a no-op for read state.
        let identicalAgain = try #require(store.postWithOutcome(
            text: "RSS: Swift 6.1.1 released",
            details: "Compiler and toolchain improvements",
            source: "Hacker News",
            channel: "tech-news",
            priority: .urgent,
            dedupeKey: "rss-swift-6-1"
        ))
        #expect(identicalAgain.wasUpdated == true)
        #expect(identicalAgain.item.isRead == false)
        #expect(identicalAgain.item.updatedAt == changedPriority.item.updatedAt)
    }

    @Test("TickerStore.clearRead removes only read items, honors channel scope, and persists")
    @MainActor
    func clearReadScopedAndPersisted() throws {
        let tempURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("minibox-ticker-clearread-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: tempURL) }

        let store = TickerStore(storageURL: tempURL)
        let newsA = try #require(store.post(text: "Read news A", channel: "tech-news"))
        let newsB = try #require(store.post(text: "Read news B", channel: "tech-news"))
        let swiftNews = try #require(store.post(text: "Read Swift news", channel: "swift"))
        let unreadAlert = try #require(store.post(text: "Unread alert", channel: "alerts"))
        store.markRead(id: newsA.id, isRead: true)
        store.markRead(id: newsB.id, isRead: true)
        store.markRead(id: swiftNews.id, isRead: true)

        // Channel-scoped clear removes only read items in that channel.
        let removedScoped = store.clearRead(channel: "tech-news")
        #expect(removedScoped == 2)
        #expect(store.items.count == 2)
        #expect(store.items.contains(where: { $0.id == swiftNews.id }))
        #expect(store.items.contains(where: { $0.id == unreadAlert.id }))

        // Unscoped clear removes the remaining read item and preserves unread ones.
        let removedAll = store.clearRead()
        #expect(removedAll == 1)
        #expect(store.items.count == 1)
        #expect(store.items.first?.id == unreadAlert.id)

        // Nothing left to clear: returns 0 and does not rewrite the board.
        #expect(store.clearRead() == 0)

        // Removals persisted across reload.
        let reloaded = TickerStore(storageURL: tempURL)
        #expect(reloaded.items.count == 1)
        #expect(reloaded.items.first?.id == unreadAlert.id)
    }

    @Test("TickerFeedXMLParser parses RSS 2.0 and Atom feeds, strips HTML tags, decodes entities, and deduplicates")
    func feedXMLParsingRSSAndAtom() throws {
        let rssXML = """
        <?xml version="1.0" encoding="UTF-8"?>
        <rss version="2.0">
          <channel>
            <title>Engineering Feed</title>
            <item>
              <title>Swift &amp; Foundation &lt;6.0&gt; &quot;Launch&quot;</title>
              <description><![CDATA[<p>Read the <a href="https://swift.org">release&nbsp;notes</a>.<br/>It&#39;s fast &mdash; zero deps &#x2713;.</p>]]></description>
              <link>https://swift.org/blog/swift-6</link>
              <guid>swift-6-launch</guid>
              <pubDate>Mon, 07 Dec 2026 14:30:00 +0000</pubDate>
            </item>
            <item>
              <title>Duplicate GUID should be dropped</title>
              <guid>swift-6-launch</guid>
            </item>
            <item>
              <title>Second Headline &apos;Clean&apos;</title>
              <description>&lt;div&gt;Line one&lt;/div&gt;&lt;div&gt;Line two&lt;/div&gt;</description>
              <link>https://example.com/second</link>
              <pubDate>Tue, 08 Dec 2026 09:15:00 GMT</pubDate>
            </item>
          </channel>
        </rss>
        """

        let rssEntries = TickerFeedXMLParser.parse(data: Data(rssXML.utf8))
        #expect(rssEntries.count == 2)
        #expect(rssEntries[0].title == #"Swift & Foundation <6.0> "Launch""#)
        #expect(rssEntries[0].summary == "Read the release notes. It's fast — zero deps ✓.")
        #expect(rssEntries[0].link == "https://swift.org/blog/swift-6")
        #expect(rssEntries[0].guid == "swift-6-launch")
        #expect(rssEntries[0].publishedAt != nil)

        #expect(rssEntries[1].title == "Second Headline 'Clean'")
        #expect(rssEntries[1].summary == "Line one Line two")
        #expect(rssEntries[1].guid == "https://example.com/second")
        #expect(rssEntries[1].publishedAt != nil)

        let atomXML = """
        <?xml version="1.0" encoding="utf-8"?>
        <feed xmlns="http://www.w3.org/2005/Atom">
          <title>GitHub Status</title>
          <entry>
            <id>tag:githubstatus.com,2026:Incident/901</id>
            <title>Actions &amp; Pages &#8212; Operational</title>
            <author><name>Status Bot</name></author>
            <link rel="self" href="https://www.githubstatus.com/api/901"/>
            <link rel="alternate" type="text/html" href="https://www.githubstatus.com/incidents/901"/>
            <updated>2026-12-08T18:45:12Z</updated>
            <summary type="html">&lt;p&gt;All systems &lt;strong&gt;green&lt;/strong&gt; after &amp;nbsp; recovery.&lt;/p&gt;</summary>
          </entry>
          <entry>
            <id>tag:githubstatus.com,2026:Incident/902</id>
            <title>Content Fallback Entry</title>
            <link href="https://www.githubstatus.com/incidents/902"/>
            <published>2026-12-08T19:00:00.250Z</published>
            <content type="html"><![CDATA[<ul><li>Edge&nbsp;cache rebuilt</li></ul>]]></content>
          </entry>
        </feed>
        """

        let atomEntries = TickerFeedXMLParser.parse(data: Data(atomXML.utf8))
        #expect(atomEntries.count == 2)
        #expect(atomEntries[0].title == "Actions & Pages — Operational")
        #expect(atomEntries[0].summary == "All systems green after recovery.")
        #expect(atomEntries[0].link == "https://www.githubstatus.com/incidents/901")
        #expect(atomEntries[0].guid == "tag:githubstatus.com,2026:Incident/901")
        #expect(atomEntries[0].publishedAt != nil)

        #expect(atomEntries[1].title == "Content Fallback Entry")
        #expect(atomEntries[1].summary == "Edge cache rebuilt")
        #expect(atomEntries[1].link == "https://www.githubstatus.com/incidents/902")
        #expect(atomEntries[1].publishedAt != nil)
    }

    @Test("Muted channels, TickerFocusFilter, MCP ticker_channels, channel-scoped clear, and status metadata")
    @MainActor
    func mutedChannelsAndFocusFiltering() throws {
        let suiteName = "com.tiago.minibox.ticker.channels.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let tempURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("minibox-ticker-channels-\(UUID().uuidString).json")
        let feedsURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("minibox-ticker-channels-feeds-\(UUID().uuidString).json")
        defer {
            try? FileManager.default.removeItem(at: tempURL)
            try? FileManager.default.removeItem(at: feedsURL)
        }

        let config = TickerConfigStore(defaults: defaults)
        let store = TickerStore(storageURL: tempURL, feedsStorageURL: feedsURL)
        let handler = TickerMCPHandler(store: store, config: config)

        let pinnedItem = try #require(store.post(text: "Daily goal", channel: "focus", priority: .normal, pinned: true))
        let breakingItem = try #require(store.post(text: "Prod incident", channel: "alerts", priority: .breaking))
        let normalUnread = try #require(store.post(text: "HN story", channel: "tech-news", priority: .normal))
        let normalRead = try #require(store.post(text: "Old release", channel: "deploys", priority: .normal))
        store.markRead(id: normalRead.id, isRead: true)

        // Focus filters without muted channels
        #expect(store.visibleItems(mutedChannels: [], focusFilter: .all).count == 4)

        let breakingAndPinned = store.visibleItems(mutedChannels: [], focusFilter: .breakingAndPinned)
        #expect(Set(breakingAndPinned.map(\.id)) == Set([pinnedItem.id, breakingItem.id]))

        let unreadOnly = store.visibleItems(mutedChannels: [], focusFilter: .unreadOnly)
        #expect(Set(unreadOnly.map(\.id)) == Set([pinnedItem.id, breakingItem.id, normalUnread.id]))

        // MCP ticker_channels mute -> filters out muted channel
        let muteResp = try callMCPTool(handler: handler, id: 20, name: "ticker_channels", arguments: [
            "action": "mute",
            "channel": "tech-news"
        ])
        #expect(muteResp.isError == false)
        #expect(muteResp.payload["muted"] as? Bool == true)
        #expect(config.isChannelMuted("tech-news"))

        let afterMute = store.visibleItems(mutedChannels: config.mutedChannels, focusFilter: .all)
        #expect(afterMute.count == 3)
        #expect(!afterMute.contains(where: { $0.id == normalUnread.id }))

        // MCP ticker_channels list reports item count & muted state
        let listChannelsResp = try callMCPTool(handler: handler, id: 21, name: "ticker_channels", arguments: [
            "action": "list"
        ])
        #expect(listChannelsResp.isError == false)
        let channels = try #require(listChannelsResp.payload["channels"] as? [[String: Any]])
        let techChannel = try #require(channels.first(where: { $0["name"] as? String == "tech-news" }))
        #expect(techChannel["item_count"] as? Int == 1)
        #expect(techChannel["muted"] as? Bool == true)

        // MCP ticker_list filters by channel
        let listDeploys = try callMCPTool(handler: handler, id: 22, name: "ticker_list", arguments: [
            "channel": "deploys"
        ])
        #expect(listDeploys.isError == false)
        #expect(listDeploys.payload["count"] as? Int == 1)

        // MCP ticker_channels unmute restores visibility
        let unmuteResp = try callMCPTool(handler: handler, id: 23, name: "ticker_channels", arguments: [
            "action": "unmute",
            "channel": "tech-news"
        ])
        #expect(unmuteResp.isError == false)
        #expect(unmuteResp.payload["muted"] as? Bool == false)
        #expect(store.visibleItems(mutedChannels: config.mutedChannels, focusFilter: .all).count == 4)

        // MCP ticker_status reports the window state and the active filter
        config.focusFilter = .unreadOnly
        let statusResp = try callMCPTool(handler: handler, id: 24, name: "ticker_status", arguments: [:])
        #expect(statusResp.isError == false)
        #expect(statusResp.payload["view_mode"] as? String == TickerHUDPresentation.bar.rawValue)
        #expect(statusResp.payload["focus_filter"] as? String == TickerFocusFilter.unreadOnly.rawValue)
        #expect(statusResp.payload["feed_count"] as? Int == 0)
        let statusChannels = try #require(statusResp.payload["channels"] as? [String])
        #expect(statusChannels.contains("deploys"))

        // MCP ticker_clear scoped to a single channel preserves other channels
        let clearChannelResp = try callMCPTool(handler: handler, id: 25, name: "ticker_clear", arguments: [
            "channel": "deploys"
        ])
        #expect(clearChannelResp.isError == false)
        #expect(clearChannelResp.payload["removed_count"] as? Int == 1)
        #expect(store.activeItems.count == 3)
    }

    @Test("MCP ticker_subscribe_feed supports add, list, and remove")
    @MainActor
    func mcpSubscribeFeedLifecycle() throws {
        let suiteName = "com.tiago.minibox.ticker.feeds.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let tempURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("minibox-ticker-feeds-board-\(UUID().uuidString).json")
        let feedsURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("minibox-ticker-feeds-list-\(UUID().uuidString).json")
        defer {
            try? FileManager.default.removeItem(at: tempURL)
            try? FileManager.default.removeItem(at: feedsURL)
        }

        let config = TickerConfigStore(defaults: defaults)
        let store = TickerStore(storageURL: tempURL, feedsStorageURL: feedsURL)
        let handler = TickerMCPHandler(store: store, config: config)

        // Add feed
        let addResp = try callMCPTool(handler: handler, id: 30, name: "ticker_subscribe_feed", arguments: [
            "action": "add",
            "name": "Hacker News",
            "url": "https://hnrss.org/frontpage?count=6",
            "channel": "tech-news",
            "refresh_minutes": 15,
            "max_items": 6
        ])
        #expect(addResp.isError == false)
        #expect(addResp.payload["subscribed"] as? Bool == true)
        #expect(addResp.payload["feed_count"] as? Int == 1)
        let feedDict = try #require(addResp.payload["feed"] as? [String: Any])
        let feedID = try #require(feedDict["id"] as? String)

        // List feeds
        let listResp = try callMCPTool(handler: handler, id: 31, name: "ticker_subscribe_feed", arguments: [
            "action": "list"
        ])
        #expect(listResp.isError == false)
        #expect(listResp.payload["count"] as? Int == 1)
        let feedsArr = try #require(listResp.payload["feeds"] as? [[String: Any]])
        #expect(feedsArr.first?["name"] as? String == "Hacker News")

        // Remove feed
        let removeResp = try callMCPTool(handler: handler, id: 32, name: "ticker_subscribe_feed", arguments: [
            "action": "remove",
            "id": feedID
        ])
        #expect(removeResp.isError == false)
        #expect(removeResp.payload["removed"] as? Bool == true)
        #expect(removeResp.payload["feed_count"] as? Int == 0)
        #expect(store.feeds.isEmpty)

        // Removing again fails cleanly
        let removeMissing = try callMCPTool(handler: handler, id: 33, name: "ticker_subscribe_feed", arguments: [
            "action": "remove",
            "id": feedID
        ])
        #expect(removeMissing.isError == true)
    }

    @Test("TickerConfigStore persists accent, font style, focus filter and muted channels")
    @MainActor
    func configStorePersistsStudioAppearanceKeys() throws {
        let suiteName = "com.tiago.minibox.ticker.studio.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let config = TickerConfigStore(defaults: defaults)
        config.accentSwatch = .sage
        config.fontStyle = .serif
        config.focusFilter = .breakingAndPinned
        config.setChannelMuted("status", muted: true)
        config.setChannelMuted("tech-news", muted: true)

        // Reload fresh instance from same UserDefaults suite
        let reloaded = TickerConfigStore(defaults: defaults)
        #expect(reloaded.accentSwatch == .sage)
        #expect(reloaded.fontStyle == .serif)
        #expect(reloaded.focusFilter == .breakingAndPinned)
        #expect(reloaded.mutedChannels == Set(["status", "tech-news"]))
    }

    @Test("TickerConfigStore persists standing AI agentInstructions and caps recentMCPActivity ring buffer")
    @MainActor
    func configStorePersistsAgentInstructionsAndActivity() throws {
        let suiteName = "com.tiago.minibox.ticker.agents.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let config = TickerConfigStore(defaults: defaults)
        var custom = TickerAgentInstructions.preset(.urgentAlerts)
        custom.preset = .custom
        custom.topicsOfInterest = "Production incidents, Swift builds, AI frontier drops"
        custom.urgentCriteria = "Use breaking ONLY when blocked waiting for approval."
        custom.preferredChannels = "alerts, agents, builds"
        custom.languageAndStyle = "Short pt-BR headline (<80 chars) + rich details"
        custom.customNotes = "Never duplicate; always pass dedupe_key."
        config.agentInstructions = custom

        // Reload fresh instance from same UserDefaults suite
        let reloaded = TickerConfigStore(defaults: defaults)
        #expect(reloaded.agentInstructions == custom)
        #expect(reloaded.agentInstructions.channelList == ["alerts", "agents", "builds"])

        // Ring buffer caps at 25 entries, newest first
        for i in 1...30 {
            config.recordMCPActivity(toolName: "tool_\(i)", summary: "Call \(i)", isError: i == 30)
        }
        #expect(config.recentMCPActivity.count == TickerConfigStore.maxRecentMCPActivity)
        #expect(config.recentMCPActivity.first?.toolName == "tool_30")
        #expect(config.recentMCPActivity.first?.isError == true)
        #expect(config.recentMCPActivity.last?.toolName == "tool_6")
    }

    @Test("TickerInstructionPackBuilder generates CLAUDE.md block, universal prompt, and curl webhook with Bearer auth")
    @MainActor
    func instructionPackBuilderGeneration() throws {
        let suiteName = "com.tiago.minibox.ticker.pack.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let config = TickerConfigStore(defaults: defaults)
        config.agentInstructions = TickerAgentInstructions(
            preset: .custom,
            topicsOfInterest: "Deploys, PR reviews, AI launches",
            urgentCriteria: "Use breaking for production outages or blocked agents.",
            preferredChannels: "alerts, deploy, agents",
            languageAndStyle: "Concise 1-line headline (<90 chars) with details & dedupe_key.",
            customNotes: "Dismiss alerts once resolved."
        )
        config.requireAuthToken = false

        let extraTool = MiniBoxMCPTool(
            name: "notes_enqueue_test",
            ownerAppID: "notes",
            description: "Queue an article into Notes",
            inputSchemaJSON: #"{"type":"object","properties":{"text":{"type":"string"}}}"#
        ) { _ in ("ok", false) }

        let claudeMD = TickerInstructionPackBuilder.claudeMarkdownSnippet(config: config, extraMCPTools: [extraTool])
        #expect(claudeMD.contains("## MiniBox Veto Radar"))
        #expect(claudeMD.contains("Deploys, PR reviews, AI launches"))
        #expect(claudeMD.contains("Dismiss alerts once resolved."))
        #expect(claudeMD.contains("minibox_agent_instructions"))
        #expect(claudeMD.contains("notes_enqueue_test"))

        let universal = TickerInstructionPackBuilder.universalSystemPrompt(config: config, extraMCPTools: [extraTool])
        #expect(universal.contains(config.mcpEndpointURL))
        #expect(universal.contains(config.restEndpointURL))
        #expect(universal.contains(config.instructionsEndpointURL))
        #expect(universal.contains("Deploys, PR reviews, AI launches"))
        #expect(universal.contains("notes_enqueue_test"))

        let curlNoAuth = TickerInstructionPackBuilder.curlUrgentExample(config: config)
        #expect(curlNoAuth.contains(config.restEndpointURL))
        #expect(curlNoAuth.contains(#""priority":"breaking""#))
        #expect(curlNoAuth.contains("dedupe_key"))
        #expect(!curlNoAuth.contains("Authorization: Bearer"))

        // Enable Bearer auth -> curl & MCP JSON reference MINIBOX_TOKEN without embedding raw secrets
        config.requireAuthToken = true
        let curlWithAuth = TickerInstructionPackBuilder.curlUrgentExample(config: config)
        #expect(curlWithAuth.contains("Authorization: Bearer ${MINIBOX_TOKEN:?}"))
        #expect(!curlWithAuth.contains(config.authToken))

        let mcpJSON = TickerInstructionPackBuilder.mcpConfigJSON(config: config)
        #expect(mcpJSON.contains("minibox-mcp-hub"))
        #expect(mcpJSON.contains("Bearer ${env:MINIBOX_TOKEN}"))
        #expect(!mcpJSON.contains(config.authToken))
    }

    @Test("TickerMCPHandler exposes minibox_agent_instructions and dynamically bridges MiniBoxMCPRegistry tools")
    @MainActor
    func unifiedMCPHubBridgesRegistryAndInstructions() async throws {
        let suiteName = "com.tiago.minibox.ticker.hub.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let tempURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("minibox-ticker-hub-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: tempURL) }

        let customToolName = "custom_hub_bridge_\(UUID().uuidString.prefix(8))"
        MiniBoxMCPRegistry.shared.register(
            MiniBoxMCPTool(
                name: customToolName,
                ownerAppID: "prism",
                description: "Synthetic bridged tool for MCP Hub verification",
                inputSchemaJSON: #"{"type":"object","properties":{"prompt":{"type":"string"}},"required":["prompt"]}"#
            ) { rawArgs in
                let args = MiniBoxMCPRegistry.decodeArguments(rawArgs)
                let prompt = (args["prompt"] as? String) ?? ""
                return (#"{"bridged":true,"echo":"\#(prompt)"}"#, false)
            }
        )
        defer { MiniBoxMCPRegistry.shared.unregister(name: customToolName) }

        let config = TickerConfigStore(defaults: defaults)
        config.agentInstructions.topicsOfInterest = "Unified Hub Topic Verification"
        let store = TickerStore(storageURL: tempURL)
        let handler = TickerMCPHandler(store: store, config: config)

        // 1. initialize reports unified serverName = minibox-mcp-hub
        let initResp = await handler.handleAsync(try makeJSONRequest(method: "POST", path: "/mcp", body: [
            "jsonrpc": "2.0",
            "id": 100,
            "method": "initialize",
            "params": ["protocolVersion": "2025-03-26"]
        ]))
        #expect(initResp.statusCode == 200)
        let initJSON = try #require(JSONSerialization.jsonObject(with: initResp.body) as? [String: Any])
        let initResult = try #require(initJSON["result"] as? [String: Any])
        let serverInfo = try #require(initResult["serverInfo"] as? [String: Any])
        #expect(serverInfo["name"] as? String == "minibox-mcp-hub")

        // 2. tools/list includes native ticker_*, minibox_agent_instructions, AND bridged registry tool
        let listResp = await handler.handleAsync(try makeJSONRequest(method: "POST", path: "/mcp", body: [
            "jsonrpc": "2.0",
            "id": 101,
            "method": "tools/list"
        ]))
        let listJSON = try #require(JSONSerialization.jsonObject(with: listResp.body) as? [String: Any])
        let listResult = try #require(listJSON["result"] as? [String: Any])
        let tools = try #require(listResult["tools"] as? [[String: Any]])
        let toolNames = Set(tools.compactMap { $0["name"] as? String })
        #expect(toolNames.contains("ticker_post"))
        #expect(toolNames.contains("minibox_agent_instructions"))
        #expect(toolNames.contains(customToolName))

        // 3. tools/call -> minibox_agent_instructions returns live standing rules + bridged tool
        let insCall = try callMCPTool(handler: handler, id: 102, name: "minibox_agent_instructions", arguments: [:])
        #expect(insCall.isError == false)
        #expect(insCall.payload["service"] as? String == "minibox-mcp-hub")
        let standing = try #require(insCall.payload["standing_instructions"] as? [String: Any])
        #expect(standing["topics_of_interest"] as? String == "Unified Hub Topic Verification")
        let availableTools = try #require(insCall.payload["available_tools"] as? [[String: Any]])
        #expect(availableTools.contains(where: { $0["name"] as? String == customToolName }))

        // 4. tools/call -> bridged MiniBoxMCPRegistry tool via handleAsync
        let bridgeReq = try makeJSONRequest(method: "POST", path: "/mcp", body: [
            "jsonrpc": "2.0",
            "id": 103,
            "method": "tools/call",
            "params": [
                "name": customToolName,
                "arguments": ["prompt": "hello-minibox-hub"]
            ]
        ])
        let bridgeResp = await handler.handleAsync(bridgeReq)
        #expect(bridgeResp.statusCode == 200)
        let bridgeRPC = try #require(JSONSerialization.jsonObject(with: bridgeResp.body) as? [String: Any])
        let bridgeResult = try #require(bridgeRPC["result"] as? [String: Any])
        #expect((bridgeResult["isError"] as? Bool) == false)
        let bridgeContent = try #require(bridgeResult["content"] as? [[String: Any]])
        let bridgeText = try #require(bridgeContent.first?["text"] as? String)
        let bridgePayload = try #require(JSONSerialization.jsonObject(with: Data(bridgeText.utf8)) as? [String: Any])
        #expect(bridgePayload["bridged"] as? Bool == true)
        #expect(bridgePayload["echo"] as? String == "hello-minibox-hub")

        // Activity log recorded both calls
        #expect(config.recentMCPActivity.contains(where: { $0.toolName == "minibox_agent_instructions" }))
        #expect(config.recentMCPActivity.contains(where: { $0.toolName == customToolName && !$0.isError }))
    }

    @Test("GET /api/v1/instructions returns 200 with standing instructions and respects Bearer auth")
    @MainActor
    func restInstructionsEndpointAndAuth() throws {
        let suiteName = "com.tiago.minibox.ticker.instructions.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let tempURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("minibox-ticker-ins-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: tempURL) }

        let config = TickerConfigStore(defaults: defaults)
        config.agentInstructions.topicsOfInterest = "Live REST Standing Rules Check"
        let store = TickerStore(storageURL: tempURL)
        let handler = TickerMCPHandler(store: store, config: config)

        // JSON response without auth
        let jsonResp = handler.handle(TickerHTTPRequest(method: "GET", path: "/api/v1/instructions"))
        #expect(jsonResp.statusCode == 200)
        let jsonBody = try #require(JSONSerialization.jsonObject(with: jsonResp.body) as? [String: Any])
        let standing = try #require(jsonBody["standing_instructions"] as? [String: Any])
        #expect(standing["topics_of_interest"] as? String == "Live REST Standing Rules Check")

        // Plain-text markdown response
        let textResp = handler.handle(TickerHTTPRequest(method: "GET", path: "/api/v1/instructions?format=text"))
        #expect(textResp.statusCode == 200)
        #expect(textResp.contentType.contains("text/plain"))
        let textStr = try #require(String(data: textResp.body, encoding: .utf8))
        #expect(textStr.contains("Live REST Standing Rules Check"))

        // Enforces Bearer auth when enabled
        config.requireAuthToken = true
        let unauthResp = handler.handle(TickerHTTPRequest(method: "GET", path: "/api/v1/instructions"))
        #expect(unauthResp.statusCode == 401)

        let authResp = handler.handle(TickerHTTPRequest(
            method: "GET",
            path: "/api/v1/instructions",
            headers: ["Authorization": "Bearer \(config.authToken)"]
        ))
        #expect(authResp.statusCode == 200)
    }

    @Test("TickerMiniApp registers MiniBoxCommandSearch provider returning active headlines and quick actions")
    @MainActor
    func commandSearchProviderIntegration() throws {
        let suiteName = "com.tiago.minibox.ticker.search.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let tempURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("minibox-ticker-search-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: tempURL) }

        let store = TickerStore(storageURL: tempURL)
        let config = TickerConfigStore(defaults: defaults)
        let app = TickerMiniApp(store: store, config: config, startServerAutomatically: false)
        store.post(text: "Canary #999 deployed cleanly", source: "CI", channel: "deploy", priority: .urgent)

        let headlineMatches = MiniBoxCommandSearch.shared.search(query: "Canary #999")
        let foundHeadline = headlineMatches.contains { $0.category == .ticker && $0.title.contains("Canary #999") }
        #expect(foundHeadline)

        let actionMatches = MiniBoxCommandSearch.shared.search(query: "AI Agents Studio")
        let studioAction = try #require(actionMatches.first(where: { $0.id == "ticker.action.open-agents-studio" }))
        var opened = false
        app.onOpenConnections = { opened = true }
        studioAction.perform()
        #expect(opened)
    }

    @MainActor
    private func callMCPTool(
        handler: TickerMCPHandler,
        id: Int,
        name: String,
        arguments: [String: Any]
    ) throws -> (isError: Bool, payload: [String: Any]) {
        let req = try makeJSONRequest(method: "POST", path: "/mcp", body: [
            "jsonrpc": "2.0",
            "id": id,
            "method": "tools/call",
            "params": [
                "name": name,
                "arguments": arguments
            ]
        ])
        let resp = handler.handle(req)
        #expect(resp.statusCode == 200)
        let rpcJSON = try #require(JSONSerialization.jsonObject(with: resp.body) as? [String: Any])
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
        body: [String: Any]
    ) throws -> TickerHTTPRequest {
        let data = try JSONSerialization.data(withJSONObject: body)
        var allHeaders = headers
        allHeaders["Content-Type"] = "application/json"
        return TickerHTTPRequest(method: method, path: path, headers: allHeaders, body: data)
    }
}
