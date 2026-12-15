import AppKit
import Foundation
import MiniBoxCore
import Observation

/// Active tab inside the Saúde do Mac (`DiskSweep`) window.
public enum MacHealthTab: String, CaseIterable, Identifiable, Sendable {
    case system
    case disk

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .system: "Sistema (M4)"
        case .disk: "Disco"
        }
    }

    public var symbolName: String {
        switch self {
        case .system: "cpu"
        case .disk: "internaldrive"
        }
    }
}

/// Observable state, preferences (`minibox.disk-sweep.*`), history log, M4 pulse monitor, and Radar reporting.
@MainActor
@Observable
public final class DiskSweepStore {
    public static let shared = DiskSweepStore()

    // MARK: - Scoped Preference Keys (Rule R06)
    public static let autoCleanEnabledKey = "minibox.disk-sweep.autoCleanEnabled"
    public static let radarReportsEnabledKey = "minibox.disk-sweep.radarReportsEnabled"
    public static let scheduleHoursKey = "minibox.disk-sweep.scheduleHours"
    public static let lowDiskThresholdGBKey = "minibox.disk-sweep.lowDiskThresholdGB"
    public static let enabledAutoTargetsKey = "minibox.disk-sweep.enabledAutoTargets"
    public static let lastAutoCleanAtKey = "minibox.disk-sweep.lastAutoCleanAt"
    public static let lastScanAtKey = "minibox.disk-sweep.lastScanAt"
    public static let lastRadarAlertAtKey = "minibox.disk-sweep.lastRadarAlertAt"

    // MARK: - Disk State
    public var activeTab: MacHealthTab = .system
    public var volume: DiskVolumeSnapshot
    public var results: [DiskSweepTargetResult] = []
    public var scannedCount = 0
    public var totalTargetCount: Int
    public var selectedTargetIDs: Set<String>
    public var autoTargetIDs: Set<String>
    public var isScanning = false
    public var isCleaning = false
    public var lastSummary: DiskSweepCleanSummary?
    public var statusMessage: String?
    public var history: [DiskSweepHistoryEntry] = []
    public var molePath: String?

    // MARK: - M4 System Pulse State
    public var systemPulse: MacSystemPulseSnapshot
    public var isRefreshingPulse = false
    public var busySimulatorUDIDs: Set<String> = []
    public var isShuttingDownAllSimulators = false

    /// Wired by `MiniBoxAppMain` so reports post cleanly into Veto Radar with zero cross-tool imports (Rule R01).
    @ObservationIgnored public var onPostRadarReport: (@MainActor (DiskSweepRadarReport) -> Void)?

    public var autoCleanEnabled: Bool {
        didSet {
            defaults.set(autoCleanEnabled, forKey: Self.autoCleanEnabledKey)
            if autoCleanEnabled { startSchedulerIfNeeded() }
        }
    }

    public var radarReportsEnabled: Bool {
        didSet {
            defaults.set(radarReportsEnabled, forKey: Self.radarReportsEnabledKey)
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

    public var lastRadarAlertAt: Date? {
        didSet {
            if let lastRadarAlertAt {
                defaults.set(lastRadarAlertAt.timeIntervalSince1970, forKey: Self.lastRadarAlertAtKey)
            }
        }
    }

    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let scanner: DiskSweepScanner
    @ObservationIgnored private let targets: [DiskSweepTarget]
    @ObservationIgnored private let historyURL: URL
    @ObservationIgnored private var scanTask: Task<Void, Never>?
    @ObservationIgnored private var pulseTask: Task<Void, Never>?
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
        self.totalTargetCount = targets.count
        self.historyURL = historyURL ?? Self.defaultHistoryURL()
        self.volume = scanner.volumeSnapshot()
        self.systemPulse = MacSystemPulseSnapshot()
        self.molePath = DiskSweepScanner.detectInstalledMolePath()

        let defaultAuto = Set(targets.filter(\.defaultAutoClean).map(\.id))
        if let saved = defaults.array(forKey: Self.enabledAutoTargetsKey) as? [String] {
            self.autoTargetIDs = Set(saved)
        } else {
            self.autoTargetIDs = defaultAuto
        }
        self.selectedTargetIDs = Set(targets.filter { $0.safety == .safeAuto }.map(\.id))

        self.autoCleanEnabled = defaults.bool(forKey: Self.autoCleanEnabledKey)
        if defaults.object(forKey: Self.radarReportsEnabledKey) == nil {
            self.radarReportsEnabled = true
        } else {
            self.radarReportsEnabled = defaults.bool(forKey: Self.radarReportsEnabledKey)
        }

        let savedHours = defaults.integer(forKey: Self.scheduleHoursKey)
        self.schedule = DiskSweepSchedule(rawValue: savedHours) ?? .daily
        let savedThreshold = defaults.integer(forKey: Self.lowDiskThresholdGBKey)
        self.lowDiskThresholdGB = savedThreshold > 0 ? savedThreshold : 40

        let lastAutoEpoch = defaults.double(forKey: Self.lastAutoCleanAtKey)
        self.lastAutoCleanAt = lastAutoEpoch > 0 ? Date(timeIntervalSince1970: lastAutoEpoch) : nil
        let lastScanEpoch = defaults.double(forKey: Self.lastScanAtKey)
        self.lastScanAt = lastScanEpoch > 0 ? Date(timeIntervalSince1970: lastScanEpoch) : nil
        let lastAlertEpoch = defaults.double(forKey: Self.lastRadarAlertAtKey)
        self.lastRadarAlertAt = lastAlertEpoch > 0 ? Date(timeIntervalSince1970: lastAlertEpoch) : nil

        self.history = Self.loadHistory(from: self.historyURL)
    }

    // MARK: - Computed Metrics

    public var safeResults: [DiskSweepTargetResult] {
        orderedResults.filter { $0.target.safety == .safeAuto }
    }

    public var reviewResults: [DiskSweepTargetResult] {
        orderedResults.filter { $0.target.safety == .manualReview }
    }

    public var inspectResults: [DiskSweepTargetResult] {
        orderedResults.filter { $0.target.safety == .inspectOnly }
    }

    private var orderedResults: [DiskSweepTargetResult] {
        let map = Dictionary(uniqueKeysWithValues: results.map { ($0.id, $0) })
        return targets.compactMap { map[$0.id] }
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

    public var topBarBadge: MacHealthBadgeState {
        MacHealthBadgeState(volume: volume, pulse: systemPulse, lowDiskThresholdGB: lowDiskThresholdGB)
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

    // MARK: - System Pulse Actions

    public func refreshPulse() {
        pulseTask?.cancel()
        isRefreshingPulse = true
        pulseTask = Task { [weak self] in
            let snapshot = await Task.detached(priority: .utility) {
                MacSystemPulseCollector.capture()
            }.value
            guard !Task.isCancelled, let self else { return }
            self.systemPulse = snapshot
            self.volume = self.scanner.volumeSnapshot()
            self.isRefreshingPulse = false
        }
    }

    public func shutdownSimulator(_ sim: MacBootedSimulator) {
        guard !busySimulatorUDIDs.contains(sim.udid) else { return }
        busySimulatorUDIDs.insert(sim.udid)
        let udid = sim.udid
        let name = sim.name
        Task { [weak self] in
            let ok = await Task.detached(priority: .userInitiated) {
                MacSystemPulseCollector.shutdownSimulator(udid: udid)
            }.value
            guard let self else { return }
            self.busySimulatorUDIDs.remove(udid)
            ToastHUD.shared.show(
                title: ok ? "Simulador desligado" : "Falha ao desligar simulador",
                subtitle: name,
                symbolName: ok ? "power" : "exclamationmark.triangle",
                accent: ok ? MiniBoxTheme.signalGreen : MiniBoxTheme.signalAmber
            )
            self.refreshPulse()
        }
    }

    public func shutdownAllSimulators() {
        guard !isShuttingDownAllSimulators else { return }
        let count = systemPulse.bootedSimulators.count
        guard count > 0 else { return }
        isShuttingDownAllSimulators = true
        Task { [weak self] in
            let ok = await Task.detached(priority: .userInitiated) {
                MacSystemPulseCollector.shutdownAllSimulators()
            }.value
            guard let self else { return }
            self.isShuttingDownAllSimulators = false
            ToastHUD.shared.show(
                title: ok ? "\(count) simulador(es) desligados" : "Não foi possível desligar todos",
                subtitle: "RAM e processos de fundo liberados",
                symbolName: "power",
                accent: ok ? MiniBoxTheme.signalGreen : MiniBoxTheme.signalAmber
            )
            self.refreshPulse()
        }
    }

    public func terminateBuild(_ build: MacActiveBuild) {
        let pid = build.pid
        let label = "\(build.tool) (\(build.workspaceLabel))"
        Task { [weak self] in
            let ok = await Task.detached(priority: .userInitiated) {
                MacSystemPulseCollector.terminateBuild(pid: pid)
            }.value
            guard let self else { return }
            ToastHUD.shared.show(
                title: ok ? "Build encerrado" : "Processo já finalizado",
                subtitle: label,
                symbolName: "xmark.circle",
                accent: ok ? MiniBoxTheme.signalAmber : MiniBoxTheme.PlaceAccent.snapshot.color
            )
            self.refreshPulse()
        }
    }

    // MARK: - Parallel Streaming Disk Scan & Clean

    public func refreshVolume() {
        volume = scanner.volumeSnapshot()
    }

    public func scan() {
        scanTask?.cancel()
        isScanning = true
        scannedCount = 0
        totalTargetCount = targets.count
        statusMessage = "Escaneando \(targets.count) categorias em paralelo…"
        let activeScanner = scanner
        let activeTargets = targets

        scanTask = Task { [weak self] in
            guard let store = self else { return }
            await activeScanner.scanStreaming(targets: activeTargets) { result in
                await store.receiveScannedResult(result)
            }
            guard !Task.isCancelled else { return }
            store.finishScan(activeScanner: activeScanner)
        }
    }

    private func receiveScannedResult(_ result: DiskSweepTargetResult) {
        if let idx = results.firstIndex(where: { $0.id == result.id }) {
            results[idx] = result
        } else {
            results.append(result)
        }
        scannedCount += 1
        statusMessage = "Escaneado \(scannedCount)/\(totalTargetCount) · \(DiskSweepFormatter.bytes(safeReclaimableBytes)) seguros"
    }

    private func finishScan(activeScanner: DiskSweepScanner) {
        volume = activeScanner.volumeSnapshot()
        lastScanAt = Date()
        isScanning = false
        let reclaimable = safeReclaimableBytes
        statusMessage = reclaimable > 0
            ? "\(DiskSweepFormatter.bytes(reclaimable)) seguros prontos para limpar"
            : "Caches seguros já estão limpos"
    }

    public func cleanSelected() {
        guard !isCleaning else { return }
        let chosen = orderedResults.filter { $0.target.safety != .inspectOnly && selectedTargetIDs.contains($0.id) && !$0.isEmpty }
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
            let volumeBefore = self.scanner.volumeSnapshot()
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

            self.finishClean(summary: summary, mode: mode, volumeBefore: volumeBefore)
        }
    }

    private func runClean(_ targetsToClean: [DiskSweepTargetResult], mode: DiskSweepHistoryEntry.Mode) {
        let volumeBefore = scanner.volumeSnapshot()
        isCleaning = true
        statusMessage = "Limpando \(targetsToClean.count) categoria(s)…"
        let activeScanner = scanner

        Task { [weak self] in
            let summary = await Task.detached(priority: .utility) {
                activeScanner.clean(results: targetsToClean, dryRun: false)
            }.value
            guard let self else { return }
            self.finishClean(summary: summary, mode: mode, volumeBefore: volumeBefore)
        }
    }

    private func finishClean(summary: DiskSweepCleanSummary, mode: DiskSweepHistoryEntry.Mode, volumeBefore: DiskVolumeSnapshot) {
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

            // Post full Markdown receipt to Veto Radar when enabled (always for auto-clean >= 250 MB or any manual clean >= 50 MB).
            let reportThreshold: Int64 = mode == .automatic ? 250 * 1024 * 1024 : 50 * 1024 * 1024
            if radarReportsEnabled, summary.bytesFreed >= reportThreshold {
                let report = DiskSweepReportBuilder.cleanupReport(
                    summary: summary,
                    mode: mode,
                    volumeBefore: volumeBefore,
                    volumeAfter: volume,
                    inspectResults: inspectResults,
                    pulse: systemPulse
                )
                onPostRadarReport?(report)
            }
        } else {
            statusMessage = summary.errors.isEmpty ? "Nada para remover." : "Alguns itens não puderam ser removidos."
        }

        scan()
    }

    // MARK: - Reports (Copy & Send to Veto Radar)

    public func currentSnapshotReport() -> DiskSweepRadarReport {
        DiskSweepReportBuilder.healthSnapshotReport(
            volume: volume,
            results: orderedResults,
            pulse: systemPulse,
            lowDiskThresholdGB: lowDiskThresholdGB,
            isAlert: false
        )
    }

    public func copyMarkdownReport() {
        let report = currentSnapshotReport()
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(report.markdown, forType: .string)
        ToastHUD.shared.show(
            title: "Relatório copiado",
            subtitle: "Markdown completo na área de transferência",
            symbolName: "doc.on.doc",
            accent: MiniBoxTheme.PlaceAccent.snapshot.color
        )
    }

    public func sendReportToRadar() {
        let report = currentSnapshotReport()
        onPostRadarReport?(report)
        ToastHUD.shared.show(
            title: "Relatório enviado ao Radar",
            subtitle: report.headline,
            symbolName: "dot.radiowaves.left.and.right",
            accent: MiniBoxTheme.PlaceAccent.radar.color
        )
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
            // Initial quiet check 15s after launch so startup stays instant.
            try? await Task.sleep(for: .seconds(15))
            while !Task.isCancelled {
                guard let self else { return }
                await self.evaluateBackgroundCheck()
                try? await Task.sleep(for: .seconds(900)) // check every 15 min
            }
        }
    }

    public func stopScheduler() {
        schedulerTask?.cancel()
        schedulerTask = nil
    }

    public func evaluateBackgroundCheck(now: Date = Date()) async {
        refreshVolume()
        let freshPulse = await Task.detached(priority: .utility) {
            MacSystemPulseCollector.capture()
        }.value
        systemPulse = freshPulse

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
            return
        }

        let shouldAlert = DiskSweepScanner.shouldPostRadarAlert(
            radarReportsEnabled: radarReportsEnabled,
            volume: volume,
            pulse: systemPulse,
            lowDiskThresholdGB: lowDiskThresholdGB,
            lastAlertAt: lastRadarAlertAt,
            now: now
        )
        if shouldAlert {
            lastRadarAlertAt = now
            let alert = DiskSweepReportBuilder.healthSnapshotReport(
                volume: volume,
                results: orderedResults,
                pulse: systemPulse,
                lowDiskThresholdGB: lowDiskThresholdGB,
                isAlert: true
            )
            onPostRadarReport?(alert)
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
