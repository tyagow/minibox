import XCTest
@testable import MiniBoxMobile

/// Connection state transitions of `MobileRadarStore` against the in-process `StubHub`.
///
/// Tests named `…_vermelhoEsperado` lock behavior the app does not have yet. They fail on 809e2b2 because
/// of a real defect (see /tmp/w10x/achados.md) and must turn green when the fix lands.
@MainActor
final class MobileConnectionStateTests: XCTestCase {
    private let keychain = MobileKeychain()
    private let hub = StubHub.shared

    override func setUp() async throws {
        StubHub.install()
        hub.reset()
        try? keychain.deleteAll()
        await (try? MobileProtectedStore())?.wipe()
    }

    override func tearDown() async throws {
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

    // MARK: Green: the happy path and the real Mac JSON shape

    func testHealthyHubGoesLiveAndAppliesTheMacSnapshot() async throws {
        hub.serveHealthyBoard()
        let store = try pairedStore()
        await store.activate()
        let live = await eventually(5) { store.connection == .live && store.board.active.count == 2 }
        XCTAssertTrue(live, "Expected .live with 2 cards, got \(store.connection) with \(store.board.active.count)")
        XCTAssertEqual(store.pendingDecisionCount(), 1)
        XCTAssertTrue(store.writesEnabled, "A fresh snapshot after activation must enable writes")
    }

    func testUnauthorizedCapabilitiesUnpairs() async throws {
        hub.on("/api/v1/capabilities", .json(401, ["error": "unauthorized"]))
        let store = try pairedStore()
        await store.activate()
        let unpaired = await eventually(3) { store.connection == .unpaired }
        XCTAssertTrue(unpaired, "401 must end in the pairing screen, got \(store.connection)")
    }

    // MARK: Red today: paths that show "Offline" while the Mac answers

    /// At launch the store sets `.offline` before any request was made, so the pill says
    /// "Offline · sem leitura" for the whole first connect, even when the Mac is fine.
    func testPairedStoreDoesNotStartAsOffline_vermelhoEsperado() throws {
        let store = try pairedStore()
        XCTAssertNotEqual(store.connection, .offline,
                          "Before the first request the state must be connecting/reconnecting, not offline")
    }

    /// One failed `GET /api/v1/capabilities` (Tailscale VPN still waking up, Wi-Fi → 5G hand-off) leaves the
    /// store `.offline` with no retry until the app goes to the background and back.
    func testFailedFirstConnectRetriesByItself_vermelhoEsperado() async throws {
        hub.on("/api/v1/capabilities", .transportError(.notConnectedToInternet), .json(200, StubHub.capabilities))
        hub.on("/api/items", .json(200, StubHub.board([])))
        hub.on("/api/events/stream", .eventStream(status: 200, frames: [": heartbeat\n\n"]))
        let store = try pairedStore()
        await store.activate()
        let recovered = await eventually(10) { store.connection == .live }
        XCTAssertTrue(recovered,
                      "The Mac answers on the 2nd try but the store stayed \(store.connection); capabilities hits: \(hub.hitCount("/api/v1/capabilities"))")
    }

    /// A snapshot the phone cannot decode (wire drift, the Mac's HTML help page, a proxy error page) flips a
    /// live connection to `.offline` although the stream to the same Mac is open.
    func testUndecodableSnapshotKeepsLiveStateAndExplains_vermelhoEsperado() async throws {
        hub.on("/api/v1/capabilities", .json(200, StubHub.capabilities))
        hub.on("/api/items", .raw(200, "text/html", Data("<!DOCTYPE html><html></html>".utf8)))
        hub.on("/api/events/stream", .eventStream(status: 200, frames: [": heartbeat\n\n"]))
        let store = try pairedStore()
        await store.activate()
        _ = await eventually(3) { store.banner != nil }
        XCTAssertNotNil(store.banner, "A decoding failure must be explained")
        XCTAssertNotEqual(store.connection, .offline,
                          "The stream is open, so the Mac is reachable: a decode error is not 'Offline'")
    }

    /// A stream refused with 403 stops for good, and a later activation (Control Center, Face ID sheet,
    /// notification banner: scene goes inactive → active without background) never restarts it.
    func testReactivationRestartsAStoppedStream_vermelhoEsperado() async throws {
        hub.on("/api/v1/capabilities", .json(200, StubHub.capabilities))
        hub.on("/api/items", .json(200, StubHub.board([])))
        hub.on("/api/events/stream", .json(403, ["error": "forbidden"]),
               .eventStream(status: 200, frames: [": heartbeat\n\n"]))
        let store = try pairedStore()
        let scene = UUID()
        await store.sceneBecameActive(scene)
        _ = await eventually(2) { self.hub.hitCount("/api/events/stream") >= 1 }
        await store.sceneBecameActive(scene)
        let live = await eventually(5) { store.connection == .live }
        XCTAssertTrue(live, "Stream hits: \(hub.hitCount("/api/events/stream")), state \(store.connection)")
    }

    /// "Atualizar" on the empty/offline screen and pull-to-refresh call `requestRefresh()`, which only fetches
    /// `/api/items`. It never retries capabilities or the stream, so the pill keeps saying "Offline" even when
    /// the refresh succeeds.
    func testManualRefreshReconnects_vermelhoEsperado() async throws {
        hub.on("/api/v1/capabilities", .transportError(.timedOut), .json(200, StubHub.capabilities))
        hub.on("/api/items", .json(200, StubHub.board([StubHub.item(text: "Oi", details: nil, pending: false)])))
        hub.on("/api/events/stream", .eventStream(status: 200, frames: [": heartbeat\n\n"]))
        let store = try pairedStore()
        await store.activate()
        XCTAssertEqual(store.connection, .offline)
        store.requestRefresh()
        let live = await eventually(5) { store.connection == .live }
        XCTAssertTrue(live, "After a successful manual refresh: \(store.connection), board \(store.board.active.count) cards")
    }

    /// The board is fetched only after the SSE stream connects (`.connected` → `.invalidated`). When the
    /// stream alone fails (a proxy that drops long requests answers 502) but `/api/items` works, the phone
    /// never loads the board and keeps showing the cache with "Reconectando".
    func testBoardLoadsEvenWhenOnlyTheStreamFails_vermelhoEsperado() async throws {
        hub.on("/api/v1/capabilities", .json(200, StubHub.capabilities))
        hub.on("/api/items", .json(200, StubHub.board([StubHub.item(text: "Oi", details: nil, pending: false)])))
        hub.on("/api/events/stream", .json(502, ["error": "bad gateway"]))
        let store = try pairedStore()
        await store.activate()
        let applied = await eventually(6) { store.board.active.count == 1 }
        XCTAssertTrue(applied, "/api/items hits: \(hub.hitCount("/api/items")), state \(store.connection)")
    }

    /// Behavioral twin of `testEventStreamSessionIsNotCutEverySixtySeconds_vermelhoEsperado`: a healthy
    /// stream that keeps sending heartbeats is still cut by URLSession at 60 s. Slow test (70 s).
    func testHealthyStreamStaysLiveForSeventySeconds_vermelhoEsperado() async throws {
        hub.serveHealthyBoard()
        let store = try pairedStore()
        await store.activate()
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

    /// The SSE stream runs on the client's single session (`MobileEventStream` → `client.bytes(for:)`), built by
    /// `MobileSessionFactory.ephemeral(resourceTimeout: 60)`. URLSession ends any task after the resource
    /// timeout, so the healthy stream is cut every 60 s and the pill blinks "Reconectando".
    func testEventStreamSessionIsNotCutEverySixtySeconds_vermelhoEsperado() throws {
        let client = MobileHubClient(origin: StubHub.origin, bearer: "x")
        let session = Mirror(reflecting: client).children.first { $0.label == "session" }?.value as? URLSession
        let resource = try XCTUnwrap(session).configuration.timeoutIntervalForResource
        XCTAssertGreaterThanOrEqual(resource, 24 * 3600,
                                    "The session that carries the SSE stream ends every \(Int(resource)) s")
    }
}
