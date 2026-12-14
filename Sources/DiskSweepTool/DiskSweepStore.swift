import AppKit
import Foundation
import MiniBoxCore
import Observation

/// Observable state, preferences (`minibox.disk-sweep.*`), history log, and background scheduler for DiskSweep.
@MainActor
@Observable
public final class DiskSweepStore {
    public static let shared = DiskSweepStore()

    // MARK: - Scoped Preference Keys (Rule R06)
    public static let autoCleanEnabledKey = "minibox.disk-sweep.autoCleanEnabled"
    public static let scheduleHoursKey = "minibox.disk-sweep.scheduleHours"
    public static let lowDiskThresholdGBKey = "minibox.disk-sweep.lowDiskThresholdGB"
    public static let enabledAutoTargetsKey = "minibox.disk-sweep.enabledAutoTargets"
    public static let lastAutoCleanAtKey = "minibox.disk-sweep.lastAutoCleanAt"
    public static let lastScanAtKey = "minibox.disk-sweep.lastScanAt"

    public var volume: DiskVolumeSnapshot
    public var results: [DiskSweepTargetResult] = []
    public var selectedTargetIDs: Set<String>
    public var autoTargetIDs: Set<String>
    public var isScanning = false
    public var isCleaning = false
    public var lastSummary: DiskSweepCleanSummary?
    public var statusMessage: String?
    public var history: [DiskSweepHistoryEntry] = []
    public var molePath: String?

    public var autoCleanEnabled: Bool {
        didSet {
            defaults.set(autoCleanEnabled, forKey: Self.autoCleanEnabledKey)
            if autoCleanEnabled { startSchedulerIfNeeded() }
        }
    }

    public var schedule: DiskSweepSchedule {
        didSet {
            defaults.set(schedule.rawValue, forKey: Self.scheduleHoursKey)
        }
    }

    public var lowDiskThresholdGB: Int {
        didSet {
            defaults.set(lowDiskThresholdGB, forKey: Self.lowDiskThresholdGBKey)
        }
    }

    public var lastAutoCleanAt: Date? {
        didSet {
            if let lastAutoCleanAt {
                defaults.set(lastAutoCleanAt.timeIntervalSince1970, forKey: Self.lastAutoCleanAtKey)
            } else {
                defaults.removeObject(forKey: Self.lastAutoCleanAtKey)
            }
        }
    }

    public var lastScanAt: Date? {
        didSet {
            if let lastScanAt {
                defaults.set(lastScanAt.timeIntervalSince1970, forKey: Self.lastScanAtKey)
            }
        }
    }

    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let scanner: DiskSweepScanner
    @ObservationIgnored private let targets: [DiskSweepTarget]
    @ObservationIgnored private let historyURL: URL
    @ObservationIgnored private var scanTask: Task<Void, Never>?
    @ObservationIgnored private var schedulerTask: Task<Void, Never>?

    public init(
        defaults: UserDefaults = .standard,
        scanner: DiskSweepScanner = DiskSweepScanner(),
        targets: [DiskSweepTarget] = DiskSweepCatalog.defaultTargets,
        historyURL: URL? = nil
    ) {
        self.defaults = defaults
        self.scanner = scanner
        self.targets = targets
        self.historyURL = historyURL ?? Self.defaultHistoryURL()
        self.volume = scanner.volumeSnapshot()
        self.molePath = DiskSweepScanner.detectInstalledMolePath()

        let defaultAuto = Set(targets.filter(\.defaultAutoClean).map(\.id))
        if let saved = defaults.array(forKey: Self.enabledAutoTargetsKey) as? [String] {
            self.autoTargetIDs = Set(saved)
        } else {
            self.autoTargetIDs = defaultAuto
        }
        self.selectedTargetIDs = Set(targets.filter { $0.safety == .safeAuto }.map(\.id))

        self.autoCleanEnabled = defaults.bool(forKey: Self.autoCleanEnabledKey)
        let savedHours = defaults.integer(forKey: Self.scheduleHoursKey)
        self.schedule = DiskSweepSchedule(rawValue: savedHours) ?? .daily
        let savedThreshold = defaults.integer(forKey: Self.lowDiskThresholdGBKey)
        self.lowDiskThresholdGB = savedThreshold > 0 ? savedThreshold : 40

        let lastAutoEpoch = defaults.double(forKey: Self.lastAutoCleanAtKey)
        self.lastAutoCleanAt = lastAutoEpoch > 0 ? Date(timeIntervalSince1970: lastAutoEpoch) : nil
        let lastScanEpoch = defaults.double(forKey: Self.lastScanAtKey)
        self.lastScanAt = lastScanEpoch > 0 ? Date(timeIntervalSince1970: lastScanEpoch) : nil

        self.history = Self.loadHistory(from: self.historyURL)
    }

    // MARK: - Computed Metrics

    public var safeResults: [DiskSweepTargetResult] {
        results.filter { $0.target.safety == .safeAuto }
    }

    public var reviewResults: [DiskSweepTargetResult] {
        results.filter { $0.target.safety == .manualReview }
    }

    public var inspectResults: [DiskSweepTargetResult] {
        results.filter { $0.target.safety == .inspectOnly }
    }

    public var selectedBytes: Int64 {
        results
            .filter { $0.target.safety != .inspectOnly && selectedTargetIDs.contains($0.id) }
            .reduce(0) { $0 + $1.totalBytes }
    }

    public var safeReclaimableBytes: Int64 {
        safeResults.reduce(0) { $0 + $1.totalBytes }
    }

    public var totalReclaimedEverBytes: Int64 {
        history.reduce(0) { $0 + $1.bytesFreed }
    }

    public var health: DiskVolumeSnapshot.Health {
        volume.health(thresholdGB: lowDiskThresholdGB)
    }

    // MARK: - Selection & Auto-Clean Target Toggles

    public func toggleSelection(_ targetID: String) {
        if selectedTargetIDs.contains(targetID) {
            selectedTargetIDs.remove(targetID)
        } else {
            selectedTargetIDs.insert(targetID)
        }
    }

    public func selectOnlySafe() {
        selectedTargetIDs = Set(targets.filter { $0.safety == .safeAuto }.map(\.id))
    }

    public func toggleAutoTarget(_ targetID: String) {
        if autoTargetIDs.contains(targetID) {
            autoTargetIDs.remove(targetID)
        } else {
            autoTargetIDs.insert(targetID)
        }
        defaults.set(Array(autoTargetIDs).sorted(), forKey: Self.enabledAutoTargetsKey)
    }

    // MARK: - Scan & Clean Actions

    public func refreshVolume() {
        volume = scanner.volumeSnapshot()
    }

    public func scan() {
        scanTask?.cancel()
        isScanning = true
        statusMessage = "Escaneando caches e builds…"
        let activeScanner = scanner
        let activeTargets = targets

        scanTask = Task { [weak self] in
            let measured = await Task.detached(priority: .utility) {
                await activeScanner.scanAll(targets: activeTargets)
            }.value
            guard !Task.isCancelled, let self else { return }
            self.results = measured
            self.volume = activeScanner.volumeSnapshot()
            self.lastScanAt = Date()
            self.isScanning = false
            let reclaimable = self.safeReclaimableBytes
            self.statusMessage = reclaimable > 0
                ? "\(DiskSweepFormatter.bytes(reclaimable)) seguros prontos para limpar"
                : "Caches seguros já estão limpos"
        }
    }

    public func cleanSelected() {
        guard !isCleaning else { return }
        let chosen = results.filter { $0.target.safety != .inspectOnly && selectedTargetIDs.contains($0.id) && !$0.isEmpty }
        guard !chosen.isEmpty else {
            statusMessage = "Nenhum item selecionado com espaço para liberar."
            return
        }
        runClean(chosen, mode: .manual)
    }

    public func cleanSafeNow(mode: DiskSweepHistoryEntry.Mode = .manual) {
        guard !isCleaning else { return }
        Task { [weak self] in
            guard let self else { return }
            let activeScanner = self.scanner
            let allowedIDs = mode == .automatic ? self.autoTargetIDs : Set(self.targets.filter { $0.safety == .safeAuto }.map(\.id))
            let safeTargets = self.targets.filter { $0.safety == .safeAuto && allowedIDs.contains($0.id) }
            guard !safeTargets.isEmpty else { return }

            self.isCleaning = true
            self.statusMessage = mode == .automatic ? "Limpeza automática em andamento…" : "Limpando caches seguros…"

            let summary = await Task.detached(priority: .utility) { () -> DiskSweepCleanSummary in
                let fresh = await activeScanner.scanAll(targets: safeTargets)
                return activeScanner.clean(results: fresh, dryRun: false)
            }.value

            self.finishClean(summary: summary, mode: mode)
        }
    }

    private func runClean(_ targetsToClean: [DiskSweepTargetResult], mode: DiskSweepHistoryEntry.Mode) {
        isCleaning = true
        statusMessage = "Limpando \(targetsToClean.count) categoria(s)…"
        let activeScanner = scanner

        Task { [weak self] in
            let summary = await Task.detached(priority: .utility) {
                activeScanner.clean(results: targetsToClean, dryRun: false)
            }.value
            guard let self else { return }
            self.finishClean(summary: summary, mode: mode)
        }
    }

    private func finishClean(summary: DiskSweepCleanSummary, mode: DiskSweepHistoryEntry.Mode) {
        isCleaning = false
        lastSummary = summary
        volume = scanner.volumeSnapshot()
        if mode == .automatic {
            lastAutoCleanAt = Date()
        }

        if summary.bytesFreed > 0 || summary.itemsRemoved > 0 {
            let entry = DiskSweepHistoryEntry(
                mode: mode,
                bytesFreed: summary.bytesFreed,
                itemsRemoved: summary.itemsRemoved,
                targetTitles: summary.targetTitles,
                errorCount: summary.errors.count
            )
            history.insert(entry, at: 0)
            if history.count > 40 { history = Array(history.prefix(40)) }
            Self.saveHistory(history, to: historyURL)

            let freedLabel = DiskSweepFormatter.bytes(summary.bytesFreed)
            statusMessage = "Liberados \(freedLabel) (\(summary.itemsRemoved) itens)"
            ToastHUD.shared.show(
                title: mode == .automatic ? "Limpeza automática concluída" : "Disco limpo",
                subtitle: "Liberados \(freedLabel) · \(DiskSweepFormatter.bytes(volume.availableBytes)) livres",
                symbolName: "sparkles",
                accent: MiniBoxTheme.signalGreen
            )
        } else {
            statusMessage = summary.errors.isEmpty ? "Nada para remover." : "Alguns itens não puderam ser removidos."
        }

        scan()
    }

    public func revealInFinder(path: String) {
        let url = URL(fileURLWithPath: path)
        if FileManager.default.fileExists(atPath: url.path) {
            NSWorkspace.shared.activateFileViewerSelecting([url])
        } else {
            let parent = url.deletingLastPathComponent()
            NSWorkspace.shared.open(parent)
        }
    }

    // MARK: - Background Monitor & Auto-Clean Scheduler

    public func startSchedulerIfNeeded() {
        guard schedulerTask == nil else { return }
        schedulerTask = Task { [weak self] in
            // Initial quiet check 20s after launch so startup stays instant.
            try? await Task.sleep(for: .seconds(20))
            while !Task.isCancelled {
                guard let self else { return }
                self.evaluateBackgroundCheck()
                try? await Task.sleep(for: .seconds(1800)) // check every 30 min
            }
        }
    }

    public func stopScheduler() {
        schedulerTask?.cancel()
        schedulerTask = nil
    }

    public func evaluateBackgroundCheck(now: Date = Date()) {
        refreshVolume()
        let shouldClean = DiskSweepScanner.shouldRunAutoClean(
            enabled: autoCleanEnabled,
            schedule: schedule,
            lowDiskThresholdGB: lowDiskThresholdGB,
            volume: volume,
            lastAutoCleanAt: lastAutoCleanAt,
            now: now
        )
        if shouldClean, !isCleaning {
            cleanSafeNow(mode: .automatic)
        }
    }

    // MARK: - History Persistence

    private static func defaultHistoryURL() -> URL {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support")
        return appSupport
            .appendingPathComponent("MiniBox", isDirectory: true)
            .appendingPathComponent("disk-sweep-history.json")
    }

    private static func loadHistory(from url: URL) -> [DiskSweepHistoryEntry] {
        guard let data = try? Data(contentsOf: url) else { return [] }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return (try? decoder.decode([DiskSweepHistoryEntry].self, from: data)) ?? []
    }

    private static func saveHistory(_ entries: [DiskSweepHistoryEntry], to url: URL) {
        do {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            encoder.dateEncodingStrategy = .iso8601
            let data = try encoder.encode(entries)
            try data.write(to: url, options: .atomic)
        } catch {
            // Non-fatal: history log persistence should never disrupt cleanup.
        }
    }
}
