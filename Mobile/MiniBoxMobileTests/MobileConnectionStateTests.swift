import XCTest
@testable import MiniBoxMobile

/// Connection state transitions of `MobileRadarStore` against the in-process `StubHub`.
@MainActor
final class MobileConnectionStateTests: XCTestCase {
    private let keychain = MobileKeychain()
    private let hub = StubHub.shared
    private let scene = UUID()
    private var activeStore: MobileRadarStore?

    override func setUp() async throws {
        StubHub.install()
        hub.reset()
        try? keychain.deleteAll()
        await (try? MobileProtectedStore())?.wipe()
    }

    override func tearDown() async throws {
        activeStore?.sceneLeftForeground(scene)
        activeStore = nil
        hub.reset()
        try? keychain.deleteAll()
        await (try? MobileProtectedStore())?.wipe()
    }

    private func pairedStore() throws -> MobileRadarStore {
        let pairing = MobileHubPairing(origin: StubHub.origin, hubID: "hub-test", hubName: "Mac de teste",
                                       deviceID: "device-test", pairedAt: .now, expiresAt: nil,
                                       grantedScopes: MobileScope.allCases.map(\.rawValue))
        try keychain.savePairing(pairing, bearer: "stub-bearer")
        let store = MobileRadarStore()
        activeStore = store
        XCTAssertTrue(store.isPaired, "Keychain seed failed: the store did not load the pairing")
        return store
    }

    /// Polls the main actor until `condition` holds or `seconds` pass.
    private func eventually(_ seconds: Double, _ condition: () -> Bool) async -> Bool {
        let deadline = Date().addingTimeInterval(seconds)
        while Date() < deadline {
            if condition() { return true }
            try? await Task.sleep(for: .milliseconds(100))
        }
        return condition()
    }

    // MARK: Board and authorization

    func testHealthyHubGoesLiveAndAppliesTheMacSnapshot() async throws {
        hub.serveHealthyBoard()
        let store = try pairedStore()
        store.sceneBecameActive(scene)
        let live = await eventually(5) { store.connection == .live && store.board.active.count == 2 }
        XCTAssertTrue(live, "Expected .live with 2 cards, got \(store.connection) with \(store.board.active.count)")
        XCTAssertEqual(store.pendingDecisionCount(), 1)
        XCTAssertTrue(store.writesEnabled, "A fresh snapshot after activation must enable writes")
    }

    func testUnauthorizedCapabilitiesUnpairs() async throws {
        hub.on("/api/v1/capabilities", .json(401, ["error": "unauthorized"]))
        let store = try pairedStore()
        store.sceneBecameActive(scene)
        let unpaired = await eventually(3) { store.connection == .unpaired }
        XCTAssertTrue(unpaired, "401 must end in the pairing screen, got \(store.connection)")
    }

    // MARK: Recovery and freshness

    func testPairedStoreDoesNotStartAsOffline() throws {
        let store = try pairedStore()
        XCTAssertEqual(store.connection, .reconnecting(attempt: 0),
                       "Before the first request the state must be connecting/reconnecting, not offline")
    }

    func testFailedFirstConnectRetriesByItself() async throws {
        hub.on("/api/v1/capabilities", .transportError(.notConnectedToInternet), .json(200, StubHub.capabilities))
        hub.on("/api/items", .json(200, StubHub.board([])))
        hub.on("/api/events/stream", .eventStream(status: 200, frames: [": heartbeat\n\n"]))
        let store = try pairedStore()
        store.sceneBecameActive(scene)
        let recovered = await eventually(10) { store.connection == .live }
        XCTAssertTrue(recovered,
                      "The Mac answers on the 2nd try but the store stayed \(store.connection); capabilities hits: \(hub.hitCount("/api/v1/capabilities"))")
    }

    func testUndecodableSnapshotKeepsLiveStateAndExplains() async throws {
        hub.on("/api/v1/capabilities", .json(200, StubHub.capabilities))
        hub.on("/api/items", .raw(200, "text/html", Data("<!DOCTYPE html><html></html>".utf8)))
        hub.on("/api/events/stream", .eventStream(status: 200, frames: [": heartbeat\n\n"]))
        let store = try pairedStore()
        store.sceneBecameActive(scene)
        _ = await eventually(3) { store.banner != nil && store.connection == .live }
        XCTAssertNotNil(store.banner, "A decoding failure must be explained")
        XCTAssertFalse(store.writesEnabled)
        XCTAssertEqual(store.connection, .live,
                       "The stream is open, so the Mac is reachable: a decode error is not 'Offline'")
    }

    func testReactivationRestartsAStoppedStream() async throws {
        hub.on("/api/v1/capabilities", .json(200, StubHub.capabilities))
        hub.on("/api/items", .json(200, StubHub.board([])))
        hub.on("/api/events/stream", .json(403, ["error": "forbidden"]),
               .eventStream(status: 200, frames: [": heartbeat\n\n"]))
        let store = try pairedStore()
        store.sceneBecameActive(scene)
        _ = await eventually(2) { self.hub.hitCount("/api/events/stream") >= 1 }
        store.sceneBecameActive(scene)
        let live = await eventually(5) { store.connection == .live }
        XCTAssertTrue(live, "Stream hits: \(hub.hitCount("/api/events/stream")), state \(store.connection)")
    }

    func testManualRefreshReconnects() async throws {
        hub.on("/api/v1/capabilities", .transportError(.timedOut), .json(200, StubHub.capabilities))
        hub.on("/api/items", .json(200, StubHub.board([StubHub.item(text: "Oi", details: nil, pending: false)])))
        hub.on("/api/events/stream", .eventStream(status: 200, frames: [": heartbeat\n\n"]))
        let store = try pairedStore()
        store.sceneBecameActive(scene)
        let failed = await eventually(3) { store.connection == .offline(.transport("connection")) }
        XCTAssertTrue(failed, "Expected a timeout before retrying, got \(store.connection)")
        store.requestRefresh()
        let live = await eventually(5) { store.connection == .live }
        XCTAssertTrue(live, "After a successful manual refresh: \(store.connection), board \(store.board.active.count) cards")
    }

    func testBoardLoadsEvenWhenOnlyTheStreamFails() async throws {
        hub.on("/api/v1/capabilities", .json(200, StubHub.capabilities))
        hub.on("/api/items", .json(200, StubHub.board([StubHub.item(text: "Oi", details: nil, pending: false)])))
        hub.on("/api/events/stream", .json(502, ["error": "bad gateway"]))
        let store = try pairedStore()
        store.sceneBecameActive(scene)
        let applied = await eventually(6) { store.board.active.count == 1 }
        XCTAssertTrue(applied, "/api/items hits: \(hub.hitCount("/api/items")), state \(store.connection)")
        let retried = await eventually(6) { self.hub.hitCount("/api/items") >= 2 }
        XCTAssertTrue(retried, "Recheck the board if the stream remains unavailable")
        XCTAssertFalse(store.writesEnabled)
        if case .offline = store.connection { XCTFail("The board is reachable") }
    }

    func testHealthyStreamStaysLiveForSeventySeconds() async throws {
        hub.serveHealthyBoard()
        let store = try pairedStore()
        store.sceneBecameActive(scene)
        let live = await eventually(5) { store.connection == .live }
        XCTAssertTrue(live)
        var states: [String] = []
        let deadline = Date().addingTimeInterval(70)
        while Date() < deadline {
            if store.connection != .live { states.append("\(Int(70 - deadline.timeIntervalSinceNow))s: \(store.connection)") }
            try await Task.sleep(for: .milliseconds(250))
        }
        XCTAssertEqual(hub.hitCount("/api/events/stream"), 1, "Stream was reopened; non-live samples: \(states.prefix(5))")
        XCTAssertTrue(states.isEmpty, "Left .live: \(states.prefix(5))")
    }
}

/// Pure transport policy checks, no store.
final class MobileTransportPolicyTests: XCTestCase {
    func testBackoffDoublesAndCapsAtSixtySeconds() {
        var backoff = MobileReconnectBackoff()
        XCTAssertEqual(backoff.nextDelay(unit: 1), 1)
        XCTAssertEqual(backoff.nextDelay(unit: 1), 2)
        XCTAssertEqual(backoff.nextDelay(unit: 1), 4)
        for _ in 0..<10 { _ = backoff.nextDelay(unit: 1) }
        XCTAssertEqual(backoff.nextDelay(unit: 1), 60)
        backoff.streamWasHealthy(for: 31)
        XCTAssertEqual(backoff.attempt, 0)
    }

    func testStatusMapping() {
        XCTAssertNil(MobileHubError.from(status: 200, body: Data()))
        XCTAssertEqual(MobileHubError.from(status: 401, body: Data()), .unauthorized)
        XCTAssertEqual(MobileHubError.from(status: 403, body: Data()), .forbidden)
        XCTAssertEqual(MobileHubError.from(status: 412, body: Data()), .conflict)
        XCTAssertEqual(MobileHubError.from(status: 502, body: Data()), .server(502))
    }

    func testEventStreamSessionIsNotCutEverySixtySeconds() throws {
        let client = MobileHubClient(origin: StubHub.origin, bearer: "x")
        let session = Mirror(reflecting: client).children.first { $0.label == "streamSession" }?.value as? URLSession
        let resource = try XCTUnwrap(session).configuration.timeoutIntervalForResource
        XCTAssertGreaterThanOrEqual(resource, 24 * 3600,
                                    "The session that carries the SSE stream ends every \(Int(resource)) s")
    }
}
