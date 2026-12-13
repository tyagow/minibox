import Foundation
import MiniBoxSharedCore

// THE single alignment point between MiniBoxSharedCore wire DTOs (M1) and the app's own models.
//
// Every read of a `Mobile*` wire type's fields happens in this file. When M1 finalizes a field name,
// fix it here and nothing else changes. Assumed shapes (Swift property names; JSON is snake_case):
//
//   MobilePairingQRPayload      version, origin, hubID, hubName, pairingSecret (base64url), expiresAt
//   MobileBoardSnapshot         items, archived, activeAgents?, serverTime, cursor
//   MobileRadarItemSummary      id, revision, source, title, summary?, createdAt, updatedAt, isPending,
//                               interactionID?, roundID?, expiresAt?, actions, bodyDigest?, decisionSheet?,
//                               visualMock?, receiptPhase?, canArchive, isArchived
//   (action descriptor)         id, label, role, requiresHold, requiresEvidence, requiresInput
//   MobileItemEvidenceResponse  itemID, revision, digest, body, sourceLabel, capturedAt?
//   MobileArchiveRequest        (archived:operationID:revision:)
//   MobileChallengeRequest      (deviceID:operationID:actionID:revision:bodySHA256:)
//   MobileChallengeResponse     challengeID, challengeBytes (Data), nonce, expiresAt
//   MobileSignedRespondRequest  (challengeID:operationID:deviceID:command:signature:)
//   MobileSignedRespondResponse operationID, responseID, revision, receiptPhase
//   MobileDecisionSheetWire     title, summary?, preselectNormalRecommendations, items
//   MobileDecisionItemWire      id, title, recommendation, meaning?, ifAccept?, ifOpposite?,
//                               acceptLabel?, oppositeLabel?, stakes ("normal" | "high"), evidence?
//   MobileDecisionAnswerWire    (itemID:decision:note:)
//   MobileVisualMockManifest    reviewID, revision, viewportWidth, viewportHeight, allowPins, variants
//                               variant: id, label, kind, byteCount, sha256
//   MobileVisualPinWire         (id:number:variantID:xPct:yPct:comment:)
//   MobileCanonicalCrypto       challengeBytes(hubID:deviceID:interactionID:operationID:bodySHA256:revision:nonce:expiresAt:)
//   MobileSSELineParser         init(maxFrameBytes:), mutating feed(_ byte: UInt8) -> MobileSSEFrame?,
//                               didOverflow; frame: event, id?, data

public enum MobileWireCoding {
    public static var decoder: JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }

    public static var encoder: JSONEncoder {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return encoder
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

public enum MobileWireBridge {
    public static let supportedPairingVersion = 1

    /// Decodes a scanned QR string. Rejects non-canonical origins, wrong versions, short secrets and expiry.
    public static func pairingOffer(fromQR string: String, now: Date = .now) throws -> MobilePairingOffer {
        guard let payload = try? MobileWireCoding.decoder.decode(MobilePairingQRPayload.self, from: Data(string.utf8)) else {
            throw MobilePairingOfferError.unreadable
        }
        return try pairingOffer(version: payload.version, origin: payload.origin, hubID: payload.hubID,
                                hubName: payload.hubName, secret: payload.pairingSecret,
                                expiresAt: payload.expiresAt, now: now)
    }

    /// Manual fallback: the Tailscale URL plus the grouped pairing code shown under the QR on the Mac.
    public static func pairingOffer(manualOrigin: String, manualCode: String, now: Date = .now) throws -> MobilePairingOffer {
        let compact = manualCode.filter { !$0.isWhitespace && $0 != "-" }
        return try pairingOffer(version: supportedPairingVersion, origin: manualOrigin, hubID: "",
                                hubName: "Mac", secret: compact, expiresAt: now.addingTimeInterval(90),
                                now: now, requireTailnet: true)
    }

    private static func pairingOffer(version: Int, origin: String, hubID: String, hubName: String, secret: String,
                                     expiresAt: Date, now: Date, requireTailnet: Bool = false) throws -> MobilePairingOffer {
        guard version == supportedPairingVersion else { throw MobilePairingOfferError.unsupportedVersion(version) }
        let url: URL
        do {
            url = try MobileOriginPolicy.canonicalOrigin(origin, requireTailnet: requireTailnet)
        } catch let error as MobileOriginError {
            throw MobilePairingOfferError.badOrigin(error)
        }
        guard let secretData = Data(base64URL: secret), secretData.count >= 32 else { throw MobilePairingOfferError.badSecret }
        guard expiresAt > now else { throw MobilePairingOfferError.expired }
        return MobilePairingOffer(origin: url, hubID: hubID, hubName: hubName, pairingSecret: secretData, expiresAt: expiresAt)
    }

    // MARK: Board

    public static func board(from wire: MobileBoardSnapshot) -> MobileBoard {
        MobileBoard(active: wire.items.map(card(from:)),
                    archived: wire.archived.map(card(from:)),
                    activeAgents: wire.activeAgents,
                    serverTime: wire.serverTime,
                    cursor: wire.cursor)
    }

    public static func card(from wire: MobileRadarItemSummary) -> MobileRadarCard {
        MobileRadarCard(
            id: wire.id,
            revision: wire.revision,
            source: wire.source,
            title: wire.title,
            summary: wire.summary,
            createdAt: wire.createdAt,
            updatedAt: wire.updatedAt,
            isPendingDecision: wire.isPending,
            interactionID: wire.interactionID,
            roundID: wire.roundID,
            expiresAt: wire.expiresAt,
            actions: wire.actions.map { action in
                MobileRadarAction(id: action.id, label: action.label,
                                  role: MobileActionRole(rawValue: action.role) ?? .secondary,
                                  requiresHold: action.requiresHold,
                                  requiresEvidence: action.requiresEvidence,
                                  requiresInput: action.requiresInput)
            },
            bodyDigest: wire.bodyDigest,
            decisionSheet: wire.decisionSheet.map(decisionSheet(from:)),
            visualMock: wire.visualMock.map(visualMock(from:)),
            receiptPhase: wire.receiptPhase.flatMap(MobileReceiptPhase.init(rawValue:)),
            canArchive: wire.canArchive,
            isArchived: wire.isArchived
        )
    }

    public static func evidence(from wire: MobileItemEvidenceResponse) -> MobileEvidence {
        MobileEvidence(itemID: wire.itemID, revision: wire.revision, digest: wire.digest, body: wire.body,
                       sourceLabel: wire.sourceLabel, capturedAt: wire.capturedAt)
    }

    public static func decisionSheet(from wire: MobileDecisionSheetWire) -> MobileDecisionSheet {
        MobileDecisionSheet(
            title: wire.title,
            summary: wire.summary,
            preselectNormalRecommendations: wire.preselectNormalRecommendations,
            items: wire.items.map { item in
                MobileDecisionItem(id: item.id, title: item.title, recommendation: item.recommendation,
                                   meaning: item.meaning, ifAccept: item.ifAccept, ifOpposite: item.ifOpposite,
                                   acceptLabel: item.acceptLabel, oppositeLabel: item.oppositeLabel,
                                   // Anything that is not explicitly "normal" is treated as high stakes.
                                   isHighStakes: item.stakes.lowercased() != "normal",
                                   evidence: item.evidence ?? [])
            }
        )
    }

    public static func visualMock(from wire: MobileVisualMockManifest) -> MobileVisualMock {
        MobileVisualMock(
            reviewID: wire.reviewID,
            revision: wire.revision,
            viewportWidth: wire.viewportWidth,
            viewportHeight: wire.viewportHeight,
            variants: wire.variants.prefix(4).compactMap { variant in
                guard let kind = MobileVisualMockKind(rawValue: variant.kind.lowercased()) else { return nil }
                return MobileVisualVariant(id: variant.id, label: variant.label, kind: kind,
                                           byteCount: variant.byteCount, sha256: variant.sha256.lowercased())
            },
            allowPins: wire.allowPins
        )
    }

    // MARK: Writes

    public static func archiveRequest(archived: Bool, operationID: UUID, revision: String) -> MobileArchiveRequest {
        MobileArchiveRequest(archived: archived, operationID: operationID, revision: revision)
    }

    public static func challengeRequest(deviceID: String, operationID: UUID, actionID: String, revision: String,
                                        bodySHA256: String) -> MobileChallengeRequest {
        MobileChallengeRequest(deviceID: deviceID, operationID: operationID, actionID: actionID,
                               revision: revision, bodySHA256: bodySHA256)
    }

    public static func signedRespondRequest(challengeID: String, operationID: UUID, deviceID: String,
                                            command: Data, signature: Data) -> MobileSignedRespondRequest {
        MobileSignedRespondRequest(challengeID: challengeID, operationID: operationID, deviceID: deviceID,
                                   command: command, signature: signature)
    }

    public static func decisionAnswers(_ choices: [String: MobileDecisionChoice],
                                       order: [MobileDecisionItem]) -> [MobileDecisionAnswerWire] {
        order.compactMap { item in
            guard let choice = choices[item.id] else { return nil }
            return MobileDecisionAnswerWire(itemID: item.id, decision: choice.wireValue, note: choice.note)
        }
    }

    public static func pinsWire(_ pins: [MobileVisualPin]) -> [MobileVisualPinWire] {
        pins.sorted { $0.number < $1.number }.map {
            MobileVisualPinWire(id: $0.id, number: $0.number, variantID: $0.variantID,
                                xPct: $0.xPct, yPct: $0.yPct, comment: $0.comment)
        }
    }

    public static func receipt(from wire: MobileSignedRespondResponse) -> (operationID: UUID, responseID: String, phase: MobileReceiptPhase) {
        (wire.operationID, wire.responseID, MobileReceiptPhase(rawValue: wire.receiptPhase) ?? .unknown)
    }

    // MARK: Challenge verification

    /// Rebuilds the canonical, length-prefixed challenge bytes from what the phone froze for review and
    /// compares them with the bytes the Hub asked us to sign. The phone signs only on an exact match.
    public static func verifiedChallengeBytes(_ challenge: MobileChallengeResponse, hubID: String, deviceID: String,
                                              interactionID: String, operationID: UUID, bodySHA256: String,
                                              revision: String, now: Date = .now) -> Data? {
        guard challenge.expiresAt > now, challenge.expiresAt.timeIntervalSince(now) <= 30 else { return nil }
        let expected = MobileCanonicalCrypto.challengeBytes(hubID: hubID, deviceID: deviceID,
                                                            interactionID: interactionID, operationID: operationID,
                                                            bodySHA256: bodySHA256, revision: revision,
                                                            nonce: challenge.nonce, expiresAt: challenge.expiresAt)
        return expected == challenge.challengeBytes ? expected : nil
    }

    public static func challengeID(_ challenge: MobileChallengeResponse) -> String { challenge.challengeID }
}

// MARK: - SSE framing

/// Thin wrapper so the stream actor depends on one call shape.
public struct MobileSSEFrameDecoder: Sendable {
    public static let maxFrameBytes = 8 * 1024
    private var parser = MobileSSELineParser(maxFrameBytes: MobileSSEFrameDecoder.maxFrameBytes)

    public init() {}

    public enum Output: Equatable, Sendable {
        case boardChanged(id: String?)
        case reset(id: String?)
        case other
        /// A frame exceeded 8 KiB: discard and refresh (plan §4).
        case overflow
    }

    public mutating func feed(_ byte: UInt8) -> Output? {
        let frame = parser.feed(byte)
        if parser.didOverflow { return .overflow }
        guard let frame else { return nil }
        switch frame.event {
        case "board.changed": return .boardChanged(id: frame.id)
        case "reset": return .reset(id: frame.id)
        default: return .other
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
