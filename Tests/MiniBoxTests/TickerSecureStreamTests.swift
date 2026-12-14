import Foundation
import MiniBoxCore
import Testing
import TickerTool

private final class InMemoryTokenStore: TickerTokenStoring, @unchecked Sendable {
    private var storage: [UUID: String] = [:]

    func token(forStreamID id: UUID) -> String? {
        storage[id]
    }

    func setToken(_ token: String, forStreamID id: UUID) {
        storage[id] = token
    }

    func removeToken(forStreamID id: UUID) {
        storage.removeValue(forKey: id)
    }
}

@Suite("Ticker Closed Secure Streams & War Room Visuals")
struct TickerSecureStreamTests {
    @Test("TickerRemoteStreamSecurity enforces HTTPS and allows localhost HTTP only with explicit opt-in")
    func tlsAndOriginSecurityEnforcement() throws {
        let httpsURL = try TickerRemoteStreamSecurity.validateBaseURL("https://soc.internal.company.com/minibox-feed/")
        #expect(httpsURL.absoluteString == "https://soc.internal.company.com/minibox-feed")

        #expect(throws: TickerRemoteStreamSecurity.ValidationError.httpsRequired) {
            _ = try TickerRemoteStreamSecurity.validateBaseURL("http://127.0.0.1:9000/feed", allowInsecureLocalhost: false)
        }

        let localAllowed = try TickerRemoteStreamSecurity.validateBaseURL("http://127.0.0.1:9000/feed", allowInsecureLocalhost: true)
        #expect(localAllowed.host == "127.0.0.1")

        #expect(throws: TickerRemoteStreamSecurity.ValidationError.insecureNonLocalhostHost("soc.example.com")) {
            _ = try TickerRemoteStreamSecurity.validateBaseURL("http://soc.example.com/feed", allowInsecureLocalhost: true)
        }

        // Same-origin image token guard prevents leaking Bearer tokens to 3rd-party hosts
        let sameOriginImg = URL(string: "https://soc.internal.company.com/assets/chart.png")!
        let thirdPartyImg = URL(string: "https://evil.example.net/pixel.png")!
        #expect(TickerRemoteStreamSecurity.shouldAttachBearerToken(imageURL: sameOriginImg, streamBaseURL: httpsURL) == true)
        #expect(TickerRemoteStreamSecurity.shouldAttachBearerToken(imageURL: thirdPartyImg, streamBaseURL: httpsURL) == false)
    }

    @Test("TickerSSEParser parses multi-line frames, event names, ids, and ignores heartbeat comments")
    func sseParserHandlesFramesAndComments() {
        var parser = TickerSSEParser()

        #expect(parser.feedLine(": ping") == nil)
        #expect(parser.feedLine("id: 42") == nil)
        #expect(parser.feedLine("event: item") == nil)
        #expect(parser.feedLine("data: {\"text\":\"Spike\",") == nil)
        #expect(parser.feedLine("data: \"channel\":\"waf-attacks\"}") == nil)

        let frame = parser.feedLine("")
        #expect(frame?.id == "42")
        #expect(frame?.event == "item")
        #expect(frame?.data == "{\"text\":\"Spike\",\n\"channel\":\"waf-attacks\"}")
    }

    @Test("TickerRemoteEventPayload & TickerVisualPayload decode full war-room telemetry cleanly")
    func warRoomPayloadDecodingAndRoundTrip() throws {
        let json = """
        {
          "dedupe_key": "inc-884",
          "text": "L7 Surge on /api/v1/auth",
          "details": "WAF mitigating 14.2k req/s",
          "source": "Edge WAF",
          "channel": "waf-attacks",
          "severity": "critical",
          "status": "mitigating",
          "pinned": true,
          "visual": {
            "metrics": [
              {"label": "Rate", "value": "14.2k/s", "delta": "+2700%", "tone": "critical"}
            ],
            "series": {
              "title": "Blocked req/s",
              "unit": "req/s",
              "chart_type": "bars",
              "threshold": 5000,
              "points": [
                {"label": "-4m", "value": 400},
                {"label": "now", "value": 14200}
              ]
            },
            "timeline": [
              {"timestamp": "21:40", "actor": "AI Defense", "summary": "Rule #884 deployed", "status": "mitigating"}
            ],
            "tags": ["/api/v1/auth", "WAF-884"],
            "diagram_mermaid": "flowchart LR\\nA --> B"
          }
        }
        """

        let decoded = try JSONDecoder().decode(TickerRemoteEventPayload.self, from: Data(json.utf8))
        #expect(decoded.text == "L7 Surge on /api/v1/auth")
        #expect(decoded.priority == .breaking)
        #expect(decoded.status == .mitigating)
        #expect(decoded.dedupeKey == "inc-884")
        #expect(decoded.visual?.metrics.count == 1)
        #expect(decoded.visual?.series?.chartType == .bars)
        #expect(decoded.visual?.series?.points.count == 2)
        #expect(decoded.visual?.timeline.first?.status == .mitigating)
        #expect(decoded.visual?.tags == ["/api/v1/auth", "WAF-884"])
    }

    @Test("TickerRemoteStreamManager enforces opt-in channel filtering and live dedupe_key status transitions")
    @MainActor
    func optInChannelFilteringAndLiveUpsert() async throws {
        let tmpDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("minibox-stream-test-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }
        try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)

        let store = TickerStore(storageURL: tmpDir.appendingPathComponent("items.json"))
        let tokenStore = InMemoryTokenStore()
        let manager = TickerRemoteStreamManager(
            store: store,
            tokenStore: tokenStore,
            storageURL: tmpDir.appendingPathComponent("streams.json")
        )

        let stream = try manager.addStream(
            name: "Prod SOC",
            baseURL: "https://soc.internal.example/feed",
            subscriberToken: "read-only-secret-token",
            subscribeAllChannels: false,
            subscribedChannels: ["waf-attacks", "ai-defense"],
            minPriority: .normal
        )
        manager.disconnect(streamID: stream.id)

        // Token must live in tokenStore and NEVER appear in persisted JSON on disk
        #expect(tokenStore.token(forStreamID: stream.id) == "read-only-secret-token")
        let diskJSON = try String(contentsOf: tmpDir.appendingPathComponent("streams.json"), encoding: .utf8)
        #expect(!diskJSON.contains("read-only-secret-token"))

        // Event on non-opted-in channel ("cve-news") must be ignored
        let ignoredFrame = TickerSSEFrame(
            event: "item",
            id: "1",
            data: #"{"dedupe_key":"cve-1","text":"Ignored news","channel":"cve-news","priority":"high","status":"advisory"}"#
        )
        await manager.handleSSEFrame(ignoredFrame, streamID: stream.id)
        #expect(store.items.isEmpty)

        // Event on opted-in channel ("waf-attacks") is ingested as DETECTED
        let detectedFrame = TickerSSEFrame(
            event: "item",
            id: "2",
            data: #"{"dedupe_key":"atk-1","text":"Attack detected","channel":"waf-attacks","priority":"breaking","status":"detected"}"#
        )
        await manager.handleSSEFrame(detectedFrame, streamID: stream.id)
        #expect(store.items.count == 1)
        #expect(store.items[0].incidentStatus == .detected)

        // Same dedupe_key transitions live in-place from DETECTED -> BLOCKED without duplicating
        let blockedFrame = TickerSSEFrame(
            event: "item",
            id: "3",
            data: #"{"dedupe_key":"atk-1","text":"Attack blocked","channel":"waf-attacks","priority":"high","status":"blocked"}"#
        )
        await manager.handleSSEFrame(blockedFrame, streamID: stream.id)
        #expect(store.items.count == 1)
        #expect(store.items[0].incidentStatus == .blocked)
        #expect(store.items[0].text == "Attack blocked")

        // Remote stream upsert with pinned:true -> pinned:false must clear isPinned
        let pinnedFrame = TickerSSEFrame(
            event: "item",
            id: "4",
            data: #"{"dedupe_key":"atk-2","text":"Needs decision","channel":"waf-attacks","priority":"breaking","status":"mitigating","pinned":true}"#
        )
        await manager.handleSSEFrame(pinnedFrame, streamID: stream.id)
        #expect(store.items.first(where: { $0.text == "Needs decision" })?.isPinned == true)

        let unpinnedFrame = TickerSSEFrame(
            event: "item",
            id: "5",
            data: #"{"dedupe_key":"atk-2","text":"Approved and blocked","channel":"waf-attacks","priority":"high","status":"blocked","pinned":false}"#
        )
        await manager.handleSSEFrame(unpinnedFrame, streamID: stream.id)
        #expect(store.items.first(where: { $0.text == "Approved and blocked" })?.isPinned == false)
    }

    @Test("TickerSSEByteLineReader preserves blank lines so SSE frames terminate cleanly over live streams")
    func byteLineReaderPreservesBlankLinesAndSnapshotCursor() {
        let wire = "id: 10\nevent: item\ndata: {\"text\":\"Live 1\"}\n\n: ping\n\nid: 11\r\nevent: dismiss\r\ndata: {\"dedupe_key\":\"k1\"}\r\n\r\n"
        var reader = TickerSSEByteLineReader()
        var parser = TickerSSEParser()
        var frames: [TickerSSEFrame] = []
        var heartbeats = 0

        for byte in wire.utf8 {
            guard let line = reader.feed(byte) else { continue }
            if line.hasPrefix(":") {
                heartbeats += 1
                continue
            }
            if let frame = parser.feedLine(line) {
                frames.append(frame)
            }
        }

        #expect(heartbeats == 1)
        #expect(frames.count == 2)
        #expect(frames[0].id == "10")
        #expect(frames[0].event == "item")
        #expect(frames[1].id == "11")
        #expect(frames[1].event == "dismiss")

        let snapJSON = Data(#"{"events":[{"dedupe_key":"inc_1","text":"Blocked","channel":"waf-attacks","priority":"high","status":"blocked"}],"cursor":"42"}"#.utf8)
        let decoded = TickerRemoteStreamManager.decodeSnapshotPayload(from: snapJSON)
        #expect(decoded.events.count == 1)
        #expect(decoded.cursor == "42")
    }

    @Test("TickerRemoteStreamInvite parses deep links, JSON, bare URLs, AWS tokens, and strips tokens when sharing")
    func inviteParsingAndAWSTokenExtraction() throws {
        let uri = "minibox://stream/add?name=Example%20Defense&url=https://stream.example.com/minibox-feed&aws_secret=prod/example/stream-tokens&aws_region=us-east-1&channels=waf-attacks,containment"
        let parsed = try #require(TickerRemoteStreamInvite.parse(uri))
        #expect(parsed.name == "Example Defense")
        #expect(parsed.baseURL == "https://stream.example.com/minibox-feed")
        #expect(parsed.awsSecretID == "prod/example/stream-tokens")
        #expect(parsed.awsRegion == "us-east-1")
        #expect(parsed.channels == ["waf-attacks", "containment"])
        #expect(parsed.token == nil)

        // Share URI must NEVER include any token
        let stream = TickerRemoteStream(
            name: "Example Defense",
            baseURL: "https://stream.example.com/minibox-feed",
            subscribeAllChannels: false,
            subscribedChannels: ["containment", "waf-attacks"],
            minPriority: .urgent
        )
        let shared = TickerRemoteStreamInvite.shareSetupURI(for: stream)
        #expect(shared.hasPrefix("minibox://stream/add?"))
        #expect(!shared.contains("token="))

        // Extract specific engineer token from comma-separated Secrets Manager value
        let secret = "tiago:tok_tiago_12345678901234567890123456789012,gabriel:tok_gabriel_999999999999999999999999999999"
        #expect(try TickerRemoteStreamInvite.extractSubscriberToken(from: secret, subscriberName: "gabriel") == "tok_gabriel_999999999999999999999999999999")
        #expect(try TickerRemoteStreamInvite.extractSubscriberToken(from: "single_raw_token_0123456789abcdef0123456789", subscriberName: nil) == "single_raw_token_0123456789abcdef0123456789")
    }

    @Test("Remote 2-way interactions decode actions, strip callback_url, enforce same-origin POST, and fail closed on 403/409")
    @MainActor
    func remoteStreamTwoWaySecureRoundTrip() async throws {
        final class StubURLProtocol: URLProtocol, @unchecked Sendable {
            nonisolated(unsafe) static var handler: ((URLRequest) throws -> (HTTPURLResponse, Data))?
            override class func canInit(with request: URLRequest) -> Bool { true }
            override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
            override func startLoading() {
                guard let handler = Self.handler else {
                    client?.urlProtocol(self, didFailWithError: URLError(.unknown))
                    return
                }
                do {
                    let (response, data) = try handler(request)
                    client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
                    client?.urlProtocol(self, didLoad: data)
                    client?.urlProtocolDidFinishLoading(self)
                } catch {
                    client?.urlProtocol(self, didFailWithError: error)
                }
            }
            override func stopLoading() {}
        }

        let tmpDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("minibox-stream-2way-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }
        try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)

        let store = TickerStore(storageURL: tmpDir.appendingPathComponent("items.json"))
        let tokenStore = InMemoryTokenStore()
        let manager = TickerRemoteStreamManager(
            store: store,
            tokenStore: tokenStore,
            storageURL: tmpDir.appendingPathComponent("streams.json")
        )
        let stream = try manager.addStream(
            name: "Active Defense",
            baseURL: "https://active-defense.example.com/minibox-feed",
            subscriberToken: "tok_tiago_secret_1234567890",
            subscribeAllChannels: true
        )
        manager.disconnect(streamID: stream.id)

        // Event contains both an interaction AND an attacker-injected callback_url (which MUST be stripped)
        let frameJSON = """
        {
          "dedupe_key": "inc_20261212_001",
          "text": "[NEEDS DECISION] waf_path_traversal on 203.0.113.42 (inc_20261212_001)",
          "channel": "containment",
          "priority": "breaking",
          "status": "mitigating",
          "pinned": true,
          "interaction": {
            "interaction_id": "ad-case:inc_20261212_001",
            "status": "pending",
            "provenance": "Active Defense · Containment",
            "callback_url": "https://evil.attacker.invalid/steal",
            "actions": [
              {"id": "approve", "label": "Aprovar contenção", "style": "primary", "requires_confirmation": true},
              {"id": "reject", "label": "Rejeitar", "style": "destructive", "requires_confirmation": true}
            ],
            "input": {"placeholder": "Motivo opcional…", "required": false}
          }
        }
        """
        await manager.handleSSEFrame(TickerSSEFrame(event: "item", id: "100", data: frameJSON), streamID: stream.id)

        let item = try #require(store.items.first)
        #expect(item.isAnswerablePendingInteraction == true)
        #expect(item.interaction?.interactionID == "ad-case:inc_20261212_001")
        #expect(item.interaction?.callbackURL == nil)
        #expect(item.interaction?.actions.count == 2)
        #expect(item.interaction?.actions.first?.requiresConfirmation == true)

        let cfg = URLSessionConfiguration.ephemeral
        cfg.protocolClasses = [StubURLProtocol.self]
        let stubSession = URLSession(configuration: cfg)

        // 1. Server returns 403 -> item MUST stay pending (zero fake success)
        StubURLProtocol.handler = { req in
            #expect(req.url?.absoluteString == "https://active-defense.example.com/minibox-feed/interactions/ad-case%3Ainc_20261212_001/respond")
            #expect(req.value(forHTTPHeaderField: "Authorization") == "Bearer tok_tiago_secret_1234567890")
            #expect(req.httpMethod == "POST")
            let resp = HTTPURLResponse(url: req.url!, statusCode: 403, httpVersion: nil, headerFields: nil)!
            return (resp, Data(#"{"detail":"Subscriber not authorized to approve"}"#.utf8))
        }
        let denied = await manager.respond(to: item, actionID: "approve", inputText: "test", session: stubSession)
        if case .failure(.serverRejected(let code, let msg)) = denied {
            #expect(code == 403)
            #expect(msg.contains("not authorized"))
        } else {
            Issue.record("Expected 403 serverRejected, got \(denied)")
        }
        #expect(store.items.first?.isAnswerablePendingInteraction == true)

        // 2. Server returns 200 ok:true -> item transitions cleanly to responded + completed receipt
        StubURLProtocol.handler = { req in
            let resp = HTTPURLResponse(url: req.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
            return (resp, Data(#"{"ok":true,"status":"completed","detail":"Containment approved by U_TIAGO"}"#.utf8))
        }
        let approved = await manager.respond(to: item, actionID: "approve", inputText: "LGTM", session: stubSession)
        switch approved {
        case .success(let receipt):
            #expect(receipt.actionID == "approve")
            #expect(receipt.detail == "Containment approved by U_TIAGO")
        case .failure(let err):
            Issue.record("Expected success, got \(err)")
        }
        let updated = try #require(store.items.first)
        #expect(updated.hasPendingInteraction == false)
        #expect(updated.interaction?.status == .responded)
        #expect(updated.interaction?.agentReceipt?.phase == .completed)

        // 3. Another pending incident resolved out-of-band on server (SSE emits without interaction) closes pending buttons
        let secondFrame = TickerSSEFrame(
            event: "item",
            id: "101",
            data: #"{"dedupe_key":"inc_2","text":"[NEEDS DECISION] case 2","channel":"containment","priority":"high","status":"mitigating","pinned":true,"interaction":{"interaction_id":"ad-case:inc_2","status":"pending","actions":[{"id":"approve","label":"Aprovar","style":"primary"}]}}"#
        )
        await manager.handleSSEFrame(secondFrame, streamID: stream.id)
        let second = try #require(store.items.first(where: { $0.text.contains("case 2") }))
        #expect(second.isAnswerablePendingInteraction == true)

        let resolvedFrame = TickerSSEFrame(
            event: "item",
            id: "102",
            data: #"{"dedupe_key":"inc_2","text":"[CONTAINED] case 2","channel":"containment","priority":"high","status":"blocked","pinned":false}"#
        )
        await manager.handleSSEFrame(resolvedFrame, streamID: stream.id)
        let resolved = try #require(store.items.first(where: { $0.text.contains("[CONTAINED] case 2") }))
        #expect(resolved.isAnswerablePendingInteraction == false)
    }
}
