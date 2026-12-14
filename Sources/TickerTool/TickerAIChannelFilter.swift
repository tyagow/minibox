import Foundation
import MiniBoxCore
import SwiftUI

// MARK: - Pure filter model

public enum TickerDateFilter: String, CaseIterable, Identifiable, Sendable {
    case all, today, last24h, last7d
    public var id: String { rawValue }
    public var label: String {
        switch self {
        case .all: "Qualquer data"
        case .today: "Hoje"
        case .last24h: "Últimas 24 h"
        case .last7d: "Últimos 7 dias"
        }
    }
}

public enum TickerContractFilter: String, CaseIterable, Identifiable, Sendable {
    case all, decisions, pagesAndMocks, alerts
    public var id: String { rawValue }
    public var label: String {
        switch self {
        case .all: "Todos os tipos"
        case .decisions: "Decisões"
        case .pagesAndMocks: "Páginas e protótipos"
        case .alerts: "Alertas"
        }
    }
}

public enum TickerStatusFilter: String, CaseIterable, Identifiable, Sendable {
    case all, waiting, answered, archived
    public var id: String { rawValue }
    public var label: String {
        switch self {
        case .all: "Em aberto e recentes"
        case .waiting: "Esperando você"
        case .answered: "Respondidas"
        case .archived: "Arquivadas"
        }
    }
}

/// One AI talking to Tiago. Sub-agents (`"Active Defense · Digest"`) share their parent's channel.
public struct TickerAIChannelSummary: Identifiable, Equatable, Sendable {
    public let id: String
    public let name: String
    public let totalCount: Int
    public let pendingCount: Int
    public let pagesCount: Int
    public let latestDate: Date
}

/// Which AI, when, what kind and which state. Every filter narrows the others.
public struct TickerAIChannelFilterState: Equatable, Sendable {
    /// `nil` shows every AI ("Todas"). Otherwise a channel ID from `channelID(for:)`.
    public var selectedAI: String?
    public var dateWindow: TickerDateFilter
    public var contractType: TickerContractFilter
    public var status: TickerStatusFilter

    public init(selectedAI: String? = nil, dateWindow: TickerDateFilter = .all,
                contractType: TickerContractFilter = .all, status: TickerStatusFilter = .all) {
        self.selectedAI = selectedAI
        self.dateWindow = dateWindow
        self.contractType = contractType
        self.status = status
    }

    public var isActive: Bool { selectedAI != nil || hasRefinements }
    /// Date, type or status set. The AI pill is shown apart.
    public var hasRefinements: Bool { dateWindow != .all || contractType != .all || status != .all }
    public var refinementCount: Int {
        [dateWindow != .all, contractType != .all, status != .all].filter { $0 }.count
    }

    public mutating func clear() { self = Self() }
    public mutating func clearRefinements() {
        dateWindow = .all
        contractType = .all
        status = .all
    }

    // MARK: Channel identity

    /// The part of the source before `·`, trimmed: `"Active Defense · Digest"` -> `"Active Defense"`.
    public static func channelName(for item: TickerItem) -> String {
        let head = item.source.split(separator: "·", maxSplits: 1, omittingEmptySubsequences: false).first.map(String.init) ?? item.source
        let collapsed = head.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        return collapsed.isEmpty ? "Board" : collapsed
    }

    /// Case and accent insensitive key, so `"Brain-Review"` and `"brain-review"` are one channel.
    public static func channelID(for name: String) -> String {
        name.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: Locale(identifier: "pt_BR"))
            .split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    public static func channelID(of item: TickerItem) -> String { channelID(for: channelName(for: item)) }

    // MARK: Classification

    public static func isPage(_ item: TickerItem) -> Bool {
        if item.visual?.visualMock != nil || item.interaction?.templateID == "visual_review" { return true }
        if let url = item.urlString?.lowercased(), url.hasPrefix("https://") || url.hasPrefix("http://") { return true }
        return tokens(of: item).contains { ["page", "pagina", "report", "relatorio", "mock", "prototype", "prototipo", "doc", "plan", "plano"].contains($0) }
    }

    public static func isDecision(_ item: TickerItem) -> Bool {
        if let interaction = item.interaction {
            if interaction.decisionSheet != nil { return true }
            if ["decision", "decision_sheet", "approval", "choice", "confirm"].contains(interaction.templateID ?? "") { return true }
            if interaction.templateID != "visual_review", interaction.templateID != "read_ack", !interaction.actions.isEmpty { return true }
        }
        return TickerPassiveDecisionAdapter.analyze(item) != nil
    }

    public static func isAlert(_ item: TickerItem) -> Bool {
        if item.priority != .normal || item.incidentStatus != nil { return true }
        return tokens(of: item).contains { ["alert", "alerta", "incident", "incidente", "warning", "error", "security"].contains($0) }
    }

    public static func isAnswered(_ item: TickerItem) -> Bool { item.interaction?.response != nil }

    private static func tokens(of item: TickerItem) -> [String] {
        [item.messageType, item.category].compactMap { $0 }.map {
            $0.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: Locale(identifier: "pt_BR"))
        }
    }

    // MARK: Pure helpers

    /// Every AI that sent something, active or archived. Waiting channels first, then the most recent.
    public func channels(from active: [TickerItem], archived: [TickerItem]) -> [TickerAIChannelSummary] {
        struct Tally { var name: String; var latestForName: Date; var total = 0, pending = 0, pages = 0; var latest: Date }
        var tallies: [String: Tally] = [:]
        for item in Self.union(active, archived) {
            let name = Self.channelName(for: item)
            let id = Self.channelID(for: name)
            var tally = tallies[id] ?? Tally(name: name, latestForName: item.updatedAt, latest: item.updatedAt)
            tally.total += 1
            if item.hasPendingInteraction { tally.pending += 1 }
            if Self.isPage(item) { tally.pages += 1 }
            tally.latest = max(tally.latest, item.updatedAt)
            if item.updatedAt > tally.latestForName { tally.name = name; tally.latestForName = item.updatedAt }
            tallies[id] = tally
        }
        return tallies.map { id, t in
            TickerAIChannelSummary(id: id, name: t.name, totalCount: t.total, pendingCount: t.pending,
                                   pagesCount: t.pages, latestDate: t.latest)
        }.sorted { a, b in
            if (a.pendingCount > 0) != (b.pendingCount > 0) { return a.pendingCount > 0 }
            if a.latestDate != b.latestDate { return a.latestDate > b.latestDate }
            return a.name.localizedCaseInsensitiveCompare(b.name) == .orderedAscending
        }
    }

    /// Applies AI, date, type and status together. Status picks the pool: open items, answered ones
    /// (open or archived) or only archived. Order follows the input pools.
    public func filter(_ items: [TickerItem], archived: [TickerItem], now: Date,
                       calendar: Calendar = .current) -> [TickerItem] {
        let pool: [TickerItem] = switch status {
        case .all: items
        case .waiting: items.filter(\.hasPendingInteraction)
        case .answered: Self.union(items, archived).filter(Self.isAnswered)
        case .archived: archived
        }
        return pool.filter { item in
            if let selectedAI, Self.channelID(of: item) != selectedAI { return false }
            switch dateWindow {
            case .all: break
            case .today: if !calendar.isDate(item.updatedAt, inSameDayAs: now) { return false }
            case .last24h: if item.updatedAt < now.addingTimeInterval(-86_400) { return false }
            case .last7d: if item.updatedAt < now.addingTimeInterval(-7 * 86_400) { return false }
            }
            switch contractType {
            case .all: return true
            case .decisions: return Self.isDecision(item)
            case .pagesAndMocks: return Self.isPage(item)
            case .alerts: return Self.isAlert(item)
            }
        }
    }

    private static func union(_ first: [TickerItem], _ second: [TickerItem]) -> [TickerItem] {
        var seen = Set<UUID>()
        return (first + second).filter { seen.insert($0.id).inserted }
    }
}

// MARK: - View

/// One calm text tab per AI. It lives inside the Radar lens row, beside the view tabs.
/// The active AI gets a 2 pt Radar underline; counts are faint monospaced digits, and turn amber only while an AI waits.
struct TickerAIChannelTabs: View {
    @Environment(\.miniboxScale) private var metrics
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let controller: TickerHUDController
    private var filter: TickerAIChannelFilterState { controller.channelFilter }
    let channels: [TickerAIChannelSummary]
    let palette: TickerHUDPalette
    var compact = false
    var vertical = false
    @Namespace private var underline

    static func symbol(for name: String) -> String {
        switch name.lowercased() {
        case "claude", "claude code": "sun.max"
        case "codex": "chevron.left.forwardslash.chevron.right"
        case "gemini": "sparkles"
        default: "cpu"
        }
    }

    var body: some View {
        if vertical {
            tabs
        } else {
            ScrollView(.horizontal, showsIndicators: false) {
                tabs.padding(.trailing, metrics.space(36))
            }
            .mask {
                HStack(spacing: 0) {
                    Rectangle()
                    LinearGradient(colors: [.black, .clear], startPoint: .leading, endPoint: .trailing).frame(width: metrics.space(36))
                }
            }
        }
    }

    private var tabs: some View {
        let layout = vertical ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4)) : AnyLayout(HStackLayout(spacing: metrics.space(14)))
        return layout {
            tab(title: "Todas", count: nil, pending: 0,
                isSelected: filter.selectedAI == nil && controller.lens == nil, help: "Mostrar todas as IAs") {
                controller.browse()
            }
            HStack(spacing: metrics.space(2)) {
                ForEach([TickerRadarLens.urgent, .requests, .sources, .reports], id: \.self) { lens in
                    let selected = controller.lens == lens
                    MiniBoxBarButton(lens.title, symbol: lens.icon, color: RadarGlass.amber,
                                     isOn: selected, isIconOnly: vertical || !selected) {
                        controller.browse(lens: selected ? nil : lens)
                    }
                }
            }
            ForEach(channels) { channel in
                HStack(spacing: 0) {
                    tab(title: channel.name, count: channel.totalCount, pending: channel.pendingCount,
                        isSelected: filter.selectedAI == channel.id, help: help(for: channel)) {
                        controller.browse(source: channel.id)
                    }
                    TickerSourceButton(reader: controller.reader, name: channel.name)
                }
            }
            ForEach(controller.reader.savedTopics, id: \.self) { topic in
                let selected = controller.lens == .topic(topic)
                MiniBoxBarButton(topic.title, symbol: "bookmark.fill", color: RadarGlass.amber, isOn: selected) {
                    controller.browse(lens: selected ? nil : .topic(topic))
                }
            }
        }
        .padding(.horizontal, metrics.space(2))
        .animation(reduceMotion ? nil : .spring(response: 0.3, dampingFraction: 0.86), value: filter)
    }

    private func help(for channel: TickerAIChannelSummary) -> String {
        var parts = ["\(channel.totalCount) \(channel.totalCount == 1 ? "mensagem" : "mensagens")"]
        if channel.pendingCount > 0 { parts.append("\(channel.pendingCount) esperando você") }
        if channel.pagesCount > 0 { parts.append("\(channel.pagesCount) \(channel.pagesCount == 1 ? "página" : "páginas")") }
        return "Canal de \(channel.name): " + parts.joined(separator: ", ")
    }

    private func tab(title: String, count: Int?, pending: Int, isSelected: Bool, help: String,
                     action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: metrics.space(5)) {
                Group {
                    if compact && count == nil {
                        Image(systemName: count == nil ? "square.grid.2x2" : Self.symbol(for: title))
                    } else {
                        Text(title)
                    }
                }
                    .font(metrics.font(12.5, weight: isSelected ? .semibold : .medium))
                    .foregroundStyle(isSelected ? palette.primaryText : palette.secondaryText)
                    .lineLimit(1)
                if vertical { Spacer(minLength: 2) }
                if let count {
                    Text("\(count)")
                        .font(metrics.font(11, weight: .medium, design: .monospaced))
                        .monospacedDigit()
                        .foregroundStyle(pending > 0 ? RadarGlass.amber : palette.tertiaryText)
                }
            }
            .padding(.horizontal, compact ? metrics.space(6) : 0)
            .frame(minHeight: metrics.controlHeight(28))
            .background(compact ? palette.line : .clear, in: Capsule())
            .overlay(alignment: .bottom) {
                if vertical { Rectangle().fill(palette.divider).frame(height: 0.5) }
            }
            .overlay(alignment: .bottom) {
                if isSelected {
                    Capsule().fill(RadarGlass.amber).frame(height: 2)
                        .matchedGeometryEffect(id: "ai-underline", in: underline)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .miniBoxIconLabel(name: help, side: vertical ? .trailing : .bottom)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

/// Date, type and status refinements, as one visible icon at the end of the lens row.
struct TickerAIChannelFilterButton: View {
    @Environment(\.miniboxScale) private var metrics
    @Binding var filter: TickerAIChannelFilterState
    let palette: TickerHUDPalette
    @State private var showFilters = false

    var body: some View {
        let label = filter.hasRefinements
            ? "Filtrar por data, tipo e status, \(filter.refinementCount) ativos"
            : "Filtrar por data, tipo e status"
        MiniBoxBarButton(icon: filter.hasRefinements ? "line.3.horizontal.decrease.circle.fill" : "line.3.horizontal.decrease.circle",
                         label, color: RadarGlass.amber, isOn: filter.hasRefinements || showFilters) {
            showFilters.toggle()
        }
        .popover(isPresented: $showFilters, arrowEdge: .bottom) { filterPopover }
    }

    private var filterPopover: some View {
        VStack(alignment: .leading, spacing: metrics.space(10)) {
            Picker("Data", selection: $filter.dateWindow) {
                ForEach(TickerDateFilter.allCases) { Text($0.label).tag($0) }
            }
            Picker("Tipo", selection: $filter.contractType) {
                ForEach(TickerContractFilter.allCases) { Text($0.label).tag($0) }
            }
            Picker("Status", selection: $filter.status) {
                ForEach(TickerStatusFilter.allCases) { Text($0.label).tag($0) }
            }
            if filter.hasRefinements {
                Button {
                    filter.clearRefinements()
                } label: {
                    Label("Limpar filtros", systemImage: "xmark.circle")
                        .font(metrics.font(12, weight: .semibold))
                        .frame(minHeight: metrics.space(28))
                }
                .help("Voltar para qualquer data, tipo e status")
                .accessibilityLabel("Limpar filtros")
            }
        }
        .pickerStyle(.menu)
        .font(metrics.font(12))
        .padding(metrics.space(14))
        .frame(minWidth: metrics.space(260))
        .foregroundStyle(RadarGlass.primary)
        .background(RadarGlass.popover).environment(\.colorScheme, .dark)
    }
}
