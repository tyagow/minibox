import Foundation

// MARK: - Typed Legacy/Direct Handoff Payloads (Backwards-Compatible)

public struct ImageHandoffPayload: Sendable {
    public let pngData: Data
    public let pixelWidth: Int
    public let pixelHeight: Int
    public let sourceName: String
    public let initialInstruction: String?

    public init(
        pngData: Data,
        pixelWidth: Int,
        pixelHeight: Int,
        sourceName: String,
        initialInstruction: String? = nil
    ) {
        self.pngData = pngData
        self.pixelWidth = pixelWidth
        self.pixelHeight = pixelHeight
        self.sourceName = sourceName
        self.initialInstruction = initialInstruction
    }
}

public struct TextDigestPayload: Sendable {
    public let text: String
    public let sourceName: String

    public init(text: String, sourceName: String) {
        self.text = text
        self.sourceName = sourceName
    }
}

// MARK: - Universal Shared Entity Model (Composable Cross-Mini-App Bus)

public enum MiniBoxEntityKind: String, CaseIterable, Codable, Equatable, Hashable, Sendable {
    case text
    case image
    case audio
    case link
}

/// Lightweight, universal entity passed between isolated MiniBox mini-apps (Rule R01).
/// Any mini-app can emit a `MiniBoxEntity` and any other mini-app can register a `MiniBoxEntityAction`
/// to receive it — enabling seamless workflows (SnapShot ↔ Prism ↔ Ticker ↔ future community apps)
/// with zero cross-module imports.
public struct MiniBoxEntity: Identifiable, Equatable, Sendable {
    public let id: UUID
    public let kind: MiniBoxEntityKind
    public let title: String?
    public let text: String?
    public let details: String?
    public let urlString: String?
    public let filePath: String?
    public let pngData: Data?
    public let pixelWidth: Int?
    public let pixelHeight: Int?
    public let sourceAppID: String
    public let sourceName: String
    public let channel: String?
    public let priority: String?
    public let ttlMinutes: Int?
    public let createdAt: Date

    public init(
        id: UUID = UUID(),
        kind: MiniBoxEntityKind,
        title: String? = nil,
        text: String? = nil,
        details: String? = nil,
        urlString: String? = nil,
        filePath: String? = nil,
        pngData: Data? = nil,
        pixelWidth: Int? = nil,
        pixelHeight: Int? = nil,
        sourceAppID: String,
        sourceName: String,
        channel: String? = nil,
        priority: String? = nil,
        ttlMinutes: Int? = nil,
        createdAt: Date = Date()
    ) {
        self.id = id
        self.kind = kind
        self.title = title
        self.text = text
        self.details = details
        self.urlString = urlString
        self.filePath = filePath
        self.pngData = pngData
        self.pixelWidth = pixelWidth
        self.pixelHeight = pixelHeight
        self.sourceAppID = sourceAppID
        self.sourceName = sourceName
        self.channel = channel
        self.priority = priority
        self.ttlMinutes = ttlMinutes
        self.createdAt = createdAt
    }

    public static func text(
        _ text: String,
        title: String? = nil,
        details: String? = nil,
        urlString: String? = nil,
        sourceAppID: String,
        sourceName: String,
        channel: String? = nil,
        priority: String? = nil,
        ttlMinutes: Int? = nil
    ) -> MiniBoxEntity {
        MiniBoxEntity(
            kind: .text,
            title: title,
            text: text,
            details: details,
            urlString: urlString,
            sourceAppID: sourceAppID,
            sourceName: sourceName,
            channel: channel,
            priority: priority,
            ttlMinutes: ttlMinutes
        )
    }

    public static func image(
        pngData: Data,
        pixelWidth: Int,
        pixelHeight: Int,
        filePath: String? = nil,
        title: String? = nil,
        sourceAppID: String,
        sourceName: String
    ) -> MiniBoxEntity {
        MiniBoxEntity(
            kind: .image,
            title: title,
            filePath: filePath,
            pngData: pngData,
            pixelWidth: pixelWidth,
            pixelHeight: pixelHeight,
            sourceAppID: sourceAppID,
            sourceName: sourceName
        )
    }

    public static func audio(
        filePath: String,
        transcript: String? = nil,
        title: String? = nil,
        sourceAppID: String,
        sourceName: String
    ) -> MiniBoxEntity {
        MiniBoxEntity(
            kind: .audio,
            title: title,
            text: transcript,
            filePath: filePath,
            sourceAppID: sourceAppID,
            sourceName: sourceName
        )
    }

    /// Best human-readable text payload combining title, text, details, and URL.
    public var combinedText: String {
        var parts: [String] = []
        if let title, !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            parts.append(title.trimmingCharacters(in: .whitespacesAndNewlines))
        }
        if let text, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            if parts.first != text.trimmingCharacters(in: .whitespacesAndNewlines) {
                parts.append(text.trimmingCharacters(in: .whitespacesAndNewlines))
            }
        }
        if let details, !details.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            parts.append(details.trimmingCharacters(in: .whitespacesAndNewlines))
        }
        if let urlString, !urlString.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            parts.append(urlString.trimmingCharacters(in: .whitespacesAndNewlines))
        }
        return parts.joined(separator: "\n\n")
    }
}

/// A discoverable cross-app action registered by a mini-app so ANY other mini-app can dynamically
/// show "Send to <App>" options for compatible shared entities.
public struct MiniBoxEntityAction: Identifiable, Sendable {
    public let id: String
    public let targetAppID: String
    public let title: String
    public let symbolName: String
    public let acceptedKinds: Set<MiniBoxEntityKind>
    public let handler: @MainActor @Sendable (MiniBoxEntity) -> Void

    public init(
        id: String,
        targetAppID: String,
        title: String,
        symbolName: String,
        acceptedKinds: Set<MiniBoxEntityKind>,
        handler: @escaping @MainActor @Sendable (MiniBoxEntity) -> Void
    ) {
        self.id = id
        self.targetAppID = targetAppID
        self.title = title
        self.symbolName = symbolName
        self.acceptedKinds = acceptedKinds
        self.handler = handler
    }
}

// MARK: - Decoupled Cross-Mini-App Handoff Bus

/// Decoupled cross-mini-app handoff & shared entity bus living in `MiniBoxCore`.
/// Keeps `*Tool` modules 100% isolated (Rule R01) while allowing any mini-app to call or share
/// typed entities (`text`, `image`, `audio`, `link`) with any other mini-app.
@MainActor
public final class MiniBoxHandoff {
    public static let shared = MiniBoxHandoff()

    // Direct typed shortcuts
    public var onImageForAnalysis: (@MainActor (ImageHandoffPayload) -> Void)?
    public var onTextForDigest: (@MainActor (TextDigestPayload) -> Void)?
    public var onTextForPrism: (@MainActor (MiniBoxEntity) -> Void)?
    public var onTextForAudioBrief: (@MainActor (MiniBoxEntity) -> Void)?
    public var onBroadcastToTicker: (@MainActor (MiniBoxEntity) -> Void)?
    public var onRequestScreenCapture: (@MainActor () -> Void)?
    public var onOpenQuickChatWithContext: (@MainActor (String, String?, String?) -> Void)?
    public var onOpenQuickChatVoice: (@MainActor () -> Void)?
    /// Intercepts global `⌥⇧V` voice trigger when the unified Living Capsule is active; return `true` if handled.
    public var onTriggerGlobalVoice: (@MainActor () -> Bool)?

    // Generic discoverable entity actions (any mini-app can register & discover!)
    public private(set) var entityActions: [MiniBoxEntityAction] = []

    private init() {}

    // MARK: - Capability Probes

    public var canAnalyzeImages: Bool { onImageForAnalysis != nil }
    public var canQueueDigest: Bool { onTextForDigest != nil }
    public var canOpenInPrism: Bool { onTextForPrism != nil }
    public var canListenAudioBrief: Bool { onTextForAudioBrief != nil }
    public var canBroadcastToTicker: Bool { onBroadcastToTicker != nil }
    public var canCaptureScreen: Bool { onRequestScreenCapture != nil }
    public var canOpenQuickChatWithContext: Bool { onOpenQuickChatWithContext != nil }
    public var canOpenQuickChatVoice: Bool { onOpenQuickChatVoice != nil }

    // MARK: - Direct Typed Dispatchers

    @discardableResult
    public func sendImageForAnalysis(_ payload: ImageHandoffPayload) -> Bool {
        guard let handler = onImageForAnalysis else { return false }
        handler(payload)
        return true
    }

    @discardableResult
    public func sendTextForDigest(_ payload: TextDigestPayload) -> Bool {
        guard let handler = onTextForDigest else { return false }
        handler(payload)
        return true
    }

    @discardableResult
    public func sendTextForPrism(_ entity: MiniBoxEntity) -> Bool {
        guard let handler = onTextForPrism else { return false }
        handler(entity)
        return true
    }

    @discardableResult
    public func sendTextForAudioBrief(_ entity: MiniBoxEntity) -> Bool {
        guard let handler = onTextForAudioBrief else { return false }
        handler(entity)
        return true
    }

    @discardableResult
    public func broadcastToTicker(_ entity: MiniBoxEntity) -> Bool {
        guard let handler = onBroadcastToTicker else { return false }
        handler(entity)
        return true
    }

    @discardableResult
    public func requestScreenCapture() -> Bool {
        guard let handler = onRequestScreenCapture else { return false }
        handler()
        return true
    }

    @discardableResult
    public func openQuickChatWithContext(
        prompt: String,
        title: String? = nil,
        workspacePath: String? = nil
    ) -> Bool {
        guard let handler = onOpenQuickChatWithContext else { return false }
        handler(prompt, title, workspacePath)
        return true
    }

    @discardableResult
    public func openQuickChatVoice() -> Bool {
        guard let handler = onOpenQuickChatVoice else { return false }
        handler()
        return true
    }

    // MARK: - Discoverable Shared Entity Actions Registry

    public func registerEntityAction(_ action: MiniBoxEntityAction) {
        if let idx = entityActions.firstIndex(where: { $0.id == action.id }) {
            entityActions[idx] = action
        } else {
            entityActions.append(action)
        }
    }

    public func unregisterEntityAction(id: String) {
        entityActions.removeAll(where: { $0.id == id })
    }

    /// Returns all registered cross-app actions that accept `kind`, optionally excluding the emitting app.
    public func actions(
        for kind: MiniBoxEntityKind,
        excludingAppID: String? = nil
    ) -> [MiniBoxEntityAction] {
        entityActions.filter { action in
            guard action.acceptedKinds.contains(kind) else { return false }
            if let excludingAppID, action.targetAppID == excludingAppID {
                return false
            }
            return true
        }
    }

    @discardableResult
    public func dispatch(entity: MiniBoxEntity, toActionID actionID: String) -> Bool {
        guard let action = entityActions.first(where: { $0.id == actionID }),
              action.acceptedKinds.contains(entity.kind) else {
            return false
        }
        action.handler(entity)
        return true
    }
}
