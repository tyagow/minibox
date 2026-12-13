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
    private var index: [UUID: Int] = [:]
    var storyGroupingEnabled: Bool {
        didSet { defaults.set(storyGroupingEnabled, forKey: Self.groupingKey) }
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        storyGroupingEnabled = defaults.object(forKey: Self.groupingKey) as? Bool ?? true
    }

    func update(_ items: [TickerItem]) {
        guard items != previous else { return }
        previous = items
        // The engine extracts literal anchors from these fields before any Radar display cleanup.
        stories = engine.buildStories(from: items.map { item in
            MiniBoxStoryEvent(
                id: item.id.uuidString, source: item.source, channel: item.channel,
                title: item.text, body: item.details ?? "", fullContent: item.fullContent,
                dedupeKey: item.dedupeKey, priority: item.priority.rawValue,
                hasPendingDecision: item.hasPendingInteraction, decisionID: item.id.uuidString,
                revision: Int(item.updatedAt.timeIntervalSince1970 * 1_000_000),
                timestamp: item.updatedAt, isRead: item.isRead
            )
        })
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
        stories.first { $0.id == storyID }?.decisionBranches.filter(\.isPending) ?? []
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
    private var lastSeenRevision: [String: Int] {
        defaults.dictionary(forKey: Self.seenKey) as? [String: Int] ?? [:]
    }

    func baselineDiff(for storyID: String) -> MiniBoxStoryDiff? {
        guard let revision = lastSeenRevision[storyID],
              let story = stories.first(where: { $0.id == storyID }) else { return nil }
        return engine.diff(for: story, lastSeenRevision: revision)
    }

    func markSeen(_ story: MiniBoxStory) {
        var seen = lastSeenRevision
        guard seen[story.id] ?? Int.min < story.currentRevision else { return }
        seen[story.id] = story.currentRevision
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
