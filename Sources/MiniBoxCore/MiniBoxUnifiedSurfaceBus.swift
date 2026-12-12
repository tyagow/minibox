import SwiftUI

public struct MiniBoxTickerFeedSnapshot: Equatable, Sendable {
    public let total: Int
    public let pending: Int
    public init(total: Int, pending: Int) {
        self.total = total
        self.pending = pending
    }
}

@MainActor public protocol MiniBoxTickerSurfaceBridge: AnyObject {
    var feedSnapshot: MiniBoxTickerFeedSnapshot { get }
    func setDetached(_ detached: Bool)
    func makeRail() -> AnyView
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

@MainActor public protocol MiniBoxPrismSnippetProvider: AnyObject {
    var contextSnippets: [MiniBoxPrismSnippet] { get }
}

public enum MiniBoxWorkspacePaneMode: String, Codable, CaseIterable, Sendable {
    case prismOnly, split, tickerOnly
}

@MainActor @Observable
public final class MiniBoxUnifiedSurfaceBus {
    public static let shared = MiniBoxUnifiedSurfaceBus()
    public nonisolated static let stopObserverVoiceNotification = Notification.Name("minibox.core.stopObserverVoice")
    private static let key = "minibox.core.tickerDetached"
    private let defaults: UserDefaults
    public let state: MiniBoxSurfaceState
    public var detached: Bool { state.detached }
    public var paneMode: MiniBoxWorkspacePaneMode { state.paneMode }
    public var expanded: Bool { state.expanded }
    public private(set) weak var rawBridge: (any MiniBoxTickerSurfaceBridge)?
    private weak var snippetProvider: (any MiniBoxPrismSnippetProvider)?
    public var prismSnippets: [MiniBoxPrismSnippet] {
        isPrismAvailable && isBridgeEnabledCheck() ? snippetProvider?.contextSnippets ?? [] : []
    }
    private var isBridgeEnabledCheck: () -> Bool = { true }
    private var isPrismEnabledCheck: () -> Bool = { true }
    private var revealPrism: (() -> Void)?
    private var priorDockedPaneMode: MiniBoxWorkspacePaneMode?

    public var bridge: (any MiniBoxTickerSurfaceBridge)? {
        guard isBridgeEnabledCheck() else { return nil }
        return rawBridge
    }

    public var prismWindowVisible = false
    public var isPrismTickerVisible: Bool {
        prismWindowVisible && !detached && expanded && isPrismAvailable && bridge != nil
    }

    public var isPrismAvailable: Bool {
        isPrismEnabledCheck()
    }

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        let saved = defaults.bool(forKey: Self.key)
        state = MiniBoxSurfaceState(detached: saved, defaults: defaults)
    }

    public func connect(
        _ bridge: any MiniBoxTickerSurfaceBridge,
        snippets: (any MiniBoxPrismSnippetProvider)? = nil,
        isBridgeEnabled: @escaping () -> Bool = { true },
        isPrismEnabled: @escaping () -> Bool = { true },
        reveal: @escaping () -> Void
    ) {
        self.rawBridge = bridge
        snippetProvider = snippets
        self.isBridgeEnabledCheck = isBridgeEnabled
        self.isPrismEnabledCheck = isPrismEnabled
        self.revealPrism = reveal
        if !detached && isBridgeEnabled() && isPrismEnabled() {
            bridge.setDetached(false)
        }
    }

    public func setPaneMode(_ mode: MiniBoxWorkspacePaneMode, reveal: Bool = false) {
        guard isPrismAvailable else { return }
        priorDockedPaneMode = nil
        let docking = detached && mode != .prismOnly
        if docking {
            state.detached = false
            defaults.set(false, forKey: Self.key)
        }
        state.paneMode = mode
        // The HUD consults expanded when transferring a live editor.
        if docking { bridge?.setDetached(false) }
        if reveal { revealPrism?() }
    }

    public func togglePrismVisibility() {
        guard bridge != nil else { return }
        setPaneMode(paneMode == .split ? .tickerOnly : .split)
    }

    public func detach(reveal: Bool = true) {
        priorDockedPaneMode = nil
        guard !detached else { return }
        state.detached = true
        state.paneMode = .prismOnly
        defaults.set(true, forKey: Self.key)
        if reveal { bridge?.setDetached(true) }
    }

    public func detachForAutoWake() {
        guard !detached else { return }
        let prior = paneMode
        detach(reveal: false)
        if prior != .prismOnly { priorDockedPaneMode = prior }
    }

    public func restoreDockedModeIfNeeded() {
        guard let priorDockedPaneMode else { return }
        self.priorDockedPaneMode = nil
        // The HUD is already closing. Calling the bridge here would hide it twice.
        state.detached = false
        defaults.set(false, forKey: Self.key)
        state.paneMode = priorDockedPaneMode
    }

    public func dock(reveal: Bool = true) {
        setPaneMode(state.lastTickerMode, reveal: reveal)
    }

    public func toggle() {
        guard bridge != nil else { return }
        setPaneMode(expanded ? .prismOnly : state.lastTickerMode)
    }

    /// Notifies any embedded Local Observer voice controllers hosted inside `window` to immediately stop capture
    /// when that panel hides (`orderOut`) without disturbing standalone windows.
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

public struct MiniBoxSavedFilterView: Identifiable, Codable, Equatable, Sendable {
    public let id: UUID
    public let name: String
    public let filters: [MiniBoxSurfaceFilter]
    public let fromDeck: Bool

    public init(id: UUID = UUID(), name: String, filters: [MiniBoxSurfaceFilter], fromDeck: Bool = false) {
        self.id = id
        self.name = name
        self.filters = filters
        self.fromDeck = fromDeck
    }
}

@MainActor @Observable
public final class MiniBoxSurfaceState {
    public enum Depth: Sendable { case whisper, stack, wideSplit }
    public fileprivate(set) var detached: Bool
    private static let paneKey = "minibox.core.paneMode"
    private static let lastTickerKey = "minibox.core.lastTickerMode"
    public fileprivate(set) var paneMode: MiniBoxWorkspacePaneMode {
        didSet {
            guard oldValue != paneMode else { return }
            defaults.set(paneMode.rawValue, forKey: Self.paneKey)
            if expanded { defaults.set(paneMode.rawValue, forKey: Self.lastTickerKey) }
        }
    }
    public var expanded: Bool { paneMode != .prismOnly }
    fileprivate var lastTickerMode: MiniBoxWorkspacePaneMode {
        defaults.string(forKey: Self.lastTickerKey) == MiniBoxWorkspacePaneMode.tickerOnly.rawValue ? .tickerOnly : .split
    }
    public var width: CGFloat
    public var height: CGFloat
    public private(set) var selectedItemID: UUID?
    public var isUserEditing = false
    public var muteInformational = false
    public var pinnedFilters: [MiniBoxSurfaceFilter] = []
    public var savedFilterViews: [MiniBoxSavedFilterView] {
        didSet {
            defaults.set(try? JSONEncoder().encode(savedFilterViews), forKey: Self.viewsKey)
        }
    }
    public enum Split: String, Sendable {
        case rail, queue

        var key: String { "minibox.core.split." + rawValue }
        func clamp(_ ratio: CGFloat) -> CGFloat {
            ratio.isFinite ? min(0.75, max(0.2, ratio)) : (self == .rail ? 0.46 : 0.38)
        }
    }
    private var rail: CGFloat
    private var queue: CGFloat

    public func ratio(_ split: Split) -> CGFloat { split == .rail ? rail : queue }

    public func setRatio(_ ratio: CGFloat, for split: Split, persist: Bool = true) {
        let value = split.clamp(ratio)
        if split == .rail { rail = value } else { queue = value }
        if persist { defaults.set(Double(value), forKey: split.key) }
    }

    public func paneWidth(_ split: Split, available: CGFloat, minimum: CGFloat, otherMinimum: CGFloat) -> CGFloat {
        min(max(0, available - otherMinimum), max(minimum, available * ratio(split)))
    }

    private static let viewsKey = "minibox.core.savedFilterViews"
    private let defaults: UserDefaults

    public init(detached: Bool = false, width: CGFloat = 432, height: CGFloat = 540,
                defaults: UserDefaults = .standard) {
        self.detached = detached
        let saved = defaults.string(forKey: Self.paneKey).flatMap(MiniBoxWorkspacePaneMode.init(rawValue:))
        paneMode = detached ? .prismOnly : (saved ?? .split)
        self.width = width
        self.height = height
        self.defaults = defaults
        rail = Split.rail.clamp(defaults.object(forKey: Split.rail.key) as? Double ?? 0.46)
        queue = Split.queue.clamp(defaults.object(forKey: Split.queue.key) as? Double ?? 0.38)
        savedFilterViews = defaults.data(forKey: Self.viewsKey).flatMap {
            try? JSONDecoder().decode([MiniBoxSavedFilterView].self, from: $0)
        } ?? []
    }

    public var depth: Depth { Self.depth(width: width, height: height) }

    public static func depth(width: CGFloat, height: CGFloat) -> Depth {
        if height <= 68 { return .whisper }
        return width >= 640 && height > 180 ? .wideSplit : .stack
    }

    public func select(_ id: UUID?, userInitiated: Bool = false) {
        guard userInitiated || !isUserEditing else { return }
        selectedItemID = id
    }

    public func mergeDeck(_ views: [MiniBoxSavedFilterView]) {
        let merged = savedFilterViews.filter { !$0.fromDeck } + views
        if savedFilterViews != merged { savedFilterViews = merged }
    }
}
