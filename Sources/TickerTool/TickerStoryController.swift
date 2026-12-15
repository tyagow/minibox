import CryptoKit
import MiniBoxCore
import Observation
import SwiftUI

@MainActor @Observable
final class TickerStoryController {
    private static let seenKey = "minibox.ticker.storySeenRevisions"
    private static let groupingKey = "minibox.ticker.storyGroupingEnabled"
    private let defaults: UserDefaults
    private let engine = MiniBoxStoryEngine()
    private(set) var stories: [MiniBoxStory] = []
    @ObservationIgnored private var previous: [TickerItem] = []
    @ObservationIgnored private var rebuilding: Task<Void, Never>?
    private var storiesByID: [String: MiniBoxStory] = [:]
    @ObservationIgnored private var fingerprints: [String: String] = [:]
    @ObservationIgnored private var revisions: [String: Int] = [:]
    private var index: [UUID: Int] = [:]
    var storyGroupingEnabled: Bool {
        didSet { defaults.set(storyGroupingEnabled, forKey: Self.groupingKey) }
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        storyGroupingEnabled = defaults.object(forKey: Self.groupingKey) as? Bool ?? true
    }

    func update(_ items: [TickerItem]) async {
        if items != previous {
            previous = items
            rebuilding?.cancel()
            rebuilding = Task { await rebuild(items) }
        }
        // The reading and the list can ask for the same snapshot at once.
        await rebuilding?.value
    }

    private func rebuild(_ items: [TickerItem]) async {
        guard !Task.isCancelled else { return }
        // Hash equality detects content changes. The engine needs ordered revisions, not hash order.
        let seen = lastSeenRevision
        var known = revisions
        for entry in seen.values {
            for (key, value) in entry where key != "order" && key != "revision" {
                known[key] = max(known[key] ?? 0, value)
            }
        }
        let next = (known.values.max() ?? 0) + 1
        // Anchor extraction and clustering scan the entire board on each arrival.
        let result = await Task.detached(priority: .utility) { [known, engine] in
            var revisions: [String: Int] = [:]
            var fingerprints: [String: String] = [:]
            let stories = engine.buildStories(from: items.map { item in
                let id = item.id.uuidString
                let fields = [id, item.text, item.details ?? "", item.fullContent ?? ""]
                let content = fields.map { "\($0.utf8.count):\($0)" }.joined()
                let fingerprint = Data(SHA256.hash(data: Data(content.utf8))).base64EncodedString()
                fingerprints[id] = fingerprint
                let revision = known[fingerprint] ?? next
                revisions[fingerprint] = revision
                return MiniBoxStoryEvent(
                    id: id, source: item.source, channel: item.channel,
                    title: item.text, body: item.details ?? "", fullContent: item.fullContent,
                    dedupeKey: item.dedupeKey, priority: item.priority.rawValue,
                    hasPendingDecision: item.hasPendingInteraction, decisionID: id,
                    revision: revision,
                    timestamp: item.createdAt, isRead: item.isRead
                )
            })
            return (stories, revisions, fingerprints)
        }.value
        guard !Task.isCancelled else { return }
        (stories, revisions, fingerprints) = result
        storiesByID = Dictionary(uniqueKeysWithValues: stories.map { ($0.id, $0) })
        var positions: [UUID: Int] = [:]
        for (position, story) in stories.enumerated() {
            for event in story.events {
                if let id = UUID(uuidString: event.id) { positions[id] = position }
            }
        }
        index = positions
    }

    func story(for itemID: UUID) -> MiniBoxStory? {
        index[itemID].map { stories[$0] }
    }

    func foldedNoiseBadge(for itemID: UUID) -> String? { story(for: itemID)?.noiseFoldBadge }

    func pendingBranches(for storyID: String) -> [MiniBoxStoryBranch] {
        storiesByID[storyID]?.decisionBranches.filter(\.isPending) ?? []
    }

    /// Preserve Radar's priority order, including the first visible representative of a filtered story.
    func rows(_ items: [TickerItem]) -> [TickerItem] {
        guard storyGroupingEnabled else { return items }
        var seen = Set<Int>()
        return items.filter { item in
            guard let position = index[item.id] else { return true }
            return seen.insert(position).inserted
        }
    }

    // Re-read on access so the window and floating Radar don't overwrite each other's progress.
    private var lastSeenRevision: [String: [String: Int]] {
        defaults.dictionary(forKey: Self.seenKey) as? [String: [String: Int]] ?? [:]
    }

    func baselineDiff(for storyID: String) -> MiniBoxStoryDiff? {
        guard let story = storiesByID[storyID],
              let revision = lastSeenRevision[storyID]?["revision"] else { return nil }
        return engine.diff(for: story, lastSeenRevision: revision)
    }

    func markSeen(_ story: MiniBoxStory) {
        var seen = lastSeenRevision
        guard seen[story.id]?["revision"] ?? 0 <= story.currentRevision else { return }
        let order = (seen.values.compactMap { $0["order"] }.max() ?? 0) + 1
        var entry = ["revision": story.currentRevision, "order": order]
        for event in story.events {
            if let key = fingerprints[event.id] { entry[key] = event.revision }
        }
        seen[story.id] = entry
        if seen.count > 250 {
            for pair in seen.sorted(by: { ($0.value["order"] ?? 0) < ($1.value["order"] ?? 0) }).dropLast(250) {
                seen.removeValue(forKey: pair.key)
            }
        }
        defaults.set(seen, forKey: Self.seenKey)
    }
}

struct TickerStoryToggle: View {
    let stories: TickerStoryController

    var body: some View {
        MiniBoxBarButton(icon: "square.stack", stories.storyGroupingEnabled ? "Separar mensagens" : "Agrupar por história",
                         isOn: stories.storyGroupingEnabled) { stories.storyGroupingEnabled.toggle() }
    }
}
