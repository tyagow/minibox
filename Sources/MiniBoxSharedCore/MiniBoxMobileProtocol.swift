import CryptoKit
import Foundation

// MARK: - Protocol Errors & Codec

public enum MobileProtocolError: Error, Equatable, Sendable {
    case invalidPayloadEncoding
    case unsupportedVersion(Int)
    case invalidOrigin(String)
    case missingRequiredField(String)
    case sseFrameTooLarge(maxBytes: Int)
    case invalidUTF8Stream
}

public enum MobileWireJSON {
    public static func makeEncoder(prettyPrinted: Bool = false) -> JSONEncoder {
        let encoder = JSONEncoder()
        var formatting: JSONEncoder.OutputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        if prettyPrinted {
            formatting.insert(.prettyPrinted)
        }
        encoder.outputFormatting = formatting
        encoder.dateEncodingStrategy = .custom { date, encoder in
            var container = encoder.singleValueContainer()
            let style = Date.ISO8601FormatStyle(includingFractionalSeconds: true)
            try container.encode(date.formatted(style))
        }
        return encoder
    }

    public static func makeDecoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .custom { decoder in
            let container = try decoder.singleValueContainer()
            if let raw = try? container.decode(String.self) {
                let fractional = Date.ISO8601FormatStyle(includingFractionalSeconds: true)
                if let parsed = try? fractional.parse(raw) {
                    return parsed
                }
                let whole = Date.ISO8601FormatStyle(includingFractionalSeconds: false)
                if let parsed = try? whole.parse(raw) {
                    return parsed
                }
                throw DecodingError.dataCorruptedError(
                    in: container,
                    debugDescription: "Invalid ISO-8601 date string: \(raw)"
                )
            }
            if let seconds = try? container.decode(Double.self) {
                return Date(timeIntervalSinceReferenceDate: seconds)
            }
            throw DecodingError.dataCorruptedError(
                in: container,
                debugDescription: "Expected ISO-8601 date string or numeric timestamp."
            )
        }
        return decoder
    }
}

// MARK: - Pairing & Capabilities

public struct MobilePairingQRPayload: Codable, Equatable, Sendable {
    public static let currentVersion = 1

    public let version: Int
    public let origin: String
    public let hubID: UUID
    public let hubName: String
    public let pairingSecret: String
    public let expiresAt: Date
    public let shortCode: String

    public init(
        version: Int = MobilePairingQRPayload.currentVersion,
        origin: String,
        hubID: UUID,
        hubName: String,
        pairingSecret: String,
        expiresAt: Date,
        shortCode: String
    ) {
        self.version = version
        self.origin = origin
        self.hubID = hubID
        self.hubName = hubName
        self.pairingSecret = pairingSecret
        self.expiresAt = expiresAt
        self.shortCode = shortCode
    }

    public init(
        version: Int = MobilePairingQRPayload.currentVersion,
        origin: String,
        hubID: UUID,
        hubName: String,
        pairingSecret: String,
        expiresAt: Date
    ) {
        let normalizedOrigin = (try? Self.validateOrigin(origin)) ?? origin.trimmingCharacters(in: .whitespacesAndNewlines)
        let code = MobileCanonicalCrypto.shortPairingCode(
            origin: normalizedOrigin,
            hubID: hubID,
            secret: pairingSecret
        )
        self.init(
            version: version,
            origin: normalizedOrigin,
            hubID: hubID,
            hubName: hubName,
            pairingSecret: pairingSecret,
            expiresAt: expiresAt,
            shortCode: code
        )
    }

    /// Validates an operator hub origin: strict HTTPS, non-empty host, no userinfo, no path, no query, no fragment.
    public static func validateOrigin(_ rawOrigin: String) throws -> String {
        let trimmed = rawOrigin.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            throw MobileProtocolError.invalidOrigin("Origin is empty.")
        }
        if trimmed.contains("?") || trimmed.contains("#") || trimmed.contains("@") {
            throw MobileProtocolError.invalidOrigin("Origin must not contain userinfo, query, or fragment.")
        }
        if trimmed.unicodeScalars.contains(where: { CharacterSet.whitespacesAndNewlines.contains($0) || CharacterSet.controlCharacters.contains($0) }) {
            throw MobileProtocolError.invalidOrigin("Origin contains invalid whitespace or control characters.")
        }
        guard let components = URLComponents(string: trimmed) else {
            throw MobileProtocolError.invalidOrigin("Origin is not a valid URL.")
        }
        guard let scheme = components.scheme?.lowercased(), scheme == "https" else {
            throw MobileProtocolError.invalidOrigin("Origin must use the https scheme.")
        }
        guard components.user == nil, components.password == nil,
              components.percentEncodedUser == nil, components.percentEncodedPassword == nil else {
            throw MobileProtocolError.invalidOrigin("Origin must not contain userinfo.")
        }
        guard components.query == nil, components.percentEncodedQuery == nil else {
            throw MobileProtocolError.invalidOrigin("Origin must not contain a query string.")
        }
        guard components.fragment == nil, components.percentEncodedFragment == nil else {
            throw MobileProtocolError.invalidOrigin("Origin must not contain a fragment.")
        }
        guard let host = components.host?.lowercased(), !host.isEmpty else {
            throw MobileProtocolError.invalidOrigin("Origin must include a valid host.")
        }
        if let port = components.port, !(1...65535).contains(port) {
            throw MobileProtocolError.invalidOrigin("Origin port is out of range.")
        }
        let path = components.percentEncodedPath
        guard path.isEmpty || path == "/" else {
            throw MobileProtocolError.invalidOrigin("Origin must not contain a path.")
        }
        if let port = components.port {
            return "https://\(host):\(port)"
        }
        return "https://\(host)"
    }

    public func canonicalJSON() throws -> String {
        guard version >= 1 else {
            throw MobileProtocolError.unsupportedVersion(version)
        }
        let normalizedOrigin = try Self.validateOrigin(origin)
        let trimmedHubName = hubName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedHubName.isEmpty else {
            throw MobileProtocolError.missingRequiredField("hubName")
        }
        guard !pairingSecret.isEmpty else {
            throw MobileProtocolError.missingRequiredField("pairingSecret")
        }
        guard !shortCode.isEmpty else {
            throw MobileProtocolError.missingRequiredField("shortCode")
        }
        let canonical = MobilePairingQRPayload(
            version: version,
            origin: normalizedOrigin,
            hubID: hubID,
            hubName: trimmedHubName,
            pairingSecret: pairingSecret,
            expiresAt: expiresAt,
            shortCode: shortCode
        )
        let data = try MobileWireJSON.makeEncoder().encode(canonical)
        guard let string = String(data: data, encoding: .utf8) else {
            throw MobileProtocolError.invalidPayloadEncoding
        }
        return string
    }

    public static func parse(from raw: String) throws -> MobilePairingQRPayload {
        guard let data = raw.trimmingCharacters(in: .whitespacesAndNewlines).data(using: .utf8) else {
            throw MobileProtocolError.invalidPayloadEncoding
        }
        return try parse(from: data)
    }

    public static func parse(from data: Data) throws -> MobilePairingQRPayload {
        let decoded = try MobileWireJSON.makeDecoder().decode(MobilePairingQRPayload.self, from: data)
        guard decoded.version >= 1 else {
            throw MobileProtocolError.unsupportedVersion(decoded.version)
        }
        let normalizedOrigin = try validateOrigin(decoded.origin)
        let trimmedHubName = decoded.hubName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedHubName.isEmpty else {
            throw MobileProtocolError.missingRequiredField("hubName")
        }
        guard !decoded.pairingSecret.isEmpty else {
            throw MobileProtocolError.missingRequiredField("pairingSecret")
        }
        guard !decoded.shortCode.isEmpty else {
            throw MobileProtocolError.missingRequiredField("shortCode")
        }
        return MobilePairingQRPayload(
            version: decoded.version,
            origin: normalizedOrigin,
            hubID: decoded.hubID,
            hubName: trimmedHubName,
            pairingSecret: decoded.pairingSecret,
            expiresAt: decoded.expiresAt,
            shortCode: decoded.shortCode
        )
    }
}

public enum MobileScope: String, Codable, Hashable, Sendable, CaseIterable {
    case radarRead = "radar.read"
    case archiveWrite = "archive.write"
    case decisionRespond = "decision.respond"
    case previewRead = "preview.read"
    case conversationSync = "conversation.sync"
    case wakeRegister = "wake.register"
}

public struct MobilePairRequest: Codable, Equatable, Sendable {
    public let pairingSecret: String
    public let deviceID: UUID
    public let deviceName: String
    public let publicKeyDERBase64: String
    public let requestedScopes: [MobileScope]

    public init(
        pairingSecret: String,
        deviceID: UUID,
        deviceName: String,
        publicKeyDERBase64: String,
        requestedScopes: [MobileScope]
    ) {
        self.pairingSecret = pairingSecret
        self.deviceID = deviceID
        self.deviceName = deviceName
        self.publicKeyDERBase64 = publicKeyDERBase64
        self.requestedScopes = requestedScopes
    }
}

public struct MobilePairResponse: Codable, Equatable, Sendable {
    public let hubID: UUID
    public let hubName: String
    public let deviceID: UUID
    public let bearerToken: String
    public let grantedScopes: [MobileScope]
    public let expiresAt: Date
    public let protocolGeneration: Int
    public let mobileVersion: Int

    public init(
        hubID: UUID,
        hubName: String,
        deviceID: UUID,
        bearerToken: String,
        grantedScopes: [MobileScope],
        expiresAt: Date,
        protocolGeneration: Int,
        mobileVersion: Int
    ) {
        self.hubID = hubID
        self.hubName = hubName
        self.deviceID = deviceID
        self.bearerToken = bearerToken
        self.grantedScopes = grantedScopes
        self.expiresAt = expiresAt
        self.protocolGeneration = protocolGeneration
        self.mobileVersion = mobileVersion
    }
}

public struct MobileCapabilitiesResponse: Codable, Equatable, Sendable {
    public let protocolGeneration: Int
    public let mobileVersion: Int
    public let hubName: String
    public let grantedScopes: [MobileScope]
    public let maxBodyBytes: Int
    public let supportsDecisionSheet: Bool
    public let supportsVisualMock: Bool

    public init(
        protocolGeneration: Int,
        mobileVersion: Int,
        hubName: String,
        grantedScopes: [MobileScope],
        maxBodyBytes: Int,
        supportsDecisionSheet: Bool,
        supportsVisualMock: Bool
    ) {
        self.protocolGeneration = protocolGeneration
        self.mobileVersion = mobileVersion
        self.hubName = hubName
        self.grantedScopes = grantedScopes
        self.maxBodyBytes = maxBodyBytes
        self.supportsDecisionSheet = supportsDecisionSheet
        self.supportsVisualMock = supportsVisualMock
    }
}

// MARK: - Radar Wire Models

public struct MobileActionDescriptor: Codable, Equatable, Sendable, Identifiable {
    public let id: String
    public let label: String
    public let style: String
    public let symbol: String?
    public let requiresInput: Bool
    public let requiresConfirmation: Bool
    public let isHighStakes: Bool

    public init(
        id: String,
        label: String,
        style: String,
        symbol: String? = nil,
        requiresInput: Bool = false,
        requiresConfirmation: Bool = false,
        isHighStakes: Bool = false
    ) {
        self.id = id
        self.label = label
        self.style = style
        self.symbol = symbol
        self.requiresInput = requiresInput
        self.requiresConfirmation = requiresConfirmation
        self.isHighStakes = isHighStakes
    }
}

public struct MobileVisualMockManifest: Codable, Equatable, Sendable {
    public struct Variant: Codable, Equatable, Sendable, Identifiable {
        public let id: String
        public let label: String
        public let format: String
        public let assetID: String
        public let byteCount: Int
        public let sha256: String

        public init(
            id: String,
            label: String,
            format: String,
            assetID: String,
            byteCount: Int,
            sha256: String
        ) {
            self.id = id
            self.label = label
            self.format = format
            self.assetID = assetID
            self.byteCount = byteCount
            self.sha256 = sha256
        }
    }

    public let reviewID: String
    public let revision: Int
    public let title: String?
    public let viewportWidth: Int
    public let viewportHeight: Int
    public let allowPins: Bool
    public let variants: [Variant]

    public init(
        reviewID: String,
        revision: Int,
        title: String? = nil,
        viewportWidth: Int,
        viewportHeight: Int,
        allowPins: Bool,
        variants: [Variant]
    ) {
        self.reviewID = reviewID
        self.revision = revision
        self.title = title
        self.viewportWidth = viewportWidth
        self.viewportHeight = viewportHeight
        self.allowPins = allowPins
        self.variants = variants
    }
}

public struct MobileDecisionItemWire: Codable, Equatable, Sendable, Identifiable {
    public let id: String
    public let title: String
    public let recommendation: String
    public let meaning: String
    public let ifAccept: String
    public let ifOpposite: String
    public let acceptLabel: String
    public let oppositeLabel: String
    public let stakes: String
    public let evidence: [String]

    public init(
        id: String,
        title: String,
        recommendation: String,
        meaning: String,
        ifAccept: String,
        ifOpposite: String,
        acceptLabel: String,
        oppositeLabel: String,
        stakes: String,
        evidence: [String] = []
    ) {
        self.id = id
        self.title = title
        self.recommendation = recommendation
        self.meaning = meaning
        self.ifAccept = ifAccept
        self.ifOpposite = ifOpposite
        self.acceptLabel = acceptLabel
        self.oppositeLabel = oppositeLabel
        self.stakes = stakes
        self.evidence = evidence
    }
}

public struct MobileDecisionSheetWire: Codable, Equatable, Sendable {
    public let title: String
    public let summary: String
    public let preselectNormalRecommendations: Bool
    public let items: [MobileDecisionItemWire]

    public init(
        title: String,
        summary: String,
        preselectNormalRecommendations: Bool = true,
        items: [MobileDecisionItemWire]
    ) {
        self.title = title
        self.summary = summary
        self.preselectNormalRecommendations = preselectNormalRecommendations
        self.items = items
    }
}

public struct MobileDecisionAnswerWire: Codable, Equatable, Sendable {
    public let choice: String
    public let note: String?

    public init(choice: String, note: String? = nil) {
        self.choice = choice
        self.note = note
    }
}

public struct MobileVisualPinWire: Codable, Equatable, Sendable, Identifiable {
    public let id: String
    public let number: Int
    public let variantID: String
    public let xPct: Double
    public let yPct: Double
    public let comment: String

    public init(
        id: String,
        number: Int,
        variantID: String,
        xPct: Double,
        yPct: Double,
        comment: String
    ) {
        self.id = id
        self.number = number
        self.variantID = variantID
        self.xPct = xPct
        self.yPct = yPct
        self.comment = comment
    }
}

public struct MobileRadarItemSummary: Codable, Equatable, Sendable, Identifiable {
    public let id: UUID
    public let revision: String
    public let source: String
    public let channel: String
    public let text: String
    public let details: String?
    public let priority: String
    public let updatedAt: Date
    public let isRead: Bool
    public let isPinned: Bool
    public let archivedAt: Date?
    public let hasPendingInteraction: Bool
    public let interactionID: String?
    public let roundHash: String?
    public let expiresAt: Date?
    public let actions: [MobileActionDescriptor]
    public let decisionSheet: MobileDecisionSheetWire?
    public let visualMock: MobileVisualMockManifest?
    public let receiptPhase: String?
    public let receiptDetail: String?
    public let bodyDigest: String?
    public let isRemoteStream: Bool

    public init(
        id: UUID,
        revision: String,
        source: String,
        channel: String,
        text: String,
        details: String? = nil,
        priority: String,
        updatedAt: Date,
        isRead: Bool = false,
        isPinned: Bool = false,
        archivedAt: Date? = nil,
        hasPendingInteraction: Bool = false,
        interactionID: String? = nil,
        roundHash: String? = nil,
        expiresAt: Date? = nil,
        actions: [MobileActionDescriptor] = [],
        decisionSheet: MobileDecisionSheetWire? = nil,
        visualMock: MobileVisualMockManifest? = nil,
        receiptPhase: String? = nil,
        receiptDetail: String? = nil,
        bodyDigest: String? = nil,
        isRemoteStream: Bool = false
    ) {
        self.id = id
        self.revision = revision
        self.source = source
        self.channel = channel
        self.text = text
        self.details = details
        self.priority = priority
        self.updatedAt = updatedAt
        self.isRead = isRead
        self.isPinned = isPinned
        self.archivedAt = archivedAt
        self.hasPendingInteraction = hasPendingInteraction
        self.interactionID = interactionID
        self.roundHash = roundHash
        self.expiresAt = expiresAt
        self.actions = actions
        self.decisionSheet = decisionSheet
        self.visualMock = visualMock
        self.receiptPhase = receiptPhase
        self.receiptDetail = receiptDetail
        self.bodyDigest = bodyDigest
        self.isRemoteStream = isRemoteStream
    }
}

public struct MobileBoardSnapshot: Codable, Equatable, Sendable {
    public let epoch: String
    public let cursor: String
    public let revision: Int64
    public let serverTime: Date
    public let active: [MobileRadarItemSummary]
    public let archived: [MobileRadarItemSummary]

    public init(
        epoch: String,
        cursor: String,
        revision: Int64,
        serverTime: Date,
        active: [MobileRadarItemSummary],
        archived: [MobileRadarItemSummary]
    ) {
        self.epoch = epoch
        self.cursor = cursor
        self.revision = revision
        self.serverTime = serverTime
        self.active = active
        self.archived = archived
    }
}

public struct MobileItemEvidenceResponse: Codable, Equatable, Sendable {
    public struct ThreadLine: Codable, Equatable, Sendable, Identifiable {
        public let id: String
        public let role: String
        public let author: String
        public let text: String
        public let actionLabel: String?
        public let timestamp: Date

        public init(
            id: String = UUID().uuidString,
            role: String,
            author: String = "",
            text: String,
            actionLabel: String? = nil,
            timestamp: Date = Date()
        ) {
            self.id = id
            self.role = role
            self.author = author
            self.text = text
            self.actionLabel = actionLabel
            self.timestamp = timestamp
        }
    }

    public let itemID: UUID
    public let revision: String
    public let canonicalBody: String
    public let bodyDigest: String
    public let source: String
    public let updatedAt: Date
    public let threadMessages: [ThreadLine]

    public init(
        itemID: UUID,
        revision: String,
        canonicalBody: String,
        bodyDigest: String,
        source: String,
        updatedAt: Date,
        threadMessages: [ThreadLine] = []
    ) {
        self.itemID = itemID
        self.revision = revision
        self.canonicalBody = canonicalBody
        self.bodyDigest = bodyDigest
        self.source = source
        self.updatedAt = updatedAt
        self.threadMessages = threadMessages
    }
}

// MARK: - Mutations, Challenges & Operation Status

public struct MobileArchiveRequest: Codable, Equatable, Sendable {
    public let archived: Bool
    public let operationID: UUID
    public let expectedRevision: String

    public init(archived: Bool, operationID: UUID, expectedRevision: String) {
        self.archived = archived
        self.operationID = operationID
        self.expectedRevision = expectedRevision
    }
}

public struct MobileArchiveResponse: Codable, Equatable, Sendable {
    public let itemID: UUID
    public let archived: Bool
    public let cursor: String
    public let idempotent: Bool

    public init(itemID: UUID, archived: Bool, cursor: String, idempotent: Bool) {
        self.itemID = itemID
        self.archived = archived
        self.cursor = cursor
        self.idempotent = idempotent
    }
}

public struct MobileChallengeRequest: Codable, Equatable, Sendable {
    public let operationID: UUID
    public let actionID: String
    public let payloadSHA256: String
    public let expectedRevision: String
    public let expectedRoundHash: String

    public init(
        operationID: UUID,
        actionID: String,
        payloadSHA256: String,
        expectedRevision: String,
        expectedRoundHash: String
    ) {
        self.operationID = operationID
        self.actionID = actionID
        self.payloadSHA256 = payloadSHA256
        self.expectedRevision = expectedRevision
        self.expectedRoundHash = expectedRoundHash
    }
}

public struct MobileChallengeResponse: Codable, Equatable, Sendable {
    public let challengeID: String
    public let nonceBase64: String
    public let expiresAt: Date
    public let canonicalBytesToSignBase64: String

    public init(
        challengeID: String,
        nonceBase64: String,
        expiresAt: Date,
        canonicalBytesToSignBase64: String
    ) {
        self.challengeID = challengeID
        self.nonceBase64 = nonceBase64
        self.expiresAt = expiresAt
        self.canonicalBytesToSignBase64 = canonicalBytesToSignBase64
    }
}

public struct MobileSignedRespondRequest: Codable, Equatable, Sendable {
    public let operationID: UUID
    public let challengeID: String
    public let signatureBase64: String
    public let actionID: String
    public let inputText: String?
    public let selectedVariantID: String?
    public let visualPins: [MobileVisualPinWire]
    public let decisionAnswers: [String: MobileDecisionAnswerWire]
    public let expectedRevision: String
    public let expectedRoundHash: String

    public init(
        operationID: UUID,
        challengeID: String,
        signatureBase64: String,
        actionID: String,
        inputText: String? = nil,
        selectedVariantID: String? = nil,
        visualPins: [MobileVisualPinWire] = [],
        decisionAnswers: [String: MobileDecisionAnswerWire] = [:],
        expectedRevision: String,
        expectedRoundHash: String
    ) {
        self.operationID = operationID
        self.challengeID = challengeID
        self.signatureBase64 = signatureBase64
        self.actionID = actionID
        self.inputText = inputText
        self.selectedVariantID = selectedVariantID
        self.visualPins = visualPins
        self.decisionAnswers = decisionAnswers
        self.expectedRevision = expectedRevision
        self.expectedRoundHash = expectedRoundHash
    }
}

public struct MobileSignedRespondResponse: Codable, Equatable, Sendable {
    public let operationID: UUID
    public let responseID: UUID
    public let status: String
    public let receiptPhase: String
    public let detail: String?
    public let cursor: String
    public let idempotent: Bool

    public init(
        operationID: UUID,
        responseID: UUID,
        status: String,
        receiptPhase: String,
        detail: String? = nil,
        cursor: String,
        idempotent: Bool
    ) {
        self.operationID = operationID
        self.responseID = responseID
        self.status = status
        self.receiptPhase = receiptPhase
        self.detail = detail
        self.cursor = cursor
        self.idempotent = idempotent
    }
}

public struct MobileOperationStatusResponse: Codable, Equatable, Sendable {
    public let operationID: UUID
    public let state: String
    public let responseID: UUID?
    public let detail: String?

    public init(
        operationID: UUID,
        state: String,
        responseID: UUID? = nil,
        detail: String? = nil
    ) {
        self.operationID = operationID
        self.state = state
        self.responseID = responseID
        self.detail = detail
    }
}

// MARK: - Canonical Crypto (CryptoKit)

public enum MobileCanonicalCrypto {
    private static let challengeDomain = "minibox.mobile.challenge"
    private static let pairingCodeDomain = "minibox.mobile.pairing.code"
    private static let hexAlphabet: [UInt8] = Array("0123456789abcdef".utf8)

    public static func sha256Hex(_ data: Data) -> String {
        let digest = SHA256.hash(data: data)
        var bytes: [UInt8] = []
        bytes.reserveCapacity(64)
        for byte in digest {
            bytes.append(hexAlphabet[Int(byte >> 4)])
            bytes.append(hexAlphabet[Int(byte & 0x0F)])
        }
        return String(decoding: bytes, as: UTF8.self)
    }

    public static func sha256Hex(_ string: String) -> String {
        sha256Hex(Data(string.utf8))
    }

    /// Deterministic length-prefixed canonical challenge byte encoding shared by hub and mobile clients.
    public static func buildChallengeBytes(
        version: Int = 1,
        hubID: UUID,
        deviceID: UUID,
        operationID: UUID,
        interactionID: String,
        revision: String,
        roundHash: String,
        payloadSHA256: String,
        nonce: Data
    ) -> Data {
        var buffer = Data()
        appendLengthPrefixed(challengeDomain, to: &buffer)
        appendBigEndianUInt32(UInt32(clamping: version), to: &buffer)
        appendLengthPrefixed(hubID.uuidString.lowercased(), to: &buffer)
        appendLengthPrefixed(deviceID.uuidString.lowercased(), to: &buffer)
        appendLengthPrefixed(operationID.uuidString.lowercased(), to: &buffer)
        appendLengthPrefixed(interactionID, to: &buffer)
        appendLengthPrefixed(revision, to: &buffer)
        appendLengthPrefixed(roundHash, to: &buffer)
        appendLengthPrefixed(payloadSHA256.lowercased(), to: &buffer)
        appendLengthPrefixed(nonce, to: &buffer)
        return buffer
    }

    /// Verifies a P-256 ECDSA signature (DER ASN.1 or raw 64-byte compact format) against a Base64-encoded DER SPKI public key.
    public static func verifyP256Signature(
        signatureDEROrRaw: Data,
        over message: Data,
        publicKeyDERBase64: String
    ) -> Bool {
        let cleanedKey = publicKeyDERBase64.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let keyData = Data(base64Encoded: cleanedKey),
              let publicKey = try? P256.Signing.PublicKey(derRepresentation: keyData) else {
            return false
        }

        let signature: P256.Signing.ECDSASignature
        if let derSig = try? P256.Signing.ECDSASignature(derRepresentation: signatureDEROrRaw) {
            signature = derSig
        } else if signatureDEROrRaw.count == 64,
                  let rawSig = try? P256.Signing.ECDSASignature(rawRepresentation: signatureDEROrRaw) {
            signature = rawSig
        } else {
            return false
        }
        return publicKey.isValidSignature(signature, for: message)
    }

    /// Computes a deterministic 6-digit human-comparable pairing verification code.
    public static func shortPairingCode(origin: String, hubID: UUID, secret: String) -> String {
        let normalizedOrigin = (try? MobilePairingQRPayload.validateOrigin(origin))
            ?? origin.trimmingCharacters(in: .whitespacesAndNewlines)
        var buffer = Data()
        appendLengthPrefixed(pairingCodeDomain, to: &buffer)
        appendLengthPrefixed(normalizedOrigin, to: &buffer)
        appendLengthPrefixed(hubID.uuidString.lowercased(), to: &buffer)
        appendLengthPrefixed(secret, to: &buffer)

        let digest = Array(SHA256.hash(data: buffer))
        let rawValue: UInt32 =
            (UInt32(digest[0]) << 24)
            | (UInt32(digest[1]) << 16)
            | (UInt32(digest[2]) << 8)
            | UInt32(digest[3])
        let code = rawValue % 1_000_000
        return String(format: "%06u", code)
    }

    private static func appendBigEndianUInt32(_ value: UInt32, to data: inout Data) {
        var bigEndian = value.bigEndian
        withUnsafeBytes(of: &bigEndian) { data.append(contentsOf: $0) }
    }

    private static func appendLengthPrefixed(_ string: String, to data: inout Data) {
        appendLengthPrefixed(Data(string.utf8), to: &data)
    }

    private static func appendLengthPrefixed(_ payload: Data, to data: inout Data) {
        appendBigEndianUInt32(UInt32(clamping: payload.count), to: &data)
        data.append(payload)
    }
}

// MARK: - Incremental SSE Invalidation Parser

public struct MobileSSEInvalidation: Equatable, Sendable {
    public let id: String?
    public let event: String
    public let data: String

    public init(id: String? = nil, event: String, data: String) {
        self.id = id
        self.event = event
        self.data = data
    }
}

/// Pure Swift incremental SSE parser preserving blank-line event delimiters and enforcing an 8 KiB frame cap.
public struct MobileSSELineParser: Sendable {
    public static let defaultMaxFrameBytes = 8_192

    public let maxFrameBytes: Int
    public private(set) var lastEventID: String?
    public private(set) var heartbeatCount: Int = 0

    private var currentID: String?
    private var currentEvent: String?
    private var dataLines: [String] = []
    private var currentFrameBytes: Int = 0
    private var isOversizedFrame: Bool = false

    private var pendingLineBytes: [UInt8] = []
    private var sawCarriageReturn: Bool = false

    public init(maxFrameBytes: Int = MobileSSELineParser.defaultMaxFrameBytes) {
        self.maxFrameBytes = max(1, maxFrameBytes)
    }

    public mutating func reset() {
        currentID = nil
        currentEvent = nil
        dataLines.removeAll(keepingCapacity: true)
        currentFrameBytes = 0
        isOversizedFrame = false
        pendingLineBytes.removeAll(keepingCapacity: true)
        sawCarriageReturn = false
    }

    /// Feeds one line (without trailing newline, or with a single trailing `\r`/`\n` stripped) and emits an event on blank-line delimiters.
    public mutating func feedLine(_ rawLine: String) throws -> MobileSSEInvalidation? {
        var line = rawLine
        if line.hasSuffix("\r\n") {
            line.removeLast(2)
        } else if line.hasSuffix("\n") || line.hasSuffix("\r") {
            line.removeLast()
        }

        // Blank line is the canonical SSE event delimiter.
        if line.isEmpty {
            defer { clearCurrentFrame() }
            guard !isOversizedFrame, !dataLines.isEmpty else {
                return nil
            }
            if let currentID {
                lastEventID = currentID
            }
            return MobileSSEInvalidation(
                id: currentID,
                event: currentEvent ?? "message",
                data: dataLines.joined(separator: "\n")
            )
        }

        let lineBytes = line.utf8.count
        if lineBytes > maxFrameBytes {
            isOversizedFrame = true
            throw MobileProtocolError.sseFrameTooLarge(maxBytes: maxFrameBytes)
        }

        // Comment / heartbeat lines start with ':'.
        if line.first == ":" {
            heartbeatCount += 1
            return nil
        }

        if isOversizedFrame {
            return nil
        }

        // Account for line bytes (+ 1 byte newline separator between lines) inside the frame cap.
        let addedBytes = lineBytes + (currentFrameBytes > 0 ? 1 : 0)
        if currentFrameBytes + addedBytes > maxFrameBytes {
            isOversizedFrame = true
            throw MobileProtocolError.sseFrameTooLarge(maxBytes: maxFrameBytes)
        }
        currentFrameBytes += addedBytes

        let field: Substring
        let value: Substring
        if let colonIndex = line.firstIndex(of: ":") {
            field = line[..<colonIndex]
            var rawValue = line[line.index(after: colonIndex)...]
            if rawValue.first == " " {
                rawValue = rawValue.dropFirst()
            }
            value = rawValue
        } else {
            field = line[...]
            value = ""
        }

        switch field {
        case "event":
            currentEvent = String(value)
        case "data":
            dataLines.append(String(value))
        case "id":
            if !value.contains("\0") {
                currentID = String(value)
            }
        default:
            break
        }

        return nil
    }

    /// Feeds an arbitrary UTF-8 text chunk incrementally, splitting on `\r\n`, `\n`, or `\r` while preserving blank-line delimiters.
    public mutating func feed(chunk: String) throws -> [MobileSSEInvalidation] {
        try feed(data: Data(chunk.utf8))
    }

    /// Feeds arbitrary bytes incrementally, splitting on `\r\n`, `\n`, or `\r` while preserving blank-line delimiters.
    public mutating func feed(data: Data) throws -> [MobileSSEInvalidation] {
        var emitted: [MobileSSEInvalidation] = []
        for byte in data {
            if sawCarriageReturn {
                sawCarriageReturn = false
                if byte == 0x0A { // LF following CR
                    continue
                }
            }
            if byte == 0x0A || byte == 0x0D {
                if byte == 0x0D {
                    sawCarriageReturn = true
                }
                guard let line = String(bytes: pendingLineBytes, encoding: .utf8) else {
                    pendingLineBytes.removeAll(keepingCapacity: true)
                    throw MobileProtocolError.invalidUTF8Stream
                }
                pendingLineBytes.removeAll(keepingCapacity: true)
                if let event = try feedLine(line) {
                    emitted.append(event)
                }
            } else {
                pendingLineBytes.append(byte)
                if pendingLineBytes.count > maxFrameBytes {
                    pendingLineBytes.removeAll(keepingCapacity: true)
                    isOversizedFrame = true
                    throw MobileProtocolError.sseFrameTooLarge(maxBytes: maxFrameBytes)
                }
            }
        }
        return emitted
    }

    private mutating func clearCurrentFrame() {
        currentID = nil
        currentEvent = nil
        dataLines.removeAll(keepingCapacity: true)
        currentFrameBytes = 0
        isOversizedFrame = false
    }
}
