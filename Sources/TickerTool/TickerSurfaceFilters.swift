import Foundation
import MiniBoxCore

extension MiniBoxSurfaceFilter {
    var label: String {
        switch self {
        case .channel(let value): return "#" + value
        case .source(let value), .status(let value), .priority(let value), .type(let value), .search(let value): return value
        case .pending: return "Pendentes"
        }
    }

    /// Filters of the same kind widen the result. Filters of different kinds narrow it.
    @MainActor static func apply(_ filters: [Self], to items: [TickerItem]) -> [TickerItem] {
        guard !filters.isEmpty else { return items }
        func fold(_ text: String?) -> String {
            text?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() ?? ""
        }
        var channels = Set<String>(), priorities = Set<String>(), types = Set<String>()
        var sources = Set<String>(), statuses = Set<String>(), searches: [String] = []
        for filter in filters {
            switch filter {
            case .channel(let value): channels.insert(TickerItem.normalizeChannel(value))
            case .priority(let value): priorities.insert(value)
            case .type(let value): types.insert(fold(value))
            case .source(let value): sources.insert(value)
            case .status(let value): statuses.insert(value)
            case .search(let value): searches.append(fold(value))
            case .pending: break
            }
        }
        let onlyPending = filters.contains(.pending)
        return items.filter { item in
            if onlyPending && !item.hasPendingInteraction { return false }
            if !channels.isEmpty && !channels.contains(TickerItem.normalizeChannel(item.channel)) { return false }
            if !priorities.isEmpty && !priorities.contains(item.priority.rawValue) { return false }
            if !types.isEmpty && types.isDisjoint(with: [fold(item.messageType), fold(item.category),
                                                         fold(item.interaction?.templateID)]) { return false }
            if !sources.isEmpty && !sources.contains(item.source) { return false }
            if !statuses.isEmpty && !statuses.contains(TickerAILayerEngine.statusLabel(for: item)) { return false }
            guard !searches.isEmpty else { return true }
            let haystack = [item.text, item.details ?? "", item.source, item.channel, item.messageType ?? "",
                            item.interaction?.provenance ?? ""].joined(separator: " ").lowercased()
            return searches.contains(where: haystack.contains)
        }
    }
}
