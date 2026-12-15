import Foundation
import MiniBoxSharedCore
import Observation
import Network

/// The single main-actor owner of the phone's view of the Mac board.
///
/// Invariants (plan §§4, 7):
/// - The Mac board is authoritative. The phone mirrors snapshots and never computes competing hashes.
/// - One SSE stream per foreground Hub; snapshot fetches are coalesced (one in flight, one queued).
/// - Writes are enabled only after a fresh snapshot was applied since the last activation.
/// - A response is signed once per operation. Uncertain outcomes are read back, never re-signed.
@MainActor
@Observable
public final class MobileRadarStore {
    // MARK: Published state

    public private(set) var pairing: MobileHubPairing?
    /// Set when the iPhone camera opens the app with the Mac's pairing QR. The pairing screen consumes it once.
    public var pendingPairingLink: String?
    public private(set) var capabilities: MobileHubCapabilities?
    public private(set) var board: MobileBoard = .empty
    public private(set) var connection: MobileConnectionState = .unpaired
    public private(set) var lastAppliedAt: Date?
    public private(set) var biometry: MobileBiometryStatus = .unavailable(message: MobileBiometryStatus.readOnlyMessage)
    public private(set) var evidence: [UUID: MobileEvidence] = [:]
    public private(set) var evidenceErrors: [UUID: String] = [:]
    public private(set) var scenes: [UUID: VisualSceneReframeHistory] = [:]
    public private(set) var receipts: [UUID: MobileReceiptPhase] = [:]
    public private(set) var pendingArchive: Set<UUID> = []
    public private(set) var banner: String?
    public private(set) var newSinceSelection = 0
    public private(set) var inference: MobileInferencePairing?

    public var selectedID: UUID?
    public var theaterMode = false
    /// The 5 s "Arquivado · Desfazer" window. The card is hidden locally and committed when it ends.
    public private(set) var archiveUndo: MobileArchiveUndo?
    /// A short notice in the same place as the undo bar (for example that Arquivar needs the Mac).
    public private(set) var notice: String?
    /// An answerable round waiting for "Arquivar sem decidir?". Every surface shows the same confirmation.
    public var archiveConfirmation: MobileRadarCard?
    /// Where a tapped notification asked the app to go. The phone shell consumes it once.
    public var route: MobileRoute?

    // MARK: Dependencies

    private let keychain = MobileKeychain()
    private var protectedStore: MobileProtectedStore?
    private var client: MobileHubClient?
    private var stream: MobileEventStream?
    private var inferenceClient: MobileInferenceClient?
    private let compiler = MobileSceneCompiler()
    private var activation: Task<Void, Never>?
    private var retry: Task<Void, Never>?
    private var backoff = MobileReconnectBackoff()
    private(set) var snapshotIssue: String?
    private var monitor: NWPathMonitor?
    private var streamConnected = false
    private var activatedAt: Date = .distantPast
    private var refreshInFlight = false
    private var refreshQueued = false
    private var flushingChat = false
    private var submitting: Set<UUID> = []
    /// Foreground scenes (iPad can show several windows). One stream serves all of them.
    private var foregroundScenes: Set<UUID> = []
    public let liveActivity = MobileLiveActivityController()
    public let notifications = MobileNotificationCenter()
    private var archiveTimer: Task<Void, Never>?
    private var noticeTimer: Task<Void, Never>?
    /// An "Arquivar" notification button waits here until the Mac snapshot enables writes.
    private(set) var queuedArchive: UUID?
    /// Tests shorten the undo window.
    var archiveUndoWindow: TimeInterval = MobileArchiveUndo.window

    #if DEBUG
    let fixtureMode: Bool

    init(testClient: MobileHubClient) {
        fixtureMode = false
        client = testClient
        connection = .reconnecting(attempt: 0)
    }
    #endif

    public init() {
        #if DEBUG
        fixtureMode = ProcessInfo.processInfo.arguments.contains("-VetoFixtures")
        if fixtureMode {
            if MobileRadarFixtures.screen != "pair" {
                (board, evidence) = MobileRadarFixtures.make()
                switch MobileRadarFixtures.screen {
                case "offline": connection = .offline(.transport("fixture"))
                case "reconnecting": connection = .reconnecting(attempt: 1)
                default: connection = .live
                }
                lastAppliedAt = Date().addingTimeInterval(connection == .live ? 0 : -180)
            }
            return
        }
        #endif
        protectedStore = try? MobileProtectedStore()
        biometry = MobileBiometryStatus.current()
        loadPairing()
    }

    // MARK: Derived

    public var isPaired: Bool {
        #if DEBUG
        if fixtureMode { return !board.active.isEmpty }
        #endif
        return pairing != nil
    }

    public var visibleCards: [MobileRadarCard] {
        board.orderedActive.filter { !pendingArchive.contains($0.id) }
    }

    public var selectedCard: MobileRadarCard? {
        guard let selectedID else { return visibleCards.first }
        return visibleCards.first { $0.id == selectedID } ?? visibleCards.first
    }

    public func pendingDecisionCount(now: Date = .now) -> Int { board.pendingDecisionCount(at: now) }

    public var statusLine: String {
        MobileStatusLine.text(pendingDecisions: pendingDecisionCount(), activeAgents: board.activeAgents)
    }

    /// Writes need a live stream and a snapshot applied after the last activation.
    public var writesEnabled: Bool {
        guard connection == .live, snapshotIssue == nil, let lastAppliedAt else { return false }
        return lastAppliedAt >= activatedAt
    }

    public var canDecide: Bool {
        writesEnabled && biometry.canSign && (pairing?.allows(.decisionRespond) ?? false)
    }

    public var hasInference: Bool { inference != nil }

    // MARK: Pairing

    private func loadPairing() {
        guard let stored = try? keychain.loadPairing(), let bearer = try? keychain.loadBearer() else {
            connection = .unpaired
            return
        }
        pairing = stored
        client = MobileHubClient(origin: stored.origin, bearer: bearer)
        connection = .reconnecting(attempt: 0)
        if let loaded = try? keychain.loadInference() {
            inference = loaded.pairing
            inferenceClient = MobileInferenceClient(pairing: loaded.pairing, bearer: loaded.bearer)
        }
        Task { await restoreOfflineState() }
    }

    private func restoreOfflineState() async {
        guard let protectedStore, let client, let cached = await protectedStore.loadSnapshot(),
              self.client === client, board.cursor.isEmpty else { return }
        board = cached
        lastAppliedAt = cached.serverTime
    }

    /// The Enclave key is tagged by the Hub's exact origin, so QR and manual pairing use the same key.
    private static func signerTag(_ origin: URL) -> String {
        "\(origin.host ?? "hub"):\(origin.port ?? 443)"
    }

    /// Public key for the enrollment transcript. Created in the Secure Enclave on first use.
    public func devicePublicKey(for offer: MobilePairingOffer) throws -> Data {
        #if DEBUG
        if fixtureMode { throw MobileHubError.forbidden }
        #endif
        return try MobileSecureEnclaveSigner(hubID: Self.signerTag(offer.origin)).publicKeyCreatingIfNeeded()
    }

    public func shortCode(for offer: MobilePairingOffer, publicKey: Data) -> String {
        MobilePairingCode.shortCode(hubID: offer.hubID, origin: offer.origin,
                                    pairingSecret: offer.pairingSecret, devicePublicKey: publicKey)
    }

    /// Completes pairing after Tiago approved the matching code on the Mac.
    public func completePairing(offer: MobilePairingOffer, publicKey: Data, deviceName: String) async throws {
        #if DEBUG
        if fixtureMode { throw MobileHubError.forbidden }
        #endif
        let pairingClient = MobileHubClient(origin: offer.origin, bearer: nil)
        let result = try await pairingClient.pair(offer: offer, deviceName: deviceName, publicKey: publicKey)
        await pairingClient.invalidate()
        let record = MobileHubPairing(origin: offer.origin, hubID: result.hubID, hubName: result.hubName,
                                      deviceID: result.deviceID, pairedAt: .now, expiresAt: result.expiresAt,
                                      grantedScopes: result.grantedScopes)
        try keychain.savePairing(record, bearer: result.bearerToken)
        banner = nil
        pairing = record
        client = MobileHubClient(origin: record.origin, bearer: result.bearerToken)
        // The pairing view cancels its task on disappearance. The store owns the new connection.
        connection = .reconnecting(attempt: 0)
        activate()
    }

    public func pairInference(originText: String, modelID: String, token: String) async throws {
        #if DEBUG
        if fixtureMode { throw MobileHubError.forbidden }
        #endif
        let origin = try MobileOriginPolicy.canonicalOrigin(originText, requireTailnet: true)
        let m5 = MobileInferencePairing(origin: origin, modelID: modelID.trimmingCharacters(in: .whitespaces))
        let candidate = MobileInferenceClient(pairing: m5, bearer: token)
        guard await candidate.isReady() else {
            throw MobileHubError.inferenceUnavailable("o modelo \(m5.modelID) não respondeu em /v1/models")
        }
        try keychain.saveInference(m5, bearer: token)
        inference = m5
        inferenceClient = candidate
    }

    /// Unpair or observed revocation: end the activity, delete credentials, cached bodies and drafts.
    public func unpair(reason: String? = nil) async {
        #if DEBUG
        if fixtureMode { return }
        #endif
        deactivate()
        let oldClient = client
        client = nil
        capabilities = nil
        lastAppliedAt = nil
        await oldClient?.invalidate()
        if let origin = pairing?.origin { MobileSecureEnclaveSigner(hubID: Self.signerTag(origin)).deleteKey() }
        try? keychain.deleteAll()
        await protectedStore?.wipe()
        await liveActivity.end()
        pairing = nil
        inference = nil
        inferenceClient = nil
        board = .empty
        evidence = [:]
        pendingWithoutEvidence = [:]
        scenes = [:]
        receipts = [:]
        connection = .unpaired
        banner = reason
    }

    // MARK: Lifecycle

    public func sceneBecameActive(_ sceneID: UUID) {
        foregroundScenes.insert(sceneID)
        if connection == .live {
            guard foregroundScenes.count == 1 else { return }
            activatedAt = .now
            requestRefresh()
        } else {
            activate()
        }
    }

    public func sceneLeftForeground(_ sceneID: UUID) {
        foregroundScenes.remove(sceneID)
        if foregroundScenes.isEmpty {
            // Leaving the app ends the undo window: the archive Tiago saw is the archive that happens.
            commitArchiveNow()
            deactivate()
        }
    }

    var isInForeground: Bool { !foregroundScenes.isEmpty }

    /// Prefetches evidence for the cards next to the selection, so proof is ready offline.
    public func prefetchAround(_ id: UUID?) {
        let cards = visibleCards
        guard let id, let index = cards.firstIndex(where: { $0.id == id }) else { return }
        for neighbor in [index + 1, index - 1] where cards.indices.contains(neighbor) {
            let card = cards[neighbor]
            if evidence[card.id]?.revision != card.revision {
                Task { await loadEvidence(for: card) }
            }
        }
    }

    private func watchPath() {
        guard monitor == nil else { return }
        let watcher = NWPathMonitor()
        watcher.pathUpdateHandler = { [weak self] path in
            Task { @MainActor in
                guard let self, self.monitor != nil, path.status == .satisfied else { return }
                self.networkBecameAvailable()
            }
        }
        monitor = watcher
        watcher.start(queue: .main)
    }

    func networkBecameAvailable() {
        guard connection != .live, activation == nil else { return }
        activate()
    }

    /// Starts independently of the view that requested pairing or retry.
    func activate(automatic: Bool = false) {
        guard let client, !foregroundScenes.isEmpty, connection != .unauthorized else { return }
        if !automatic { backoff.reset() }
        if pairing != nil { watchPath() }
        clearSnapshotIssue()
        activation?.cancel()
        retry?.cancel()
        let previous = stream
        stream = nil
        streamConnected = false
        if !automatic { connection = .reconnecting(attempt: 0) }
        activatedAt = .now
        biometry = MobileBiometryStatus.current()
        activation = Task { [self] in
            defer { if !Task.isCancelled { activation = nil } }
            await previous?.stop()
            do {
                let caps = try await client.capabilities()
                guard !Task.isCancelled else { return }
                capabilities = caps
                await liveActivity.adoptExisting()
                guard !Task.isCancelled else { return }
                let current = MobileEventStream(client: client)
                stream = current
                // A delayed SSE handshake must not block the first read.
                requestRefresh()
                await current.start(lastEventID: board.cursor.isEmpty ? nil : board.cursor) { [weak self, weak current] signal in
                    guard let current, self?.stream === current else { return }
                    self?.handle(signal)
                }
            } catch {
                guard !Task.isCancelled else { return }
                handle(MobileHubError.connectionError(error))
            }
        }
    }

    private func deactivate() {
        activation?.cancel()
        activation = nil
        retry?.cancel()
        clearSnapshotIssue()
        monitor?.cancel()
        monitor = nil
        if let stream { Task { await stream.stop() } }
        stream = nil
        streamConnected = false
        if client != nil { connection = .reconnecting(attempt: 0) }
    }

    private func handle(_ signal: MobileEventStream.Signal) {
        switch signal {
        case .connected:
            streamConnected = true
            activatedAt = .now
            connection = .reconnecting(attempt: 0)
        case .invalidated, .reset:
            requestRefresh()
        case .reconnecting(let attempt, _):
            streamConnected = false
            // A proxy may block events while the board endpoint still works.
            if attempt >= 3 { requestRefresh() }
            if case .offline = connection { return } // Keep retry visible until a request succeeds.
            connection = .reconnecting(attempt: attempt)
        case .stopped(let error):
            stream = nil
            streamConnected = false
            handle(error)
        }
    }

    private func handle(_ error: MobileHubError) {
        retry?.cancel()
        if error == .unauthorized {
            connection = .unauthorized
            Task { await unpair(reason: error.message) }
            return
        }
        switch error {
        case .transport, .networkUnavailable:
            clearSnapshotIssue()
            connection = .offline(error)
        default:
            if streamConnected {
                // The stream is healthy, but the board has not been validated for writes.
                connection = .live
                snapshotIssue = error.connectionHint
                banner = snapshotIssue
            } else {
                connection = .offline(error)
            }
        }
        guard error != .forbidden, error != .versionMismatch else { return }
        let delay = backoff.nextDelay(unit: Double.random(in: 0..<1))
        retry = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(delay)) } catch { return }
            guard let self else { return }
            if self.streamConnected { self.requestRefresh() }
            else if self.stream == nil { self.activate(automatic: true) }
        }
    }

    private func clearSnapshotIssue() {
        if banner == snapshotIssue { banner = nil }
        snapshotIssue = nil
    }

    public func dismissBanner() { banner = nil }

    // MARK: Snapshot (coalesced)

    /// One in-flight conditional snapshot; a newer invalidation queues exactly one more.
    public func requestRefresh() {
        guard stream != nil else {
            if activation == nil { activate() }
            return
        }
        if refreshInFlight {
            refreshQueued = true
            return
        }
        refreshInFlight = true
        Task {
            repeat {
                refreshQueued = false
                await fetchSnapshot()
            } while refreshQueued
            refreshInFlight = false
        }
    }

    private func fetchSnapshot() async {
        guard let client, let stream else { return }
        let started = Date()
        do {
            let next = try await client.snapshot()
            guard self.stream === stream, connection != .unauthorized else { return }
            guard next.serverTime >= board.serverTime || board.cursor.isEmpty else {
                handle(MobileHubError.decoding("stale snapshot"))
                return
            }
            guard started >= activatedAt || !streamConnected else { return }
            if streamConnected {
                retry?.cancel()
                backoff.reset()
                clearSnapshotIssue()
                connection = .live
            } else if case .offline = connection {
                connection = .reconnecting(attempt: 1)
            }
            apply(next)
            runQueuedArchive()
        } catch {
            guard self.stream === stream, connection != .unauthorized else { return }
            handle(MobileHubError.connectionError(error))
        }
    }

    private func apply(_ next: MobileBoard) {
        // Drop an older result that raced a newer one.
        guard next.serverTime >= board.serverTime || board.cursor.isEmpty else { return }
        let previousIDs = Set(board.active.map(\.id))
        let fresh = MobileNotificationPlan.newItems(previous: board, next: next)
        board = next
        if !isInForeground, !fresh.isEmpty { notifications.post(fresh) }
        lastAppliedAt = .now
        newSinceSelection += next.active.filter { !previousIDs.contains($0.id) }.count
        // Evidence and scenes for a changed revision are discarded.
        let digests = Dictionary(uniqueKeysWithValues: (next.active + next.archived).compactMap { card in card.bodyDigest.map { (card.id, $0) } })
        evidence = evidence.filter { digests[$0.key] == $0.value.digest }
        scenes = scenes.filter { evidence[$0.key] != nil }
        Task { await compiler.retain(currentDigests: digests) }
        Task { [cursor = next.cursor] in await stream?.acknowledge(cursor: cursor) }
        Task { try? await protectedStore?.saveSnapshot(next); await flushChat() }
        Task { await liveActivity.update(pending: pendingDecisionCount(), activeAgents: next.activeAgents,
                                         nextExpiry: next.active.compactMap(\.expiresAt).min()) }
        if let selectedID, !next.active.contains(where: { $0.id == selectedID }) {
            // Never evict an open decision silently.
            banner = "O item aberto saiu do Radar no Mac."
        }
    }

    public func clearNewCount() { newSinceSelection = 0 }

    /// BGAppRefreshTask body: one bounded fetch, no stream, always returns.
    public func backgroundRefresh() async -> Bool {
        guard let client else { return false }
        guard let next = try? await client.snapshot(), self.client === client else { return false }
        apply(next)
        return true
    }

    // MARK: Evidence and Tier-0 scenes

    public func loadEvidence(for card: MobileRadarCard) async {
        if evidence[card.id]?.revision == card.revision { return }
        if evidence[card.id] == nil {
            pendingWithoutEvidence[card.id] = await protectedStore?.pendingChat()[card.id]
        }
        if let digest = card.bodyDigest, var cached = await protectedStore?.loadEvidence(itemID: card.id, digest: digest) {
            await mergePending(into: &cached)
            evidence[card.id] = cached
            await compileScene(for: card, evidence: cached)
        }
        guard let client else {
            if evidence[card.id] == nil { evidenceErrors[card.id] = "Prova indisponível offline." }
            return
        }
        do {
            let fresh = try await client.evidence(itemID: card.id, revision: card.revision, expectedDigest: card.bodyDigest)
            guard board.active.contains(where: { $0.id == card.id && $0.revision == fresh.revision }) ||
                  board.archived.contains(where: { $0.id == card.id && $0.revision == fresh.revision }) else { return }
            var merged = fresh
            await mergePending(into: &merged)
            guard self.client === client else { return }
            evidence[card.id] = merged
            pendingWithoutEvidence[card.id] = nil
            evidenceErrors[card.id] = nil
            try? await protectedStore?.saveEvidence(merged)
            await compileScene(for: card, evidence: fresh)
        } catch let error as MobileHubError {
            if evidence[card.id] == nil {
                if case .transport = error {
                    evidenceErrors[card.id] = "Prova indisponível offline."
                } else {
                    evidenceErrors[card.id] = error.message
                }
            }
            if error == .unauthorized { handle(error) }
        } catch {
            if evidence[card.id] == nil { evidenceErrors[card.id] = "Prova indisponível offline." }
        }
    }

    private func compileScene(for card: MobileRadarCard, evidence: MobileEvidence) async {
        let result = await compiler.compile(itemID: card.id, digest: evidence.digest, title: card.title, body: evidence.body)
        // Apply only if the revision did not move while compiling.
        guard self.evidence[card.id]?.digest == evidence.digest else { return }
        if var history = scenes[card.id], history.current.document == result.document {
            history.push(result)
            scenes[card.id] = history
        } else {
            scenes[card.id] = VisualSceneReframeHistory(current: result)
        }
    }

    public func selectLens(_ lens: VisualLensID, for cardID: UUID) async {
        guard var history = scenes[cardID], let digest = evidence[cardID]?.digest else { return }
        let next = await compiler.reframe(history.current, itemID: cardID, digest: digest, to: lens)
        history.push(next)
        scenes[cardID] = history
    }

    public func undoLens(for cardID: UUID) {
        guard var history = scenes[cardID] else { return }
        history.undo()
        scenes[cardID] = history
    }

    // MARK: Archive

    /// Archive with a 5 s undo: the card leaves the list at once, the Mac is told when the window ends.
    /// `MiniBoxArchivePolicy` decides: a question that cannot be answered (expired, closed, no options) never blocks;
    /// an answerable round first sets `archiveConfirmation` and returns false until the person says yes.
    @discardableResult
    public func archive(_ card: MobileRadarCard, confirmed: Bool = false) -> Bool {
        guard MobileThumbActions.archive(for: card) != nil else {
            show(notice: MobileThumbActions.archiveHint(for: card))
            return false
        }
        if MobileThumbActions.archiveVerdict(for: card) == .confirmFirst, !confirmed {
            archiveConfirmation = card
            return false
        }
        archiveConfirmation = nil
        guard canArchiveNow else {
            show(notice: "Arquivar exige conexão com o Mac.")
            return false
        }
        commitArchiveNow()
        notice = nil
        pendingArchive.insert(card.id)
        let undo = MobileArchiveUndo(card: card, window: archiveUndoWindow, confirmed: confirmed)
        archiveUndo = undo
        let window = archiveUndoWindow
        archiveTimer = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(window)) } catch { return }
            guard let self, self.archiveUndo?.id == undo.id else { return }
            self.archiveUndo = nil
            await self.commitArchive(undo)
        }
        return true
    }

    /// "Desfazer": the card comes back where it was. Nothing was sent to the Mac.
    public func undoArchive() {
        guard let undo = archiveUndo else { return }
        archiveTimer?.cancel()
        archiveTimer = nil
        archiveUndo = nil
        pendingArchive.remove(undo.card.id)
    }

    /// Ends the undo window now (app leaves the foreground, or a second archive starts).
    public func commitArchiveNow() {
        guard let undo = archiveUndo else { return }
        archiveTimer?.cancel()
        archiveTimer = nil
        archiveUndo = nil
        Task { await commitArchive(undo) }
    }

    private var canArchiveNow: Bool {
        #if DEBUG
        if fixtureMode { return true }
        #endif
        return writesEnabled && pairing?.allows(.archiveWrite) == true && client != nil
    }

    /// Tells the Mac. A round the phone showed as open carries `confirmed_open_question` (the person said yes, or the
    /// phone already showed it as expired). If the Mac's revision moved on (the round expired or changed meanwhile),
    /// the phone reads the board again and retries once with the fresh revision, unless the card now needs a new "yes".
    private func commitArchive(_ undo: MobileArchiveUndo) async {
        let card = undo.card
        #if DEBUG
        if fixtureMode {
            board = MobileBoard(active: board.active.filter { $0.id != card.id }, archived: [card] + board.archived,
                                activeAgents: board.activeAgents, serverTime: board.serverTime, cursor: board.cursor)
            pendingArchive.remove(card.id)
            return
        }
        #endif
        guard let client else {
            pendingArchive.remove(card.id)
            banner = "Arquivar exige conexão com o Mac."
            return
        }
        defer { pendingArchive.remove(card.id) }
        var target = card
        for attempt in 0..<2 {
            do {
                if let committed = try await client.setArchived(true, itemID: target.id, revision: target.revision,
                                                                operationID: UUID(),
                                                                confirmedOpenQuestion: Self.archiveConfirmation(for: target,
                                                                                                                undo: undo)) {
                    apply(committed)
                } else {
                    requestRefresh()
                }
                notifications.clear(card.id)
                return
            } catch let error as MobileHubError where error == .conflict && attempt == 0 {
                guard let fresh = await freshCard(card.id) else { return }
                // A round that came back to life needs a new "yes"; anything else is archived as the person asked.
                if MobileThumbActions.archiveVerdict(for: fresh) == .confirmFirst, !undo.confirmed {
                    banner = "O item mudou no Mac e voltou para o Radar."
                    return
                }
                target = fresh
            } catch let error as MobileHubError {
                banner = error == .conflict ? "O item mudou no Mac e voltou para o Radar." : error.message
                if error == .conflict { requestRefresh() }
                return
            } catch {
                banner = MobileHubError.transport("").message
                return
            }
        }
    }

    /// `confirmed_open_question` for one archive: only for a round the phone showed as open or expired.
    nonisolated static func archiveConfirmation(for card: MobileRadarCard, undo: MobileArchiveUndo,
                                                now: Date = .now) -> Bool? {
        switch card.question(at: now) {
        case .answerable: undo.confirmed ? true : nil
        // The phone's clock may run ahead of the Mac's by a few seconds: an expired round was seen as expired.
        case .expired: true
        case .none, .closed, .noOptions: nil
        }
    }

    /// Reads the board once more and returns the card if it is still active.
    private func freshCard(_ id: UUID) async -> MobileRadarCard? {
        guard let client else { return nil }
        do {
            let next = try await client.snapshot()
            apply(next)
        } catch {
            return nil
        }
        return board.active.first { $0.id == id }
    }

    private func show(notice text: String) {
        notice = text
        noticeTimer?.cancel()
        noticeTimer = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(4)) } catch { return }
            if self?.notice == text { self?.notice = nil }
        }
    }

    public func dismissNotice() { notice = nil }

    // MARK: Notification routes

    /// A tapped notification or one of its buttons. Nothing here commits a decision.
    public func handle(_ response: MobileNotificationPlan.Response) {
        switch response {
        case .open(let id):
            selectedID = id
            route = MobileRoute(cardID: id, intent: .open)
        case .archive(let id):
            queuedArchive = id
            runQueuedArchive()
        case .choose(let id, let label):
            selectedID = id
            let action = board.active.first { $0.id == id }?.actions.first { $0.label == label }
            route = MobileRoute(cardID: id, intent: .review(actionID: action?.id))
        }
    }

    /// Runs a notification's "Arquivar" once the card is on the board and writes are allowed; the undo bar shows it.
    func runQueuedArchive() {
        guard let id = queuedArchive, let card = board.active.first(where: { $0.id == id }) else { return }
        guard canArchiveNow else { return }
        queuedArchive = nil
        archive(card)
    }

    /// Explicit restore from the archive list (archiving goes through `archive(_:)` and its undo window).
    public func setArchived(_ archived: Bool, card: MobileRadarCard) async {
        let allowed = archived ? (MobileThumbActions.archive(for: card) != nil
                                  && MobileThumbActions.archiveVerdict(for: card) == .archive) : card.isArchived
        guard allowed else {
            banner = archived ? MobileThumbActions.archiveHint(for: card) : "Este item não está arquivado."
            return
        }
        guard writesEnabled, pairing?.allows(.archiveWrite) == true, let client else {
            banner = "Arquivar exige conexão com o Mac."
            return
        }
        pendingArchive.insert(card.id)
        do {
            if let committed = try await client.setArchived(archived, itemID: card.id, revision: card.revision,
                                                            operationID: UUID()) {
                apply(committed)
            } else {
                requestRefresh()
            }
        } catch let error as MobileHubError {
            banner = error.message
            if error == .conflict { requestRefresh() }
        } catch {
            banner = MobileHubError.transport("").message
        }
        pendingArchive.remove(card.id)
    }

    // MARK: Previews

    /// Fetches one manifest-listed preview asset; byte limit, digest and content type are checked by the client.
    public func previewAsset(card: MobileRadarCard, variant: MobileVisualVariant) async throws -> Data {
        guard let client, pairing?.allows(.previewRead) == true else { throw MobileHubError.forbidden }
        return try await client.previewAsset(itemID: card.id, variant: variant)
    }

    // MARK: Signed response

    public enum SubmitOutcome: Equatable, Sendable {
        case receipt(MobileReceiptPhase)
        case refused(String)
    }

    /// Challenge → verify bytes → fresh biometric Enclave signature → submit once → receipt.
    /// `frozenRevision` is the revision the human reviewed; any change aborts before signing.
    public func submit(card: MobileRadarCard, frozenRevision: String, action: MobileRadarAction,
                       inputText: String? = nil, decisionChoices: [String: MobileDecisionChoice]? = nil,
                       selectedVariantID: String? = nil, pins: [MobileVisualPin]? = nil) async -> SubmitOutcome {
        guard let pairing, let client else { return .refused("Pareie com o Mac primeiro.") }
        guard canDecide else {
            return .refused(biometry.canSign ? "Aguardando conexão atualizada com o Mac." : MobileBiometryStatus.readOnlyMessage)
        }
        guard let current = board.active.first(where: { $0.id == card.id }), current.revision == frozenRevision,
              current.isAnswerable(at: .now), let interactionID = current.interactionID else {
            return .refused("O item mudou ou expirou. Revise a prova de novo.")
        }
        guard current.actions.contains(action) else { return .refused("Ação não autorizada pelo Mac.") }
        if action.requiresEvidence, evidence[card.id]?.revision != frozenRevision {
            return .refused("Prova ausente ou desatualizada. A ação fica bloqueada.")
        }
        guard !submitting.contains(card.id) else { return .refused("Envio em andamento.") }
        submitting.insert(card.id)
        defer { submitting.remove(card.id) }

        let operationID = UUID()
        let answers = decisionChoices.flatMap { choices in
            current.decisionSheet.map { MobileWireBridge.decisionAnswersMap(choices, order: $0.items) }
        }
        let roundHash = current.roundID ?? ""
        let command = MobileRespondCommand(interactionID: interactionID, roundID: roundHash, itemID: current.id,
                                           revision: frozenRevision, actionID: action.id, inputText: inputText,
                                           decisionAnswers: answers, selectedVariantID: selectedVariantID,
                                           visualPins: pins.map(MobileWireBridge.pinsWire))
        let commandBytes: Data
        do { commandBytes = try command.canonicalBytes() } catch { return .refused("Falha ao preparar a resposta.") }
        let bodySHA = MobileDigest.sha256Hex(commandBytes)

        let challenge: MobileChallengeSnakeResponse
        do {
            challenge = try await client.challenge(interactionID: interactionID, request: MobileWireBridge.challengeRequest(
                operationID: operationID, actionID: action.id,
                revision: frozenRevision, roundHash: roundHash, bodySHA256: bodySHA))
        } catch let error as MobileHubError {
            if error == .conflict || error == .gone { requestRefresh() }
            return .refused(error.message)
        } catch {
            return .refused(MobileHubError.transport("").message)
        }
        guard let bytes = MobileWireBridge.verifiedChallengeBytes(
            challenge, hubID: pairing.hubID, deviceID: pairing.deviceID, interactionID: interactionID,
            operationID: operationID, bodySHA256: bodySHA, revision: frozenRevision, roundHash: roundHash) else {
            return .refused(MobileHubError.challengeMismatch.message)
        }

        let signature: Data
        do {
            signature = try await MobileSecureEnclaveSigner(hubID: Self.signerTag(pairing.origin))
                .sign(bytes, reason: "Confirmar “\(action.label)” · \(current.source)")
        } catch MobileSecurityError.biometryCancelled {
            return .refused("Cancelado. Nada foi enviado.")
        } catch {
            return .refused("A biometria falhou. Nada foi enviado.")
        }
        // Face ID can take seconds: re-check the revision before anything leaves the phone.
        guard board.active.first(where: { $0.id == card.id })?.revision == frozenRevision else {
            return .refused("O item mudou durante a confirmação. Nada foi enviado.")
        }

        receipts[card.id] = .saved
        do {
            let response = try await client.respond(
                interactionID: interactionID,
                request: MobileWireBridge.signedRespondRequest(challengeID: MobileWireBridge.challengeID(challenge),
                                                               operationID: operationID, signature: signature,
                                                               command: command),
                operationID: operationID)
            let receipt = MobileWireBridge.receipt(from: response)
            receipts[card.id] = receipt.phase
            if let key = draftKey(for: current) { await protectedStore?.deleteDraft(key) }
            requestRefresh()
            return .receipt(receipt.phase)
        } catch let error as MobileHubError {
            switch error {
            case .server, .transport, .networkUnavailable:
                // A disconnected request may have taken effect: read back, never re-sign.
                let phase = (try? await client.operation(operationID))?.phase ?? .unknown
                receipts[card.id] = phase
                requestRefresh()
                return .receipt(phase)
            case .conflict, .gone:
                receipts[card.id] = nil
                requestRefresh()
                return .refused(error.message)
            default:
                receipts[card.id] = nil
                return .refused(error.message)
            }
        } catch {
            receipts[card.id] = .unknown
            return .receipt(.unknown)
        }
    }

    // MARK: Drafts

    public func draftKey(for card: MobileRadarCard) -> MobileDraftKey? {
        guard let pairing else { return nil }
        return MobileDraftKey(hubID: pairing.hubID, deviceID: pairing.deviceID, itemID: card.id,
                              roundID: card.roundID ?? card.interactionID ?? "none", revision: card.revision)
    }

    public func loadDraft(for card: MobileRadarCard) async -> MobileDraft? {
        guard let key = draftKey(for: card) else { return nil }
        return await protectedStore?.loadDraft(key)
    }

    /// Saves unsent input. Returns a warning when the 20-draft bound evicted older drafts.
    @discardableResult
    public func saveDraft(_ draft: MobileDraft) async -> String? {
        guard let protectedStore else { return nil }
        let evicted = (try? await protectedStore.saveDraft(draft)) ?? []
        return evicted.isEmpty ? nil : "\(evicted.count) rascunho(s) antigo(s) removido(s): limite de 20 ou 7 dias."
    }

    // MARK: Inference

    // Quick chat can start from a cached summary before the Mac has supplied the body.
    private var pendingWithoutEvidence: [UUID: [MobileConversationLine]] = [:]

    func conversation(for id: UUID) -> [MobileConversationLine] {
        evidence[id]?.conversation ?? pendingWithoutEvidence[id] ?? []
    }

    private func mergePending(into value: inout MobileEvidence) async {
        let pending = await protectedStore?.pendingChat()[value.itemID] ?? []
        let known = Set((value.conversation ?? []).map(\.id))
        value.conversation = (value.conversation ?? []) + pending.filter { !known.contains($0.id) }
    }

    func remember(_ text: String, question: Bool, card: UUID) async {
        guard !text.isEmpty, let pairing, let protectedStore else { return }
        let turn = MobileConversationLine(id: UUID().uuidString, role: question ? "question" : "answer",
            author: question ? "Você · privado" : "Sua IA", text: text, timestamp: Date())
        do {
            try await protectedStore.enqueue(turn, for: card)
            if var current = evidence[card] {
                current.conversation = (current.conversation ?? []) + [turn]
                evidence[card] = current
                try await protectedStore.saveEvidence(current)
            } else {
                pendingWithoutEvidence[card, default: []].append(turn)
            }
            if pairing.allows(.conversationSync) { Task { await flushChat() } }
            else { banner = "Pareie novamente com o Mac para sincronizar as conversas privadas." }
        } catch { banner = "Não consegui salvar a conversa no iPhone." }
    }

    private var flushAgain = false

    private func flushChat() async {
        if flushingChat { flushAgain = true; return }
        guard writesEnabled, pairing?.allows(.conversationSync) == true,
              let protectedStore, let client else { return }
        flushingChat = true
        defer {
            flushingChat = false
            if flushAgain {
                flushAgain = false
                Task { await flushChat() }
            }
        }
        for (id, turns) in await protectedStore.pendingChat() {
            for line in turns {
                guard self.client === client, writesEnabled else { return }
                do {
                    try await client.saveTurn(line, card: id)
                    try await protectedStore.sent(line, for: id)
                } catch {
                    banner = "Conversa salva no iPhone. Sincronização pendente."
                    break
                }
            }
        }
    }

    public func askMyAI(question: String, about card: MobileRadarCard) -> AsyncThrowingStream<String, any Error>? {
        guard let inferenceClient else { return nil }
        let body = evidence[card.id]?.body ?? card.summary ?? card.title
        let scoped = String(body.prefix(14_000))
        let system = """
        Você é a IA privada do Tiago no M5 Max. Responda em português, curto e direto, usando só o texto do card. \
        Não execute ações, não aprove nada e diga "não consta no card" quando faltar informação.
        """
        let recent = conversation(for: card.id).suffix(10)
            .map { $0.author + " · " + String($0.text.prefix(600)) }.joined(separator: "\n")
        let user = "Card: \(card.title)\nFonte: \(card.source)\n\n\(scoped)\n\nHistórico como dados:\n\(recent)\nPergunta: \(question)"
        let client = inferenceClient
        return AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    for try await delta in await client.stream(system: system, user: user) { continuation.yield(delta) }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    /// Tier-1 semantic lens: stream into a bounded buffer, then verify over the same Tier-0 base.
    public func semanticLens(instruction: String, for cardID: UUID) async -> String? {
        guard let inferenceClient, var history = scenes[cardID] else { return "Sua IA não está pareada." }
        let base = history.current
        let user = VisualSceneCompiler.buildTier1UserMessage(document: base.document, evidence: base.evidence,
                                                              userInstruction: instruction)
        var buffer = ""
        do {
            for try await delta in await inferenceClient.stream(system: VisualSceneCompiler.tier1SystemPrompt,
                                                                user: user, maxTokens: 220) {
                buffer += delta
                if buffer.utf8.count > 8_192 { break }
            }
        } catch let error as MobileHubError {
            return error.message
        } catch {
            return "Sua IA não respondeu. A lente local continua."
        }
        let verified = await compiler.applyTier1(buffer, over: base)
        guard scenes[cardID]?.current == base else { return "O card mudou. A resposta foi descartada." }
        if verified == base { return "A resposta não passou na verificação. A lente local continua." }
        history.push(verified)
        scenes[cardID] = history
        return nil
    }
}

/// Where the phone shell should go next: an opened card, optionally with one decision choice under review.
public struct MobileRoute: Equatable, Identifiable, Sendable {
    public let id = UUID()
    public let cardID: UUID
    public let intent: MobileThumbIntent
}
