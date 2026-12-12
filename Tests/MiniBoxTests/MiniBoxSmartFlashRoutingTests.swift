import Foundation
import Network
import os
@testable import MiniBoxCore
@testable import PrismTool
import Testing
@testable import TickerTool

/// Loopback OpenAI-compatible server that records every request it receives.
private final class MockInferenceServer: @unchecked Sendable {
    struct Request: @unchecked Sendable {
        let path: String
        let headers: String
        let body: [String: Any]
    }

    private let listener: NWListener
    private let status: Int
    private let model: String
    private let answer: String
    private let recorded = OSAllocatedUnfairLock(initialState: [Request]())

    var baseURL: String { "http://127.0.0.1:\(listener.port!.rawValue)/v1" }
    var requests: [Request] { recorded.withLock { $0 } }
    var chats: [Request] { requests.filter { $0.path.hasSuffix("/chat/completions") } }

    init(status: Int = 200, model: String = "Qwen4-35B", answer: String = "ok") async throws {
        self.status = status
        self.model = model
        self.answer = answer
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
        listener = try NWListener(using: parameters)
        listener.newConnectionHandler = { [weak self] connection in
            connection.start(queue: .global())
            self?.receive(connection, buffer: Data())
        }
        let (states, continuation) = AsyncStream<NWListener.State>.makeStream()
        listener.stateUpdateHandler = { continuation.yield($0) }
        listener.start(queue: .global())
        for await state in states {
            if case .ready = state { return }
            if case .failed(let error) = state { throw error }
        }
    }

    deinit { listener.cancel() }

    private func receive(_ connection: NWConnection, buffer: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 1 << 20) { [weak self] data, _, done, error in
            guard let self else { return connection.cancel() }
            let buffer = buffer + (data ?? Data())
            if let request = Self.parse(buffer) {
                self.recorded.withLock { $0.append(request) }
                connection.send(content: self.response(to: request), completion: .contentProcessed { _ in connection.cancel() })
            } else if done || error != nil {
                connection.cancel()
            } else {
                self.receive(connection, buffer: buffer)
            }
        }
    }

    private static func parse(_ data: Data) -> Request? {
        guard let split = data.range(of: Data("\r\n\r\n".utf8)) else { return nil }
        let head = String(decoding: data[..<split.lowerBound], as: UTF8.self)
        let length = head.lowercased().components(separatedBy: "\r\n")
            .first { $0.hasPrefix("content-length:") }
            .flatMap { Int($0.dropFirst(15).trimmingCharacters(in: .whitespaces)) } ?? 0
        let body = data[split.upperBound...]
        guard body.count >= length else { return nil }
        let path = head.split(separator: " ").dropFirst().first.map(String.init) ?? ""
        return Request(path: path, headers: head,
                       body: (try? JSONSerialization.jsonObject(with: Data(body)) as? [String: Any]) ?? [:])
    }

    private func response(to request: Request) -> Data {
        func json(_ object: Any) -> String {
            String(decoding: (try? JSONSerialization.data(withJSONObject: object)) ?? Data(), as: UTF8.self)
        }
        let body = request.path.hasSuffix("/models")
            ? json(["data": [["id": model]]])
            : "data: \(json(["choices": [["delta": ["content": answer]]]]))\n\ndata: [DONE]\n\n"
        return Data("HTTP/1.1 \(status) Mock\r\nContent-Length: \(body.utf8.count)\r\nConnection: close\r\n\r\n\(body)".utf8)
    }
}

@Suite("MiniBox M5 Flash Smart Routing")
struct MiniBoxSmartFlashRoutingTests {
    /// Port 1 is reserved and has no listener, so the kernel refuses the connection immediately.
    private static let refusedURL = "http://127.0.0.1:1/v1"
    private static let flashModel = "Qwen3.8-Flash-Next-125B"
    private static let reading = #"{"veredito":"saber","frase":"Deploy pronto","motivo":"resultado"}"#

    private func flash(_ url: String, effort: MiniBoxAIEffort = .high) -> MiniBoxAIProfile {
        MiniBoxAIProfile(backend: .openAICompatible, model: Self.flashModel, effort: effort, endpointURL: url, timeoutSeconds: 15)
    }

    private func splash(_ url: String) -> MiniBoxAIProfile {
        MiniBoxAIProfile(backend: .splashLocal, model: "auto", effort: .off, endpointURL: url, timeoutSeconds: 15)
    }

    private func thinkingDisabled(_ request: MockInferenceServer.Request?) -> Bool {
        (request?.body["chat_template_kwargs"] as? [String: Bool]) == ["enable_thinking": false]
            && request?.body["reasoning_effort"] == nil
    }

    private func defaults(_ routes: [String: MiniBoxAIProfile]) throws -> UserDefaults {
        let store = try #require(UserDefaults(suiteName: "flash-routing-\(UUID().uuidString)"))
        store.set(try JSONEncoder().encode(routes), forKey: MiniBoxPrivateEndpoint.prismRoutingKey)
        return store
    }

    // MARK: - Ticker

    @Test("Ticker readings reach the M5 with thinking disabled and secrets redacted")
    func readingDisablesThinking() async throws {
        let m5 = try await MockInferenceServer(answer: Self.reading)
        let m4 = try await MockInferenceServer()
        let item = TickerItem(text: "Deploy pronto", fullContent: "password=hunter2-super-secret")
        let answer = await TickerReader.answer(MiniBoxReading.instructions, await TickerReader.evidence(item).text, output: .json,
                                               route: .init(preferred: flash(m5.baseURL), local: splash(m4.baseURL)))
        #expect(MiniBoxReading.parse(answer ?? "", source: "Deploy pronto")?.sentence == "Deploy pronto")
        #expect(m5.chats.count == 1 && m4.requests.isEmpty)
        #expect(thinkingDisabled(m5.chats.first))
        #expect(m5.chats.first?.body["model"] as? String == Self.flashModel)
        let sent = "\(m5.chats.first?.body["messages"] ?? "")"
        let leaked = sent.contains("hunter2")
        #expect(sent.contains("[REDACTED]") && leaked == false)
    }

    @Test("Co-Pilot questions reach the M5 with low reasoning effort")
    func coPilotUsesLowEffort() async throws {
        let m5 = try await MockInferenceServer(answer: "Pode seguir [0].")
        let m4 = try await MockInferenceServer()
        let answer = await TickerAILayerEngine.runLocalCoPilotAnswer(
            item: TickerItem(text: "Deploy pronto"), context: "", priorTurns: [],
            route: .init(preferred: flash(m5.baseURL, effort: .xhigh), local: splash(m4.baseURL))
        )
        #expect(answer == "Pode seguir [0].")
        #expect(m5.chats.first?.body["reasoning_effort"] as? String == "low")
        #expect(m5.chats.first?.body["chat_template_kwargs"] == nil)
        #expect(m4.requests.isEmpty)
    }

    @Test("Readings and Co-Pilot answers fall back to this Mac when the M5 refuses or fails", arguments: [true, false])
    func tickerFallsBackToLocal(refused: Bool) async throws {
        let failing = try await MockInferenceServer(status: 404)
        let json = try await MockInferenceServer(answer: Self.reading)
        let chat = try await MockInferenceServer(answer: "Resposta local")
        let m5 = flash(refused ? Self.refusedURL : failing.baseURL)
        let item = TickerItem(text: "Deploy pronto")

        let reading = await TickerReader.answer("s", "u", output: .json, route: .init(preferred: m5, local: splash(json.baseURL)))
        let answer = await TickerAILayerEngine.runLocalCoPilotAnswer(
            item: item, context: "", priorTurns: [], route: .init(preferred: m5, local: splash(chat.baseURL))
        )
        #expect(reading == Self.reading)
        #expect(answer == "Resposta local")
        #expect(thinkingDisabled(json.chats.first) && json.chats.first?.body["model"] as? String == "Qwen4-35B")
        #expect(chat.chats.count == 1 && failing.chats.count == (refused ? 0 : 2))
    }

    @Test("Ticker keeps using local Splash when no private Flash server is configured")
    func tickerRouteResolution() throws {
        let remote = flash("http://100.65.101.108:8001/v1")
        let route = TickerInferenceRoute.current(defaults: try defaults(["agent": remote]))
        #expect(route.preferred?.resolvedEndpointURL == remote.endpointURL && route.preferred?.timeoutSeconds == 20)
        #expect(route.local.resolvedEndpointURL == "http://127.0.0.1:8000/v1" && route.local.backend == .splashLocal)

        var other = remote
        other.model = "Llama-Flash"
        #expect(TickerInferenceRoute.current(defaults: try defaults(["agent": other])).preferred == nil)
        #expect(TickerInferenceRoute.current(defaults: try defaults([:])).preferred == nil)
    }

    // MARK: - Core

    @Test("Private-only requests never reach the cloud candidate, even when both private servers are offline")
    func privateOnlyNeverUsesCloud() async throws {
        // Stands in for a cloud provider. The control request below proves it is reachable.
        let cloud = try await MockInferenceServer(answer: "cloud")
        let cloudProfile = MiniBoxAIProfile(backend: .ollama, model: "cloud", endpointURL: cloud.baseURL)
        func complete(allowCloud: Bool) async throws -> MiniBoxAIChatResult {
            try await MiniBoxAIRunner().complete(
                profile: flash(Self.refusedURL), systemPrompt: "s", userPrompt: "u", allowCloudFallback: allowCloud,
                explicitFallback: cloudProfile, privateFallback: splash(Self.refusedURL)
            )
        }
        await #expect(throws: MiniBoxAIRunnerError.self) { try await complete(allowCloud: false) }
        #expect(cloud.requests.isEmpty)
        #expect(try await complete(allowCloud: true).text == "cloud")

        for publicProfile in [
            MiniBoxAIProfile(backend: .anthropic, apiKey: "test"),
            MiniBoxAIProfile(backend: .openAICompatible, model: "Qwen", endpointURL: "https://api.openai.com/v1")
        ] {
            await #expect(throws: MiniBoxAIRunnerError.self) {
                try await MiniBoxAIRunner().complete(
                    profile: publicProfile, systemPrompt: "s", userPrompt: "u", allowFallback: false, allowCloudFallback: false
                )
            }
        }
    }

    @Test("A local fallback reports itself and never receives the M5 credentials")
    func fallbackMetadataAndCredentials() async throws {
        let m4 = try await MockInferenceServer(answer: "local")
        var m5 = flash(Self.refusedURL)
        m5.apiKey = "m5-only-key"
        let result = try await MiniBoxAIRunner().complete(
            profile: m5, systemPrompt: "s", userPrompt: "u", allowCloudFallback: false, privateFallback: splash(m4.baseURL)
        )
        #expect(result.text == "local" && result.usedFallback)
        #expect(result.fallbackReason == "M5 Max indisponível → usando M4 Qwen4 local")
        #expect(result.profileUsed.backend == .splashLocal)
        #expect(m4.requests.allSatisfy { !$0.headers.contains("m5-only-key") })
        #expect(MiniBoxPrivateEndpoint.localSplash(replacing: m5).apiKey.isEmpty)
    }

    @Test("Reasoning parameters follow the request, then the profile", arguments: [
        ("low", nil), ("medium", nil), ("high", nil), ("xhigh", nil), ("xhigh", false), (nil, false), (nil, nil)
    ] as [(String?, Bool?)])
    func reasoningPayload(effort: String?, thinking: Bool?) async throws {
        let m5 = try await MockInferenceServer()
        _ = try await MiniBoxAIRunner().complete(
            profile: flash(m5.baseURL, effort: .medium), systemPrompt: "s", userPrompt: "u",
            reasoningEffort: effort, enableThinking: thinking, allowFallback: false
        )
        let body = try #require(m5.chats.first?.body)
        if thinking == false {
            #expect(thinkingDisabled(m5.chats.first) && body["max_tokens"] == nil)
        } else {
            #expect(body["reasoning_effort"] as? String == effort ?? "medium")
            #expect(body["chat_template_kwargs"] == nil)
            #expect(effort == "xhigh" ? (body["max_tokens"] as? Int ?? 0) >= 4096 : body["max_tokens"] == nil)
        }
    }

    @Test("Only literal loopback, LAN and Tailscale addresses count as private")
    func privateHosts() {
        for host in ["100.65.101.108", "100.64.0.1", "100.127.255.254", "127.0.0.1", "localhost", "10.1.2.3",
                     "172.16.0.1", "172.31.255.1", "192.168.1.20", "[::1]", "[fd7a:115c:a1e0::1]"] {
            #expect(MiniBoxPrivateEndpoint.isPrivate("http://\(host):8001/v1"), "\(host)")
        }
        for url in ["https://api.openai.com/v1", "https://api.anthropic.com/v1", "http://8.8.8.8/v1", "http://100.63.0.1/v1",
                    "http://100.128.0.1/v1", "http://172.32.0.1/v1", "http://192.169.0.1/v1", "http://[2001:4860:4860::8888]/v1",
                    "http://[::ffff:8.8.8.8]/v1", "http://100.65.101.108.example.com/v1", "http://127.0.0.1@example.com/v1",
                    "http://localhost.example.com/v1", "ftp://127.0.0.1/v1", "not a url", ""] {
            #expect(!MiniBoxPrivateEndpoint.isPrivate(url), "\(url)")
        }
        #expect(MiniBoxPrivateEndpoint.isRemote(flash("http://100.65.101.108:8001/v1")))
        #expect(!MiniBoxPrivateEndpoint.isRemote(flash("http://127.0.0.1:8001/v1")))
        #expect(!MiniBoxPrivateEndpoint.isRemote(flash("https://api.openai.com/v1")))
    }

    @Test("The preferred Flash server comes from Prism routes or an explicit private override")
    func preferredFlash() throws {
        var remote = flash("http://100.65.101.108:8001/v1")
        remote.apiKey = "m5-key"
        let store = try defaults([
            "summary": flash("https://api.openai.com/v1"), "audioBrief": flash("http://127.0.0.1:9000/v1"),
            "visual": MiniBoxAIProfile(backend: .openAICompatible, model: "Qwen-small", endpointURL: "http://192.168.1.5:8000/v1"),
            "agent": remote
        ])
        #expect(MiniBoxPrivateEndpoint.preferredFlashProfile(defaults: store) == remote)
        #expect(MiniBoxPrivateEndpoint.preferredFlashProfile(endpointOverride: "http://100.65.101.108:8001/v1/", defaults: store)?.apiKey == "m5-key")
        #expect(MiniBoxPrivateEndpoint.preferredFlashProfile(endpointOverride: "http://10.0.0.9:8001/v1", defaults: store)?.apiKey == "")
        #expect(MiniBoxPrivateEndpoint.preferredFlashProfile(endpointOverride: "https://api.openai.com/v1", defaults: store) == nil)
        store.set(Data("broken".utf8), forKey: MiniBoxPrivateEndpoint.prismRoutingKey)
        #expect(MiniBoxPrivateEndpoint.preferredFlashProfile(defaults: store) == nil)
    }

    @Test("Reachability checks accept a listening private port only")
    func reachability() async throws {
        let server = try await MockInferenceServer()
        #expect(await MiniBoxPrivateEndpoint.isReachable(server.baseURL))
        #expect(await !MiniBoxPrivateEndpoint.isReachable(Self.refusedURL))
        #expect(await !MiniBoxPrivateEndpoint.isReachable("https://api.openai.com/v1"))
    }

    // MARK: - Prism

    @Test("The Flash preset sets low effort for everyday routes, xhigh for the agent, and rejects public servers")
    @MainActor
    func prismPreset() throws {
        let store = try #require(UserDefaults(suiteName: "flash-preset-\(UUID().uuidString)"))
        let config = PrismConfigStore(defaults: store)
        let original = config.routing
        #expect(!config.applyM5FlashAutoRouting(endpointURL: "https://api.openai.com/v1", modelID: Self.flashModel))
        #expect(config.routing == original)

        config.routing.agent = flash("http://100.65.101.108:8001/v1")
        config.routing.agent.apiKey = "m5-key"
        #expect(config.applyM5FlashAutoRouting(endpointURL: "http://100.65.101.108:8001/v1", modelID: Self.flashModel))
        let routing = PrismConfigStore(defaults: store).routing
        for profile in [routing.summary, routing.visual, routing.audioBrief] {
            #expect(profile.effort == .low && profile.model == Self.flashModel && profile.apiKey == "m5-key")
        }
        #expect(routing.agent.effort == .xhigh && routing.agent.backend == .openAICompatible)
        #expect(MiniBoxPrivateEndpoint.preferredFlashProfile(defaults: store)?.resolvedEndpointURL == "http://100.65.101.108:8001/v1")
    }

    private final class FailingServer: URLProtocol, @unchecked Sendable {
        override class func canInit(with request: URLRequest) -> Bool { true }
        override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
        override func stopLoading() {}
        override func startLoading() {
            let response = HTTPURLResponse(url: request.url!, statusCode: 500, httpVersion: nil, headerFields: nil)!
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocolDidFinishLoading(self)
        }
    }

    private final class ATSBlockedServer: URLProtocol, @unchecked Sendable {
        override class func canInit(with request: URLRequest) -> Bool { true }
        override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
        override func stopLoading() {}
        override func startLoading() {
            client?.urlProtocol(self, didFailWithError: URLError(.appTransportSecurityRequiresSecureConnection))
        }
    }

    @Test("An ATS block names macOS and never reports the M5 as offline")
    func prismReportsATSBlock() async throws {
        let m4 = try await MockInferenceServer(answer: "Resposta local")
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [ATSBlockedServer.self]
        func runner(local url: String) -> PrismHarnessRunner {
            let local = splash(url)
            return PrismHarnessRunner(remoteSession: URLSession(configuration: configuration), localSplash: { _ in local })
        }
        let m5 = flash("http://100.64.0.42:8001/v1")
        let result = try await runner(local: m4.baseURL).run(
            tier: .quickSummary, profile: m5, selectedText: "Teste", allowFallback: false
        )
        #expect(result.fallbackReason == "M5 Max bloqueado pelo macOS (ATS -1022) → usando M4 Qwen4 local")
        do {
            _ = try await runner(local: Self.refusedURL).run(
                tier: .quickSummary, profile: m5, selectedText: "Teste", allowFallback: false
            )
            Issue.record("Expected the request to fail")
        } catch PrismRunnerError.blockedByATS(let host) {
            #expect(host == "100.64.0.42:8001")
        }
    }

    @Test("Prism moves from an offline or failing M5 to local Splash, including when cloud fallback is blocked",
          arguments: [(true, true), (false, true), (true, false), (false, false)])
    func prismFallsBackToLocal(reachable: Bool, allowFallback: Bool) async throws {
        let m4 = try await MockInferenceServer(answer: "Resposta local")
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [FailingServer.self]
        let local = splash(m4.baseURL)
        let runner = PrismHarnessRunner(
            remoteSession: URLSession(configuration: configuration), isReachable: { _ in reachable }, localSplash: { _ in local }
        )
        let statuses = OSAllocatedUnfairLock(initialState: [String]())
        let result = try await runner.run(
            tier: .quickSummary, profile: flash("http://100.64.0.42:8001/v1"), selectedText: "Teste",
            allowFallback: allowFallback, onStatus: { status in statuses.withLock { $0.append(status) } }
        )
        #expect(result.cleanedMarkdown == "Resposta local" && result.usedFallback)
        #expect(result.fallbackReason == "M5 Max indisponível → usando M4 Qwen4 local")
        #expect(statuses.withLock { $0 }.contains("M5 Max indisponível → usando M4 Qwen4 local"))
        #expect(result.profile.backend == .splashLocal && m4.chats.count == 1)
    }

    @Test("Prism reports the M5 failure when both private servers are offline and cloud fallback is blocked")
    func prismReportsOriginalFailure() async throws {
        let local = splash(Self.refusedURL)
        let runner = PrismHarnessRunner(remoteSession: .shared, isReachable: { _ in false }, localSplash: { _ in local })
        do {
            _ = try await runner.run(tier: .quickSummary, profile: flash("http://100.64.0.42:8001/v1"),
                                     selectedText: "Teste", allowFallback: false)
            Issue.record("Expected the request to fail")
        } catch PrismRunnerError.serverUnreachable(let detail) {
            #expect(detail.contains("100.64.0.42:8001"))
        }
    }

    @Test("Prism disables thinking on request and gives xhigh enough tokens")
    func prismPayload() async throws {
        let m5 = try await MockInferenceServer()
        let runner = PrismHarnessRunner()
        _ = try await runner.runRawChat(profile: flash(m5.baseURL), systemPrompt: "s", userPrompt: "u",
                                        disableThinking: true, allowFallback: false)
        _ = try await runner.runRawChat(profile: flash(m5.baseURL, effort: .xhigh), systemPrompt: "s", userPrompt: "u", allowFallback: false)
        #expect(m5.chats.count == 2 && thinkingDisabled(m5.chats.first))
        #expect(m5.chats.last?.body["reasoning_effort"] as? String == "xhigh")
        #expect((m5.chats.last?.body["max_tokens"] as? Int ?? 0) >= 4096)
    }
}

@Suite("Model names are readable") struct MiniBoxModelNameTests {
    @Test("Packaging details are dropped; names without them stay as they are")
    func shortName() {
        #expect(MiniBoxAIProfile.shortName("org/Qwen3.8-Flash-Next-GSQ-RCO-abliterated-GGUF:IQ3_S") == "Qwen3.8 Flash Next")
        #expect(MiniBoxAIProfile.shortName("GGUF-model:Q4") == "GGUF-model:Q4")
        #expect(MiniBoxAIProfile.shortName("claude-opus-5-5") == "claude-opus-5-5")
    }
}
