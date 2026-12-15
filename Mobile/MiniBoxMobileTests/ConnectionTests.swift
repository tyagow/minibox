import Foundation
import Testing
import os
@testable import MiniBoxMobile

@Test func streamOutlivesOrdinaryRequests() async throws {
    let stream = MobileSessionFactory.eventStream()
    let api = MobileSessionFactory.ephemeral()
    defer { stream.invalidateAndCancel(); api.invalidateAndCancel() }
    #expect(stream.configuration.timeoutIntervalForResource >= 86400)
    #expect(stream.configuration.timeoutIntervalForRequest >= MobileEventStream.heartbeatTimeout)
    #expect(api.configuration.timeoutIntervalForResource == 60)
    #expect(api.configuration.timeoutIntervalForRequest == 15)
    #expect(stream.configuration.httpCookieStorage == nil)
    #expect(stream.configuration.urlCredentialStorage == nil)
    let origin = try MobileOriginPolicy.canonicalOrigin("https://mac.example.ts.net:8443", requireTailnet: true)
    let client = MobileHubClient(origin: origin, bearer: "fixture")
    let request = try await client.eventStreamRequest(lastEventID: "cursor")
    #expect(request.url?.absoluteString == "https://mac.example.ts.net:8443/api/events/stream")
    #expect(request.value(forHTTPHeaderField: "Origin") == nil)
    #expect(request.value(forHTTPHeaderField: "Last-Event-ID") == "cursor")
    #expect(request.timeoutInterval >= 30)
    #expect(!MobileOriginPolicy.sameOrigin(URL(string: "https://mac.example.ts.net"), as: origin))
    await client.invalidate()
}

@Test func offlineHintsDoNotExposeUnderlyingErrors() {
    #expect(MobileHubError.connectionError(URLError(.cannotFindHost)) == .networkUnavailable)
    #expect(MobileHubError.connectionError(URLError(.appTransportSecurityRequiresSecureConnection)) == .originMismatch)
    #expect(MobileHubError.connectionError(URLError(.timedOut)).connectionHint.contains("Mac"))
    #expect(MobileHubError.connectionError(CocoaError(.fileReadUnknown)).connectionHint.contains("MiniBox"))
    #expect(!MobileHubError.decoding("private").connectionHint.contains("private"))
    #expect(MobileHubError.from(status: 401, body: Data()) == .unauthorized)
    #expect(MobileHubError.from(status: 403, body: Data()) == .forbidden)
    #expect(MobileConnectionState.reconnecting(attempt: 1).label == "Reconectando…")
    #expect(MobileConnectionState.offline(.forbidden).label == "Sem conexão com o Mac")
    #expect(MobileConnectionState.live.label == "Ao vivo")
    #expect(MobileStatusLine.text(pendingDecisions: 1, activeAgents: nil) == "1 decisão")
}

// All requests, including the open stream, terminate here. No socket or device credentials.
private final class HubStub: URLProtocol, @unchecked Sendable {
    enum Mode { case good, incompatible, forbidden, badSnapshot, noNetwork, disconnected }
    static let mode = OSAllocatedUnfairLock(initialState: Mode.good)
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}
    override func startLoading() {
        let mode = Self.mode.withLock { $0 }
        let url = request.url!
        let stream = url.path == "/api/events/stream"
        if mode == .noNetwork {
            client?.urlProtocol(self, didFailWithError: URLError(.notConnectedToInternet))
            return
        }
        let status = stream && mode == .forbidden ? 403 : 200
        let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: nil,
            headerFields: ["Content-Type": stream ? "text/event-stream" : "application/json"])!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        let payload: String
        switch url.path {
        case "/api/v1/capabilities":
            payload = mode == .incompatible ? #"{"mobile_version":2}"# : #"{"mobile_version":1,"protocol_generation":4}"#
        case "/api/items":
            payload = mode == .badSnapshot ? "{}" :
                #"{"cursor":"test.1","server_time":"2026-12-14T12:00:00Z","active":[],"archived":[]}"#
        default: payload = ": heartbeat\n\n"
        }
        client?.urlProtocol(self, didLoad: Data(payload.utf8))
        if !stream || status != 200 || mode == .disconnected { client?.urlProtocolDidFinishLoading(self) }
    }
}

@Suite(.serialized) @MainActor
struct ConnectionTests {
    private let scene = UUID()
    private let store: MobileRadarStore

    init() {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [HubStub.self]
        store = MobileRadarStore(testClient: MobileHubClient(testSession: URLSession(configuration: config)))
    }

    private func wait(for state: MobileConnectionState) async throws {
        for _ in 0..<200 {
            if store.connection == state { return }
            try await Task.sleep(for: .milliseconds(20))
        }
        #expect(store.connection == state)
    }

    @Test func disappearanceOfPairingViewDoesNotCancelActivation() async throws {
        defer { store.sceneLeftForeground(scene) }
        HubStub.mode.withLock { $0 = .good }
        #expect(store.connection == .reconnecting(attempt: 0))
        let pairing = Task { store.sceneBecameActive(scene) }
        pairing.cancel()
        await pairing.value
        try await wait(for: .live)
        #expect(store.writesEnabled)
        store.sceneLeftForeground(scene)
        #expect(!store.writesEnabled)
        store.sceneBecameActive(scene)
        try await wait(for: .live)
    }

    @Test func snapshotFailurePreservesBoardAndRecoveryRestoresLive() async throws {
        defer { store.sceneLeftForeground(scene) }
        HubStub.mode.withLock { $0 = .good }
        store.sceneBecameActive(scene)
        try await wait(for: .live)
        HubStub.mode.withLock { $0 = .badSnapshot }
        store.requestRefresh()
        for _ in 0..<100 {
            if store.banner != nil { break }
            try await Task.sleep(for: .milliseconds(20))
        }
        #expect(store.connection == .live)
        #expect(!store.writesEnabled && store.board.cursor == "test.1")
        #expect(store.banner == MobileHubError.decoding("").connectionHint)
        HubStub.mode.withLock { $0 = .good }
        store.requestRefresh()
        for _ in 0..<100 {
            if store.writesEnabled { break }
            try await Task.sleep(for: .milliseconds(20))
        }
        #expect(store.connection == .live && store.writesEnabled && store.banner == nil)
    }

    @Test func closedStreamRetriesBeforeAllowingWrites() async throws {
        defer { store.sceneLeftForeground(scene) }
        HubStub.mode.withLock { $0 = .disconnected }
        store.sceneBecameActive(scene)
        try await wait(for: .reconnecting(attempt: 1))
        #expect(!store.writesEnabled)
        HubStub.mode.withLock { $0 = .good }
        try await wait(for: .live)
        #expect(store.writesEnabled)
    }

    @Test func capabilitiesRetryAndStreamDenial() async throws {
        defer { store.sceneLeftForeground(scene) }
        HubStub.mode.withLock { $0 = .noNetwork }
        store.sceneBecameActive(scene)
        try await wait(for: .offline(.networkUnavailable))
        HubStub.mode.withLock { $0 = .incompatible }
        store.networkBecameAvailable()
        try await wait(for: .offline(.versionMismatch))
        HubStub.mode.withLock { $0 = .forbidden }
        store.activate()
        try await wait(for: .offline(.forbidden))
        #expect(!store.writesEnabled && store.banner == nil)
        HubStub.mode.withLock { $0 = .good }
        store.activate()
        try await wait(for: .live)
    }
}
