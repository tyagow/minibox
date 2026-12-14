import AppKit
import Foundation
import Observation

/// Keeps the Replay search index in step with the recording: reads new movies in the background, drops the words
/// of evicted ones, samples which window is in front, and deletes everything when the switch goes off.
@MainActor @Observable
final class ReplaySearchService {
    static let enabledKey = "minibox.snapshot.replay.search.enabled"

    @ObservationIgnored let library: ReplaySearchLibrary
    @ObservationIgnored let timeline = ReplayContextTimeline()
    @ObservationIgnored private let indexer: ReplayTextIndexer
    @ObservationIgnored private let defaults: UserDefaults?
    @ObservationIgnored private let runsInBackground: Bool
    @ObservationIgnored private weak var coordinator: ReplayCoordinator?
    @ObservationIgnored private var loop: Task<Void, Never>?
    @ObservationIgnored private var sampler: Task<Void, Never>?
    @ObservationIgnored private var worker: Task<Void, Never>?
    @ObservationIgnored private var queue: [ReplaySegment] = []
    @ObservationIgnored private var queued: Set<UUID> = []
    @ObservationIgnored private var loaded = false
    @ObservationIgnored private var generation = 0

    private(set) var isEnabled: Bool
    /// Movies waiting to be read. The panel says "Lendo 3 trechos…".
    private(set) var pending = 0
    /// Raised when the index changes, so an open panel searches again.
    private(set) var revision = 0

    init(root: URL, defaults: UserDefaults?, runsInBackground: Bool,
         indexer: ReplayTextIndexer = ReplayTextIndexer(semantic: ReplayNaturalLanguageModel.shared)) {
        library = ReplaySearchLibrary(root: root)
        self.indexer = indexer
        self.defaults = defaults
        self.runsInBackground = runsInBackground
        isEnabled = defaults?.object(forKey: Self.enabledKey) as? Bool ?? true
    }

    /// Called once by `ReplayCoordinator.bootstrap()`.
    func start(_ coordinator: ReplayCoordinator) {
        self.coordinator = coordinator
        guard runsInBackground else { return }
        loop?.cancel()
        loop = Task { [weak self] in
            await self?.loadIfNeeded()
            while !Task.isCancelled {
                guard let self else { return }
                await self.tick()
                try? await Task.sleep(for: .seconds(10), tolerance: .seconds(5))
            }
        }
    }

    private func loadIfNeeded() async {
        guard !loaded else { return }
        loaded = true
        guard isEnabled else { await library.wipe(); return }
        await library.load()
        revision += 1
    }

    /// One pass: sample the windows while recording, and catch up with the movies on disk.
    private func tick() async {
        guard isEnabled, let coordinator else { stopSampler(); return }
        if coordinator.state == .recording { startSampler() } else { stopSampler() }
        guard coordinator.state == .recording || coordinator.reviewingPausedRecording else { return }
        await sync(coordinator.allSegments())
    }

    private func startSampler() {
        guard sampler == nil, runsInBackground else { return }
        sampler = Task { [weak self] in
            while !Task.isCancelled {
                guard let self, let coordinator = self.coordinator, self.isEnabled, coordinator.state == .recording else { break }
                let screens = coordinator.displays.map { ReplayContextSampler.Screen(id: $0.id, bounds: CGDisplayBounds($0.displayID)) }
                let blocked = coordinator.settings.blockedBundleIDs
                let timeline = self.timeline
                await Task.detached(priority: .utility) {
                    ReplayContextSampler.sample(screens: screens, blocked: blocked, now: Date(), into: timeline)
                }.value
                try? await Task.sleep(for: .seconds(2), tolerance: .milliseconds(500))
            }
            self?.sampler = nil
        }
    }

    private func stopSampler() {
        sampler?.cancel()
        sampler = nil
    }

    /// Makes the index match these movies: words of movies that left the disk go now, new movies queue for reading.
    /// Safe to call often and twice.
    func sync(_ segments: [ReplaySegment]) async {
        guard isEnabled else { return }
        let live = Set(segments.map(\.id))
        await library.retain(live: live)
        queue.removeAll { !live.contains($0.id) }
        queued = queued.intersection(live)
        let done = await library.indexedSegments
        let fresh = segments.filter { !done.contains($0.id) && !queued.contains($0.id) }.sorted { $0.start < $1.start }
        queue.append(contentsOf: fresh)
        queued.formUnion(fresh.map(\.id))
        if let oldest = segments.map(\.start).min() { timeline.trim(before: oldest) }
        pending = queue.count
        revision += 1
        drain()
    }

    private func drain() {
        guard worker == nil, !queue.isEmpty else { return }
        let mark = generation
        worker = Task(priority: .background) { [weak self] in
            while let self, self.generation == mark, !self.queue.isEmpty, self.isEnabled {
                let segment = self.queue.removeFirst()
                let name = self.coordinator?.displays.first { $0.id == segment.displayID }?.name ?? "Tela"
                let blocked = self.coordinator?.settings.blockedBundleIDs ?? ReplaySettings().blockedBundleIDs
                await self.read(segment, displayName: name, blocked: blocked, generation: mark)
                self.queued.remove(segment.id)
                self.pending = self.queue.count
            }
            self?.worker = nil
        }
    }

    /// Reads one movie off the main actor and stores what it found, unless the switch went off meanwhile.
    func read(_ segment: ReplaySegment, displayName: String, blocked: Set<String>, generation mark: Int? = nil) async {
        let indexer = indexer, timeline = timeline, library = library
        let moments = await Task.detached(priority: .background) {
            await indexer.index(segment: segment, displayName: displayName, contexts: timeline, blocked: blocked)
        }.value
        guard isEnabled, mark == nil || mark == generation else { return }
        let ref = ReplaySearchSegmentRef(id: segment.id, displayID: segment.displayID, start: segment.start, end: segment.end)
        await library.commit(moments, segment: ref, markers: timeline.markers(from: segment.start, to: segment.end))
        revision += 1
    }

    /// Turns the search on or off. Off deletes the index from disk and memory at once.
    func setEnabled(_ enabled: Bool) async {
        guard enabled != isEnabled else { return }
        isEnabled = enabled
        defaults?.set(enabled, forKey: Self.enabledKey)
        if enabled {
            loaded = false
            await loadIfNeeded()
            if let coordinator { await sync(coordinator.allSegments()) }
        } else {
            await wipe()
        }
    }

    /// Forgets everything: queue, window history and the index file. Replay calls it when it wipes the movies.
    func wipe() async {
        generation += 1
        worker?.cancel()
        worker = nil
        queue = []
        queued = []
        pending = 0
        stopSampler()
        timeline.clear()
        await indexer.reset()
        await library.wipe()
        revision += 1
    }
}

public extension ReplayCoordinator {
    /// "Busca no Replay" in Settings. On by default; turning it off deletes the index.
    var isSearchEnabled: Bool { search.isEnabled }

    func setSearchEnabled(_ enabled: Bool) {
        Task { await search.setEnabled(enabled) }
    }
}
