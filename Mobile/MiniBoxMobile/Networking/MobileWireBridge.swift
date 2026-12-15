import Foundation
import MiniBoxSharedCore

// THE single alignment point between MiniBoxSharedCore (M1), TickerMobileOperatorServer (M2), and the iOS app (M3).
// All JSON payloads on the Mac Operator Hub wire use snake_case and ISO-8601 dates.

public enum MobileWireCoding {
    public static var decoder: JSONDecoder {
        MobileWireJSON.makeDecoder()
    }

    public static var encoder: JSONEncoder {
        MobileWireJSON.makeEncoder()
    }
}

// MARK: - Pairing

public struct MobilePairingOffer: Equatable, Sendable {
    public let origin: URL
    public let hubID: String
    public let hubName: String
    public let pairingSecret: Data
    public let expiresAt: Date
}

public enum MobilePairingOfferError: Error, Equatable, Sendable {
    case unreadable
    case unsupportedVersion(Int)
    case badOrigin(MobileOriginError)
    case badSecret
    case expired
}

// MARK: - M2 Snake-Case Wire Envelopes

public struct MobileQRWirePayload: Decodable, Sendable {
    public let version: Int
    public let origin: String
    public let hubID: String
    public let hubName: String
    public let pairingSecret: String
    public let expiresAt: Date

    enum CodingKeys: String, CodingKey {
        case version, origin
        case hubID = "hub_id"
        case hubName = "hub_name"
        case pairingSecret = "pairing_secret"
        case expiresAt = "expires_at"
    }
}

public struct MobileActionWire: Decodable, Sendable {
    public let id: String
    public let label: String
    public let style: String?
    public let requiresInput: Bool?
    public let requiresConfirmation: Bool?
    public let isHighStakes: Bool?

    enum CodingKeys: String, CodingKey {
        case id, label, style
        case requiresInput = "requires_input"
        case requiresConfirmation = "requires_confirmation"
        case isHighStakes = "is_high_stakes"
    }
}

public struct MobileDecisionItemSnakeWire: Decodable, Sendable {
    public let id: String
    public let title: String
    public let recommendation: String
    public let meaning: String?
    public let ifAccept: String?
    public let ifOpposite: String?
    public let acceptLabel: String?
    public let oppositeLabel: String?
    public let stakes: String
    public let evidence: [String]?

    enum CodingKeys: String, CodingKey {
        case id, title, recommendation, meaning, stakes, evidence
        case ifAccept = "if_accept"
        case ifOpposite = "if_opposite"
        case acceptLabel = "accept_label"
        case oppositeLabel = "opposite_label"
    }
}

public struct MobileDecisionSheetSnakeWire: Decodable, Sendable {
    public let title: String?
    public let summary: String?
    public let preselectNormalRecommendations: Bool?
    public let items: [MobileDecisionItemSnakeWire]

    enum CodingKeys: String, CodingKey {
        case title, summary, items
        case preselectNormalRecommendations = "preselect_normal_recommendations"
    }
}

public struct MobileVisualVariantSnakeWire: Decodable, Sendable {
    public let id: String
    public let label: String
    public let format: String
    public let byteCount: Int
    public let sha256: String

    enum CodingKeys: String, CodingKey {
        case id, label, format, sha256
        case byteCount = "byte_count"
    }
}

public struct MobileVisualMockSnakeWire: Decodable, Sendable {
    public let reviewID: String
    public let revision: Int
    public let viewportWidth: Int
    public let viewportHeight: Int
    public let allowPins: Bool
    public let variants: [MobileVisualVariantSnakeWire]

    enum CodingKeys: String, CodingKey {
        case revision, variants
        case reviewID = "review_id"
        case viewportWidth = "viewport_width"
        case viewportHeight = "viewport_height"
        case allowPins = "allow_pins"
    }
}

public struct MobileRadarItemSnakeWire: Decodable, Sendable {
    public let id: UUID
    public let revision: String
    public let source: String
    public let channel: String?
    public let text: String
    public let summary: String?
    public let details: String?
    public let updatedAt: Date
    public let archivedAt: Date?
    public let isRead: Bool?
    public let isPinned: Bool?
    public let hasPendingInteraction: Bool
    public let interactionID: String?
    public let roundHash: String?
    public let expiresAt: Date?
    public let actions: [MobileActionWire]?
    public let bodyDigest: String?
    public let decisionSheet: MobileDecisionSheetSnakeWire?
    public let visualMock: MobileVisualMockSnakeWire?
    public let receiptPhase: String?
    /// The round's own status ("pending", "expired", "responded"…). Absent from older Macs.
    public let interactionStatus: String?

    enum CodingKeys: String, CodingKey {
        case id, revision, source, channel, text, summary, details, actions
        case interactionStatus = "interaction_status"
        case updatedAt = "updated_at"
        case archivedAt = "archived_at"
        case isRead = "is_read"
        case isPinned = "is_pinned"
        case hasPendingInteraction = "has_pending_interaction"
        case interactionID = "interaction_id"
        case roundHash = "round_hash"
        case expiresAt = "expires_at"
        case bodyDigest = "body_digest"
        case decisionSheet = "decision_sheet"
        case visualMock = "visual_mock"
        case receiptPhase = "receipt_phase"
    }
}

public struct MobileBoardSnapshotSnakeWire: Decodable, Sendable {
    public let epoch: String?
    public let cursor: String
    public let serverTime: Date
    public let active: [MobileRadarItemSnakeWire]
    public let archived: [MobileRadarItemSnakeWire]

    enum CodingKeys: String, CodingKey {
        case epoch, cursor, active, archived
        case serverTime = "server_time"
    }
}

public struct MobileItemEvidenceSnakeWire: Decodable, Sendable {
    public let itemID: UUID
    public let revision: String
    public let canonicalBody: String
    public let threadMessages: [MobileConversationLine]?
    public let bodyDigest: String
    public let source: String
    public let updatedAt: Date?

    enum CodingKeys: String, CodingKey {
        case revision, source
        case itemID = "item_id"
        case canonicalBody = "canonical_body"
        case threadMessages = "thread_messages"
        case bodyDigest = "body_digest"
        case updatedAt = "updated_at"
    }
}

public struct MobileArchiveSnakeRequest: Encodable, Sendable {
    public let archived: Bool
    public let operationID: UUID
    public let expectedRevision: String
    /// Sent only for a round the phone showed as open: the person confirmed "Arquivar sem decidir?"
    /// (or saw it as expired). Omitted for every other card.
    public var confirmedOpenQuestion: Bool?

    enum CodingKeys: String, CodingKey {
        case archived
        case operationID = "operation_id"
        case expectedRevision = "expected_revision"
        case confirmedOpenQuestion = "confirmed_open_question"
    }
}

public struct MobileChallengeSnakeRequest: Encodable, Sendable {
    public let operationID: UUID
    public let actionID: String
    public let expectedRevision: String
    public let expectedRoundHash: String
    public let payloadSHA256: String

    enum CodingKeys: String, CodingKey {
        case operationID = "operation_id"
        case actionID = "action_id"
        case expectedRevision = "expected_revision"
        case expectedRoundHash = "expected_round_hash"
        case payloadSHA256 = "payload_sha256"
    }
}

public struct MobileChallengeSnakeResponse: Decodable, Sendable {
    public let challengeID: String
    public let nonceBase64: String
    public let expiresAt: Date
    public let canonicalBytesToSignBase64: String

    enum CodingKeys: String, CodingKey {
        case challengeID = "challenge_id"
        case nonceBase64 = "nonce_base64"
        case expiresAt = "expires_at"
        case canonicalBytesToSignBase64 = "canonical_bytes_to_sign_base64"
    }
}

public struct MobileVisualPinSnakeWire: Encodable, Sendable {
    public let number: Int
    public let variantID: String
    public let xPct: Double
    public let yPct: Double
    public let comment: String

    enum CodingKeys: String, CodingKey {
        case number, comment
        case variantID = "variant_id"
        case xPct = "x_pct"
        case yPct = "y_pct"
    }
}

public struct MobileDecisionAnswerSnakeWire: Encodable, Sendable {
    public let choice: String
    public let note: String?
}

public struct MobileSignedRespondSnakeRequest: Encodable, Sendable {
    public let operationID: UUID
    public let challengeID: String
    public let signatureBase64: String
    public let actionID: String
    public let inputText: String?
    public let selectedVariantID: String?
    public let visualPins: [MobileVisualPinSnakeWire]?
    public let decisionAnswers: [String: MobileDecisionAnswerSnakeWire]?
    public let expectedRevision: String
    public let expectedRoundHash: String

    enum CodingKeys: String, CodingKey {
        case operationID = "operation_id"
        case challengeID = "challenge_id"
        case signatureBase64 = "signature_base64"
        case actionID = "action_id"
        case inputText = "input_text"
        case selectedVariantID = "selected_variant_id"
        case visualPins = "visual_pins"
        case decisionAnswers = "decision_answers"
        case expectedRevision = "expected_revision"
        case expectedRoundHash = "expected_round_hash"
    }
}

public struct MobileSignedRespondSnakeResponse: Decodable, Sendable {
    public let operationID: UUID
    public let responseID: String?
    public let status: String
    public let receiptPhase: String?

    enum CodingKeys: String, CodingKey {
        case status
        case operationID = "operation_id"
        case responseID = "response_id"
        case receiptPhase = "receipt_phase"
    }
}

public enum MobileWireBridge {
    public static let supportedPairingVersion = 1

    /// Decodes a scanned QR string (accepts both M2 snake_case and M1 canonical camelCase QR payloads).
    public static func pairingOffer(fromQR string: String, now: Date = .now) throws -> MobilePairingOffer {
        // The Mac's QR is a link so the iPhone camera opens this app: minibox-mobile://pair?p=<base64url JSON>.
        if let components = URLComponents(string: string), components.scheme == "minibox-mobile", components.host == "pair" {
            guard let packed = components.queryItems?.first(where: { $0.name == "p" })?.value,
                  let json = Data(base64URL: packed), let text = String(data: json, encoding: .utf8) else {
                throw MobilePairingOfferError.unreadable
            }
            return try pairingOffer(fromQR: text, now: now)
        }
        if let snake = try? MobileWireCoding.decoder.decode(MobileQRWirePayload.self, from: Data(string.utf8)) {
            return try pairingOffer(version: snake.version, origin: snake.origin, hubID: snake.hubID,
                                    hubName: snake.hubName, secret: snake.pairingSecret,
                                    expiresAt: snake.expiresAt, now: now)
        }
        guard let canonical = try? MobilePairingQRPayload.parse(from: string) else {
            throw MobilePairingOfferError.unreadable
        }
        return try pairingOffer(version: canonical.version, origin: canonical.origin, hubID: canonical.hubID.uuidString,
                                hubName: canonical.hubName, secret: canonical.pairingSecret,
                                expiresAt: canonical.expiresAt, now: now)
    }

    /// Manual fallback: the Tailscale URL plus the long code shown under the QR on the Mac, in groups split by spaces.
    public static func pairingOffer(manualOrigin: String, manualCode: String, now: Date = .now) throws -> MobilePairingOffer {
        // Spaces only: "-" is part of the base64url code.
        let compact = manualCode.filter { !$0.isWhitespace }
        return try pairingOffer(version: supportedPairingVersion, origin: manualOrigin, hubID: "",
                                hubName: "Mac", secret: compact, expiresAt: now.addingTimeInterval(90),
                                now: now)
    }

    private static func pairingOffer(version: Int, origin: String, hubID: String, hubName: String, secret: String,
                                     expiresAt: Date, now: Date) throws -> MobilePairingOffer {
        guard version == supportedPairingVersion else { throw MobilePairingOfferError.unsupportedVersion(version) }
        let url: URL
        do {
            url = try MobileOriginPolicy.canonicalOrigin(origin, requireTailnet: true)
        } catch let error as MobileOriginError {
            throw MobilePairingOfferError.badOrigin(error)
        }
        guard let secretData = Data(base64URL: secret), secretData.count >= 32 else { throw MobilePairingOfferError.badSecret }
        guard expiresAt > now else { throw MobilePairingOfferError.expired }
        return MobilePairingOffer(origin: url, hubID: hubID, hubName: hubName, pairingSecret: secretData, expiresAt: expiresAt)
    }

    // MARK: Board

    public static func board(from wire: MobileBoardSnapshotSnakeWire) -> MobileBoard {
        let activeCards = wire.active.map { card(from: $0, isArchived: false) }
        let archivedCards = wire.archived.map { card(from: $0, isArchived: true) }
        return MobileBoard(active: activeCards,
                           archived: archivedCards,
                           activeAgents: nil,
                           serverTime: wire.serverTime,
                           cursor: wire.cursor)
    }

    public static func card(from wire: MobileRadarItemSnakeWire, isArchived: Bool) -> MobileRadarCard {
        let mappedActions: [MobileRadarAction] = (wire.actions ?? []).map { action in
            let style = (action.style ?? "secondary").lowercased()
            let role: MobileActionRole = style == "destructive" ? .destructive : (style == "primary" ? .primary : .secondary)
            let highStakes = (action.isHighStakes == true) || (action.requiresConfirmation == true) || role == .destructive
            return MobileRadarAction(
                id: action.id,
                label: action.label,
                role: role,
                requiresHold: highStakes,
                requiresEvidence: highStakes,
                requiresInput: action.requiresInput == true
            )
        }
        return MobileRadarCard(
            id: wire.id,
            revision: wire.revision,
            source: wire.source,
            title: wire.text,
            summary: wire.summary ?? wire.details,
            createdAt: wire.updatedAt,
            updatedAt: wire.updatedAt,
            isPendingDecision: wire.hasPendingInteraction && !isArchived,
            interactionID: wire.interactionID,
            roundID: wire.roundHash,
            expiresAt: wire.expiresAt,
            actions: mappedActions,
            bodyDigest: wire.bodyDigest,
            decisionSheet: wire.decisionSheet.map(decisionSheet(from:)),
            visualMock: wire.visualMock.map(visualMock(from:)),
            receiptPhase: wire.receiptPhase.flatMap(MobileReceiptPhase.init(rawValue:)),
            // MiniBoxArchivePolicy: every active card can be archived; an answerable round only asks first.
            canArchive: !isArchived && wire.archivedAt == nil,
            isArchived: isArchived || wire.archivedAt != nil,
            isRead: wire.isRead, isPinned: wire.isPinned,
            roundStatus: wire.interactionID == nil ? nil : wire.interactionStatus
        )
    }

    public static func evidence(from wire: MobileItemEvidenceSnakeWire) -> MobileEvidence {
        MobileEvidence(itemID: wire.itemID, revision: wire.revision, digest: wire.bodyDigest,
                       body: wire.canonicalBody, sourceLabel: wire.source, capturedAt: wire.updatedAt,
                       conversation: wire.threadMessages)
    }

    public static func decisionSheet(from wire: MobileDecisionSheetSnakeWire) -> MobileDecisionSheet {
        MobileDecisionSheet(
            title: wire.title ?? "Decisões",
            summary: wire.summary,
            preselectNormalRecommendations: wire.preselectNormalRecommendations ?? true,
            items: wire.items.map { item in
                MobileDecisionItem(id: item.id, title: item.title, recommendation: item.recommendation,
                                   meaning: item.meaning, ifAccept: item.ifAccept, ifOpposite: item.ifOpposite,
                                   acceptLabel: item.acceptLabel, oppositeLabel: item.oppositeLabel,
                                   isHighStakes: item.stakes.lowercased() != "normal",
                                   evidence: item.evidence ?? [])
            }
        )
    }

    public static func visualMock(from wire: MobileVisualMockSnakeWire) -> MobileVisualMock {
        MobileVisualMock(
            reviewID: wire.reviewID,
            revision: String(wire.revision),
            viewportWidth: Double(wire.viewportWidth),
            viewportHeight: Double(wire.viewportHeight),
            variants: wire.variants.prefix(4).compactMap { variant in
                guard let kind = MobileVisualMockKind(rawValue: variant.format.lowercased()) else { return nil }
                return MobileVisualVariant(id: variant.id, label: variant.label, kind: kind,
                                           byteCount: variant.byteCount, sha256: variant.sha256.lowercased())
            },
            allowPins: wire.allowPins
        )
    }

    // MARK: Writes

    public static func archiveRequest(archived: Bool, operationID: UUID, revision: String,
                                      confirmedOpenQuestion: Bool? = nil) -> MobileArchiveSnakeRequest {
        MobileArchiveSnakeRequest(archived: archived, operationID: operationID, expectedRevision: revision,
                                  confirmedOpenQuestion: confirmedOpenQuestion)
    }

    public static func challengeRequest(operationID: UUID, actionID: String, revision: String,
                                        roundHash: String, bodySHA256: String) -> MobileChallengeSnakeRequest {
        MobileChallengeSnakeRequest(operationID: operationID, actionID: actionID,
                                    expectedRevision: revision, expectedRoundHash: roundHash,
                                    payloadSHA256: bodySHA256)
    }

    public static func decisionAnswersMap(_ choices: [String: MobileDecisionChoice],
                                          order: [MobileDecisionItem]) -> [String: MobileDecisionAnswerSnakeWire] {
        var map: [String: MobileDecisionAnswerSnakeWire] = [:]
        for item in order {
            guard let choice = choices[item.id] else { continue }
            map[item.id] = MobileDecisionAnswerSnakeWire(choice: choice.wireValue, note: choice.note)
        }
        return map
    }

    public static func pinsWire(_ pins: [MobileVisualPin]) -> [MobileVisualPinSnakeWire] {
        pins.sorted { $0.number < $1.number }.map {
            MobileVisualPinSnakeWire(number: $0.number, variantID: $0.variantID,
                                     xPct: $0.xPct, yPct: $0.yPct, comment: $0.comment)
        }
    }

    public static func signedRespondRequest(challengeID: String, operationID: UUID, signature: Data,
                                            command: MobileRespondCommand) -> MobileSignedRespondSnakeRequest {
        MobileSignedRespondSnakeRequest(
            operationID: operationID,
            challengeID: challengeID,
            signatureBase64: signature.base64EncodedString(),
            actionID: command.actionID,
            inputText: command.inputText,
            selectedVariantID: command.selectedVariantID,
            visualPins: command.visualPins,
            decisionAnswers: command.decisionAnswers,
            expectedRevision: command.revision,
            expectedRoundHash: command.roundID ?? ""
        )
    }

    public static func receipt(from wire: MobileSignedRespondSnakeResponse) -> (operationID: UUID, responseID: String, phase: MobileReceiptPhase) {
        let phase = wire.receiptPhase.flatMap(MobileReceiptPhase.init(rawValue:))
            ?? (wire.status == "accepted" ? .saved : (wire.status == "rejected" ? .failed : .unknown))
        return (wire.operationID, wire.responseID ?? "", phase)
    }

    // MARK: Challenge verification

    /// Rebuilds the canonical, length-prefixed challenge bytes via `MiniBoxSharedCore.MobileCanonicalCrypto`
    /// and verifies exact match with the Hub's challenge before Secure Enclave signing.
    public static func verifiedChallengeBytes(_ challenge: MobileChallengeSnakeResponse, hubID: String, deviceID: String,
                                              interactionID: String, operationID: UUID, bodySHA256: String,
                                              revision: String, roundHash: String, now: Date = .now) -> Data? {
        guard challenge.expiresAt > now, challenge.expiresAt.timeIntervalSince(now) <= 35,
              let hubUUID = UUID(uuidString: hubID),
              let deviceUUID = UUID(uuidString: deviceID),
              let nonce = Data(base64Encoded: challenge.nonceBase64),
              let hubBytes = Data(base64Encoded: challenge.canonicalBytesToSignBase64) else {
            return nil
        }
        let expected = MobileCanonicalCrypto.buildChallengeBytes(
            hubID: hubUUID,
            deviceID: deviceUUID,
            operationID: operationID,
            interactionID: interactionID,
            revision: revision,
            roundHash: roundHash,
            payloadSHA256: bodySHA256,
            nonce: nonce
        )
        return expected == hubBytes ? expected : nil
    }

    public static func challengeID(_ challenge: MobileChallengeSnakeResponse) -> String { challenge.challengeID }
}

// MARK: - SSE framing

/// Thin adapter over `MiniBoxSharedCore.MobileSSELineParser` preserving the 8 KiB cap.
public struct MobileSSEFrameDecoder: Sendable {
    public static let maxFrameBytes = MobileSSELineParser.defaultMaxFrameBytes
    private var parser = MobileSSELineParser(maxFrameBytes: MobileSSEFrameDecoder.maxFrameBytes)

    public init() {}

    public enum Output: Equatable, Sendable {
        case boardChanged(id: String?)
        case reset(id: String?)
        case other
        case overflow
    }

    public mutating func feed(_ byte: UInt8) -> Output? {
        do {
            let frames = try parser.feed(data: Data([byte]))
            guard let frame = frames.first else { return nil }
            switch frame.event {
            case "board.changed": return .boardChanged(id: frame.id)
            case "reset": return .reset(id: frame.id)
            default: return .other
            }
        } catch MobileProtocolError.sseFrameTooLarge {
            return .overflow
        } catch {
            return nil
        }
    }
}

// MARK: - Encoding helpers

public extension Data {
    /// RFC 4648 §5 base64url without padding.
    init?(base64URL string: String) {
        var base64 = string.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        let remainder = base64.count % 4
        if remainder == 1 { return nil }
        if remainder > 0 { base64 += String(repeating: "=", count: 4 - remainder) }
        self.init(base64Encoded: base64)
    }

    var base64URLEncodedString: String {
        base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }
}
