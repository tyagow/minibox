import AppKit
import Foundation
import MiniBoxCore
import Observation
import SwiftUI

// MARK: - Independent Floating Widget Spec & Models (Rule R06)

public enum TickerWidgetCompactness: String, CaseIterable, Identifiable, Codable, Sendable {
    case compact
    case comfortable

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .compact: return "Compacto"
        case .comfortable: return "Confortável"
        }
    }
}

public struct TickerWidgetFrame: Codable, Equatable, Sendable {
    public var x: Double
    public var y: Double
    public var width: Double
    public var height: Double

    public init(x: Double = 960, y: Double = 460, width: Double = 390, height: Double = 340) {
        self.x = x
        self.y = y
        self.width = min(max(width, 300), 840)
        self.height = min(max(height, 180), 860)
    }

    public var nsRect: NSRect {
        NSRect(x: x, y: y, width: width, height: height)
    }

    public init(rect: NSRect) {
        self.init(
            x: Double(rect.origin.x.rounded()),
            y: Double(rect.origin.y.rounded()),
            width: Double(rect.size.width.rounded()),
            height: Double(rect.size.height.rounded())
        )
    }
}

public struct TickerFloatingWidgetSpec: Identifiable, Codable, Equatable, Sendable {
    public let id: UUID
    public var title: String
    public var isVisible: Bool

    // Independent per-widget filter
    public var channels: [String]
    public var priorities: [TickerPriority]
    public var onlyPendingActions: Bool
    public var messageTypes: [String]
    public var searchQuery: String

    // Independent per-widget style & geometry
    public var compactness: TickerWidgetCompactness
    public var opacity: Double
    public var accentHex: String
    public var frame: TickerWidgetFrame
    public var autoHideOnIdle: Bool

    public init(
        id: UUID = UUID(),
        title: String,
        isVisible: Bool = true,
        channels: [String] = [],
        priorities: [TickerPriority] = [],
        onlyPendingActions: Bool = false,
        messageTypes: [String] = [],
        searchQuery: String = "",
        compactness: TickerWidgetCompactness = .comfortable,
        opacity: Double = 0.76,
        accentHex: String = "#3D9EE0",
        frame: TickerWidgetFrame = TickerWidgetFrame(),
        autoHideOnIdle: Bool = false
    ) {
        self.id = id
        let cleaned = title.trimmingCharacters(in: .whitespacesAndNewlines)
        self.title = cleaned.isEmpty ? "Widget" : cleaned
        self.isVisible = isVisible
        self.channels = Self.normalizeStrings(channels, stripHash: true)
        self.priorities = Array(NSOrderedSet(array: priorities)) as? [TickerPriority] ?? priorities
        self.onlyPendingActions = onlyPendingActions
        self.messageTypes = Self.normalizeStrings(messageTypes, stripHash: false)
        self.searchQuery = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        self.compactness = compactness
        self.opacity = min(max(opacity, 0.55), 1.0)
        self.accentHex = accentHex.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "#3D9EE0" : accentHex
        self.frame = frame
        self.autoHideOnIdle = autoHideOnIdle
    }

    private enum CodingKeys: String, CodingKey {
        case id
        case title
        case isVisible
        case channels
        case priorities
        case onlyPendingActions
        case messageTypes
        case searchQuery
        case compactness
        case opacity
        case accentHex
        case frame
        case autoHideOnIdle
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            id: try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID(),
            title: try c.decodeIfPresent(String.self, forKey: .title) ?? "Widget",
            isVisible: try c.decodeIfPresent(Bool.self, forKey: .isVisible) ?? true,
            channels: try c.decodeIfPresent([String].self, forKey: .channels) ?? [],
            priorities: try c.decodeIfPresent([TickerPriority].self, forKey: .priorities) ?? [],
            onlyPendingActions: try c.decodeIfPresent(Bool.self, forKey: .onlyPendingActions) ?? false,
            messageTypes: try c.decodeIfPresent([String].self, forKey: .messageTypes) ?? [],
            searchQuery: try c.decodeIfPresent(String.self, forKey: .searchQuery) ?? "",
            compactness: try c.decodeIfPresent(TickerWidgetCompactness.self, forKey: .compactness) ?? .comfortable,
            opacity: try c.decodeIfPresent(Double.self, forKey: .opacity) ?? 0.76,
            accentHex: try c.decodeIfPresent(String.self, forKey: .accentHex) ?? "#3D9EE0",
            frame: try c.decodeIfPresent(TickerWidgetFrame.self, forKey: .frame) ?? TickerWidgetFrame(),
            autoHideOnIdle: try c.decodeIfPresent(Bool.self, forKey: .autoHideOnIdle) ?? false
        )
    }

    public static let accentPalette: [(name: String, hex: String)] = [
        ("Sky", "#3D9EE0"),
        ("Vermilion", "#E04F40"),
        ("Sage", "#48B589"),
        ("Amber", "#E59D35"),
        ("Indigo", "#7587EB"),
        ("Titanium", "#8D96A3")
    ]

    public var accentColor: Color {
        Self.color(fromHex: accentHex) ?? TickerTheme.accent
    }

    public func matches(_ item: TickerItem) -> Bool {
        if onlyPendingActions && !item.hasPendingInteraction {
            return false
        }

        if !channels.isEmpty {
            let itemChannel = TickerItem.normalizeChannel(item.channel)
            if !channels.contains(itemChannel) {
                return false
            }
        }

        if !priorities.isEmpty && !priorities.contains(item.priority) {
            return false
        }

        if !messageTypes.isEmpty {
            let itemType = item.messageType?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() ?? ""
            let itemCategory = item.category?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() ?? ""
            let itemTemplate = item.interaction?.templateID?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() ?? ""
            let matched = messageTypes.contains { target in
                target == itemType || target == itemCategory || target == itemTemplate
            }
            if !matched {
                return false
            }
        }

        let needle = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if !needle.isEmpty {
            let haystack = [
                item.text,
                item.details ?? "",
                item.source,
                item.channel,
                item.messageType ?? "",
                item.interaction?.provenance ?? ""
            ].joined(separator: " ").lowercased()
            if !haystack.contains(needle) {
                return false
            }
        }

        return true
    }

    public var filterSummaryChips: [String] {
        var chips: [String] = []
        if onlyPendingActions {
            chips.append("⚡ Ações")
        }
        for ch in channels.prefix(3) {
            chips.append("#\(ch)")
        }
        if channels.count > 3 {
            chips.append("+\(channels.count - 3)")
        }
        for pri in priorities {
            chips.append(pri.displayName)
        }
        for mt in messageTypes.prefix(2) {
            chips.append(mt)
        }
        if !searchQuery.isEmpty {
            chips.append("“\(searchQuery)”")
        }
        if chips.isEmpty {
            chips.append("Todos")
        }
        return chips
    }

    /// Filter chips for the floating widget header, omitting a redundant `#channel` chip
    /// when the widget title already matches that sole channel.
    public var headerDisplayChips: [String] {
        var chips: [String] = []
        if onlyPendingActions {
            chips.append("⇄ Ações")
        }
        let redundantSingleChannel: String? = {
            guard channels.count == 1, let sole = channels.first else { return nil }
            let normTitle = Self.normalizeTitleForChannelMatch(title)
            let normChannel = Self.normalizeTitleForChannelMatch(sole)
            return (!normTitle.isEmpty && normTitle == normChannel) ? sole : nil
        }()
        let visibleChannels = channels.filter { $0 != redundantSingleChannel }
        for ch in visibleChannels.prefix(3) {
            chips.append("#\(ch)")
        }
        if visibleChannels.count > 3 {
            chips.append("+\(visibleChannels.count - 3)")
        }
        for pri in priorities {
            chips.append(pri.displayName)
        }
        for mt in messageTypes.prefix(2) {
            chips.append(mt)
        }
        if !searchQuery.isEmpty {
            chips.append("“\(searchQuery)”")
        }
        return chips
    }

    private static func normalizeTitleForChannelMatch(_ value: String) -> String {
        value
            .folding(options: [.diacriticInsensitive, .caseInsensitive], locale: .current)
            .replacingOccurrences(of: "#", with: "")
            .replacingOccurrences(of: "-", with: "")
            .replacingOccurrences(of: "_", with: "")
            .replacingOccurrences(of: " ", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    // MARK: Built-In Quick Widget Factories

    public static func presetActions(offsetIndex: Int = 0) -> TickerFloatingWidgetSpec {
        let shift = Double(offsetIndex % 5) * 28.0
        return TickerFloatingWidgetSpec(
            title: "Ações de IA",
            isVisible: true,
            onlyPendingActions: true,
            compactness: .comfortable,
            opacity: 0.76,
            accentHex: "#E59D35",
            frame: TickerWidgetFrame(x: 980 - shift, y: 420 - shift, width: 410, height: 380)
        )
    }

    public static func presetChannel(_ channel: String, offsetIndex: Int = 0) -> TickerFloatingWidgetSpec {
        let slug = TickerItem.normalizeChannel(channel.hasPrefix("#") ? String(channel.dropFirst()) : channel)
        let title = slug.replacingOccurrences(of: "-", with: " ").capitalized
        let shift = Double(offsetIndex % 5) * 28.0
        return TickerFloatingWidgetSpec(
            title: title,
            isVisible: true,
            channels: [slug],
            compactness: .comfortable,
            opacity: 0.76,
            accentHex: "#3D9EE0",
            frame: TickerWidgetFrame(x: 920 - shift, y: 360 - shift, width: 390, height: 340)
        )
    }

    public static func presetUrgent(offsetIndex: Int = 0) -> TickerFloatingWidgetSpec {
        let shift = Double(offsetIndex % 5) * 28.0
        return TickerFloatingWidgetSpec(
            title: "Alertas Críticos",
            isVisible: true,
            priorities: [.breaking, .urgent],
            compactness: .comfortable,
            opacity: 0.76,
            accentHex: "#E59D35",
            frame: TickerWidgetFrame(x: 860 - shift, y: 320 - shift, width: 390, height: 340)
        )
    }

    // MARK: Loose JSON Parser (AI Plans & MCP)

    public static func parse(from dict: [String: Any]) -> TickerFloatingWidgetSpec? {
        let rawTitle = (dict["title"] as? String)
            ?? (dict["name"] as? String)
            ?? ""
        let channels = (dict["channels"] as? [Any])?
            .compactMap { $0 as? String }
            ?? (dict["channel"] as? String).map { [$0] }
            ?? []
        let prioritiesRaw = (dict["priorities"] as? [Any])?
            .compactMap { $0 as? String }
            ?? (dict["priority"] as? String).map { [$0] }
            ?? []
        let priorities = prioritiesRaw.map { TickerPriority.normalized(from: $0) }
        let onlyPending = (dict["onlyPendingActions"] as? Bool)
            ?? (dict["only_pending_actions"] as? Bool)
            ?? (dict["pending_actions_only"] as? Bool)
            ?? false
        let messageTypes = ((dict["messageTypes"] as? [Any]) ?? (dict["message_types"] as? [Any]))?
            .compactMap { $0 as? String } ?? []
        let searchQuery = (dict["searchQuery"] as? String)
            ?? (dict["search_query"] as? String)
            ?? ""
        let isVisible = (dict["isVisible"] as? Bool)
            ?? (dict["is_visible"] as? Bool)
            ?? true
        let compactnessRaw = (dict["compactness"] as? String)?.lowercased() ?? "comfortable"
        let compactness: TickerWidgetCompactness = (compactnessRaw == "compact" || compactnessRaw == "compacto")
            ? .compact
            : .comfortable
        let opacity = (dict["opacity"] as? Double) ?? 0.76
        let accentHex = (dict["accentHex"] as? String)
            ?? (dict["accent_hex"] as? String)
            ?? (onlyPending ? "#E04F40" : "#3D9EE0")
        let autoHideOnIdle = (dict["autoHideOnIdle"] as? Bool)
            ?? (dict["auto_hide_on_idle"] as? Bool)
            ?? false

        let title: String = {
            let trimmed = rawTitle.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty { return trimmed }
            if onlyPending { return "Ações de IA" }
            if let firstChannel = channels.first {
                return TickerItem.normalizeChannel(firstChannel).capitalized
            }
            if !priorities.isEmpty { return "Alertas" }
            return "Widget"
        }()

        var frame = TickerWidgetFrame()
        if let f = dict["frame"] as? [String: Any] {
            frame = TickerWidgetFrame(
                x: (f["x"] as? Double) ?? frame.x,
                y: (f["y"] as? Double) ?? frame.y,
                width: (f["width"] as? Double) ?? frame.width,
                height: (f["height"] as? Double) ?? frame.height
            )
        }

        let id = (dict["id"] as? String).flatMap(UUID.init(uuidString:)) ?? UUID()
        return TickerFloatingWidgetSpec(
            id: id,
            title: title,
            isVisible: isVisible,
            channels: channels,
            priorities: priorities,
            onlyPendingActions: onlyPending,
            messageTypes: messageTypes,
            searchQuery: searchQuery,
            compactness: compactness,
            opacity: opacity,
            accentHex: accentHex,
            frame: frame,
            autoHideOnIdle: autoHideOnIdle
        )
    }

    private static func normalizeStrings(_ raw: [String], stripHash: Bool) -> [String] {
        var seen = Set<String>()
        var result: [String] = []
        for entry in raw {
            let trimmed = entry.trimmingCharacters(in: .whitespacesAndNewlines)
            let stripped = (stripHash && trimmed.hasPrefix("#")) ? String(trimmed.dropFirst()) : trimmed
            let normalized = stripHash ? TickerItem.normalizeChannel(stripped) : stripped.lowercased()
            guard !normalized.isEmpty, seen.insert(normalized).inserted else { continue }
            result.append(normalized)
        }
        return result
    }

    private static func color(fromHex hex: String) -> Color? {
        let cleaned = hex.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "#", with: "")
        guard cleaned.count == 6, let rgb = UInt64(cleaned, radix: 16) else { return nil }
        let r = Double((rgb & 0xFF0000) >> 16) / 255.0
        let g = Double((rgb & 0x00FF00) >> 8) / 255.0
        let b = Double(rgb & 0x0000FF) / 255.0
        return Color(red: r, green: g, blue: b)
    }
}

// MARK: - Persistent Floating Widget Deck Store (Rule R06)

@MainActor
@Observable
public final class TickerWidgetDeckStore {
    public static let shared = TickerWidgetDeckStore()

    public private(set) var widgets: [TickerFloatingWidgetSpec] {
        didSet {
            guard !isSuppressingDeckNotifications else { return }
            save()
            onDeckChanged?()
        }
    }

    @ObservationIgnored
    public var onDeckChanged: (@MainActor () -> Void)?

    @ObservationIgnored
    private var isSuppressingDeckNotifications = false

    private let defaults: UserDefaults

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        if let data = defaults.data(forKey: TickerDefaultsKey.floatingWidgets),
           let decoded = try? JSONDecoder().decode([TickerFloatingWidgetSpec].self, from: data) {
            self.widgets = decoded
        } else {
            self.widgets = []
        }
    }

    public var visibleWidgets: [TickerFloatingWidgetSpec] {
        widgets.filter(\.isVisible)
    }

    public func matchingItems(for spec: TickerFloatingWidgetSpec, in store: TickerStore) -> [TickerItem] {
        store.activeItems.filter { spec.matches($0) }
    }

    @discardableResult
    public func addWidget(_ spec: TickerFloatingWidgetSpec) -> TickerFloatingWidgetSpec {
        var list = widgets
        list.append(spec)
        widgets = list
        return spec
    }

    /// Updates an existing widget matching by normalized title (preserving ID & user frame), or inserts a new one.
    @discardableResult
    public func upsertWidget(_ incoming: TickerFloatingWidgetSpec) -> TickerFloatingWidgetSpec {
        let needle = incoming.title.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: .current)
        if let idx = widgets.firstIndex(where: {
            $0.title.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: .current) == needle
        }) {
            var existing = widgets[idx]
            existing.title = incoming.title
            existing.isVisible = incoming.isVisible
            existing.channels = incoming.channels
            existing.priorities = incoming.priorities
            existing.onlyPendingActions = incoming.onlyPendingActions
            existing.messageTypes = incoming.messageTypes
            existing.searchQuery = incoming.searchQuery
            existing.compactness = incoming.compactness
            existing.opacity = incoming.opacity
            existing.accentHex = incoming.accentHex
            existing.autoHideOnIdle = incoming.autoHideOnIdle
            widgets[idx] = existing
            return existing
        }
        return addWidget(incoming)
    }

    public func updateWidget(_ spec: TickerFloatingWidgetSpec) {
        guard let idx = widgets.firstIndex(where: { $0.id == spec.id }) else { return }
        widgets[idx] = spec
    }

    public func setVisible(id: UUID, visible: Bool) {
        guard let idx = widgets.firstIndex(where: { $0.id == id }) else { return }
        widgets[idx].isVisible = visible
    }

    public func setAllVisible(_ visible: Bool) {
        guard !widgets.isEmpty else { return }
        widgets = widgets.map { spec in
            var copy = spec
            copy.isVisible = visible
            return copy
        }
    }

    public func removeWidget(id: UUID) {
        widgets.removeAll(where: { $0.id == id })
    }

    @discardableResult
    public func removeWidgets(matchingTitle query: String) -> Int {
        let needle = query
            .folding(options: [.diacriticInsensitive, .caseInsensitive], locale: .current)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !needle.isEmpty else { return 0 }
        let before = widgets.count
        widgets.removeAll { spec in
            let titleNorm = spec.title.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: .current)
            let channelMatch = spec.channels.contains { $0.lowercased() == needle }
            return titleNorm == needle || titleNorm.contains(needle) || channelMatch
        }
        return before - widgets.count
    }

    public func updateFrame(id: UUID, frame: TickerWidgetFrame) {
        guard let idx = widgets.firstIndex(where: { $0.id == id }) else { return }
        guard widgets[idx].frame != frame else { return }
        widgets[idx].frame = frame
    }

    /// Updates persisted widget geometry silently without triggering `onDeckChanged` / `syncWindows()`,
    /// preventing 120Hz drag/resize stutter on floating widget panels.
    public func updateFrameSilently(id: UUID, frame: TickerWidgetFrame) {
        guard let idx = widgets.firstIndex(where: { $0.id == id }) else { return }
        guard widgets[idx].frame != frame else { return }
        isSuppressingDeckNotifications = true
        widgets[idx].frame = frame
        isSuppressingDeckNotifications = false
        save()
    }

    public func replaceAll(_ specs: [TickerFloatingWidgetSpec]) {
        widgets = specs
    }

    private func save() {
        if let data = try? JSONEncoder().encode(widgets) {
            defaults.set(data, forKey: TickerDefaultsKey.floatingWidgets)
        }
    }
}

// MARK: - Multi-Widget Floating Window Controller (APPKIT-002 Compliant)

private final class TickerFloatingWidgetPanel: NSPanel {
    let widgetID: UUID

    init(widgetID: UUID, contentRect: NSRect) {
        self.widgetID = widgetID
        super.init(
            contentRect: contentRect,
            styleMask: [.borderless, .resizable, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        self.isOpaque = false
        self.backgroundColor = .clear
        self.hasShadow = true
        self.level = .floating
        self.hidesOnDeactivate = false
        self.isMovableByWindowBackground = false
        self.minSize = NSSize(width: 300, height: 180)
        self.maxSize = NSSize(width: 840, height: 860)
        self.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

@MainActor
public final class TickerFloatingWidgetWindowController: NSObject, NSWindowDelegate {
    private let store: TickerStore
    private let config: TickerConfigStore
    private let deckStore: TickerWidgetDeckStore
    private let onSelectItem: (TickerItem) -> Void
    private let onOpenMissionControl: () -> Void

    private var panels: [UUID: TickerFloatingWidgetPanel] = [:]
    private var geometryPersistTasks: [UUID: Task<Void, Never>] = [:]
    private var collapsedWidgetIDs: Set<UUID> = []
    private var animatingWidgetGenerations: [UUID: UInt64] = [:]
    private var isSyncingFrames = false

    private static let collapsedPillHeight: CGFloat = 42

    public init(
        store: TickerStore,
        config: TickerConfigStore,
        deckStore: TickerWidgetDeckStore = .shared,
        onSelectItem: @escaping (TickerItem) -> Void,
        onOpenMissionControl: @escaping () -> Void
    ) {
        self.store = store
        self.config = config
        self.deckStore = deckStore
        self.onSelectItem = onSelectItem
        self.onOpenMissionControl = onOpenMissionControl
        super.init()
    }

    public func syncWindows() {
        guard NSApp != nil && !TickerInteractionRuntime.isRunningTests else { return }

        let visibleSpecs = deckStore.visibleWidgets
        let visibleIDs = Set(visibleSpecs.map(\.id))

        // Close panels for hidden or removed widgets
        for (id, panel) in panels where !visibleIDs.contains(id) {
            geometryPersistTasks[id]?.cancel()
            geometryPersistTasks.removeValue(forKey: id)
            collapsedWidgetIDs.remove(id)
            animatingWidgetGenerations.removeValue(forKey: id)
            panel.delegate = nil
            panel.orderOut(nil)
            panel.close()
            panels.removeValue(forKey: id)
        }

        // Create or keep panels for visible widgets
        for spec in visibleSpecs {
            if let existing = panels[spec.id] {
                if !existing.isVisible {
                    existing.orderFrontRegardless()
                }
                continue
            }

            let clampedRect = clampRectToScreen(spec.frame.nsRect)
            let panel = TickerFloatingWidgetPanel(widgetID: spec.id, contentRect: clampedRect)
            panel.hidesOnDeactivate = false
            panel.delegate = self

            let rootView = TickerFloatingWidgetCardView(
                widgetID: spec.id,
                store: store,
                config: config,
                deckStore: deckStore,
                onSelectItem: onSelectItem,
                onOpenMissionControl: onOpenMissionControl,
                onAutoHideCollapsedChanged: { [weak self] collapsed in
                    self?.setWidgetCollapsed(id: spec.id, collapsed: collapsed)
                }
            )
            let hosting = NSHostingView(rootView: rootView)
            hosting.sizingOptions = []
            panel.contentView = hosting
            panel.alphaValue = 0
            panel.orderFrontRegardless()

            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.16
                ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
                panel.animator().alphaValue = 1
            }

            panels[spec.id] = panel
        }
    }

    public func closeAll() {
        for (_, task) in geometryPersistTasks {
            task.cancel()
        }
        geometryPersistTasks.removeAll()
        collapsedWidgetIDs.removeAll()
        animatingWidgetGenerations.removeAll()
        for (_, panel) in panels {
            panel.delegate = nil
            panel.orderOut(nil)
            panel.close()
        }
        panels.removeAll()
    }

    private func setWidgetCollapsed(id: UUID, collapsed: Bool) {
        guard let panel = panels[id],
              let spec = deckStore.widgets.first(where: { $0.id == id }) else { return }
        let currentlyCollapsed = collapsedWidgetIDs.contains(id)
        guard currentlyCollapsed != collapsed else { return }

        geometryPersistTasks[id]?.cancel()
        geometryPersistTasks.removeValue(forKey: id)

        let current = panel.frame
        let screen = NSScreen.screens.first(where: { $0.frame.intersects(current) }) ?? NSScreen.main
        let visible = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)

        let targetFrame: NSRect
        if collapsed {
            collapsedWidgetIDs.insert(id)
            panel.minSize = NSSize(width: 240, height: Self.collapsedPillHeight)
            let pillH = Self.collapsedPillHeight
            let clampedY = min(max(current.maxY - pillH, visible.minY + 12), visible.maxY - pillH - 12)
            targetFrame = NSRect(
                x: round(current.origin.x),
                y: round(clampedY),
                width: round(current.width),
                height: pillH
            )
        } else {
            collapsedWidgetIDs.remove(id)
            panel.minSize = NSSize(width: 300, height: 180)
            let fullH = min(max(CGFloat(spec.frame.height), 180), min(860, visible.height - 24))
            let desiredY = current.maxY - fullH
            let clampedY = min(max(desiredY, visible.minY + 12), visible.maxY - fullH - 12)
            targetFrame = NSRect(
                x: round(current.origin.x),
                y: round(clampedY),
                width: round(max(current.width, 300)),
                height: round(fullH)
            )
        }

        let nextGen = (animatingWidgetGenerations[id] ?? 0) &+ 1
        animatingWidgetGenerations[id] = nextGen
        isSyncingFrames = true
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = 0.20
            ctx.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            panel.animator().setFrame(targetFrame, display: true)
        }, completionHandler: { [weak self] in
            Task { @MainActor [weak self] in
                guard let self else { return }
                if self.animatingWidgetGenerations[id] == nextGen {
                    self.animatingWidgetGenerations.removeValue(forKey: id)
                }
                if self.animatingWidgetGenerations.isEmpty {
                    self.isSyncingFrames = false
                }
            }
        })
    }

    public func panelFrame(containing point: NSPoint) -> NSRect? {
        panels.values.first(where: { $0.isVisible && $0.frame.contains(point) })?.frame
    }

    public func windowDidMove(_ notification: Notification) {
        persistGeometry(from: notification)
    }

    public func windowDidEndLiveResize(_ notification: Notification) {
        persistGeometry(from: notification)
    }

    private func persistGeometry(from notification: Notification) {
        guard !isSyncingFrames,
              let panel = notification.object as? TickerFloatingWidgetPanel else { return }
        let widgetID = panel.widgetID
        guard animatingWidgetGenerations[widgetID] == nil else { return }
        geometryPersistTasks[widgetID]?.cancel()
        geometryPersistTasks[widgetID] = Task { @MainActor [weak self, weak panel] in
            try? await Task.sleep(for: .milliseconds(200))
            guard !Task.isCancelled, let self, let panel else { return }
            guard (NSEvent.pressedMouseButtons & 1) == 0 else { return }
            guard self.animatingWidgetGenerations[widgetID] == nil else { return }
            self.geometryPersistTasks.removeValue(forKey: widgetID)

            // CRITICAL: when dragging a collapsed 42pt pill, preserve the saved full widget height
            // anchored at `panel.frame.maxY` so blooming on hover always restores the full height!
            if self.collapsedWidgetIDs.contains(widgetID) {
                let savedHeight = self.deckStore.widgets.first(where: { $0.id == widgetID })?.frame.height ?? 340
                let preservedHeight = max(CGFloat(savedHeight), 180)
                let expandedRect = NSRect(
                    x: round(panel.frame.origin.x),
                    y: round(panel.frame.maxY - preservedHeight),
                    width: round(max(panel.frame.width, 300)),
                    height: round(preservedHeight)
                )
                self.deckStore.updateFrameSilently(id: widgetID, frame: TickerWidgetFrame(rect: expandedRect))
            } else {
                self.deckStore.updateFrameSilently(id: widgetID, frame: TickerWidgetFrame(rect: panel.frame))
            }
        }
    }

    private func clampRectToScreen(_ rect: NSRect) -> NSRect {
        let screen = NSScreen.screens.first(where: { $0.frame.intersects(rect) }) ?? NSScreen.main
        let visible = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let w = min(max(rect.width, 300), min(840, visible.width - 24))
        let h = min(max(rect.height, 180), min(860, visible.height - 24))
        let x = min(max(rect.origin.x, visible.minX + 12), visible.maxX - w - 12)
        let y = min(max(rect.origin.y, visible.minY + 12), visible.maxY - h - 12)
        return NSRect(x: round(x), y: round(y), width: round(w), height: round(h))
    }
}

// MARK: - AAA-Legibility Floating Widget Card & Inline Filter Editor

private struct TickerFloatingWidgetCardView: View {
    let widgetID: UUID
    @Bindable var store: TickerStore
    @Bindable var config: TickerConfigStore
    @Bindable var deckStore: TickerWidgetDeckStore
    let onSelectItem: (TickerItem) -> Void
    let onOpenMissionControl: () -> Void
    let onAutoHideCollapsedChanged: (Bool) -> Void

    @Environment(\.colorScheme) private var systemColorScheme
    @State private var showFilterPopover = false
    @State private var hoveredTooltip: String? = nil
    @State private var isWidgetHovered = false
    @State private var isAutoHideCollapsed = false
    @State private var autoHideCollapseTask: Task<Void, Never>? = nil
    @State private var activeInlineReplyIDs: Set<UUID> = []

    private var spec: TickerFloatingWidgetSpec? {
        deckStore.widgets.first(where: { $0.id == widgetID })
    }

    private var isLight: Bool {
        switch config.appearanceTheme {
        case .frostedLight: return true
        case .adaptiveSystem: return systemColorScheme == .light
        case .obsidianGlass, .notchRibbon, .amberTerminal: return false
        }
    }

    private var primaryText: Color {
        isLight ? Color(white: 0.08) : Color(white: 0.96)
    }

    private var secondaryText: Color {
        isLight ? Color(white: 0.30) : Color(white: 0.72)
    }

    private var tertiaryText: Color {
        isLight ? Color(white: 0.45) : Color(white: 0.54)
    }

    private var hairline: Color {
        isLight ? Color.black.opacity(0.09) : Color.white.opacity(0.10)
    }

    private var itemSurface: Color {
        isLight ? Color.black.opacity(0.045) : Color.white.opacity(0.065)
    }

    var body: some View {
        if let spec {
            let matching = deckStore.matchingItems(for: spec, in: store)
            let scale = CGFloat(config.readingScale)
            let effectiveOpacity = min(max(spec.opacity, 0.55), 1.0)

            Group {
                if isAutoHideCollapsed {
                    collapsedWidgetPill(spec: spec, count: matching.count, effectiveOpacity: effectiveOpacity)
                } else {
                    VStack(alignment: .leading, spacing: 0) {
                        widgetHeader(spec: spec, count: matching.count)

                        Rectangle()
                            .fill(hairline)
                            .frame(height: 0.65)

                        if matching.isEmpty {
                            VStack(spacing: 7) {
                                Image(systemName: "line.3.horizontal.decrease.circle")
                                    .font(.system(size: 19))
                                    .foregroundStyle(spec.accentColor.opacity(0.75))
                                Text("Nenhum item corresponde a este filtro")
                                    .font(.system(size: 12.5 * scale, weight: .semibold))
                                    .foregroundStyle(primaryText)
                                Text(spec.filterSummaryChips.joined(separator: " · "))
                                    .font(.system(size: 10.5 * scale, design: .monospaced))
                                    .foregroundStyle(secondaryText)
                                Button {
                                    showFilterPopover = true
                                } label: {
                                    Text("Ajustar Filtros")
                                        .font(.system(size: 11, weight: .semibold))
                                        .foregroundStyle(spec.accentColor)
                                        .padding(.horizontal, 11)
                                        .padding(.vertical, 5)
                                        .background(Capsule().fill(spec.accentColor.opacity(0.14)))
                                }
                                .buttonStyle(.plain)
                                .padding(.top, 2)
                            }
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                            .padding(18)
                        } else {
                            ScrollView(.vertical) {
                                VStack(spacing: spec.compactness == .compact ? 7 : 9) {
                                    ForEach(matching.prefix(15)) { item in
                                        TickerFloatingWidgetRowView(
                                            item: item,
                                            spec: spec,
                                            scale: scale,
                                            isLight: isLight,
                                            primaryText: primaryText,
                                            secondaryText: secondaryText,
                                            tertiaryText: tertiaryText,
                                            hairline: hairline,
                                            itemSurface: itemSurface,
                                            store: store,
                                            onSelectItem: onSelectItem,
                                            onInlineReplyActiveChanged: { active in
                                                if active {
                                                    activeInlineReplyIDs.insert(item.id)
                                                } else {
                                                    activeInlineReplyIDs.remove(item.id)
                                                }
                                            }
                                        )
                                    }
                                }
                                .padding(spec.compactness == .compact ? 10 : 12)
                            }
                            .scrollBounceBehavior(.basedOnSize)
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                    .modifier(
                        TickerGlassIsland(
                            cornerRadius: 15,
                            isLight: isLight,
                            accent: spec.accentColor,
                            nsAppearance: isLight ? NSAppearance(named: .aqua) : NSAppearance(named: .darkAqua),
                            customOpacity: effectiveOpacity,
                            includeShadow: false
                        )
                    )
                    .overlay(alignment: .bottomTrailing) {
                        Image(systemName: "arrow.up.left.and.arrow.down.right")
                            .font(.system(size: 8.5, weight: .semibold))
                            .foregroundStyle(tertiaryText.opacity(isWidgetHovered ? 0.72 : 0.25))
                            .padding(5)
                            .allowsHitTesting(false)
                    }
                }
            }
            .preferredColorScheme(isLight ? .light : .dark)
            .onHover { hovering in
                withAnimation(.easeOut(duration: 0.16)) {
                    isWidgetHovered = hovering
                }
            }
            .onAppear {
                updateAutoHideState(for: spec)
            }
            .onChange(of: isWidgetHovered) { _, _ in
                updateAutoHideState(for: spec)
            }
            .onChange(of: showFilterPopover) { _, _ in
                updateAutoHideState(for: spec)
            }
            .onChange(of: activeInlineReplyIDs.isEmpty) { _, _ in
                updateAutoHideState(for: spec)
            }
            .onChange(of: spec.autoHideOnIdle) { _, _ in
                updateAutoHideState(for: spec)
            }
            .onDisappear {
                autoHideCollapseTask?.cancel()
                autoHideCollapseTask = nil
            }
        }
    }

    private func updateAutoHideState(for spec: TickerFloatingWidgetSpec) {
        let shouldStayExpanded = !spec.autoHideOnIdle
            || isWidgetHovered
            || showFilterPopover
            || !activeInlineReplyIDs.isEmpty

        if shouldStayExpanded {
            autoHideCollapseTask?.cancel()
            autoHideCollapseTask = nil
            if isAutoHideCollapsed {
                withAnimation(.spring(response: 0.24, dampingFraction: 0.86)) {
                    isAutoHideCollapsed = false
                }
                onAutoHideCollapsedChanged(false)
            }
            return
        }

        guard !isAutoHideCollapsed, autoHideCollapseTask == nil else { return }
        autoHideCollapseTask = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(1000))
            guard !Task.isCancelled else { return }
            autoHideCollapseTask = nil
            guard let liveSpec = deckStore.widgets.first(where: { $0.id == widgetID }),
                  liveSpec.autoHideOnIdle,
                  !isWidgetHovered,
                  !showFilterPopover,
                  activeInlineReplyIDs.isEmpty else {
                return
            }
            withAnimation(.spring(response: 0.24, dampingFraction: 0.86)) {
                isAutoHideCollapsed = true
            }
            onAutoHideCollapsedChanged(true)
        }
    }

    private func collapsedWidgetPill(
        spec: TickerFloatingWidgetSpec,
        count: Int,
        effectiveOpacity: Double
    ) -> some View {
        HStack(spacing: 7) {
            DragGripDots(color: tertiaryText.opacity(isWidgetHovered ? 0.90 : 0.45))
                .frame(width: 9, height: 12)
                .allowsHitTesting(false)

            Circle()
                .fill(spec.accentColor)
                .frame(width: 7, height: 7)
                .shadow(color: spec.accentColor.opacity(0.60), radius: 3)
                .allowsHitTesting(false)

            Text(spec.title)
                .font(.system(size: 12.5, weight: .semibold))
                .foregroundStyle(primaryText)
                .lineLimit(1)
                .allowsHitTesting(false)

            Text("· \(count)")
                .font(.system(size: 10.5, weight: .bold, design: .monospaced))
                .foregroundStyle(spec.accentColor)
                .lineLimit(1)
                .fixedSize()
                .allowsHitTesting(false)

            Spacer(minLength: 4)

            Button {
                var updated = spec
                updated.autoHideOnIdle = false
                deckStore.updateWidget(updated)
            } label: {
                Image(systemName: "eye.slash.fill")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(spec.accentColor)
                    .frame(width: 24, height: 24)
                    .background(Circle().fill(spec.accentColor.opacity(0.16)))
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .help("Auto-Hide ativo — clique para fixar aberto")
        }
        .padding(.horizontal, 12)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(TickerHeaderDragArea())
        .modifier(
            TickerGlassIsland(
                isCapsule: true,
                isLight: isLight,
                accent: spec.accentColor,
                nsAppearance: isLight ? NSAppearance(named: .aqua) : NSAppearance(named: .darkAqua),
                customOpacity: effectiveOpacity,
                includeShadow: false
            )
        )
    }

    private func widgetHeader(spec: TickerFloatingWidgetSpec, count: Int) -> some View {
        let displayChips = spec.headerDisplayChips
        let controlsVisible = isWidgetHovered || showFilterPopover

        return VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 7) {
                Circle()
                    .fill(spec.accentColor)
                    .frame(width: 7, height: 7)
                    .shadow(color: spec.accentColor.opacity(0.55), radius: 3)
                    .allowsHitTesting(false)

                Text(spec.title)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(primaryText)
                    .lineLimit(1)
                    .allowsHitTesting(false)

                Text("\(count)")
                    .font(.system(size: 10, weight: .bold, design: .monospaced))
                    .foregroundStyle(spec.accentColor)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 1.5)
                    .background(Capsule().fill(spec.accentColor.opacity(0.15)))
                    .allowsHitTesting(false)

                Spacer(minLength: 4)

                HStack(spacing: 4) {
                    Button {
                        var updated = spec
                        updated.autoHideOnIdle.toggle()
                        deckStore.updateWidget(updated)
                    } label: {
                        Image(systemName: spec.autoHideOnIdle ? "eye.slash.fill" : "pin.fill")
                            .font(.system(size: 9.5, weight: .semibold))
                            .foregroundStyle(spec.autoHideOnIdle ? spec.accentColor : secondaryText)
                            .frame(width: 22, height: 22)
                            .background(
                                Circle().fill(
                                    spec.autoHideOnIdle
                                        ? spec.accentColor.opacity(0.16)
                                        : (isWidgetHovered ? itemSurface : Color.clear)
                                )
                            )
                            .contentShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .onHover { hovering in
                        hoveredTooltip = hovering
                            ? (spec.autoHideOnIdle ? "Auto-Hide ativo — clique para fixar" : "Fixar aberto — clique para Auto-Hide")
                            : nil
                    }
                    .help(
                        spec.autoHideOnIdle
                            ? "Auto-Hide ativo (expande no hover) — clique para fixar aberto"
                            : "Auto-Hide ao tirar o mouse (clique para fixar/soltar)"
                    )

                    Button {
                        showFilterPopover.toggle()
                    } label: {
                        HStack(spacing: 3.5) {
                            Image(systemName: "slider.horizontal.3")
                                .font(.system(size: 9.5, weight: .semibold))
                            Text("Filtro")
                                .font(.system(size: 10.5, weight: .semibold))
                        }
                        .foregroundStyle(showFilterPopover ? .white : primaryText)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3.5)
                        .background(Capsule().fill(showFilterPopover ? spec.accentColor : itemSurface))
                    }
                    .buttonStyle(.plain)
                    .onHover { hovering in
                        hoveredTooltip = hovering ? "Configurar filtros, canais e estilo deste widget" : nil
                    }
                    .help("Configurar filtros, canais, opacidade e estilo deste widget")
                    .popover(isPresented: $showFilterPopover, arrowEdge: .bottom) {
                        TickerFloatingWidgetFilterPopover(
                            spec: spec,
                            availableChannels: store.distinctChannels,
                            onUpdate: { updated in
                                deckStore.updateWidget(updated)
                            },
                            onDelete: {
                                showFilterPopover = false
                                deckStore.removeWidget(id: spec.id)
                            }
                        )
                    }

                    Button {
                        deckStore.setVisible(id: spec.id, visible: false)
                    } label: {
                        Image(systemName: "minus")
                            .font(.system(size: 10, weight: .bold))
                            .foregroundStyle(secondaryText)
                            .frame(width: 22, height: 22)
                            .background(Circle().fill(isWidgetHovered ? itemSurface : Color.clear))
                    }
                    .buttonStyle(.plain)
                    .onHover { hovering in
                        hoveredTooltip = hovering ? "Ocultar widget (reative no Assistente ✨)" : nil
                    }
                    .help("Ocultar widget (reative no Assistente ✨)")

                    Button {
                        deckStore.removeWidget(id: spec.id)
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 9.5, weight: .bold))
                            .foregroundStyle(secondaryText)
                            .frame(width: 22, height: 22)
                            .background(Circle().fill(isWidgetHovered ? itemSurface : Color.clear))
                    }
                    .buttonStyle(.plain)
                    .onHover { hovering in
                        hoveredTooltip = hovering ? "Remover widget" : nil
                    }
                    .help("Remover widget")
                }
                .opacity(controlsVisible ? 1.0 : 0.22)
                .animation(.easeOut(duration: 0.16), value: controlsVisible)
            }

            if let tip = hoveredTooltip, !tip.isEmpty {
                HStack {
                    Text(tip)
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(primaryText.opacity(0.88))
                        .lineLimit(1)
                    Spacer(minLength: 0)
                }
                .padding(.top, 2)
                .allowsHitTesting(false)
                .transition(.opacity)
            } else if !displayChips.isEmpty {
                HStack(spacing: 5) {
                    ForEach(displayChips, id: \.self) { chip in
                        Text(chip)
                            .font(.system(size: 9.5, weight: .semibold, design: .monospaced))
                            .foregroundStyle(secondaryText)
                            .padding(.horizontal, 6.5)
                            .padding(.vertical, 2)
                            .background(Capsule().fill(itemSurface))
                    }
                    Spacer(minLength: 0)
                }
                .allowsHitTesting(false)
            }
        }
        .padding(.horizontal, 13)
        .padding(.vertical, 10)
        .background(TickerHeaderDragArea())
    }
}

private struct TickerFloatingWidgetRowView: View {
    let item: TickerItem
    let spec: TickerFloatingWidgetSpec
    let scale: CGFloat
    let isLight: Bool
    let primaryText: Color
    let secondaryText: Color
    let tertiaryText: Color
    let hairline: Color
    let itemSurface: Color
    let store: TickerStore
    let onSelectItem: (TickerItem) -> Void
    let onInlineReplyActiveChanged: (Bool) -> Void

    @State private var isHovered = false
    @State private var inlinePendingAction: TickerCardAction? = nil
    @State private var inlineNoteText = ""
    @State private var inlineFeedback: String? = nil
    @State private var hostWindowBox = TickerHostWindowBox()
    @FocusState private var isInlineNoteFocused: Bool

    private static let warmAmber = Color(red: 0.98, green: 0.72, blue: 0.26)

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 11, style: .continuous)
        let isActionable = item.hasPendingInteraction
        let isCompact = spec.compactness == .compact
        let clampedScale = min(scale, 1.12)

        VStack(alignment: .leading, spacing: isCompact ? 5.5 : 7.5) {
            Button {
                onSelectItem(item)
            } label: {
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 6) {
                        Text(item.interaction?.provenance ?? item.source)
                            .font(.system(size: 10.5 * clampedScale, weight: .semibold))
                            .foregroundStyle(primaryText)
                            .lineLimit(1)

                        if spec.channels.count != 1 {
                            Text("#\(item.channel)")
                                .font(.system(size: 9.5 * clampedScale, weight: .medium, design: .monospaced))
                                .foregroundStyle(tertiaryText)
                                .lineLimit(1)
                        }

                        if isActionable {
                            Text("⇄")
                                .font(.system(size: 9.5, weight: .bold))
                                .foregroundStyle(Self.warmAmber)
                                .padding(.horizontal, 5)
                                .padding(.vertical, 1)
                                .background(Capsule().fill(Self.warmAmber.opacity(0.14)))
                        }

                        Spacer(minLength: 4)

                        if isHovered {
                            HStack(spacing: 2) {
                                Button {
                                    openTickerItemInPiQuickChat(item)
                                } label: {
                                    Image(systemName: "bolt.horizontal.fill")
                                        .font(.system(size: 9.5, weight: .semibold))
                                        .foregroundStyle(spec.accentColor)
                                        .frame(width: 22, height: 22)
                                        .contentShape(Circle())
                                }
                                .buttonStyle(.plain)
                                .help("Investigar com ⚡ Pi")

                                Button {
                                    onSelectItem(item)
                                } label: {
                                    Image(systemName: "arrow.up.left.and.arrow.down.right")
                                        .font(.system(size: 9, weight: .semibold))
                                        .foregroundStyle(secondaryText)
                                        .frame(width: 22, height: 22)
                                        .contentShape(Circle())
                                }
                                .buttonStyle(.plain)
                                .help("Expandir card completo")
                            }
                            .transition(.opacity)
                        } else {
                            Text(item.shortAgeLabel)
                                .font(.system(size: 10, design: .monospaced))
                                .foregroundStyle(tertiaryText)
                        }
                    }

                    Text(item.text)
                        .font(.system(size: (isActionable ? 13.5 : 13) * clampedScale, weight: isActionable ? .semibold : .medium))
                        .foregroundStyle(primaryText)
                        .lineSpacing(2.5)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)

                    if let details = item.details, !details.isEmpty {
                        TickerEditorialText.markdown(details)
                            .font(.system(size: 11.5 * scale))
                            .foregroundStyle(secondaryText)
                            .lineSpacing(3)
                            .lineLimit(isActionable ? 2 : 1)
                            .multilineTextAlignment(.leading)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if isActionable, let interaction = item.interaction {
                HStack(spacing: 6) {
                    ForEach(Array(interaction.actions.prefix(2))) { action in
                        widgetActionButton(action: action, interaction: interaction)
                    }

                    if interaction.actions.count > 2 {
                        Menu {
                            ForEach(Array(interaction.actions.dropFirst(2))) { extra in
                                Button(extra.label) {
                                    commitAction(extra, interaction: interaction)
                                }
                            }
                        } label: {
                            Image(systemName: "ellipsis")
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundStyle(secondaryText)
                                .frame(width: 26, height: 26)
                                .background(Capsule().fill(Color.white.opacity(isLight ? 0.55 : 0.08)))
                                .overlay(Capsule().strokeBorder(hairline, lineWidth: 0.7))
                        }
                        .menuStyle(.borderlessButton)
                        .menuIndicator(.hidden)
                        .fixedSize()
                    }
                }

                if let pendingAction = inlinePendingAction {
                    HStack(spacing: 6) {
                        TextField(
                            interaction.input?.placeholder ?? "Nota para \"\(pendingAction.label)\"…",
                            text: $inlineNoteText
                        )
                        .textFieldStyle(.plain)
                        .font(.system(size: 11.5 * clampedScale))
                        .foregroundStyle(primaryText)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 5)
                        .background(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .fill(isLight ? Color.black.opacity(0.05) : Color.white.opacity(0.08))
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .strokeBorder(spec.accentColor.opacity(0.55), lineWidth: 0.9)
                        )
                        .focused($isInlineNoteFocused)
                        .onSubmit {
                            submitInlineReply(interaction: interaction)
                        }

                        Button {
                            submitInlineReply(interaction: interaction)
                        } label: {
                            Text("Enviar")
                                .font(.system(size: 10.5, weight: .semibold))
                                .foregroundStyle(isLight ? .white : Color(white: 0.08))
                                .padding(.horizontal, 9)
                                .frame(height: 25)
                                .background(Capsule().fill(isLight ? Color(white: 0.12) : Color.white.opacity(0.92)))
                        }
                        .buttonStyle(.plain)
                        .disabled(inlineNoteText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                        .opacity(inlineNoteText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? 0.45 : 1.0)

                        Button {
                            cancelInlineReply()
                        } label: {
                            Image(systemName: "xmark")
                                .font(.system(size: 9, weight: .bold))
                                .foregroundStyle(secondaryText)
                                .frame(width: 22, height: 22)
                                .background(Circle().fill(itemSurface))
                                .contentShape(Circle())
                        }
                        .buttonStyle(.plain)
                        .help("Cancelar resposta rápida")
                    }
                    .padding(.top, 2)
                    .transition(.opacity.combined(with: .move(edge: .top)))
                }
            }
            if let inlineFeedback {
                let isError = inlineFeedback.hasPrefix("⚠")
                HStack(spacing: 5) {
                    Image(systemName: isError ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(isError ? MiniBoxTheme.signalRed : MiniBoxTheme.signalGreen)
                    Text(inlineFeedback)
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(isError ? MiniBoxTheme.signalRed : MiniBoxTheme.signalGreen)
                }
                .transition(.opacity)
            }
        }
        .padding(.horizontal, isCompact ? 11 : 13)
        .padding(.vertical, isCompact ? 8.5 : 11)
        .background(shape.fill(isHovered ? itemSurface.opacity(1.35) : itemSurface))
        .background(TickerHostWindowBinder(box: hostWindowBox))
        .overlay(
            shape.strokeBorder(
                isActionable ? Self.warmAmber.opacity(0.55) : hairline,
                lineWidth: isActionable ? 0.95 : 0.7
            )
        )
        .onHover { hovering in
            withAnimation(.easeOut(duration: 0.14)) {
                isHovered = hovering
            }
        }
        .onDisappear {
            if inlinePendingAction != nil {
                onInlineReplyActiveChanged(false)
            }
        }
    }

    private func widgetActionButton(action: TickerCardAction, interaction: TickerInteractionState) -> some View {
        let fg: Color = {
            switch action.style {
            case .primary: return isLight ? .white : Color(white: 0.08)
            case .secondary: return primaryText
            case .destructive: return TickerTheme.breaking
            }
        }()
        let bg: Color = {
            switch action.style {
            case .primary: return isLight ? Color(white: 0.12) : Color.white.opacity(0.92)
            case .secondary: return isLight ? Color.black.opacity(0.06) : Color.white.opacity(0.08)
            case .destructive: return TickerTheme.breaking.opacity(0.14)
            }
        }()
        let border: Color = {
            switch action.style {
            case .primary: return Color.clear
            case .secondary: return isLight ? Color.black.opacity(0.11) : Color.white.opacity(0.14)
            case .destructive: return TickerTheme.breaking.opacity(0.32)
            }
        }()

        return Button {
            commitAction(action, interaction: interaction)
        } label: {
            HStack(spacing: 4) {
                if let symbol = action.symbol {
                    Image(systemName: symbol)
                        .font(.system(size: 9.5, weight: .semibold))
                } else if action.requiresInput {
                    Image(systemName: "pencil")
                        .font(.system(size: 9, weight: .semibold))
                }
                Text(action.label)
                    .font(.system(size: 11, weight: .semibold))
                    .lineLimit(1)
            }
            .foregroundStyle(fg)
            .padding(.horizontal, 11)
            .frame(height: 26)
            .background(Capsule().fill(bg))
            .overlay(Capsule().strokeBorder(border, lineWidth: 0.7))
        }
        .buttonStyle(.plain)
    }

    private func commitAction(_ action: TickerCardAction, interaction: TickerInteractionState) {
        if action.requiresInput {
            withAnimation(.spring(response: 0.22, dampingFraction: 0.86)) {
                inlinePendingAction = action
                inlineNoteText = ""
            }
            onInlineReplyActiveChanged(true)
            hostWindowBox.window?.makeKeyAndOrderFront(nil)
            isInlineNoteFocused = true
            DispatchQueue.main.async {
                hostWindowBox.window?.makeKeyAndOrderFront(nil)
                isInlineNoteFocused = true
            }
            return
        }

        let isLive = TickerResponseBroker.shared.hasLiveListener(for: interaction)
        let res = TickerResponseBroker.shared.commitResponse(
            interactionID: interaction.interactionID,
            actionID: action.id,
            store: store
        )
        switch res {
        case .committed(let resp):
            withAnimation(.easeOut(duration: 0.16)) {
                inlineFeedback = isLive ? "✓ Salvo · enviando · \(resp.actionLabel)" : "✓ Salvo · aguardando agente · \(resp.actionLabel)"
                inlinePendingAction = nil
                inlineNoteText = ""
            }
            onInlineReplyActiveChanged(false)
            ToastHUD.shared.show(
                title: isLive
                    ? "✓ Salvo · enviando para \(interaction.provenance) · \(resp.actionLabel)"
                    : "✓ Salvo · aguardando \(interaction.provenance) buscar · \(resp.actionLabel)",
                subtitle: item.text,
                symbolName: isLive ? "paperplane.circle.fill" : "checkmark.circle.fill",
                accent: isLive ? MiniBoxTheme.signalGreen : MiniBoxTheme.signalAmber
            )
        case .persistenceFailed(let reason):
            withAnimation(.easeOut(duration: 0.16)) {
                inlineFeedback = "⚠ Erro ao salvar"
            }
            ToastHUD.shared.show(
                title: "Erro ao salvar resposta",
                subtitle: reason,
                symbolName: "exclamationmark.triangle.fill",
                accent: MiniBoxTheme.signalRed
            )
        default:
            break
        }
    }

    private func submitInlineReply(interaction: TickerInteractionState) {
        guard let pendingAction = inlinePendingAction else { return }
        let note = inlineNoteText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !note.isEmpty else { return }
        let isLive = TickerResponseBroker.shared.hasLiveListener(for: interaction)
        let res = TickerResponseBroker.shared.commitResponse(
            interactionID: interaction.interactionID,
            actionID: pendingAction.id,
            inputText: note,
            store: store
        )
        switch res {
        case .committed(let resp):
            withAnimation(.easeOut(duration: 0.16)) {
                inlineFeedback = isLive ? "✓ Salvo · enviando · \(resp.actionLabel)" : "✓ Salvo · aguardando agente · \(resp.actionLabel)"
                inlinePendingAction = nil
                inlineNoteText = ""
            }
            isInlineNoteFocused = false
            onInlineReplyActiveChanged(false)
            ToastHUD.shared.show(
                title: isLive
                    ? "✓ Salvo · enviando para \(interaction.provenance) · \(resp.actionLabel)"
                    : "✓ Salvo · aguardando \(interaction.provenance) buscar · \(resp.actionLabel)",
                subtitle: note,
                symbolName: isLive ? "paperplane.circle.fill" : "checkmark.circle.fill",
                accent: isLive ? MiniBoxTheme.signalGreen : MiniBoxTheme.signalAmber
            )
        case .persistenceFailed(let reason):
            withAnimation(.easeOut(duration: 0.16)) {
                inlineFeedback = "⚠ Erro ao salvar"
            }
            ToastHUD.shared.show(
                title: "Erro ao salvar resposta",
                subtitle: reason,
                symbolName: "exclamationmark.triangle.fill",
                accent: MiniBoxTheme.signalRed
            )
        default:
            break
        }
    }

    private func cancelInlineReply() {
        withAnimation(.easeOut(duration: 0.16)) {
            inlinePendingAction = nil
            inlineNoteText = ""
        }
        isInlineNoteFocused = false
        onInlineReplyActiveChanged(false)
    }
}

// MARK: - Per-Widget Inline Filter & Style Popover

private struct TickerFloatingWidgetFilterPopover: View {
    @State private var draft: TickerFloatingWidgetSpec
    @State private var channelsText: String
    @State private var typesText: String
    let availableChannels: [String]
    let onUpdate: (TickerFloatingWidgetSpec) -> Void
    let onDelete: () -> Void

    init(
        spec: TickerFloatingWidgetSpec,
        availableChannels: [String],
        onUpdate: @escaping (TickerFloatingWidgetSpec) -> Void,
        onDelete: @escaping () -> Void
    ) {
        _draft = State(initialValue: spec)
        _channelsText = State(initialValue: spec.channels.joined(separator: ", "))
        _typesText = State(initialValue: spec.messageTypes.joined(separator: ", "))
        self.availableChannels = availableChannels
        self.onUpdate = onUpdate
        self.onDelete = onDelete
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 11) {
            HStack {
                Text("Personalizar Widget")
                    .font(.system(size: 13.5, weight: .semibold))
                Spacer()
                Button(role: .destructive) {
                    onDelete()
                } label: {
                    Image(systemName: "trash")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(TickerTheme.breaking)
                }
                .buttonStyle(.plain)
                .help("Remover este widget")
            }

            TextField("Título do widget", text: $draft.title)
                .textFieldStyle(.roundedBorder)
                .font(.system(size: 12.5))
                .onChange(of: draft.title) { _, _ in commit() }

            Toggle("Mostrar somente ⚡ Ações Interativas pendentes", isOn: $draft.onlyPendingActions)
                .toggleStyle(.switch)
                .controlSize(.small)
                .font(.system(size: 12, weight: .medium))
                .onChange(of: draft.onlyPendingActions) { _, _ in commit() }

            Toggle("Auto-Hide (Expandir no Hover)", isOn: $draft.autoHideOnIdle)
                .toggleStyle(.switch)
                .controlSize(.small)
                .font(.system(size: 12, weight: .medium))
                .onChange(of: draft.autoHideOnIdle) { _, _ in commit() }

            VStack(alignment: .leading, spacing: 4) {
                Text("CANAIS (separados por vírgula; vazio = todos)")
                    .font(.system(size: 9, weight: .bold, design: .monospaced))
                    .foregroundStyle(.secondary)
                TextField("ex: deploys, alerts, agents", text: $channelsText)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: 11.5, design: .monospaced))
                    .onChange(of: channelsText) { _, newValue in
                        draft.channels = newValue
                            .split(separator: ",")
                            .map { TickerItem.normalizeChannel(String($0).replacingOccurrences(of: "#", with: "")) }
                            .filter { !$0.isEmpty }
                        commit()
                    }
                if !availableChannels.isEmpty {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 4) {
                            ForEach(availableChannels.prefix(8), id: \.self) { ch in
                                let selected = draft.channels.contains(ch)
                                Button {
                                    if selected {
                                        draft.channels.removeAll { $0 == ch }
                                    } else {
                                        draft.channels.append(ch)
                                    }
                                    channelsText = draft.channels.joined(separator: ", ")
                                    commit()
                                } label: {
                                    Text("#\(ch)")
                                        .font(.system(size: 10, weight: .semibold, design: .monospaced))
                                        .foregroundStyle(selected ? .white : .secondary)
                                        .padding(.horizontal, 7)
                                        .padding(.vertical, 2.5)
                                        .background(Capsule().fill(selected ? draft.accentColor : MiniBoxTheme.subtleFill))
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                }
            }

            VStack(alignment: .leading, spacing: 4) {
                Text("PRIORIDADES (vazio = todas)")
                    .font(.system(size: 9, weight: .bold, design: .monospaced))
                    .foregroundStyle(.secondary)
                HStack(spacing: 6) {
                    ForEach(TickerPriority.allCases) { pri in
                        let selected = draft.priorities.contains(pri)
                        Button {
                            if selected {
                                draft.priorities.removeAll { $0 == pri }
                            } else {
                                draft.priorities.append(pri)
                            }
                            commit()
                        } label: {
                            Text(pri.displayName)
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(selected ? .white : .secondary)
                                .padding(.horizontal, 9)
                                .padding(.vertical, 4)
                                .background(Capsule().fill(selected ? pri.accentColor : MiniBoxTheme.subtleFill))
                        }
                        .buttonStyle(.plain)
                    }
                }
            }

            VStack(alignment: .leading, spacing: 4) {
                Text("TIPOS / TEMPLATES & BUSCA")
                    .font(.system(size: 9, weight: .bold, design: .monospaced))
                    .foregroundStyle(.secondary)
                HStack(spacing: 6) {
                    TextField("ex: approval, deploy", text: $typesText)
                        .textFieldStyle(.roundedBorder)
                        .font(.system(size: 11.5, design: .monospaced))
                        .onChange(of: typesText) { _, newValue in
                            draft.messageTypes = newValue
                                .split(separator: ",")
                                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
                                .filter { !$0.isEmpty }
                            commit()
                        }
                    TextField("Texto…", text: $draft.searchQuery)
                        .textFieldStyle(.roundedBorder)
                        .font(.system(size: 11.5))
                        .onChange(of: draft.searchQuery) { _, _ in commit() }
                }
            }

            HStack(spacing: 10) {
                Picker("Densidade", selection: $draft.compactness) {
                    ForEach(TickerWidgetCompactness.allCases) { mode in
                        Text(mode.displayName).tag(mode)
                    }
                }
                .labelsHidden()
                .pickerStyle(.segmented)
                .frame(width: 170)
                .onChange(of: draft.compactness) { _, _ in commit() }

                Spacer()

                HStack(spacing: 5) {
                    ForEach(TickerFloatingWidgetSpec.accentPalette, id: \.hex) { swatch in
                        let selected = draft.accentHex.lowercased() == swatch.hex.lowercased()
                        Button {
                            draft.accentHex = swatch.hex
                            commit()
                        } label: {
                            Circle()
                                .fill(TickerFloatingWidgetSpec(title: "", accentHex: swatch.hex).accentColor)
                                .frame(width: 16, height: 16)
                                .overlay(
                                    Circle().strokeBorder(Color.white, lineWidth: selected ? 2 : 0)
                                )
                        }
                        .buttonStyle(.plain)
                        .help(swatch.name)
                    }
                }
            }

            HStack(spacing: 8) {
                Text("Opacidade")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.secondary)
                Slider(value: $draft.opacity, in: 0.55...1.0, step: 0.02)
                    .onChange(of: draft.opacity) { _, _ in commit() }
                Text("\(Int((draft.opacity * 100).rounded()))%")
                    .font(.system(size: 10.5, design: .monospaced))
                    .frame(width: 36, alignment: .trailing)
            }
        }
        .padding(14)
        .frame(width: 340)
    }

    private func commit() {
        onUpdate(draft)
    }
}
