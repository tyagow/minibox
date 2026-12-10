import Foundation
import MiniBoxCore
import Observation

private struct DigestPersistencePayload: Codable, Sendable {
    var items: [DigestItem]
    var latestBriefing: ExecutiveBriefing?
}

@MainActor
@Observable
public final class DigestStore {
    public static let shared = DigestStore()

    public private(set) var items: [DigestItem] = []
    public private(set) var latestBriefing: ExecutiveBriefing?
    public var isGeneratingBriefing: Bool = false
    public var briefingError: String?
    public var activeTab: DigestTab = .queue

    public let storageURL: URL

    public static var defaultStorageURL: URL {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support", isDirectory: true)
        return appSupport
            .appendingPathComponent("MiniBox", isDirectory: true)
            .appendingPathComponent("digest-queue.json", isDirectory: false)
    }

    public init(storageURL: URL = DigestStore.defaultStorageURL) {
        self.storageURL = storageURL
        load()
    }

    // MARK: - Queries

    public var activeItems: [DigestItem] {
        items
            .filter { !$0.isArchived }
            .sorted { lhs, rhs in
                if lhs.priority.sortOrder != rhs.priority.sortOrder {
                    return lhs.priority.sortOrder < rhs.priority.sortOrder
                }
                return lhs.createdAt > rhs.createdAt
            }
    }

    public var archivedItems: [DigestItem] {
        items
            .filter(\.isArchived)
            .sorted { $0.createdAt > $1.createdAt }
    }

    public var processingCount: Int {
        items.filter { !$0.isArchived && $0.status == .processing }.count
    }

    public func item(withID id: UUID) -> DigestItem? {
        items.first(where: { $0.id == id })
    }

    public func count(for filter: DigestQueueFilter) -> Int {
        switch filter {
        case .all:
            return items.filter { !$0.isArchived }.count
        case .actToday:
            return items.filter { !$0.isArchived && $0.priority == .actToday }.count
        case .decide:
            return items.filter { !$0.isArchived && $0.priority == .decide }.count
        case .fyi:
            return items.filter { !$0.isArchived && $0.priority == .fyi }.count
        case .archived:
            return items.filter(\.isArchived).count
        }
    }

    public func filteredItems(for filter: DigestQueueFilter) -> [DigestItem] {
        switch filter {
        case .all:
            return activeItems
        case .actToday:
            return activeItems.filter { $0.priority == .actToday }
        case .decide:
            return activeItems.filter { $0.priority == .decide }
        case .fyi:
            return activeItems.filter { $0.priority == .fyi }
        case .archived:
            return archivedItems
        }
    }

    /// Instance convenience around the pure `filteredItems(items:filter:query:sortOrder:)` helper.
    public func filteredItems(
        filter: DigestQueueFilter,
        query: String = "",
        sortOrder: DigestSortOrder = .priority
    ) -> [DigestItem] {
        Self.filteredItems(items: items, filter: filter, query: query, sortOrder: sortOrder)
    }

    /// Pure queue query: applies the priority filter, then a case-insensitive search across
    /// title, tldr, actionRequired, sourceName, and keyPoints, then sorts by priority
    /// (tie-broken by newest) or newest-first.
    public static func filteredItems(
        items: [DigestItem],
        filter: DigestQueueFilter,
        query: String,
        sortOrder: DigestSortOrder
    ) -> [DigestItem] {
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()

        let filtered = items.filter { item in
            switch filter {
            case .all:
                if item.isArchived { return false }
            case .actToday:
                if item.isArchived || item.priority != .actToday { return false }
            case .decide:
                if item.isArchived || item.priority != .decide { return false }
            case .fyi:
                if item.isArchived || item.priority != .fyi { return false }
            case .archived:
                if !item.isArchived { return false }
            }

            guard !needle.isEmpty else { return true }
            return matchesQuery(item, needle: needle)
        }

        switch sortOrder {
        case .priority:
            return filtered.sorted { lhs, rhs in
                if lhs.priority.sortOrder != rhs.priority.sortOrder {
                    return lhs.priority.sortOrder < rhs.priority.sortOrder
                }
                return lhs.createdAt > rhs.createdAt
            }
        case .newest:
            return filtered.sorted { $0.createdAt > $1.createdAt }
        }
    }

    private static func matchesQuery(_ item: DigestItem, needle: String) -> Bool {
        item.title.lowercased().contains(needle)
            || item.tldr.lowercased().contains(needle)
            || item.sourceName.lowercased().contains(needle)
            || (item.actionRequired?.lowercased().contains(needle) ?? false)
            || item.keyPoints.contains { $0.lowercased().contains(needle) }
    }

    // MARK: - Mutations

    @discardableResult
    public func enqueue(
        rawText: String,
        sourceName: String = "Clipboard",
        status: DigestItemStatus = .queued
    ) -> DigestItem {
        let cleaned = rawText.trimmingCharacters(in: .whitespacesAndNewlines)
        let item = DigestItem(
            sourceName: sourceName,
            rawText: cleaned,
            title: DigestItem.provisionalTitle(from: cleaned),
            status: status
        )
        items.insert(item, at: 0)
        persist()
        MiniBoxCalmRadar.shared.notifyChanged()
        return item
    }

    public func update(_ updated: DigestItem) {
        guard let index = items.firstIndex(where: { $0.id == updated.id }) else { return }
        items[index] = updated
        persist()
        MiniBoxCalmRadar.shared.notifyChanged()
    }

    public func updateItem(id: UUID, _ mutate: (inout DigestItem) -> Void) {
        guard let index = items.firstIndex(where: { $0.id == id }) else { return }
        var copy = items[index]
        mutate(&copy)
        items[index] = copy
        persist()
        MiniBoxCalmRadar.shared.notifyChanged()
    }

    public func markProcessing(id: UUID) {
        updateItem(id: id) { item in
            item.status = .processing
            item.errorMessage = nil
        }
    }

    public func applyAnalysis(_ analysis: DigestAnalysis, to id: UUID) {
        updateItem(id: id) { item in
            item.title = analysis.title
            item.priority = analysis.priority
            item.tldr = analysis.tldr
            item.keyPoints = analysis.keyPoints
            item.actionRequired = analysis.actionRequired
            item.status = .ready
            item.errorMessage = nil
        }
    }

    public func markFailed(id: UUID, errorMessage: String) {
        updateItem(id: id) { item in
            item.status = .failed
            item.errorMessage = errorMessage
        }
    }

    public func archive(id: UUID) {
        updateItem(id: id) { item in
            item.isArchived = true
        }
    }

    public func unarchive(id: UUID) {
        updateItem(id: id) { item in
            item.isArchived = false
        }
    }

    public func delete(id: UUID) {
        items.removeAll(where: { $0.id == id })
        persist()
        MiniBoxCalmRadar.shared.notifyChanged()
    }

    public func restoreItem(_ item: DigestItem) {
        if let existingIndex = items.firstIndex(where: { $0.id == item.id }) {
            items[existingIndex] = item
        } else {
            items.append(item)
        }
        items.sort { $0.createdAt > $1.createdAt }
        persist()
        MiniBoxCalmRadar.shared.notifyChanged()
    }

    public func clearArchived() {
        items.removeAll(where: \.isArchived)
        persist()
        MiniBoxCalmRadar.shared.notifyChanged()
    }

    public func saveBriefing(_ briefing: ExecutiveBriefing) {
        latestBriefing = briefing
        briefingError = nil
        persist()
    }

    public func clearBriefing() {
        latestBriefing = nil
        briefingError = nil
        persist()
    }

    public func reload() {
        load()
        MiniBoxCalmRadar.shared.notifyChanged()
    }

    // MARK: - Persistence

    private func load() {
        guard FileManager.default.fileExists(atPath: storageURL.path),
              let data = try? Data(contentsOf: storageURL) else {
            items = []
            latestBriefing = nil
            return
        }

        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        if let payload = try? decoder.decode(DigestPersistencePayload.self, from: data) {
            items = payload.items
            latestBriefing = payload.latestBriefing
        }
    }

    private func persist() {
        let dir = storageURL.deletingLastPathComponent()
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)

        let payload = DigestPersistencePayload(items: items, latestBriefing: latestBriefing)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601

        guard let data = try? encoder.encode(payload) else { return }
        try? data.write(to: storageURL, options: .atomic)
    }
}
