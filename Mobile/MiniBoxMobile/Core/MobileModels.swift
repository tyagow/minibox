import Foundation
import MiniBoxSharedCore

// App-local view models. Wire DTOs from MiniBoxSharedCore are mapped into these
// in one place (`Networking/MobileWireBridge.swift`), so a wire field rename
// during integration touches exactly one file. This file imports Foundation only.

/// The paired Hub, as stored in the Keychain. The Bearer token is stored separately.
public struct MobileHubPairing: Codable, Equatable, Sendable {
    public let origin: URL
    public let hubID: String
    public let hubName: String
    public let deviceID: String
    public let pairedAt: Date
    public let expiresAt: Date?
    public let grantedScopes: [String]

    public init(origin: URL, hubID: String, hubName: String, deviceID: String,
                pairedAt: Date, expiresAt: Date?, grantedScopes: [String]) {
        self.origin = origin
        self.hubID = hubID
        self.hubName = hubName
        self.deviceID = deviceID
        self.pairedAt = pairedAt
        self.expiresAt = expiresAt
        self.grantedScopes = grantedScopes
    }

    public func allows(_ scope: MobileScope) -> Bool { grantedScopes.contains(scope.rawValue) }
}

/// Scopes the Hub may grant to a paired device (plan §4 "Pair once per device").
public enum MobileScope: String, Codable, Sendable, CaseIterable {
    case radarRead = "radar.read"
    case archiveWrite = "archive.write"
    case decisionRespond = "decision.respond"
    case previewRead = "preview.read"
    case conversationSync = "conversation.sync"
    case wakeRegister = "wake.register"
}

/// The optional, separately paired M5 Max inference endpoint (inference-only credential).
public struct MobileInferencePairing: Codable, Equatable, Sendable {
    public let origin: URL
    public let modelID: String

    public init(origin: URL, modelID: String) {
        self.origin = origin
        self.modelID = modelID
    }
}

public enum MobileReceiptPhase: String, Codable, Sendable, CaseIterable {
    case saved, received, completed, failed, unknown

    /// Portuguese label shown in the live receipt row.
    public var label: String {
        switch self {
        case .saved: "Resposta salva"
        case .received: "Recebida"
        case .completed: "Concluída"
        case .failed: "Falhou"
        case .unknown: "Resultado desconhecido"
        }
    }

    /// Ordered steps for the receipt track. `failed` and `unknown` replace the tail.
    public static let track: [MobileReceiptPhase] = [.saved, .received, .completed]
}

public enum MobileActionRole: String, Codable, Sendable {
    case primary, secondary, destructive
}

/// One authorized action descriptor from the Hub snapshot. The phone never invents actions.
public struct MobileRadarAction: Codable, Equatable, Hashable, Sendable, Identifiable {
    public let id: String
    public let label: String
    public let role: MobileActionRole
    /// High-impact, unknown-risk or explicitly confirmed actions require the 850 ms hold + biometric gate.
    public let requiresHold: Bool
    public let requiresEvidence: Bool
    public let requiresInput: Bool

    public init(id: String, label: String, role: MobileActionRole, requiresHold: Bool,
                requiresEvidence: Bool, requiresInput: Bool) {
        self.id = id
        self.label = label
        self.role = role
        self.requiresHold = requiresHold
        self.requiresEvidence = requiresEvidence
        self.requiresInput = requiresInput
    }
}

/// One decision in a Decision Sheet (`template: "decision_sheet"`).
public struct MobileDecisionItem: Codable, Equatable, Hashable, Sendable, Identifiable {
    public let id: String
    public let title: String
    public let recommendation: String
    public let meaning: String?
    public let ifAccept: String?
    public let ifOpposite: String?
    public let acceptLabel: String
    public let oppositeLabel: String
    public let isHighStakes: Bool
    public let evidence: [String]

    public init(id: String, title: String, recommendation: String, meaning: String? = nil,
                ifAccept: String? = nil, ifOpposite: String? = nil, acceptLabel: String? = nil,
                oppositeLabel: String? = nil, isHighStakes: Bool, evidence: [String] = []) {
        self.id = id
        self.title = title
        self.recommendation = recommendation
        self.meaning = meaning
        self.ifAccept = ifAccept
        self.ifOpposite = ifOpposite
        self.acceptLabel = acceptLabel ?? "Aceitar"
        self.oppositeLabel = oppositeLabel ?? "Oposto"
        self.isHighStakes = isHighStakes
        self.evidence = evidence
    }
}

public struct MobileDecisionSheet: Codable, Equatable, Hashable, Sendable {
    public let title: String
    public let summary: String?
    public let preselectNormalRecommendations: Bool
    public let items: [MobileDecisionItem]

    public init(title: String, summary: String?, preselectNormalRecommendations: Bool, items: [MobileDecisionItem]) {
        self.title = title
        self.summary = summary
        self.preselectNormalRecommendations = preselectNormalRecommendations
        self.items = items
    }
}

/// The human's answer to one decision. `change` always carries a note.
public enum MobileDecisionChoice: Codable, Equatable, Hashable, Sendable {
    case accept
    case opposite
    case change(note: String)

    public var wireValue: String {
        switch self {
        case .accept: "accept"
        case .opposite: "opposite"
        case .change: "change"
        }
    }

    public var note: String? {
        if case .change(let note) = self { return note }
        return nil
    }
}

public enum MobileVisualMockKind: String, Codable, Sendable {
    case html, svg, png, jpeg, webp

    public var isMarkup: Bool { self == .html || self == .svg }
}

public struct MobileVisualVariant: Codable, Equatable, Hashable, Sendable, Identifiable {
    public let id: String
    public let label: String
    public let kind: MobileVisualMockKind
    public let byteCount: Int
    /// Lowercase hex SHA-256 of the asset bytes, checked before display.
    public let sha256: String

    public init(id: String, label: String, kind: MobileVisualMockKind, byteCount: Int, sha256: String) {
        self.id = id
        self.label = label
        self.kind = kind
        self.byteCount = byteCount
        self.sha256 = sha256
    }
}

public struct MobileVisualMock: Codable, Equatable, Hashable, Sendable {
    public let reviewID: String
    public let revision: String
    public let viewportWidth: Double
    public let viewportHeight: Double
    public let variants: [MobileVisualVariant]
    public let allowPins: Bool

    public init(reviewID: String, revision: String, viewportWidth: Double, viewportHeight: Double,
                variants: [MobileVisualVariant], allowPins: Bool) {
        self.reviewID = reviewID
        self.revision = revision
        self.viewportWidth = viewportWidth
        self.viewportHeight = viewportHeight
        self.variants = variants
        self.allowPins = allowPins
    }
}

/// A numbered review pin. Coordinates are 0...1 on the wire (`x_pct`, `y_pct`).
public struct MobileVisualPin: Codable, Equatable, Hashable, Sendable, Identifiable {
    public let id: String
    public var number: Int
    public let variantID: String
    public var xPct: Double
    public var yPct: Double
    public var comment: String

    public init(id: String = UUID().uuidString, number: Int, variantID: String,
                xPct: Double, yPct: Double, comment: String) {
        self.id = id
        self.number = number
        self.variantID = variantID
        self.xPct = xPct
        self.yPct = yPct
        self.comment = comment
    }
}

/// One card on the phone Radar: a change with a consequence and a source.
public struct MobileRadarCard: Codable, Equatable, Hashable, Sendable, Identifiable {
    public let id: UUID
    public let revision: String
    public let source: String
    public let title: String
    public let summary: String?
    public let createdAt: Date
    public let updatedAt: Date
    public let isPendingDecision: Bool
    public let interactionID: String?
    public let roundID: String?
    public let expiresAt: Date?
    public let actions: [MobileRadarAction]
    public let bodyDigest: String?
    public let decisionSheet: MobileDecisionSheet?
    public let visualMock: MobileVisualMock?
    public let receiptPhase: MobileReceiptPhase?
    public let canArchive: Bool
    public let isArchived: Bool
    public let isRead: Bool?
    public let isPinned: Bool?
    /// The round's status as the Mac last reported it ("pending", "expired", "responded"…). Nil from older Macs.
    public let roundStatus: String?

    public var isFiltered: Bool { !isPendingDecision && isRead == true && isPinned != true }

    public init(id: UUID, revision: String, source: String, title: String, summary: String?,
                createdAt: Date, updatedAt: Date, isPendingDecision: Bool, interactionID: String?,
                roundID: String?, expiresAt: Date?, actions: [MobileRadarAction], bodyDigest: String?,
                decisionSheet: MobileDecisionSheet?, visualMock: MobileVisualMock?,
                receiptPhase: MobileReceiptPhase?, canArchive: Bool, isArchived: Bool, isRead: Bool? = nil, isPinned: Bool? = nil,
                roundStatus: String? = nil) {
        self.id = id
        self.revision = revision
        self.source = source
        self.title = title
        self.summary = summary
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.isPendingDecision = isPendingDecision
        self.interactionID = interactionID
        self.roundID = roundID
        self.expiresAt = expiresAt
        self.actions = actions
        self.bodyDigest = bodyDigest
        self.decisionSheet = decisionSheet
        self.visualMock = visualMock
        self.receiptPhase = receiptPhase
        self.canArchive = canArchive
        self.isArchived = isArchived
        self.isRead = isRead
        self.isPinned = isPinned
        self.roundStatus = roundStatus
    }

    /// Options this phone can actually send. An empty decision sheet, or a sheet without a send action, offers none.
    public var optionCount: Int {
        MiniBoxArchivePolicy.optionCount(actionCount: actions.count, decisionSheetItemCount: decisionSheet?.items.count)
    }

    /// The card's question at `now`, by the rule the Mac uses too (`MiniBoxArchivePolicy`).
    /// The Mac lists an open round as not pending when it offers this phone nothing to send: that reads as `noOptions`.
    public func question(at now: Date) -> MiniBoxArchiveQuestion {
        guard interactionID != nil else { return .none }
        let status = roundStatus.map(MiniBoxArchivePolicy.RoundStatus.init(raw:)) ?? (isPendingDecision ? .open : .closed)
        return MiniBoxArchivePolicy.question(status: status, expiresAt: expiresAt,
                                             optionCount: isPendingDecision ? optionCount : 0, now: now)
    }

    /// An answerable round: open, in time and with at least one option this phone can send.
    public func isAnswerable(at now: Date) -> Bool {
        question(at: now) == .answerable
    }
}

public struct MobileConversationLine: Codable, Equatable, Sendable, Identifiable {
    public let id: String
    public let role: String
    public let author: String
    public let text: String
    public let timestamp: Date
}

/// The immutable evidence body for one item revision. `body` is indexed byte-for-byte.
public struct MobileEvidence: Codable, Equatable, Sendable {
    public let itemID: UUID
    public let revision: String
    public let digest: String
    public let body: String
    public let sourceLabel: String
    public let capturedAt: Date?
    public var conversation: [MobileConversationLine]?

    public init(itemID: UUID, revision: String, digest: String, body: String, sourceLabel: String, capturedAt: Date?,
                conversation: [MobileConversationLine]? = nil) {
        self.conversation = conversation
        self.itemID = itemID
        self.revision = revision
        self.digest = digest
        self.body = body
        self.sourceLabel = sourceLabel
        self.capturedAt = capturedAt
    }
}

/// One scoped, atomic board snapshot plus the cursor captured in the same Hub turn.
public struct MobileBoard: Codable, Equatable, Sendable {
    public let active: [MobileRadarCard]
    public let archived: [MobileRadarCard]
    public let activeAgents: Int?
    public let serverTime: Date
    public let cursor: String

    public init(active: [MobileRadarCard], archived: [MobileRadarCard], activeAgents: Int?,
                serverTime: Date, cursor: String) {
        self.active = active
        self.archived = archived
        self.activeAgents = activeAgents
        self.serverTime = serverTime
        self.cursor = cursor
    }

    public static let empty = MobileBoard(active: [], archived: [], activeAgents: nil,
                                          serverTime: .distantPast, cursor: "")

    /// Pending rounds first, then updates, newest first inside each group (plan §1).
    public var orderedActive: [MobileRadarCard] {
        active.sorted { lhs, rhs in
            if lhs.isPendingDecision != rhs.isPendingDecision { return lhs.isPendingDecision }
            return lhs.updatedAt > rhs.updatedAt
        }
    }

    public func pendingDecisionCount(at now: Date) -> Int {
        Set(active.filter { $0.isAnswerable(at: now) }.compactMap { $0.roundID ?? $0.interactionID }).count
    }
}

/// Connection state shown in the freshness pill.
public enum MobileConnectionState: Equatable, Sendable {
    case live
    case reconnecting(attempt: Int)
    case offline(MobileHubError)
    case unauthorized
    case unpaired

    var label: String {
        switch self {
        case .live: "Ao vivo"
        case .reconnecting: "Reconectando…"
        case .offline: "Sem conexão com o Mac"
        case .unauthorized, .unpaired: "Sem acesso"
        }
    }
}
