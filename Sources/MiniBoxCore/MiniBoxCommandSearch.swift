import Foundation
import SwiftUI

/// Category badge for results shown in the unified MiniBox Command Palette (`⌘K` / `⌘⇧K`).
public enum MiniBoxSearchCategory: String, CaseIterable, Identifiable, Sendable {
    case action = "Ações"
    case prism = "Chat"
    case screenshot = "Capturas"
    case ticker = "Radar"

    public var id: String { rawValue }

    public var symbolName: String {
        switch self {
        case .action: return "bolt.fill"
        case .prism: return "bubble.left.fill"
        case .screenshot: return "camera.viewfinder"
        case .ticker: return "dot.radiowaves.left.and.right"
        }
    }
}

/// One searchable result item returned by any mini-app for the MiniBox Command Palette.
@MainActor
public struct MiniBoxSearchResult: Identifiable {
    public let id: String
    public let title: String
    public let subtitle: String
    public let category: MiniBoxSearchCategory
    public let symbolName: String
    public let accent: Color
    public let badge: String?
    public let score: Int
    public let perform: @MainActor () -> Void

    public init(
        id: String,
        title: String,
        subtitle: String,
        category: MiniBoxSearchCategory,
        symbolName: String,
        accent: Color = MiniBoxTheme.vermilion,
        badge: String? = nil,
        score: Int = 50,
        perform: @escaping @MainActor () -> Void
    ) {
        self.id = id
        self.title = title
        self.subtitle = subtitle
        self.category = category
        self.symbolName = symbolName
        self.accent = accent
        self.badge = badge
        self.score = score
        self.perform = perform
    }
}

/// Decoupled search provider registry living in `MiniBoxCore` (Rule R01/R02).
/// Every mini-app registers a lightweight query closure so the Command Palette searches across
/// Prism sessions/memories, SnapShot captures, Ticker headlines, and actions with zero coupling.
@MainActor
public final class MiniBoxCommandSearch {
    public static let shared = MiniBoxCommandSearch()

    public static let openPaletteActionID = "minibox.command-palette"

    private var providers: [String: @MainActor (String) -> [MiniBoxSearchResult]] = [:]

    private init() {}

    public func registerProvider(
        id: String,
        search: @escaping @MainActor (String) -> [MiniBoxSearchResult]
    ) {
        providers[id] = search
    }

    public func unregisterProvider(id: String) {
        providers.removeValue(forKey: id)
    }

    public func search(query: String, category: MiniBoxSearchCategory? = nil, limit: Int = 40) -> [MiniBoxSearchResult] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        var all: [MiniBoxSearchResult] = []
        for provider in providers.values {
            all.append(contentsOf: provider(trimmed))
        }
        if let category {
            all = all.filter { $0.category == category }
        }
        all.sort { lhs, rhs in
            if lhs.score != rhs.score { return lhs.score > rhs.score }
            return lhs.title.localizedCaseInsensitiveCompare(rhs.title) == .orderedAscending
        }
        return Array(all.prefix(limit))
    }

    /// Higher is better, nil is no match. Accents and capital letters do not count.
    public static func matchScore(query: String, title: String, subtitle: String = "", extra: String = "") -> Int? {
        let query = folded(query)
        if query.isEmpty { return 50 }
        let title = folded(title), subtitle = folded(subtitle), extra = folded(extra)
        if title == query { return 100 }
        if title.hasPrefix(query) { return 90 }
        if title.contains(query) { return 80 }
        if subtitle.contains(query) { return 65 }
        if extra.contains(query) { return 55 }
        let words = query.split(separator: " ")
        guard words.count > 1 else { return nil }
        let all = "\(title) \(subtitle) \(extra)"
        return words.allSatisfy { all.contains($0) } ? 60 : nil
    }

    public nonisolated static func folded(_ text: String) -> String {
        text.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil).trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
