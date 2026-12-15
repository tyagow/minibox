import XCTest
@testable import MiniBoxMobile

/// Archive with "Arquivado · Desfazer" against the in-process `StubHub`. Invented content only.
@MainActor
final class MobileArchiveUndoTests: XCTestCase {
    private let keychain = MobileKeychain()
    private let hub = StubHub.shared
    private let scene = UUID()
    private var activeStore: MobileRadarStore?
    private let updateID = UUID()
    private let decisionID = UUID()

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

    private var archivePath: String { "/api/items/\(updateID.uuidString)/archive" }

    private func liveStore(window: TimeInterval = 5, extra: [[String: Any]] = []) async throws -> MobileRadarStore {
        hub.on("/api/v1/capabilities", .json(200, StubHub.capabilities))
        hub.on("/api/items", .json(200, StubHub.board([
            StubHub.item(id: decisionID, text: "Publicar a versão 2.4 agora?", details: "Os testes passaram.", pending: true),
            StubHub.item(id: updateID, text: "A galeria abre em menos de um segundo.", details: nil, pending: false)
        ] + extra)))
        hub.on("/api/events/stream", .eventStream(status: 200, frames: [": heartbeat\n\n"]))
        hub.on(archivePath, .json(200, StubHub.board([
            StubHub.item(id: decisionID, text: "Publicar a versão 2.4 agora?", details: "Os testes passaram.", pending: true)
        ], cursor: "c2")))
        let pairing = MobileHubPairing(origin: StubHub.origin, hubID: "hub-test", hubName: "Mac de teste",
                                       deviceID: "device-test", pairedAt: .now, expiresAt: nil,
                                       grantedScopes: MobileScope.allCases.map(\.rawValue))
        try keychain.savePairing(pairing, bearer: "stub-bearer")
        let store = MobileRadarStore()
        store.archiveUndoWindow = window
        activeStore = store
        store.sceneBecameActive(scene)
        let live = await eventually(5) { store.writesEnabled && store.board.active.count == 2 + extra.count }
        XCTAssertTrue(live, "Store did not go live: \(store.connection)")
        return store
    }

    private func eventually(_ seconds: Double, _ condition: () -> Bool) async -> Bool {
        let deadline = Date().addingTimeInterval(seconds)
        while Date() < deadline {
            if condition() { return true }
            try? await Task.sleep(for: .milliseconds(50))
        }
        return condition()
    }

    private func card(_ store: MobileRadarStore, _ id: UUID) throws -> MobileRadarCard {
        try XCTUnwrap(store.board.active.first { $0.id == id })
    }

    func testArchiveHidesAtOnceAndUndoBringsItBackWithoutTellingTheMac() async throws {
        let store = try await liveStore(window: 5)
        let update = try card(store, updateID)
        XCTAssertTrue(store.archive(update))
        XCTAssertFalse(store.visibleCards.contains(update), "The archived row must leave the list at once")
        XCTAssertEqual(store.archiveUndo?.card.id, updateID)
        store.undoArchive()
        XCTAssertNil(store.archiveUndo)
        XCTAssertTrue(store.visibleCards.contains(update), "Desfazer must put the row back")
        try await Task.sleep(for: .milliseconds(300))
        XCTAssertEqual(hub.hitCount(archivePath), 0, "Undo inside the window must send nothing to the Mac")
    }

    func testArchiveCommitsOnceWhenTheWindowEnds() async throws {
        let store = try await liveStore(window: 0.3)
        XCTAssertTrue(store.archive(try card(store, updateID)))
        let committed = await eventually(3) { self.hub.hitCount(self.archivePath) == 1 && store.archiveUndo == nil }
        XCTAssertTrue(committed, "Expected one archive request after the window")
        let gone = await eventually(2) { !store.board.active.contains { $0.id == self.updateID } && store.pendingArchive.isEmpty }
        XCTAssertTrue(gone, "The Mac's committed board must replace the local hide")
        try await Task.sleep(for: .milliseconds(400))
        XCTAssertEqual(hub.hitCount(archivePath), 1, "The archive must be sent exactly once")
    }

    func testLeavingTheAppCommitsThePendingArchive() async throws {
        let store = try await liveStore(window: 30)
        XCTAssertTrue(store.archive(try card(store, updateID)))
        store.sceneLeftForeground(scene)
        let sent = await eventually(3) { self.hub.hitCount(self.archivePath) == 1 }
        XCTAssertTrue(sent, "Backgrounding must not lose an archive Tiago saw")
        XCTAssertNil(store.archiveUndo)
    }

    func testOpenDecisionAsksBeforeArchivingAndIsNeverImpossible() async throws {
        let store = try await liveStore(window: 0.2)
        let decision = try card(store, decisionID)
        let path = "/api/items/\(decisionID.uuidString)/archive"
        hub.on(path, .json(200, StubHub.board([], cursor: "c3")))
        XCTAssertFalse(store.archive(decision), "An answerable round asks first")
        XCTAssertEqual(store.archiveConfirmation?.id, decisionID, "The confirmation names the card")
        XCTAssertNil(store.archiveUndo)
        XCTAssertTrue(store.archive(decision, confirmed: true), "After yes, archive always works")
        XCTAssertNil(store.archiveConfirmation)
        let sent = await eventually(3) { self.hub.hitCount(path) == 1 }
        XCTAssertTrue(sent)
        XCTAssertEqual(hub.sentBodies(path).first?["confirmed_open_question"] as? Bool, true)
    }

    // MARK: Bug A and B: a question that cannot be answered never blocks archive

    private func archiveWithoutChoosing(_ item: [String: Any], id: UUID, expectFlag: Bool?) async throws {
        let store = try await liveStore(window: 0.2, extra: [item])
        let path = "/api/items/\(id.uuidString)/archive"
        hub.on(path, .json(200, StubHub.board([], cursor: "c3")))
        let target = try card(store, id)
        XCTAssertFalse(target.isAnswerable(at: .now))
        XCTAssertEqual(MobileThumbActions.band(for: target), .archive, "Arquivar is the main button")
        XCTAssertEqual(MobileThumbActions.archiveVerdict(for: target), .archive)
        XCTAssertTrue(store.archive(target), "No decision to select, so nothing may block archive")
        XCTAssertNil(store.archiveConfirmation)
        XCTAssertNil(store.notice)
        let sent = await eventually(3) { self.hub.hitCount(path) == 1 }
        XCTAssertTrue(sent, "The archive reaches the Mac")
        XCTAssertEqual(hub.sentBodies(path).first?["confirmed_open_question"] as? Bool, expectFlag)
    }

    func testExpiredDecisionArchivesWithoutChoosing() async throws {
        let id = UUID()
        try await archiveWithoutChoosing(StubHub.question(id: id, text: "Publicar ontem?", expired: true), id: id,
                                         expectFlag: true)
    }

    func testExpiredStatusFromTheMacArchivesWithoutChoosing() async throws {
        let id = UUID()
        try await archiveWithoutChoosing(StubHub.question(id: id, text: "Rodada expirada", status: "expired"), id: id,
                                         expectFlag: true)
    }

    func testDecisionWithoutOptionsArchivesAndReadsAsPlain() async throws {
        let id = UUID()
        try await archiveWithoutChoosing(StubHub.question(id: id, text: "Decidir o quê?", actions: false), id: id,
                                         expectFlag: nil)
    }

    func testDecisionSheetWithoutItemsArchivesAndReadsAsPlain() async throws {
        let id = UUID()
        try await archiveWithoutChoosing(StubHub.question(id: id, text: "Folha vazia", sheetItems: 0), id: id,
                                         expectFlag: nil)
    }

    func testAnsweredCancelledAndSupersededRoundsArchive() async throws {
        for status in ["responded", "cancelled", "superseded"] {
            hub.reset()
            activeStore?.sceneLeftForeground(scene)
            let id = UUID()
            try await archiveWithoutChoosing(StubHub.question(id: id, text: "Rodada \(status)", status: status), id: id,
                                             expectFlag: nil)
        }
    }

    func testStaleRevisionRetriesOnceWithTheFreshOne() async throws {
        let id = UUID()
        let store = try await liveStore(window: 0.2, extra: [StubHub.question(id: id, text: "Expirou", expired: true)])
        let path = "/api/items/\(id.uuidString)/archive"
        // The round expired on the Mac after the phone's snapshot: its revision moved on.
        hub.on("/api/items", .json(200, StubHub.board([
            StubHub.question(id: id, text: "Expirou", status: "expired", revision: "rev-2")
        ], cursor: "c2")))
        hub.on(path, .json(409, ["error": "conflict"]), .json(200, StubHub.board([], cursor: "c3")))
        XCTAssertTrue(store.archive(try card(store, id)))
        let sent = await eventually(3) { self.hub.hitCount(path) == 2 }
        XCTAssertTrue(sent, "One retry with the fresh revision")
        XCTAssertEqual(hub.sentBodies(path).map { $0["expected_revision"] as? String }, ["rev-1", "rev-2"])
        XCTAssertNil(store.banner)
    }

    func testNotificationArchiveButtonRunsInTheAppWithUndo() async throws {
        let store = try await liveStore(window: 5)
        store.handle(.archive(updateID))
        XCTAssertEqual(store.archiveUndo?.card.id, updateID, "The archive shows the same undo bar as a swipe")
        XCTAssertNil(store.queuedArchive)
        store.undoArchive()
    }

    func testNotificationChoiceOpensTheReviewAndSendsNothing() async throws {
        let store = try await liveStore()
        store.handle(.choose(decisionID, actionLabel: "Publicar"))
        XCTAssertEqual(store.route?.cardID, decisionID)
        XCTAssertEqual(store.route?.intent, .review(actionID: "publish"))
        XCTAssertEqual(store.selectedID, decisionID)
        XCTAssertEqual(hub.hitCount("/api/interactions/int-\(decisionID.uuidString)/challenge"), 0,
                       "A notification button must never start a signed answer")
    }
}
