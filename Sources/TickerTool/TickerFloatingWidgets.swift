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
        matches(item, searches: searchQuery.isEmpty ? [] : [searchQuery])
    }

    fileprivate func matches(_ item: TickerItem, searches: [String]) -> Bool {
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

        if !searches.isEmpty {
            let haystack = [
                item.text,
                item.details ?? "",
                item.source,
                item.channel,
                item.messageType ?? "",
                item.interaction?.provenance ?? ""
            ].joined(separator: " ").lowercased()
            if !searches.contains(where: { haystack.contains($0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()) }) {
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

extension TickerFloatingWidgetSpec {
    var savedView: MiniBoxSavedFilterView {
        var filters = channels.map(MiniBoxSurfaceFilter.channel)
        filters += priorities.map { .priority($0.rawValue) }
        filters += messageTypes.map(MiniBoxSurfaceFilter.type)
        if onlyPendingActions { filters.append(.pending) }
        if !searchQuery.isEmpty { filters.append(.search(searchQuery)) }
        return .init(id: id, name: title, filters: filters, fromDeck: true)
    }
}

extension MiniBoxSurfaceFilter {
    var label: String {
        switch self {
        case .channel(let value): return "#" + value
        case .source(let value), .status(let value), .priority(let value), .type(let value), .search(let value): return value
        case .pending: return "Pendentes"
        }
    }

    @MainActor static func apply(_ filters: [Self], to items: [TickerItem]) -> [TickerItem] {
        guard !filters.isEmpty else { return items }
        var spec = TickerFloatingWidgetSpec(title: "Filtros")
        var sources = Set<String>(), statuses = Set<String>(), searches: [String] = []
        for filter in filters {
            switch filter {
            case .channel(let channel): spec.channels.append(TickerItem.normalizeChannel(channel))
            case .source(let source): sources.insert(source)
            case .status(let status): statuses.insert(status)
            case .pending: spec.onlyPendingActions = true
            case .priority(let value):
                if let priority = TickerPriority(rawValue: value) { spec.priorities.append(priority) }
            case .type(let type): spec.messageTypes.append(type)
            case .search(let query): searches.append(query)
            }
        }
        return items.filter { item in
            spec.matches(item, searches: searches) && (sources.isEmpty || sources.contains(item.source)) &&
                (statuses.isEmpty || statuses.contains(TickerAILayerEngine.statusLabel(for: item)))
        }
    }
}
