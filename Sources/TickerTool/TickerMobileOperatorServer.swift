import CryptoKit
import Darwin
import Foundation
import MiniBoxCore
import Network
import Observation
import OSLog

/// The board, HUD drafts and local broker already run on MainActor. A local
/// validation, reservation and commit is a single turn with no suspension.
@MainActor @Observable
public final class TickerMobileOperatorServer {
    // Observing status in the menu must not load pairing data when Mobile is off.
    private static let sharedListener = TickerListener()
    public static var sharedStatus: TickerServerStatus { sharedListener.status }
    public static let shared = TickerMobileOperatorServer(store: .shared, pairing: .init(), listener: sharedListener)
    public static let enabledKey = "minibox.ticker.mobile.enabled"
    public static let portKey = "minibox.ticker.mobile.port"
    public var status: TickerServerStatus { listener.status }
    public let pairing: TickerMobilePairingStore
    private let store: TickerStore
    private typealias Device = TickerMobilePairingStore.Device
    private typealias Operation = TickerMobilePairingStore.Operation
    private typealias JSON = [String: Any]
    private let generation = MiniBoxCapabilityRegistry.currentGeneration
    private static let limit = 65536
    private let listener: TickerListener
    private var connections: [UUID: Connection] = [:]
    private var challenges: [UUID: Challenge] = [:]
    private var streams: [UUID: Stream] = [:]
    private var epoch = UUID()
    private var revision = 0
    private var cursor: String { "\(epoch.uuidString).\(revision)" }
    private var active: [TickerItem] = []
    private var archived: [TickerItem] = []
    private var archiveDates: [UUID: Date] = [:]
    private var observing = false
    private var historyRevision: Int

    init(store: TickerStore, pairing: TickerMobilePairingStore, listener: TickerListener = TickerListener()) {
        self.listener = listener
        self.store = store
        self.pairing = pairing
        active = store.items
        archived = store.archivedItems
        historyRevision = store.history.revision
    }

    public func revoke(_ id: UUID) throws {
        try pairing.revoke(id)
        challenges = challenges.filter { $0.value.deviceID != id }
        for (key, stream) in streams where stream.device.id == id {
            streams[key] = nil
            stream.close()
        }
    }

    nonisolated static func isBrowserVisit(_ request: TickerHTTPRequest) -> Bool {
        guard request.method == "GET", !request.path.hasPrefix("/api/") else { return false }
        return (request.headers["accept"] ?? "").lowercased().contains("text/html")
    }

    nonisolated static let browserPage: TickerHTTPResponse = {
        let html = """
        <!DOCTYPE html><html lang="pt-BR"><head><meta charset="utf-8">\
        <meta name="viewport" content="width=device-width, initial-scale=1"><title>Veto</title>\
        <style>body{font:17px -apple-system,system-ui,sans-serif;background:#0b0d10;color:#eef1f4;\
        margin:0;padding:32px 24px;line-height:1.5}h1{font-size:24px}ol{padding-left:20px}\
        b{color:#fff}p.muted{color:#aeb6bf}</style></head><body>\
        <h1>Este endereço é do app Veto para iPhone</h1>\
        <p>O navegador não abre o Radar. Ele só funciona dentro do app.</p>\
        <ol><li>Instale o app <b>Veto</b> no iPhone.</li>\
        <li>No Mac, abra o Veto → Ajustes → <b>Mobile (iPhone / iPad)</b> → <b>Conectar iPhone</b>.</li>\
        <li>Aponte a câmera do iPhone para o novo QR: ele abre o app direto.</li>\
        <li>Sem câmera? No app toque em <b>Digitar endereço Tailscale</b> e cole o endereço e o código que o Mac mostra.</li></ol>\
        <p class="muted">Nenhum dado do Radar é mostrado aqui.</p></body></html>
        """
        return TickerHTTPResponse(statusCode: 200, statusText: "OK", contentType: "text/html; charset=utf-8",
                                  body: Data(html.utf8),
                                  extraHeaders: ["Cache-Control": "no-store",
                                                 "Content-Security-Policy": "default-src 'none'; style-src 'unsafe-inline'",
                                                 "X-Content-Type-Options": "nosniff"])
    }()

    private static func failure(_ error: MobileFailure) -> TickerHTTPResponse {
        .json(["error": String(describing: error)], statusCode: error.rawValue, statusText: "Error")
    }

    func handle(_ request: TickerHTTPRequest) async -> TickerHTTPResponse {
        // A phone camera that opens an old QR, or this address typed in a browser, gets a plain
        // page that says what to do instead of a bare "forbidden". The page holds no data.
        if Self.isBrowserVisit(request) { return Self.browserPage }
        let response: TickerHTTPResponse
        do {
            response = try await route(request)
        } catch let error as MobileFailure {
            response = Self.failure(error)
        } catch {
            response = Self.failure(.invalid)
        }
        Self.log.notice("mobile \(request.method, privacy: .public) \(Self.route(request.path), privacy: .public) -> \(response.statusCode, privacy: .public) loopback=\(request.isLoopback, privacy: .public)")
        return response
    }

    private static let log = Logger(subsystem: "com.tiago.minibox", category: "mobile")

    /// The path with ids replaced, so the log shows the route and never a card id.
    nonisolated static func route(_ path: String) -> String {
        path.split(separator: "/").map { UUID(uuidString: String($0)) == nil && $0.count < 40 ? String($0) : ":id" }
            .joined(separator: "/")
    }

    private func route(_ request: TickerHTTPRequest) async throws -> TickerHTTPResponse {
        guard request.isLoopback, request.headers["origin"] == nil, request.headers["cookie"] == nil else {
            throw MobileFailure.forbidden
        }
        guard request.body.count <= Self.limit else { throw MobileFailure.tooLarge }
        guard request.method != "GET" || request.body.isEmpty,
              String(data: request.body, encoding: .utf8) != nil else { throw MobileFailure.invalid }
        if request.method == "POST", request.path == "/api/pair" {
            let enrollment = try JSONDecoder().decode(TickerMobilePairingStore.Enrollment.self, from: request.body)
            let (device, token) = try pairing.pair(enrollment)
            return .json(["hub_id": pairing.hubID.uuidString, "hub_name": pairing.hubName,
                          "device_id": device.id.uuidString, "bearer_token": token,
                          "granted_scopes": device.scopes, "expires_at": device.expiresAt.ISO8601Format(),
                          "protocol_generation": generation, "mobile_version": 1] as JSON)
        }
        let device = try pairing.authenticate(request.headers["authorization"])
        func require(_ scope: String) throws {
            guard device.scopes.contains(scope) else { throw MobileFailure.forbidden }
        }
        if request.method == "GET", request.path == "/api/v1/capabilities" {
            return .json(["protocol_generation": generation, "mobile_version": 1, "hub_name": pairing.hubName,
                          "granted_scopes": device.scopes, "max_body_bytes": Self.limit,
                          "supports_decision_sheet": true, "supports_visual_mock": true] as JSON,
                         extraHeaders: ["X-MiniBox-Protocol-Generation": String(generation)])
        }
        let path = request.path.components(separatedBy: "/")
        guard path.count >= 3, path[0].isEmpty, path[1] == "api",
              path.dropFirst(2).allSatisfy(Self.validSegment) else { throw MobileFailure.missing }
        switch (request.method, path[2], path.count, path.last) {
        case ("GET", "items", 3, _):
            try require("radar.read")
            syncBoard()
            guard store.lastPersistenceError == nil else { throw MobileFailure.persistence }
            let current = try store.activeItems.map { try summary($0, archived: false, device: device) }
            let history = try archived.map { try summary($0, archived: true, device: device) }
            return .json(["epoch": epoch.uuidString, "cursor": cursor, "revision": revision,
                          "server_time": Date().ISO8601Format(), "active": current, "archived": history] as JSON)
        case ("GET", "items", 5, "evidence"):
            try require("radar.read")
            let item = try find(path[3])
            let body = canonicalBody(item)
            let revision = try fingerprint(item, archived: isArchived(item))
            if let match = request.headers["if-match"], match != "\"\(revision)\"" { throw MobileFailure.conflict }
            return .json(["item_id": item.id.uuidString, "revision": revision,
                          "canonical_body": body, "body_digest": MiniBoxContextVault.sha256Hex(body),
                          "source": item.source, "updated_at": item.updatedAt.ISO8601Format(),
                          "thread_messages": conversation(item, privateTurns: device.scopes.contains("conversation.sync"))] as JSON)
        case ("POST", "items", 5, "chat"):
            try require("radar.read")
            try require("conversation.sync")
            let item = try find(path[3])
            let fields = try JSONDecoder().decode([String: String].self, from: request.body)
            guard let id = fields["id"].flatMap(UUID.init(uuidString:)),
                  let role = fields["role"], role == "question" || role == "answer",
                  let text = fields["text"], !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                  let date = fields["timestamp"].flatMap({ try? Date($0, strategy: .iso8601) }),
                  date <= Date().addingTimeInterval(300) else { throw MobileFailure.invalid }
            let turn = TickerCoPilotTurn(id: id, role: role == "question" ? .human : .agent, text: text,
                                          modelLabel: role == "question" ? "Você · privado" : "Sua IA · iPhone", timestamp: date)
            guard store.history.append(card: item.id.uuidString, agent: item.conversationAgent, turn: turn) else {
                throw MobileFailure.persistence
            }
            return .json(["ok": true])
        case ("GET", "events", 4, "stream"):
            try require("radar.read")
            return events(device, lastID: request.headers["last-event-id"])
        case ("PUT", "items", 5, "archive"):
            try require("archive.write")
            return try archive(request, device, path[3])
        case ("POST", "interactions", 5, "challenge"):
            try require("decision.respond")
            return try challenge(request, device, path[3])
        case ("POST", "interactions", 5, "respond"):
            try require("decision.respond")
            return try await respond(request, device, path[3])
        case ("GET", "operations", 4, _):
            try require("radar.read")
            guard let id = UUID(uuidString: path[3]) else { throw MobileFailure.invalid }
            guard let operation = pairing.operation(id), operation.deviceID == device.id else {
                return .json(["operation_id": id.uuidString, "status": "unknown", "state": "unknown"])
            }
            return outcome(id, operation, lookup: true)
        case ("GET", "previews", 6, _) where path[4] == "assets":
            try require("preview.read")
            let item = try find(path[3], activeOnly: true)
            guard let mock = item.visual?.visualMock,
                  let variant = mock.variants.first(where: { $0.id == path[5] }) else { throw MobileFailure.missing }
            return try asset(mock, variant)
        default: throw MobileFailure.missing
        }
    }

    private nonisolated static func validSegment(_ s: String) -> Bool {
        !s.isEmpty && s != "." && s != ".." && s.utf8.allSatisfy {
            (65...90).contains($0) || (97...122).contains($0) || (48...57).contains($0) || [45, 46, 58, 95, 126].contains($0)
        }
    }

    private func conversation(_ item: TickerItem, privateTurns: Bool) -> [JSON] {
        let events = store.history.timeline(item.id.uuidString)
        if events.isEmpty { return item.interaction?.threadMessages.map { $0.toDictionary() } ?? [] }
        return events.compactMap { event in
            guard privateTurns || !event.kind.isPrivate else { return nil }
            let label = event.choice == event.text || event.choice.isEmpty ? "" : event.choice + " · "
            return ["id": event.id, "role": event.kind.rawValue, "author": event.author,
                    "text": label + event.text, "timestamp": event.date.ISO8601Format()]
        }
    }

    private func find(_ value: String, activeOnly: Bool = false) throws -> TickerItem {
        guard let id = UUID(uuidString: value) else { throw MobileFailure.missing }
        if let item = store.items.first(where: { $0.id == id && !$0.isExpired() }) { return item }
        if !activeOnly, let item = store.archivedItems.first(where: { $0.id == id }) { return item }
        throw MobileFailure.missing
    }

    private func isArchived(_ item: TickerItem) -> Bool {
        store.archivedItems.contains { $0.id == item.id }
    }

    private func canonicalBody(_ item: TickerItem) -> String {
        var parts: [String] = []
        for text in [item.details, item.fullContent].compactMap({ $0 }) where !text.isEmpty && !parts.contains(text) {
            parts.append(text)
        }
        return parts.isEmpty ? item.text : parts.joined(separator: "\n\n")
    }

    private static func hash(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    private func fingerprint(_ item: TickerItem, archived: Bool) throws -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        var bytes = try encoder.encode(item)
        // Disk-backed variants can be replaced at the same path with the same size.
        // Bind the actual bytes to review and fail stale if the asset disappears.
        if let mock = item.visual?.visualMock {
            for variant in mock.variants {
                guard case .imageFile = variant.payload else { continue }
                if let data = try? asset(mock, variant).body { bytes.append(contentsOf: SHA256.hash(data: data)) }
            }
        }
        bytes.append(contentsOf: store.history.latestEventID(item.id.uuidString).utf8)
        bytes.append(archived ? 1 : 0)
        if let status = item.interaction?.effectiveStatus { bytes.append(contentsOf: status.rawValue.utf8) }
        return Self.hash(bytes)
    }

    private func roundHash(_ item: TickerItem) -> String? {
        guard let interaction = item.interaction else { return nil }
        let token = interaction.threadMessages.last?.id.uuidString ?? ""
        return MiniBoxContextVault.sha256Hex("\(item.id.uuidString)|\(interaction.interactionID)|\(token)")
    }

    /// Whether this device may send answers for the card (the same test decides which actions it receives).
    private func canSendAnswers(_ item: TickerItem, archived: Bool, device: Device) -> Bool {
        !archived && item.isAnswerablePendingInteraction && device.scopes.contains("decision.respond")
            && item.interaction?.ownerPrincipalID.isEmpty == false
    }

    /// The shared archive rule seen from one device: options it cannot send do not count.
    private func archiveQuestion(_ item: TickerItem, archived: Bool, device: Device) -> MiniBoxArchiveQuestion {
        let sendable = canSendAnswers(item, archived: archived, device: device) ? item.archiveOptionCount : 0
        return item.archiveQuestion(optionCount: sendable)
    }

    private func summary(_ item: TickerItem, archived: Bool, device: Device) throws -> JSON {
        let interaction = item.interaction
        var actions: [JSON] = []
        if canSendAnswers(item, archived: archived, device: device), let interaction {
            actions = interaction.actions.map { action in
                var result = action.toDictionary()
                result["requires_confirmation"] = action.requiresConfirmation
                result["is_high_stakes"] = action.requiresConfirmation || TickerProtocolContract.requiresEvidence(for: item)
                return result
            }
        }
        var date = archiveDates[item.id]
        if archived, let stream = item.streamID {
            let key = TickerStore.remoteArchiveKey(streamID: stream, dedupeKey: item.dedupeKey,
                                                   channel: item.channel, source: item.source, text: item.text)
            date = store.archivedRemoteFingerprints[key]?.archivedAt ?? date
        }
        let expiry = [item.expiresAt, interaction?.expiresAt].compactMap { $0 }.min()
        let itemRevision = try fingerprint(item, archived: archived)
        var result: JSON = [
            "id": item.id.uuidString, "revision": itemRevision,
            "source": item.source, "channel": item.channel, "text": item.text, "details": item.details as Any,
            "priority": item.priority.rawValue, "updated_at": item.updatedAt.ISO8601Format(),
            "is_read": item.isRead, "is_pinned": item.isPinned, "archived_at": date?.ISO8601Format() as Any,
            "has_pending_interaction": item.hasPendingInteraction, "interaction_id": interaction?.interactionID as Any,
            "round_hash": roundHash(item) as Any, "expires_at": expiry?.ISO8601Format() as Any, "actions": actions,
            "interaction_status": interaction?.effectiveStatus.rawValue as Any,
            "archive_question": archiveQuestion(item, archived: archived, device: device).rawValue,
            "receipt_phase": interaction?.agentReceipt?.phase.rawValue as Any,
            "receipt_detail": interaction?.agentReceipt?.detail as Any,
            "body_digest": MiniBoxContextVault.sha256Hex(canonicalBody(item)), "is_remote_stream": item.streamID != nil,
            "visual_mock": NSNull(),
            "decision_sheet": NSNull()
        ]
        if let sheet = interaction?.decisionSheet, !archived {
            let itemsJSON: [JSON] = sheet.items.map { d in
                var entry: JSON = [
                    "id": d.id,
                    "title": d.title,
                    "recommendation": d.recommendation,
                    "stakes": d.stakes.rawValue,
                    "evidence": d.evidence
                ]
                if let meaning = d.meaning { entry["meaning"] = meaning }
                if let ifAccept = d.ifAccept { entry["if_accept"] = ifAccept }
                if let ifOpposite = d.ifOpposite { entry["if_opposite"] = ifOpposite }
                if let acceptLabel = d.acceptLabel { entry["accept_label"] = acceptLabel }
                if let oppositeLabel = d.oppositeLabel { entry["opposite_label"] = oppositeLabel }
                return entry
            }
            var sheetJSON: JSON = [
                "preselect_normal_recommendations": sheet.preselectNormalRecommendations,
                "items": itemsJSON
            ]
            if let title = sheet.title { sheetJSON["title"] = title }
            if let summary = sheet.summary { sheetJSON["summary"] = summary }
            result["decision_sheet"] = sheetJSON
        }
        if let mock = item.visual?.visualMock, device.scopes.contains("preview.read"), !archived {
            let variants: [JSON] = mock.variants.compactMap { variant in
                guard Self.validSegment(variant.id), let data = try? asset(mock, variant).body else { return nil }
                let format = variant.payload.mimeType.split(separator: "/").last?.prefix(while: { $0.isLetter })
                return ["id": variant.id, "asset_id": variant.id, "label": variant.label,
                        "format": String(format ?? ""), "mime_type": variant.payload.mimeType,
                        "byte_count": data.count, "sha256": Self.hash(data)]
            }
            if !variants.isEmpty {
                result["visual_mock"] = ["review_id": mock.mockID, "revision": Int(itemRevision.prefix(12), radix: 16) ?? 0,
                                         "title": mock.title as Any,
                                         "variants": variants, "viewport_width": mock.viewport.width,
                                         "viewport_height": mock.viewport.height, "default_variant_id": mock.defaultVariantID,
                                         "allow_pins": item.streamID == nil && mock.allowPins] as JSON
            }
        }
        return result
    }

    private func asset(_ mock: TickerParsedVisualMock, _ variant: TickerParsedVisualMockVariant) throws -> TickerHTTPResponse {
        let data: Data
        let payload = variant.payload
        let markup = TickerVisualMockIngestion.maxMarkupBytes
        guard payload.byteCount > 0, payload.byteCount <= TickerVisualMockIngestion.maxImageBytes else {
            throw MobileFailure.missing
        }
        switch payload {
        case .html(let text), .svg(let text):
            guard payload.byteCount <= markup else { throw MobileFailure.missing }
            data = Data(text.utf8)
        case .imageBase64(let encoded, let format, _):
            guard let decoded = Data(base64Encoded: encoded), TickerVisualMockIngestion.detectAssetFormat(from: decoded) == format
            else { throw MobileFailure.missing }
            data = decoded
        case .imageFile(let path, let format, let count, _):
            guard Self.validSegment(mock.mockID), Self.validSegment(variant.id) else { throw MobileFailure.missing }
            let expected = TickerVisualMockIngestion.defaultAssetsDirectory
                .appendingPathComponent(mock.mockID).appendingPathComponent("\(variant.id).\(format.fileExtension)")
            guard path == expected.path else { throw MobileFailure.missing }
            let fd = open(expected.path, O_RDONLY | O_NOFOLLOW_ANY | O_NONBLOCK | O_CLOEXEC)
            guard fd >= 0 else { throw MobileFailure.missing }
            let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
            defer { try? handle.close() }
            var info = stat()
            guard fstat(fd, &info) == 0, info.st_mode & S_IFMT == S_IFREG, info.st_size == count,
                  info.st_nlink == 1, info.st_uid == geteuid(),
                  let bytes = try handle.read(upToCount: count), TickerVisualMockIngestion.detectAssetFormat(from: bytes) == format
            else { throw MobileFailure.missing }
            data = bytes
        }
        guard data.count == payload.byteCount, payload.mimeType != "image/svg+xml" || data.count <= markup else {
            throw MobileFailure.missing
        }
        return .init(statusCode: 200, statusText: "OK", contentType: payload.mimeType, body: data,
                     extraHeaders: ["Content-Security-Policy": "sandbox; default-src 'none'; style-src 'unsafe-inline'; img-src data:",
                                    "X-Content-Type-Options": "nosniff"])
    }

    // MARK: Durable operation identities

    private func outcome(_ id: UUID, _ op: Operation, lookup: Bool = false, replay: Bool = false) -> TickerHTTPResponse {
        var body: JSON = ["operation_id": id.uuidString, "status": op.status]
        body["idempotent"] = replay
        body["state"] = op.status
        body["item_id"] = op.itemID?.uuidString
        body["cursor"] = op.cursor
        body["receipt_phase"] = op.receiptPhase
        body["response_id"] = op.responseID
        body["revision"] = op.revision
        body["archived"] = op.archived
        return .json(body, statusCode: lookup ? 200 : op.httpStatus, statusText: op.httpStatus >= 400 && !lookup ? "Error" : "OK")
    }

    private func previous(_ id: UUID, device: Device, digest: String) throws -> TickerHTTPResponse? {
        guard let op = pairing.operation(id) else { return nil }
        guard op.deviceID == device.id, op.digest == digest else { throw MobileFailure.conflict }
        return outcome(id, op, replay: true)
    }

    private func finish(_ id: UUID, _ op: Operation, code: Int, item: TickerItem? = nil) throws -> TickerHTTPResponse {
        var result = op
        result.httpStatus = code
        result.status = code == 200 ? "accepted" : (code == 202 ? "unknown" : "rejected")
        if let item {
            let archived = isArchived(item)
            syncBoard()
            result.cursor = cursor
            result.itemID = item.id
            if op.round != nil { result.receiptPhase = item.interaction?.agentReceipt?.phase.rawValue ?? "saved" }
            result.revision = try fingerprint(item, archived: archived)
            if op.round == nil { result.archived = archived }
            else { result.responseID = item.interaction?.response?.id.uuidString }
        }
        try pairing.saveOperation(id, result)
        return outcome(id, result)
    }

    private struct Archive: Decodable {
        let archived: Bool
        let operation_id: UUID
        let expected_revision: String
        /// The phone asked "Arquivar sem decidir?" and the person said yes. Only an answerable round needs it.
        let confirmed_open_question: Bool?
    }

    private func archive(_ request: TickerHTTPRequest, _ device: Device, _ value: String) throws -> TickerHTTPResponse {
        let command = try JSONDecoder().decode(Archive.self, from: request.body)
        let id = command.operation_id
        let digest = MiniBoxContextVault.sha256Hex("archive|\(value)|\(command.archived)|\(command.expected_revision)")
        if let prior = try previous(id, device: device, digest: digest) { return prior }
        let item = try find(value)
        let op = Operation(deviceID: device.id, digest: digest, round: nil)
        let archived = isArchived(item)
        guard try fingerprint(item, archived: archived) == command.expected_revision,
              // MiniBoxArchivePolicy: a question that cannot be answered never blocks archive.
              !command.archived || MiniBoxArchivePolicy.allowsArchive(archiveQuestion(item, archived: archived, device: device),
                                                                     confirmed: command.confirmed_open_question == true),
              command.archived || !archived || store.items.count < TickerStore.maxStoredItems else {
            return try finish(id, op, code: 409)
        }
        if archived != command.archived {
            try pairing.saveOperation(id, op)
            let saved = command.archived ? store.archive(id: item.id) != nil : store.restoreArchived(id: item.id)
            guard saved else { return try finish(id, op, code: 503) }
            syncBoard()
        }
        return try finish(id, op, code: 200, item: find(value))
    }

    // MARK: Signed responses

    private struct ChallengeRequest: Decodable {
        let operation_id: UUID
        let action_id: String
        let expected_revision: String
        let expected_round_hash: String
        let payload_sha256: String
    }

    private struct Challenge {
        let deviceID: UUID
        let interactionID: String
        let request: ChallengeRequest
        let bytes: Data
        let expiry: Date
    }

    private func pending(_ interactionID: String, action: String, revision: String, round: String) throws -> TickerItem {
        guard let item = store.item(interactionID: interactionID), let state = item.interaction,
              !state.ownerPrincipalID.isEmpty, state.interactionID == interactionID,
              item.isAnswerablePendingInteraction, !item.isExpired(), !state.isExpiredNow,
              state.actions.contains(where: { $0.id == action }), roundHash(item) == round,
              try fingerprint(item, archived: false) == revision, !pairing.isReserved(round) else {
            throw MobileFailure.conflict
        }
        if let stream = item.streamID, state.ownerPrincipalID != "stream:\(stream.uuidString)" {
            throw MobileFailure.forbidden
        }
        if TickerProtocolContract.requiresEvidence(for: item),
           TickerProtocolContract.isInsufficientEvidence(canonicalBody(item)) { throw MobileFailure.unsupported }
        return item
    }

    private func challenge(_ request: TickerHTTPRequest, _ device: Device, _ interaction: String) throws -> TickerHTTPResponse {
        let command = try JSONDecoder().decode(ChallengeRequest.self, from: request.body)
        let now = Date()
        challenges = challenges.filter { $0.value.expiry > now }
        guard challenges.count < 256 else { throw MobileFailure.rateLimited }
        guard command.payload_sha256.utf8.count == 64, command.payload_sha256 == command.payload_sha256.lowercased(),
              command.payload_sha256.allSatisfy(\.isHexDigit) else {
            throw MobileFailure.invalid
        }
        guard pairing.operation(command.operation_id) == nil else { throw MobileFailure.conflict }
        _ = try pending(interaction, action: command.action_id, revision: command.expected_revision, round: command.expected_round_hash)
        let nonce = TickerMobilePairingStore.random()
        let id = UUID()
        let expiry = now.addingTimeInterval(30)
        let fields = [pairing.hubID, device.id, command.operation_id].map { $0.uuidString.lowercased() }
            + [interaction, command.expected_revision, command.expected_round_hash, command.payload_sha256]
        var bytes = TickerMobilePairingStore.framed(Data("minibox.mobile.challenge".utf8))
        withUnsafeBytes(of: UInt32(1).bigEndian) { bytes.append(contentsOf: $0) }
        for field in fields.map({ Data($0.utf8) }) + [nonce] {
            bytes += TickerMobilePairingStore.framed(field)
        }
        challenges[id] = Challenge(deviceID: device.id, interactionID: interaction, request: command, bytes: bytes, expiry: expiry)
        return .json(["challenge_id": id.uuidString, "nonce_base64": nonce.base64EncodedString(),
                      "expires_at": expiry.ISO8601Format(), "canonical_bytes_to_sign_base64": bytes.base64EncodedString()])
    }

    private struct Decision: Decodable {
        let choice: String
        let note: String?
    }

    private struct Answer: Decodable {
        let operation_id: UUID
        let challenge_id: UUID
        let signature_base64: Data
        let action_id: String
        let input_text: String?
        let selected_variant_id: String?
        let visual_pins: [TickerParsedVisualPin]?
        let decision_answers: [String: Decision]?
        let expected_revision: String
        let expected_round_hash: String
    }

    private func respond(_ request: TickerHTTPRequest, _ device: Device, _ interaction: String) async throws -> TickerHTTPResponse {
        guard var payload = try JSONSerialization.jsonObject(with: request.body) as? JSON else { throw MobileFailure.invalid }
        let answer = try JSONDecoder().decode(Answer.self, from: JSONSerialization.data(withJSONObject: payload))
        let id = answer.operation_id
        // The command hash covers exactly the action and supplied optional values.
        // The other fields are bound separately in the signed envelope.
        for key in ["operation_id", "challenge_id", "signature_base64", "expected_revision", "expected_round_hash"] {
            payload[key] = nil
        }
        guard Set(payload.keys).isSubset(of: ["action_id", "input_text", "selected_variant_id", "visual_pins", "decision_answers"])
        else { throw MobileFailure.invalid }
        let hash = Self.hash(try JSONSerialization.data(withJSONObject: payload, options: [.sortedKeys, .withoutEscapingSlashes]))
        let digest = MiniBoxContextVault.sha256Hex("respond|\(interaction)|\(answer.expected_revision)|\(answer.expected_round_hash)|\(hash)")
        if let prior = try previous(id, device: device, digest: digest) { return prior }
        guard let challenge = challenges[answer.challenge_id], challenge.deviceID == device.id else {
            throw MobileFailure.forbidden
        }
        challenges[answer.challenge_id] = nil
        guard challenge.expiry > Date() else { throw MobileFailure.expired }
        let command = challenge.request
        guard challenge.interactionID == interaction, command.operation_id == id,
              command.action_id == answer.action_id, command.payload_sha256 == hash else { throw MobileFailure.forbidden }
        let key = try P256.Signing.PublicKey(derRepresentation: device.publicKey)
        let raw = answer.signature_base64
        let signature = (try? P256.Signing.ECDSASignature(derRepresentation: raw))
            ?? (try? P256.Signing.ECDSASignature(rawRepresentation: raw))
        guard let signature, key.isValidSignature(signature, for: challenge.bytes) else { throw MobileFailure.forbidden }
        guard command.expected_revision == answer.expected_revision, command.expected_round_hash == answer.expected_round_hash
        else { throw MobileFailure.conflict }
        let op = Operation(deviceID: device.id, digest: digest, round: command.expected_round_hash)
        let item: TickerItem
        do {
            item = try pending(interaction, action: answer.action_id, revision: answer.expected_revision, round: answer.expected_round_hash)
        } catch let error as MobileFailure { return try finish(id, op, code: error.rawValue) }
        let pins = answer.visual_pins ?? []
        let mock = item.visual?.visualMock
        let variants = Set(mock?.variants.map(\.id) ?? [])
        let input = answer.input_text?.trimmingCharacters(in: .whitespacesAndNewlines)
        var answers: [String: String] = [:]
        var structuredDecisionAnswers: [String: TickerDecisionItemAnswer] = [:]
        for (name, decision) in answer.decision_answers ?? [:] {
            let note = decision.note?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            guard !name.isEmpty, let choice = TickerDecisionChoice(rawValue: decision.choice),
                  choice != .change || !note.isEmpty else { return try finish(id, op, code: 422) }
            answers[name] = note.isEmpty ? decision.choice : decision.choice + " · " + note
            structuredDecisionAnswers[name] = TickerDecisionItemAnswer(choice: choice, note: note.isEmpty ? nil : note)
        }
        if let sheet = item.interaction?.decisionSheet {
            let missing = sheet.items.contains { structuredDecisionAnswers[$0.id] == nil }
            let invalid = sheet.items.contains { structuredDecisionAnswers[$0.id]?.isValid == false }
            let allowedIDs = Set(sheet.items.map(\.id))
            let unknown = structuredDecisionAnswers.keys.contains { !allowedIDs.contains($0) }
            if missing || invalid || unknown { return try finish(id, op, code: 422) }
        }
        let resolvedInput: String? = if let input, !input.isEmpty {
            input
        } else if let sheet = item.interaction?.decisionSheet, !structuredDecisionAnswers.isEmpty {
            TickerDecisionSheetIngestion.formatSummary(answers: structuredDecisionAnswers, sheet: sheet)
        } else {
            nil
        }
        guard let action = item.interaction?.action(id: answer.action_id),
              !action.requiresInput || resolvedInput?.isEmpty == false || !pins.isEmpty || !structuredDecisionAnswers.isEmpty,
              answer.selected_variant_id.map(variants.contains) ?? true,
              pins.isEmpty || (mock?.allowPins == true && pins.allSatisfy { variants.contains($0.variantID) }),
              item.streamID == nil || ((resolvedInput?.count ?? 0) <= 500)
        else { return try finish(id, op, code: 422) }

        if item.streamID != nil {
            // External streams have no negotiated support for structured pin reviews.
            guard pins.isEmpty else { return try finish(id, op, code: 422) }
            // TickerDock consults this very same draft before it starts a send.
            let draft = store.decisions.draft(for: item)
            guard !draft.isSendingRemote, !draft.isSuperseded else { return try finish(id, op, code: 409) }
            try pairing.saveOperation(id, op)
            draft.isSendingRemote = true
            defer { draft.isSendingRemote = false }
            let result = await TickerRemoteStreamManager.shared.respond(to: item, actionID: action.id,
                inputText: resolvedInput, selectedVariantID: answer.selected_variant_id,
                decisionAnswers: structuredDecisionAnswers)
            switch result {
            case .success(let receipt):
                guard let updated = store.item(interactionID: interaction),
                      updated.interaction?.response?.id.uuidString == receipt.responseID else {
                    return try finish(id, op, code: 202)
                }
                return try finish(id, op, code: 200, item: updated)
            case .failure(.networkFailed): return try finish(id, op, code: 202)
            case .failure(.serverRejected(let code, _)):
                if code >= 500 { return try finish(id, op, code: 202) }
                return try finish(id, op, code: code == 409 ? 409 : 502)
            case .failure: return try finish(id, op, code: 502)
            }
        }

        try pairing.saveOperation(id, op)
        let result = TickerResponseBroker.shared.commitResponse(interactionID: interaction, actionID: action.id,
            inputText: resolvedInput, formValues: answers, selectedVariantID: answer.selected_variant_id,
            visualPins: pins, decisionAnswers: structuredDecisionAnswers, store: store)
        switch result {
        case .committed: return try finish(id, op, code: 200, item: store.item(interactionID: interaction))
        case .persistenceFailed: return try finish(id, op, code: 503)
        default: return try finish(id, op, code: 409)
        }
    }

    // MARK: Board invalidations

    private struct Stream {
        let device: Device
        let send: @Sendable (String) -> Void
        let close: @Sendable () -> Void
    }

    private func syncBoard() {
        guard store.lastPersistenceError == nil, active != store.items || archived != store.archivedItems ||
              historyRevision != store.history.revision else { return }
        let old = Set(archived.map(\.id))
        active = store.items
        archived = store.archivedItems
        historyRevision = store.history.revision
        let current = Set(archived.map(\.id))
        archiveDates = archiveDates.filter { current.contains($0.key) }
        for id in current.subtracting(old) { archiveDates[id] = Date() }
        revision += 1
        broadcast("id: \(cursor)\nevent: board.changed\ndata: {}\n\n")
    }

    private func observeBoard() {
        guard !observing else { return }
        observing = true
        withObservationTracking {
            _ = store.items
            _ = store.archivedItems
            _ = store.lastPersistenceError
            _ = store.history.revision
        } onChange: { [weak self] in
            // Observation fires before mutation. Wait for the synchronous save
            // and any rollback to settle, then re-arm in the same actor turn.
            Task { @MainActor in
                guard let self else { return }
                self.observing = false
                guard self.status.isRunning || !self.streams.isEmpty else { return }
                self.syncBoard()
                self.observeBoard()
            }
        }
    }

    private func broadcast(_ frame: String) {
        for (id, stream) in streams {
            if stream.device.expiresAt <= Date() {
                streams[id] = nil
                stream.close()
            } else { stream.send(frame) }
        }
    }

    private func events(_ device: Device, lastID: String?) -> TickerHTTPResponse {
        .sse { [weak self] send, close in
            guard let self, self.pairing.devices.contains(where: { $0.id == device.id }), device.expiresAt > Date() else {
                close()
                return {}
            }
            self.syncBoard()
            self.observeBoard()
            let id = UUID()
            self.streams[id] = Stream(device: device, send: send, close: close)
            if lastID != self.cursor { send("id: \(self.cursor)\nevent: reset\ndata: {}\n\n") }
            return { [weak self] in self?.streams[id] = nil }
        }
    }

    // MARK: IPv4-only operator transport

    private var heartbeat: Task<Void, Never>?

    public func start(port: Int) {
        guard !TickerInteractionRuntime.isRunningTests || listener !== Self.sharedListener else { return }
        stop()
        let reserved = port == TickerConfigStore.defaultPort || port == UserDefaults.standard.integer(forKey: TickerDefaultsKey.mcpPort)
        listener.start(port: reserved ? nil : port, external: false, queue: .main, name: "do celular",
                       ready: { [weak self] in self?.didBind() },
                       disconnected: { [weak self] in self?.disconnect() }) { [weak self] connection in
            guard let self, self.status.isRunning, self.connections.count < 64,
                  TickerMCPServer.isLoopbackEndpoint(connection.endpoint) else { connection.cancel(); return }
            let client = Connection(connection, server: self)
            self.connections[client.id] = client
            client.start()
        }
    }

    private func didBind() {
        epoch = UUID()
        syncBoard()
        observeBoard()
        heartbeat = Task { [weak self] in
            while !Task.isCancelled {
                do { try await Task.sleep(for: .seconds(15)) } catch { return }
                self?.broadcast(": heartbeat\n\n")
            }
        }
    }

    public func stop() {
        listener.stop()
        disconnect()
    }

    private func disconnect() {
        heartbeat?.cancel()
        heartbeat = nil
        for client in connections.values { client.close() }
        for stream in streams.values { stream.close() }
        streams.removeAll()
        challenges.removeAll()
        pairing.cancelPairing()
    }

    /// One request per connection. Reject ambiguous framing before dispatch.
    private static func parse(_ bytes: Data) throws -> TickerHTTPRequest? {
        guard let separator = bytes.range(of: Data("\r\n\r\n".utf8)) else {
            if bytes.count > limit { throw MobileFailure.tooLarge }
            return nil
        }
        guard separator.lowerBound <= limit, let header = String(data: bytes[..<separator.lowerBound], encoding: .utf8)
        else { throw MobileFailure.invalid }
        let lines = header.components(separatedBy: "\r\n")
        let first = lines[0].components(separatedBy: " ")
        guard first.count == 3, first[2] == "HTTP/1.1", ["GET", "POST", "PUT"].contains(first[0]) else {
            throw MobileFailure.invalid
        }
        var headers: [String: String] = [:]
        for line in lines.dropFirst() {
            guard let colon = line.firstIndex(of: ":"), line.rangeOfCharacter(from: .controlCharacters) == nil else {
                throw MobileFailure.invalid
            }
            let key = line[..<colon].lowercased()
            guard validSegment(key), key != "transfer-encoding", headers[key] == nil else { throw MobileFailure.invalid }
            headers[key] = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
        }
        let length = headers["content-length"] ?? "0"
        guard length.utf8.allSatisfy({ (48...57).contains($0) }), let count = Int(length) else { throw MobileFailure.invalid }
        guard count <= limit else { throw MobileFailure.tooLarge }
        let available = bytes.count - separator.upperBound
        guard available <= count else { throw MobileFailure.invalid }
        guard available == count else { return nil }
        return TickerHTTPRequest(method: first[0], path: first[1], headers: headers, body: Data(bytes.suffix(count)))
    }

    @MainActor private final class Connection {
        let id = UUID()
        let socket: NWConnection
        weak var server: TickerMobileOperatorServer?
        var buffer = Data()
        var pending = 0
        var teardown: TickerHTTPResponse.SSETeardown?
        var timeout: Task<Void, Never>?

        init(_ socket: NWConnection, server: TickerMobileOperatorServer) {
            self.socket = socket
            self.server = server
        }

        func start() {
            socket.stateUpdateHandler = { [weak self] state in
                if case .failed = state { Task { @MainActor in self?.close() } }
            }
            socket.start(queue: .main)
            timeout = Task { [weak self] in
                do { try await Task.sleep(for: .seconds(10)) } catch { return }
                self?.close()
            }
            receive()
        }

        func close() {
            timeout?.cancel()
            teardown?()
            teardown = nil
            server?.connections[id] = nil
            server = nil
            socket.cancel()
        }

        func receive() {
            socket.receive(minimumIncompleteLength: 1, maximumLength: limit) { [weak self] data, _, eof, error in
                Task { @MainActor in
                    guard let self, let server = self.server, let data, !data.isEmpty, error == nil else {
                        self?.close()
                        return
                    }
                    self.buffer.append(data)
                    do {
                        guard let request = try parse(self.buffer) else {
                            if eof { self.close() } else { self.receive() }
                            return
                        }
                        self.timeout?.cancel()
                        self.buffer.removeAll()
                        let response = await server.handle(request)
                        guard self.server != nil else { return }
                        self.reply(response)
                    } catch { self.reply(failure(error as? MobileFailure ?? .invalid)) }
                }
            }
        }

        func reply(_ response: TickerHTTPResponse) {
            var headers = ["HTTP/1.1 \(response.statusCode) \(response.statusText)", "Content-Type: \(response.contentType)",
                           "Cache-Control: no-store", "Connection: close"]
            headers += response.extraHeaders.map { "\($0.key): \($0.value)" }
            if response.sseStream == nil { headers.append("Content-Length: \(response.body.count)") }
            let prefix = Data((headers.joined(separator: "\r\n") + "\r\n\r\n").utf8)
            guard let stream = response.sseStream else {
                socket.send(content: prefix + response.body, completion: .contentProcessed { [weak self] _ in
                    Task { @MainActor in self?.close() }
                })
                return
            }
            send(prefix)
            teardown = stream({ [weak self] frame in
                Task { @MainActor in self?.send(Data(frame.utf8)) }
            }, { [weak self] in Task { @MainActor in self?.close() } })
            socket.receive(minimumIncompleteLength: 1, maximumLength: 1) { [weak self] _, _, _, _ in
                Task { @MainActor in self?.close() }
            }
        }

        func send(_ data: Data) {
            guard pending < 32 else { close(); return }
            pending += 1
            socket.send(content: data, completion: .contentProcessed { [weak self] error in
                Task { @MainActor in
                    self?.pending -= 1
                    if error != nil { self?.close() }
                }
            })
        }
    }
}
