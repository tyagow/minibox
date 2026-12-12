import SwiftUI

public struct MiniBoxTickerFeedSnapshot: Equatable, Sendable {
    public let total: Int
    public let pending: Int
    public init(total: Int, pending: Int) {
        self.total = total
        self.pending = pending
    }
}

public struct MiniBoxPrismSnippet: Identifiable, Sendable {
    public let id: UUID
    public let title: String
    public let preview: String
    public let pinned: Bool

    public init(id: UUID, title: String, preview: String, pinned: Bool) {
        self.id = id
        self.title = title
        self.preview = preview
        self.pinned = pinned
    }
}

/// What Radar and Chat know about each other. Each one owns its windows; nothing here moves, opens or closes one.
@MainActor
public final class MiniBoxUnifiedSurfaceBus {
    public static let shared = MiniBoxUnifiedSurfaceBus()
    public nonisolated static let stopObserverVoiceNotification = Notification.Name("minibox.core.stopObserverVoice")

    /// Counts only, never a message. Returns nil while Radar is off.
    public var feedSnapshot: () -> MiniBoxTickerFeedSnapshot? = { nil }
    /// Chat notes that an answer in Radar may quote. Empty while Chat is off.
    public var prismSnippets: () -> [MiniBoxPrismSnippet] = { [] }

    public init() {}

    /// Stops any microphone inside `window` when that window hides, and leaves the other windows alone.
    public func notifySurfaceHidden(window: NSWindow? = nil) {
        NotificationCenter.default.post(name: Self.stopObserverVoiceNotification, object: window)
    }
}

public struct MiniBoxContextReference: Codable, Hashable, Sendable {
    public let source: String
    public let itemID: UUID
    public let contentHash: String

    public init(source: String, itemID: UUID, contentHash: String) {
        self.source = source
        self.itemID = itemID
        self.contentHash = contentHash
    }
}

public struct MiniBoxContextSnapshot: Codable, Equatable, Sendable {
    public let references: [MiniBoxContextReference]
    public let capturedAt: Date

    public init(references: [MiniBoxContextReference], capturedAt: Date = .now) {
        self.references = references
        self.capturedAt = capturedAt
    }
}

public enum MiniBoxSurfaceFilter: Hashable, Codable, Sendable {
    case source(String), channel(String), status(String), priority(String), type(String), search(String), pending
}

/// What one window shows. Two windows never share an instance, so one cannot disturb the other.
@MainActor @Observable
public final class MiniBoxSurfaceState {
    public private(set) var selectedItemID: UUID?
    public var isUserEditing = false
    public var pinnedFilters: [MiniBoxSurfaceFilter] = []

    /// The share of the width that the list keeps beside an open message.
    public private(set) var listRatio: CGFloat
    private static let ratioKey = "minibox.core.split.queue"
    private static let defaultRatio: CGFloat = 0.38

    public func setListRatio(_ ratio: CGFloat, persist: Bool = true) {
        listRatio = Self.clamp(ratio)
        if persist { defaults.set(Double(listRatio), forKey: Self.ratioKey) }
    }

    public func listWidth(available: CGFloat, minimum: CGFloat, otherMinimum: CGFloat) -> CGFloat {
        min(max(0, available - otherMinimum), max(minimum, available * listRatio))
    }

    private static func clamp(_ ratio: CGFloat) -> CGFloat { ratio.isFinite ? min(0.75, max(0.2, ratio)) : defaultRatio }

    private let defaults: UserDefaults

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        listRatio = Self.clamp(defaults.object(forKey: Self.ratioKey) as? Double ?? Self.defaultRatio)
    }

    public func select(_ id: UUID?, userInitiated: Bool = false) {
        guard userInitiated || !isUserEditing else { return }
        selectedItemID = id
    }
}
