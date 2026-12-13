import Foundation
import MiniBoxCore
import Network
import Testing
@testable import TickerTool

@Suite("Tailscale 2-Way Remote AI & Localhost Smart Rewrite")
struct TailscaleTwoWayTests {
    // MARK: - 1. Tailscale CGNAT Boundary Tests

    @Test("isTailscaleCGNAT enforces strict 100.64.0.0/10 boundaries and rejects malformed inputs")
    func tailscaleCGNATBoundaries() {
        // Valid 100.64.0.0/10 boundaries
        #expect(TickerTailscaleNetwork.isTailscaleCGNAT("100.64.0.0"))
        #expect(TickerTailscaleNetwork.isTailscaleCGNAT("100.65.101.108"))
        #expect(TickerTailscaleNetwork.isTailscaleCGNAT("100.127.255.255"))

        // Outside CGNAT range
        #expect(!TickerTailscaleNetwork.isTailscaleCGNAT("100.63.255.255"))
        #expect(!TickerTailscaleNetwork.isTailscaleCGNAT("100.128.0.0"))
        #expect(!TickerTailscaleNetwork.isTailscaleCGNAT("127.0.0.1"))
        #expect(!TickerTailscaleNetwork.isTailscaleCGNAT("192.168.1.1"))
        #expect(!TickerTailscaleNetwork.isTailscaleCGNAT("10.0.0.1"))
        #expect(!TickerTailscaleNetwork.isTailscaleCGNAT("8.8.8.8"))

        // Hostnames, IPv6, ports, whitespace, leading zeros, malformed
        #expect(!TickerTailscaleNetwork.isTailscaleCGNAT("evil.com"))
        #expect(!TickerTailscaleNetwork.isTailscaleCGNAT("::1"))
        #expect(!TickerTailscaleNetwork.isTailscaleCGNAT("fd7a:115c:a1e0::1"))
        #expect(!TickerTailscaleNetwork.isTailscaleCGNAT("100.65.101.108:4789"))
        #expect(!TickerTailscaleNetwork.isTailscaleCGNAT("100.064.0.1"))
        #expect(!TickerTailscaleNetwork.isTailscaleCGNAT(" 100.65.101.108"))
        #expect(!TickerTailscaleNetwork.isTailscaleCGNAT("100.65.101.256"))
        #expect(!TickerTailscaleNetwork.isTailscaleCGNAT(""))
    }

    @Test("localTailscaleIPv4 returns nil or a valid 100.64.0.0/10 IPv4 without subprocesses")
    func localTailscaleIPv4Invariant() {
        if let ip = TickerTailscaleNetwork.localTailscaleIPv4() {
            #expect(TickerTailscaleNetwork.isTailscaleCGNAT(ip))
        }
    }

    // MARK: - 2. Reachable Base URL & Host Injection Protection

    @Test("reachableBaseURL resolves loopback, Tailscale domains/IPs, LAN IPs, and rejects injection")
    func reachableBaseURLValidation() {
        // Loopback defaults
        #expect(
            TickerTailscaleNetwork.reachableBaseURL(
                requestHostHeader: nil,
                forwardedProto: nil,
                isLoopback: true,
                fallbackPort: 4789
            ) == "http://127.0.0.1:4789"
        )
        #expect(
            TickerTailscaleNetwork.reachableBaseURL(
                requestHostHeader: "127.0.0.1:4789",
                forwardedProto: nil,
                isLoopback: true,
                fallbackPort: 4789
            ) == "http://127.0.0.1:4789"
        )
        #expect(
            TickerTailscaleNetwork.reachableBaseURL(
                requestHostHeader: "localhost:4789",
                forwardedProto: nil,
                isLoopback: true,
                fallbackPort: 4789
            ) == "http://127.0.0.1:4789"
        )

        // Tailscale MagicDNS (*.ts.net) always resolves to HTTPS
        #expect(
            TickerTailscaleNetwork.reachableBaseURL(
                requestHostHeader: "tiagos-mac.tail39447a.ts.net",
                forwardedProto: nil,
                isLoopback: true,
                fallbackPort: 4789
            ) == "https://tiagos-mac.tail39447a.ts.net"
        )
        #expect(
            TickerTailscaleNetwork.reachableBaseURL(
                requestHostHeader: "tiagos-mac.tail39447a.ts.net:8443",
                forwardedProto: nil,
                isLoopback: false,
                fallbackPort: 4789
            ) == "https://tiagos-mac.tail39447a.ts.net:8443"
        )

        // Tailscale CGNAT IPv4
        #expect(
            TickerTailscaleNetwork.reachableBaseURL(
                requestHostHeader: "100.65.101.108:4789",
                forwardedProto: nil,
                isLoopback: false,
                fallbackPort: 4789
            ) == "http://100.65.101.108:4789"
        )
        #expect(
            TickerTailscaleNetwork.reachableBaseURL(
                requestHostHeader: "100.65.101.108:4789",
                forwardedProto: "https",
                isLoopback: false,
                fallbackPort: 4789
            ) == "https://100.65.101.108:4789"
        )

        // RFC 1918 LAN IPv4
        #expect(
            TickerTailscaleNetwork.reachableBaseURL(
                requestHostHeader: "192.168.1.42:4789",
                forwardedProto: nil,
                isLoopback: false,
                fallbackPort: 4789
            ) == "http://192.168.1.42:4789"
        )

        // Injection & arbitrary untrusted hosts MUST fall back safely to loopback
        let maliciousHosts = [
            "evil.com",
            "evil.com:4789",
            "100.65.101.108@evil.com",
            "100.65.101.108/foo",
            "100.65.101.108?next=evil.com",
            "100.65.101.108#frag",
            "100.65.101.108:4789 evil.com",
            "100.65.101.108\r\nX-Injected: 1",
            "ts.net",
            ".ts.net",
            "8.8.8.8:4789"
        ]
        for host in maliciousHosts {
            #expect(
                TickerTailscaleNetwork.reachableBaseURL(
                    requestHostHeader: host,
                    forwardedProto: "https",
                    isLoopback: false,
                    fallbackPort: 4789
                ) == "http://127.0.0.1:4789",
                "Host '\(host)' should have been rejected"
            )
        }
    }

    // MARK: - 3. Remote Localhost URL & Markdown Rewrite Tests

    @Test("rewriteRemoteLocalhostURL rewrites M5 Max localhost ports 1024..65535 and rejects unsafe inputs")
    func rewriteRemoteLocalhostURLValidation() {
        let m5IP = "100.65.101.108"

        let rewritten1 = TickerTailscaleNetwork.rewriteRemoteLocalhostURL(
            "http://127.0.0.1:8794/preview",
            senderTailscaleIP: m5IP
        )
        #expect(rewritten1?.absoluteString == "http://100.65.101.108:8794/preview")

        let rewritten2 = TickerTailscaleNetwork.rewriteRemoteLocalhostURL(
            "http://localhost:3000/dashboard/v2?tab=metrics&dark=1#hero",
            senderTailscaleIP: m5IP
        )
        #expect(rewritten2?.absoluteString == "http://100.65.101.108:3000/dashboard/v2?tab=metrics&dark=1#hero")

        // Privileged ports (< 1024) and missing ports rejected
        #expect(TickerTailscaleNetwork.rewriteRemoteLocalhostURL("http://127.0.0.1:80/admin", senderTailscaleIP: m5IP) == nil)
        #expect(TickerTailscaleNetwork.rewriteRemoteLocalhostURL("http://127.0.0.1:22/", senderTailscaleIP: m5IP) == nil)
        #expect(TickerTailscaleNetwork.rewriteRemoteLocalhostURL("http://127.0.0.1:1023/x", senderTailscaleIP: m5IP) == nil)
        #expect(TickerTailscaleNetwork.rewriteRemoteLocalhostURL("http://127.0.0.1/no-port", senderTailscaleIP: m5IP) == nil)

        // Non-localhost, HTTPS, userinfo, and non-Tailscale sender IPs rejected
        #expect(TickerTailscaleNetwork.rewriteRemoteLocalhostURL("http://example.com:8794/preview", senderTailscaleIP: m5IP) == nil)
        #expect(TickerTailscaleNetwork.rewriteRemoteLocalhostURL("https://127.0.0.1:8794/preview", senderTailscaleIP: m5IP) == nil)
        #expect(TickerTailscaleNetwork.rewriteRemoteLocalhostURL("http://user:pass@127.0.0.1:8794/preview", senderTailscaleIP: m5IP) == nil)
        #expect(TickerTailscaleNetwork.rewriteRemoteLocalhostURL("http://127.0.0.1:8794/preview", senderTailscaleIP: "192.168.1.1") == nil)
        #expect(TickerTailscaleNetwork.rewriteRemoteLocalhostURL("http://127.0.0.1:8794/preview", senderTailscaleIP: "127.0.0.1") == nil)
        #expect(TickerTailscaleNetwork.rewriteRemoteLocalhostURL("http://127.0.0.1:8794/preview", senderTailscaleIP: "evil.com") == nil)
    }

    @Test("rewriteRemoteLocalhostLinksInMarkdown rewrites inline and bare links while preserving punctuation")
    func rewriteRemoteLocalhostLinksInMarkdown() {
        let m5IP = "100.65.101.108"
        let markdown = """
        Prototype ready: [Open preview](http://127.0.0.1:8794/preview?v=2#card)
        Also check http://localhost:5173/demo.
        SSH stays untouched: http://127.0.0.1:22/ and external https://example.com/docs.
        """
        let result = TickerTailscaleNetwork.rewriteRemoteLocalhostLinksInMarkdown(markdown, senderTailscaleIP: m5IP)
        #expect(result.rewrittenCount == 2)
        #expect(result.rewritten.contains("[Open preview](http://100.65.101.108:8794/preview?v=2#card)"))
        #expect(result.rewritten.contains("Also check http://100.65.101.108:5173/demo."))
        #expect(result.rewritten.contains("http://127.0.0.1:22/"))
        #expect(result.rewritten.contains("https://example.com/docs"))

        // Non-Tailscale sender IP leaves text completely untouched
        let untouched = TickerTailscaleNetwork.rewriteRemoteLocalhostLinksInMarkdown(markdown, senderTailscaleIP: "192.168.1.10")
        #expect(untouched.rewrittenCount == 0)
        #expect(untouched.rewritten == markdown)
    }

    // MARK: - 4. Skill Installer Remote Tailscale Prompts

    @Test("MiniBoxAgentSkillInstaller exposes baseURL-parameterized skill and remote Tailscale prompts")
    func skillInstallerRemoteTailscaleHelpers() {
        #expect(
            MiniBoxAgentSkillInstaller.canonicalSkillMarkdown(serverPort: 4789)
                == MiniBoxAgentSkillInstaller.canonicalSkillMarkdown(baseURL: "http://127.0.0.1:4789")
        )

        let remoteSkill = MiniBoxAgentSkillInstaller.canonicalSkillMarkdown(baseURL: "https://tiagos-mac.tail39447a.ts.net/")
        #expect(remoteSkill.contains("https://tiagos-mac.tail39447a.ts.net/mcp"))
        #expect(remoteSkill.contains("https://tiagos-mac.tail39447a.ts.net/api/interactions"))
        #expect(!remoteSkill.contains("http://127.0.0.1:"))

        let ptPrompt = MiniBoxAgentSkillInstaller.remoteTailscalePrompt(baseURL: "https://tiagos-mac.tail39447a.ts.net", english: false)
        let enPrompt = MiniBoxAgentSkillInstaller.remoteTailscalePrompt(baseURL: "http://100.65.101.108:4789/", english: true)
        #expect(ptPrompt.contains("https://tiagos-mac.tail39447a.ts.net/mcp"))
        #expect(ptPrompt.contains("https://tiagos-mac.tail39447a.ts.net/api/responses/stream"))
        #expect(ptPrompt.contains("MINIBOX_TOKEN"))
        #expect(ptPrompt.contains("decision_sheet"))

        #expect(enPrompt.contains("http://100.65.101.108:4789/mcp"))
        #expect(enPrompt.contains("http://100.65.101.108:4789/api/responses/stream"))
        #expect(enPrompt.contains("MINIBOX_TOKEN"))
        #expect(enPrompt.contains("decision_sheet"))
    }

    // MARK: - 5. End-to-End TickerMCPHandler Over Tailscale

    @Test("TickerMCPHandler returns real Tailscale baseURL in instructions/capabilities and rewrites peer localhost links")
    @MainActor
    func handlerTailscaleInstructionsCapabilitiesAndLinkRewrite() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("minibox-ts-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let suiteName = "minibox.ts.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let store = TickerStore(
            storageURL: dir.appendingPathComponent("board.json"),
            feedsStorageURL: dir.appendingPathComponent("feeds.json")
        )
        let config = TickerConfigStore(defaults: defaults)
        let broker = TickerResponseBroker()
        let principalStore = TickerPrincipalStore(
            defaults: defaults,
            secretStore: TickerInMemoryPrincipalSecretStore(),
            responseBroker: broker
        )
        let m5Principal = principalStore.createPrincipal(name: "M5 Max Agent", scope: .tickerOnly)
        let handler = TickerMCPHandler(
            store: store,
            config: config,
            broker: broker,
            templateStore: TickerTemplateStore(storageURL: dir.appendingPathComponent("templates.json")),
            principalStore: principalStore
        )

        // 1. GET /api/v1/instructions with Tailscale Serve Host header returns real https://*.ts.net endpoints
        let instrResp = handler.handle(TickerHTTPRequest(
            method: "GET",
            path: "/api/v1/instructions",
            headers: [
                "Host": "tiagos-mac.tail39447a.ts.net",
                "X-Forwarded-Proto": "https",
                "Authorization": "Bearer \(m5Principal.rawToken)"
            ],
            isLoopback: true,
            remotePeerIP: "127.0.0.1"
        ))
        #expect(instrResp.statusCode == 200)
        let instrJSON = try #require(try JSONSerialization.jsonObject(with: instrResp.body) as? [String: Any])
        let endpoints = try #require(instrJSON["endpoints"] as? [String: String])
        #expect(endpoints["mcp"] == "https://tiagos-mac.tail39447a.ts.net/mcp")
        #expect(endpoints["interactions"] == "https://tiagos-mac.tail39447a.ts.net/api/interactions")
        #expect(endpoints["responses_stream"] == "https://tiagos-mac.tail39447a.ts.net/api/responses/stream")
        let skillMD = try #require(instrJSON["skill_markdown"] as? String)
        #expect(skillMD.contains("https://tiagos-mac.tail39447a.ts.net/api/interactions"))
        #expect(!skillMD.contains("http://127.0.0.1:"))

        // 2. GET /api/v1/capabilities with direct Tailscale CGNAT Host header returns real http://100.x.y.z:4789 endpoints
        let capResp = handler.handle(TickerHTTPRequest(
            method: "GET",
            path: "/api/v1/capabilities",
            headers: [
                "Host": "100.64.0.10:4789",
                "Authorization": "Bearer \(m5Principal.rawToken)"
            ],
            isLoopback: false,
            remotePeerIP: "100.65.101.108"
        ))
        #expect(capResp.statusCode == 200)
        let capJSON = try #require(try JSONSerialization.jsonObject(with: capResp.body) as? [String: Any])
        let capEndpoints = try #require(capJSON["endpoints"] as? [String: String])
        #expect(capEndpoints["mcp"] == "http://100.64.0.10:4789/mcp")
        #expect(capEndpoints["capabilities"] == "http://100.64.0.10:4789/api/v1/capabilities")
        #expect(capEndpoints["interactions"] == "http://100.64.0.10:4789/api/interactions")

        // 3. POST /api/interactions from M5 Max (100.65.101.108) rewrites localhost URLs in url, details, and full_content
        let interactionPayload: [String: Any] = [
            "text": "Revisar protótipo do M5 Max",
            "template": "approval",
            "url": "http://127.0.0.1:8794/preview",
            "details": "Servidor local rodando em http://localhost:8794/preview.",
            "full_content": "Build verde no M5 Max. Preview ao vivo: [Abrir](http://127.0.0.1:8794/preview?mode=dark) — rollback trivial via git revert.",
            "actions": [
                ["id": "approve", "label": "Aprovar", "style": "primary"],
                ["id": "reject", "label": "Rejeitar", "style": "destructive"]
            ]
        ]
        let interactionData = try JSONSerialization.data(withJSONObject: interactionPayload)
        let postInteractionResp = handler.handle(TickerHTTPRequest(
            method: "POST",
            path: "/api/interactions",
            headers: [
                "Host": "100.64.0.10:4789",
                "Authorization": "Bearer \(m5Principal.rawToken)"
            ],
            body: interactionData,
            isLoopback: false,
            remotePeerIP: "100.65.101.108"
        ))
        #expect(postInteractionResp.statusCode == 201)
        let postInteractionJSON = try #require(try JSONSerialization.jsonObject(with: postInteractionResp.body) as? [String: Any])
        #expect(postInteractionJSON["rewritten_remote_localhost_urls"] as? Int == 3)
        let interactionID = try #require(postInteractionJSON["interaction_id"] as? String)
        let storedInteractionItem = try #require(store.item(interactionID: interactionID))
        #expect(storedInteractionItem.urlString == "http://100.65.101.108:8794/preview")
        #expect(storedInteractionItem.details == "Servidor local rodando em http://100.65.101.108:8794/preview.")
        #expect(storedInteractionItem.fullContent?.contains("http://100.65.101.108:8794/preview?mode=dark") == true)

        // 4. POST /api/items from M5 Max also rewrites localhost links & reports count
        let itemPayload: [String: Any] = [
            "text": "Preview pronto no M5",
            "url": "http://localhost:5173/app",
            "full_content": "Acesse http://127.0.0.1:5173/app para testar o fluxo completo."
        ]
        let itemData = try JSONSerialization.data(withJSONObject: itemPayload)
        let postItemResp = handler.handle(TickerHTTPRequest(
            method: "POST",
            path: "/api/items",
            headers: [
                "Host": "100.64.0.10:4789",
                "Authorization": "Bearer \(m5Principal.rawToken)"
            ],
            body: itemData,
            isLoopback: false,
            remotePeerIP: "100.65.101.108"
        ))
        #expect(postItemResp.statusCode == 201)
        let postItemJSON = try #require(try JSONSerialization.jsonObject(with: postItemResp.body) as? [String: Any])
        #expect(postItemJSON["rewritten_remote_localhost_urls"] as? Int == 2)
        let postedItemDict = try #require(postItemJSON["item"] as? [String: Any])
        #expect(postedItemDict["url"] as? String == "http://100.65.101.108:5173/app")
        #expect((postedItemDict["full_content"] as? String)?.contains("http://100.65.101.108:5173/app") == true)

        // 5. Local loopback POST /api/items does NOT rewrite localhost URLs
        let localResp = handler.handle(TickerHTTPRequest(
            method: "POST",
            path: "/api/items",
            headers: ["Host": "127.0.0.1:4789"],
            body: itemData,
            isLoopback: true,
            remotePeerIP: "127.0.0.1"
        ))
        #expect(localResp.statusCode == 201)
        let localJSON = try #require(try JSONSerialization.jsonObject(with: localResp.body) as? [String: Any])
        #expect(localJSON["rewritten_remote_localhost_urls"] == nil)
        let localItemDict = try #require(localJSON["item"] as? [String: Any])
        #expect(localItemDict["url"] as? String == "http://localhost:5173/app")

        // 6. Remote endpoint IPv4 extraction handles raw IPv4 endpoints cleanly
        let endpoint = NWEndpoint.hostPort(host: .ipv4(IPv4Address("100.65.101.108")!), port: 54321)
        #expect(TickerMCPServer.remotePeerIPAddress(from: endpoint) == "100.65.101.108")
    }
}
