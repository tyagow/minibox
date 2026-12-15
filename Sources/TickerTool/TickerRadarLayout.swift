import CoreGraphics
import Foundation
import MiniBoxCore

/// The ways to read the same messages. Each one answers one question. The bar exists only in the floating window.
/// There is no Filtro lens (2026-12-15, rail option B): the Lista already ends with the same "Filtradas" section.
public enum TickerHUDPresentation: String, CaseIterable, Identifiable, Codable, Sendable {
    case bar, list, columns, focus, recap, paths, theater

    static let maxBarHeight: CGFloat = 68

    public var id: String { rawValue }

    /// The modes of the Radar, in the order of their icons and number keys, in the main window and the detached one.
    /// Barra is the detached window folded into a strip; its own button reaches it, so it is not one of the modes.
    static let radarModes: [TickerHUDPresentation] = allCases.filter { $0 != .bar }

    /// Lenses that are gone, and where a saved choice of one lands.
    static let retired: [String: TickerHUDPresentation] = ["filter": .list]

    /// A layout saved with a retired lens keeps everything else and opens on the lens that replaced it.
    public init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        guard let value = Self(rawValue: raw) ?? Self.retired[raw] else {
            throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "Unknown Radar view \(raw)"))
        }
        self = value
    }

    public var title: String {
        switch self {
        case .bar: "Barra"
        case .list: "Lista"
        case .columns: "Colunas"
        case .focus: "Foco"
        case .recap: "Novidades"
        case .paths: "Caminhos"
        case .theater: "Teatro"
        }
    }

    public var question: String {
        switch self {
        case .bar: "Quem espera por mim?"
        case .list: "O que precisa de mim?"
        case .columns: "Quem disse o quê?"
        case .focus: "um item por vez"
        case .recap: "O que mudou agora há pouco?"
        case .paths: "O que cada opção muda?"
        case .theater: "um card no palco"
        }
    }

    public var symbolName: String {
        switch self {
        case .bar: "rectangle.compress.vertical"
        case .list: "list.bullet"
        case .columns: "rectangle.split.3x1"
        case .focus: "viewfinder"
        case .recap: "clock.arrow.circlepath"
        case .paths: "arrow.triangle.branch"
        case .theater: MiniBoxTheaterEntry.symbol
        }
    }

    /// The first size of the floating window in this view, before the user chooses one.
    var firstSize: CGSize {
        switch self {
        case .bar: CGSize(width: 920, height: 56)
        case .list, .focus: CGSize(width: 480, height: 584)
        case .columns: CGSize(width: 824, height: 560)
        case .recap: CGSize(width: 600, height: 560)
        case .paths, .theater: CGSize(width: 680, height: 584)
        }
    }

    /// Agents may still send the names of the older view modes.
    init?(agentName: String) {
        switch agentName.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
        case "bar", "barra", "strip", "pill", "calm_pill": self = .bar
        case "list", "lista", "inbox", "inbox_stack", "stack", "split": self = .list
        case "columns", "colunas", "board": self = .columns
        case "focus", "foco": self = .focus
        case "recap", "novidades", "history": self = .recap
        case "paths", "caminhos": self = .paths
        // The Filtro lens is gone: its section closes the Lista.
        case "filter", "filtro": self = .list
        default: return nil
        }
    }
}

/// Where a Radar is. Each place remembers its own view and options.
public enum TickerRadarPlace: String, Sendable { case floating, main }

enum TickerRadarGrouping: String, CaseIterable, Codable, Sendable {
    case need, agent, channel

    var title: String {
        switch self {
        case .need: "Urgência"
        case .agent: "IA"
        case .channel: "Assunto"
        }
    }
}

/// What a row shows besides its sentence.
enum TickerRadarDetail: String, CaseIterable, Codable, Sendable {
    case summary, missing, origin, answers

    var title: String {
        switch self {
        case .summary: "Resumo da sua IA"
        case .missing: "O que falta saber"
        case .origin: "Quem mandou e quando"
        case .answers: "Responder sem abrir"
        }
    }
}

struct TickerRadarLayout: Codable, Equatable {
    var view = TickerHUDPresentation.list
    var listGrouping = TickerRadarGrouping.need
    var columnGrouping = TickerRadarGrouping.agent
    var details = Set(TickerRadarDetail.allCases)
    var recapMinutes = 60
    /// The size the user gave to each view of the floating window.
    var sizes: [String: CGSize] = [:]
    /// A suggestion the user closed never comes back.
    var closedHints: Set<String> = []

    // Optional so layouts saved before disclosure controls keep their view, sizes and grouping.
    var filteredExpanded: Bool?
    private var collapsed: Set<String>?

    var railCollapsed: Bool {
        get { collapsed?.contains("rail") == true }
        set { setCollapsed(newValue, key: "rail") }
    }

    func isCollapsed(_ group: TickerRadarGroup) -> Bool {
        collapsed?.contains(listGrouping.rawValue + "." + group.id) == true
    }

    mutating func toggle(_ group: TickerRadarGroup) {
        setCollapsed(!isCollapsed(group), key: listGrouping.rawValue + "." + group.id)
    }

    private mutating func setCollapsed(_ value: Bool, key: String) {
        var keys = collapsed ?? []
        if value { keys.insert(key) } else { keys.remove(key) }
        collapsed = keys.isEmpty ? nil : keys
    }

    /// Use the allocated list width. Keep the previous presentation while dragging inside the 40 pt band.
    static func compactList(width: CGFloat, text: CGFloat, wasCompact: Bool) -> Bool {
        width < 760 * text + (wasCompact ? 40 : 0)
    }

    static func key(_ place: TickerRadarPlace) -> String { "minibox.ticker.radar." + place.rawValue }

    static func load(_ place: TickerRadarPlace, from defaults: UserDefaults) -> Self {
        guard let data = defaults.data(forKey: key(place)), let saved = try? JSONDecoder().decode(Self.self, from: data) else { return .init() }
        return saved
    }

    func save(_ place: TickerRadarPlace, to defaults: UserDefaults) {
        if let data = try? JSONEncoder().encode(self) { defaults.set(data, forKey: Self.key(place)) }
    }
}

/// One heading and its messages, for the list and for the columns.
struct TickerRadarGroup: Identifiable, Equatable {
    let id: String
    let title: String
    var items: [TickerItem]

    static let filteredID = "2"

    /// Keeps the order it receives, which already puts what needs the user first.
    static func make(_ items: [TickerItem], by grouping: TickerRadarGrouping, place: (TickerItem) -> TickerPlacement) -> [Self] {
        var groups: [Self] = []
        for item in items {
            let (id, title): (String, String) = switch grouping {
            case .agent: (item.source, item.source)
            case .channel: (item.channel, "#" + item.channel)
            case .need: switch place(item) {
                case .needsYou: ("0", "Precisa de você")
                case .goodToKnow: ("1", "Vale saber")
                case .filtered: (filteredID, "Filtradas")
                }
            }
            if let index = groups.firstIndex(where: { $0.id == id }) { groups[index].items.append(item) }
            else { groups.append(.init(id: id, title: title, items: [item])) }
        }
        return groups
    }
}

/// The one rule that puts an item in a Radar section, in Lista and Foco alike (W16Q). A question waiting for the user
/// needs them, also when they asked for the work; anything else they asked for is a request; the rest follows the
/// private AI's placement. Before, the same requested report sat under "Pedidos por você" in Lista and "Vale saber" in Foco.
enum TickerRadarSection: Int, Sendable, CaseIterable {
    case needsYou, requests, goodToKnow, filtered

    static func of(_ item: TickerItem, placement: TickerPlacement) -> Self {
        if placement == .needsYou { return .needsYou }
        if item.requestedByUser { return .requests }
        return placement == .filtered ? .filtered : .goodToKnow
    }

    var title: String {
        switch self {
        case .needsYou: "Precisa de você"
        case .requests: "Pedidos por você"
        case .goodToKnow: "Vale saber"
        case .filtered: "Filtradas"
        }
    }
}

/// The last minutes as one lane per AI.
struct TickerRecap: Equatable {
    let start: Date
    let end: Date
    let lanes: [TickerRadarGroup]
    let counts: [TickerPlacement: Int]

    init(_ items: [TickerItem], minutes: Int, now: Date = .now, place: (TickerItem) -> TickerPlacement) {
        start = now.addingTimeInterval(-Double(minutes) * 60)
        end = now
        let recent = items.filter { [start] in $0.updatedAt >= start && $0.updatedAt <= now }.sorted { $0.updatedAt > $1.updatedAt }
        lanes = TickerRadarGroup.make(recent, by: .agent, place: place)
        counts = Dictionary(grouping: recent, by: place).mapValues(\.count)
    }

    var total: Int { counts.values.reduce(0, +) }

    /// Messages that fall on the same spot of a lane.
    struct Mark: Identifiable {
        var items: [TickerItem]
        let position: Double
        var id: UUID { items[0].id }
    }

    /// 0 at the start of the period, 1 now. A burst becomes one larger mark instead of hiding behind one dot.
    func marks(_ lane: TickerRadarGroup, place: (TickerItem) -> TickerPlacement) -> [Mark] {
        var marks: [Mark] = []
        for item in lane.items {
            let position = min(1, max(0, item.updatedAt.timeIntervalSince(start) / max(1, end.timeIntervalSince(start))))
            if let last = marks.last, last.position - position < 0.045 { marks[marks.count - 1].items.append(item) }
            else { marks.append(.init(items: [item], position: position)) }
        }
        for index in marks.indices { marks[index].items.sort { place($0).rawValue < place($1).rawValue } }
        return marks
    }
}

/// One suggestion at a time. The app never changes the view by itself.
struct TickerRadarHint: Equatable {
    let id: String
    let text: String
    let view: TickerHUDPresentation

    /// The suggestion that opens the Lista's "Filtradas" section.
    static let filteredID = "filter"

    static func pick(layout: TickerRadarLayout, waitingAgents: Int, waiting: Int, filteredUrgent: Int) -> Self? {
        let rules: [(Bool, Self)] = [
            (waitingAgents >= 3, .init(id: "columns", text: "\(waitingAgents) IAs esperam você. Ver lado a lado?", view: .columns)),
            (waiting >= 4, .init(id: "focus", text: "\(waiting) decisões na fila. Ver uma por vez?", view: .focus)),
            (filteredUrgent >= 5, .init(id: filteredID, text: "\(filteredUrgent) “urgentes” foram cortadas. Conferir?", view: .list))
        ]
        guard layout.view == .list else { return nil }
        return rules.first { $0.0 && !layout.closedHints.contains($0.1.id) }?.1
    }
}
