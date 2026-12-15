import Foundation

/// Pure, testable filesystem scanner and safety-guarded cleaner.
/// Uses APFS allocated block sizes (`.totalFileAllocatedSizeKey`) so sparse files like `Docker.raw`
/// report real disk consumption instead of virtual ceiling size.
public struct DiskSweepScanner: Sendable {
    public let homeURL: URL
    public let maxEntriesPerTarget: Int

    public init(
        homeURL: URL = FileManager.default.homeDirectoryForCurrentUser,
        maxEntriesPerTarget: Int = 250_000
    ) {
        self.homeURL = Self.canonicalURL(homeURL)
        self.maxEntriesPerTarget = maxEntriesPerTarget
    }

    private static func canonicalURL(_ url: URL) -> URL {
        let resolved = url.resolvingSymlinksInPath().standardizedFileURL
        let path = resolved.path
        if path.hasPrefix("/private/var/") {
            return URL(fileURLWithPath: String(path.dropFirst("/private".count)))
        }
        return resolved
    }

    // MARK: - Volume Health

    public func volumeSnapshot(at url: URL? = nil) -> DiskVolumeSnapshot {
        let probeURL = url ?? homeURL
        let keys: Set<URLResourceKey> = [
            .volumeTotalCapacityKey,
            .volumeAvailableCapacityKey,
            .volumeAvailableCapacityForImportantUsageKey
        ]
        guard let values = try? probeURL.resourceValues(forKeys: keys) else {
            return DiskVolumeSnapshot(totalBytes: 0, availableBytes: 0)
        }
        let total = Int64(values.volumeTotalCapacity ?? 0)
        let available = Int64(values.volumeAvailableCapacity ?? 0)
        let important = values.volumeAvailableCapacityForImportantUsage ?? available
        return DiskVolumeSnapshot(
            totalBytes: total,
            availableBytes: available,
            importantAvailableBytes: important
        )
    }

    /// Checks whether the open-source `mole` CLI (`tw93/Mole`) is installed on this Mac (read-only info).
    public static func detectInstalledMolePath(fileManager: FileManager = .default) -> String? {
        let candidates = ["/opt/homebrew/bin/mo", "/usr/local/bin/mo"]
        return candidates.first { fileManager.isExecutableFile(atPath: $0) }
    }

    // MARK: - Path Safety Guardrails

    /// Protected directories that may NEVER be removed directly.
    public static let protectedHomeRelativePaths: Set<String> = [
        "", ".", "..",
        "Desktop", "Documents", "Downloads", "Movies", "Music", "Pictures",
        "Library", "Library/Application Support", "Library/Preferences", "Library/Keychains",
        "workspace", ".ssh", ".gnupg", ".aws", ".config"
    ]

    /// Verifies that `candidateURL` resolves strictly inside `homeURL` and is not a protected root directory.
    public func isSafeToDelete(_ candidateURL: URL) -> Bool {
        let resolvedHome = Self.canonicalURL(homeURL).path
        let resolvedCandidate = Self.canonicalURL(candidateURL).path

        guard resolvedHome.count > 1 else { return false }
        let prefix = resolvedHome.hasSuffix("/") ? resolvedHome : resolvedHome + "/"
        guard resolvedCandidate.hasPrefix(prefix) else { return false }

        let relative = String(resolvedCandidate.dropFirst(prefix.count))
            .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard !relative.isEmpty else { return false }
        if Self.protectedHomeRelativePaths.contains(relative) { return false }

        // Never allow deleting system roots even if symlinked (skip roots that contain an injected test home)
        for forbidden in ["/System", "/Applications", "/usr", "/bin", "/sbin", "/Library", "/etc", "/var"] {
            if resolvedHome.hasPrefix(forbidden + "/") { continue }
            if resolvedCandidate == forbidden || resolvedCandidate.hasPrefix(forbidden + "/") {
                return false
            }
        }
        return true
    }

    /// Returns whether a directory (or its immediate owning worktree/project) is currently referenced by a running process.
    public static func isPathReferencedByActiveProcess(_ candidatePath: String, rootPath: String, activeProcessArgsText: String) -> Bool {
        guard !activeProcessArgsText.isEmpty else { return false }
        if activeProcessArgsText.contains(candidatePath) { return true }

        // Also check the top-level worktree / project container under `rootPath` (e.g. ~/.t3/worktrees/mi-ai/t3-xxxx)
        let prefix = rootPath.hasSuffix("/") ? rootPath : rootPath + "/"
        guard candidatePath.hasPrefix(prefix) else { return false }
        let relative = String(candidatePath.dropFirst(prefix.count))
        let components = relative.split(separator: "/")
        // For `.t3/worktrees/<repo>/<wt-id>/...`, protect `<root>/<repo>/<wt-id>`.
        if rootPath.hasSuffix(".t3/worktrees"), components.count >= 2 {
            let worktreeRoot = prefix + components[0] + "/" + components[1]
            return activeProcessArgsText.contains(worktreeRoot)
        }
        // For `workspace/<repo>/...`, protect `<root>/<repo>`.
        if let first = components.first {
            let projectRoot = prefix + first
            return activeProcessArgsText.contains(projectRoot)
        }
        return false
    }

    // MARK: - Parallel Streaming Scanning

    public func scanAll(
        targets: [DiskSweepTarget],
        activeProcessArgsText: String? = nil,
        now: Date = Date()
    ) async -> [DiskSweepTargetResult] {
        let processArgs = activeProcessArgsText ?? MacSystemPulseCollector.captureActiveProcessArgsText()
        var byID: [String: DiskSweepTargetResult] = [:]

        await withTaskGroup(of: DiskSweepTargetResult.self) { group in
            for target in targets {
                group.addTask {
                    self.scan(target: target, activeProcessArgsText: processArgs, now: now)
                }
            }
            for await result in group {
                byID[result.id] = result
            }
        }

        return targets.compactMap { byID[$0.id] }
    }

    /// Scans all targets concurrently and delivers each finished result immediately for progressive UI rendering.
    public func scanStreaming(
        targets: [DiskSweepTarget],
        activeProcessArgsText: String? = nil,
        now: Date = Date(),
        onResult: @escaping @Sendable (DiskSweepTargetResult) async -> Void
    ) async {
        let processArgs = activeProcessArgsText ?? MacSystemPulseCollector.captureActiveProcessArgsText()
        await withTaskGroup(of: DiskSweepTargetResult.self) { group in
            for target in targets {
                group.addTask {
                    self.scan(target: target, activeProcessArgsText: processArgs, now: now)
                }
            }
            for await result in group {
                if Task.isCancelled { break }
                await onResult(result)
            }
        }
    }

    public func scan(
        target: DiskSweepTarget,
        activeProcessArgsText: String = "",
        now: Date = Date()
    ) -> DiskSweepTargetResult {
        let fm = FileManager.default
        switch target.matcher {
        case .directoryContents(let relativePaths):
            return scanDirectoryContents(target: target, relativePaths: relativePaths, fileManager: fm, now: now)
        case .namedSubdirectories(let root, let names, let maxDepth, let minIdleHours):
            return scanNamedSubdirectories(
                target: target,
                root: root,
                names: Set(names),
                maxDepth: maxDepth,
                minIdleHours: minIdleHours,
                activeProcessArgsText: activeProcessArgsText,
                fileManager: fm,
                now: now
            )
        case .staleChildren(let root, let minAgeDays):
            return scanStaleChildren(target: target, root: root, minAgeDays: minAgeDays, fileManager: fm, now: now)
        case .inspectPaths(let relativePaths):
            return scanInspectPaths(target: target, relativePaths: relativePaths, fileManager: fm, now: now)
        }
    }

    private func scanDirectoryContents(
        target: DiskSweepTarget,
        relativePaths: [String],
        fileManager: FileManager,
        now: Date
    ) -> DiskSweepTargetResult {
        var items: [DiskSweepMatchedItem] = []
        var total: Int64 = 0
        var warning: String?

        for rel in relativePaths {
            let dirURL = homeURL.appendingPathComponent(rel)
            guard fileManager.fileExists(atPath: dirURL.path) else { continue }
            guard let children = try? fileManager.contentsOfDirectory(
                at: dirURL,
                includingPropertiesForKeys: [.contentModificationDateKey, .isSymbolicLinkKey],
                options: []
            ) else {
                warning = "Sem permissão para ler \(rel)"
                continue
            }

            for child in children {
                if Task.isCancelled { break }
                if child.lastPathComponent == ".DS_Store" { continue }
                let canonicalChild = Self.canonicalURL(child)
                let size = allocatedSize(of: canonicalChild, fileManager: fileManager)
                let modified = (try? canonicalChild.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
                total += size
                items.append(DiskSweepMatchedItem(
                    path: canonicalChild.path,
                    displayName: canonicalChild.lastPathComponent,
                    bytes: size,
                    modifiedAt: modified
                ))
            }
        }

        items.sort { $0.bytes > $1.bytes }
        return DiskSweepTargetResult(target: target, totalBytes: total, items: items, warning: warning, scannedAt: now)
    }

    private func scanNamedSubdirectories(
        target: DiskSweepTarget,
        root: String,
        names: Set<String>,
        maxDepth: Int,
        minIdleHours: Int,
        activeProcessArgsText: String,
        fileManager: FileManager,
        now: Date
    ) -> DiskSweepTargetResult {
        let rootURL = homeURL.appendingPathComponent(root)
        guard fileManager.fileExists(atPath: rootURL.path) else {
            return DiskSweepTargetResult(target: target, totalBytes: 0, items: [], scannedAt: now)
        }

        let cutoff = now.addingTimeInterval(-TimeInterval(max(0, minIdleHours)) * 3600)
        var items: [DiskSweepMatchedItem] = []
        var total: Int64 = 0
        let rootPath = Self.canonicalURL(rootURL).path
        let rootComponentsCount = Self.canonicalURL(rootURL).pathComponents.count

        guard let enumerator = fileManager.enumerator(
            at: rootURL,
            includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey, .contentModificationDateKey],
            options: [.skipsPackageDescendants]
        ) else {
            return DiskSweepTargetResult(target: target, totalBytes: 0, items: [], warning: "Sem acesso a \(root)", scannedAt: now)
        }

        while let url = enumerator.nextObject() as? URL {
            if Task.isCancelled { break }
            let values = try? url.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey, .contentModificationDateKey])
            if values?.isSymbolicLink == true {
                enumerator.skipDescendants()
                continue
            }
            guard values?.isDirectory == true else { continue }

            let canonicalItem = Self.canonicalURL(url)
            let depth = canonicalItem.pathComponents.count - rootComponentsCount
            let name = canonicalItem.lastPathComponent

            if name == ".git" || name == "node_modules" {
                enumerator.skipDescendants()
                continue
            }

            if names.contains(name) {
                enumerator.skipDescendants()
                let modified = values?.contentModificationDate
                if minIdleHours > 0, let modified, modified > cutoff {
                    continue
                }
                if Self.isPathReferencedByActiveProcess(canonicalItem.path, rootPath: rootPath, activeProcessArgsText: activeProcessArgsText) {
                    continue
                }
                let size = allocatedSize(of: canonicalItem, fileManager: fileManager)
                if size > 0 {
                    total += size
                    let relativeDisplay = canonicalItem.path.replacingOccurrences(of: rootPath + "/", with: "")
                    items.append(DiskSweepMatchedItem(
                        path: canonicalItem.path,
                        displayName: relativeDisplay,
                        bytes: size,
                        modifiedAt: modified
                    ))
                }
                continue
            }

            if depth >= maxDepth {
                enumerator.skipDescendants()
            }
        }

        items.sort { $0.bytes > $1.bytes }
        return DiskSweepTargetResult(target: target, totalBytes: total, items: items, scannedAt: now)
    }

    private func scanStaleChildren(
        target: DiskSweepTarget,
        root: String,
        minAgeDays: Int,
        fileManager: FileManager,
        now: Date
    ) -> DiskSweepTargetResult {
        let dirURL = homeURL.appendingPathComponent(root)
        guard fileManager.fileExists(atPath: dirURL.path) else {
            return DiskSweepTargetResult(target: target, totalBytes: 0, items: [], scannedAt: now)
        }
        guard let children = try? fileManager.contentsOfDirectory(
            at: dirURL,
            includingPropertiesForKeys: [.contentModificationDateKey, .isSymbolicLinkKey],
            options: [.skipsHiddenFiles]
        ) else {
            return DiskSweepTargetResult(target: target, totalBytes: 0, items: [], warning: "Sem acesso a \(root)", scannedAt: now)
        }

        let cutoff = now.addingTimeInterval(-TimeInterval(max(0, minAgeDays)) * 86_400)
        var items: [DiskSweepMatchedItem] = []
        var total: Int64 = 0

        for child in children {
            if Task.isCancelled { break }
            let values = try? child.resourceValues(forKeys: [.contentModificationDateKey, .isSymbolicLinkKey])
            if values?.isSymbolicLink == true { continue }
            guard let modified = values?.contentModificationDate, modified <= cutoff else { continue }
            let canonicalChild = Self.canonicalURL(child)
            let size = allocatedSize(of: canonicalChild, fileManager: fileManager)
            if size > 0 {
                total += size
                items.append(DiskSweepMatchedItem(
                    path: canonicalChild.path,
                    displayName: canonicalChild.lastPathComponent,
                    bytes: size,
                    modifiedAt: modified
                ))
            }
        }

        items.sort { $0.bytes > $1.bytes }
        return DiskSweepTargetResult(target: target, totalBytes: total, items: items, scannedAt: now)
    }

    private func scanInspectPaths(
        target: DiskSweepTarget,
        relativePaths: [String],
        fileManager: FileManager,
        now: Date
    ) -> DiskSweepTargetResult {
        var items: [DiskSweepMatchedItem] = []
        var total: Int64 = 0

        for rel in relativePaths {
            if Task.isCancelled { break }
            let url = Self.canonicalURL(homeURL.appendingPathComponent(rel))
            guard fileManager.fileExists(atPath: url.path) else { continue }
            let size = allocatedSize(of: url, fileManager: fileManager)
            if size > 0 {
                total += size
                let modified = (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
                items.append(DiskSweepMatchedItem(
                    path: url.path,
                    displayName: rel,
                    bytes: size,
                    modifiedAt: modified
                ))
            }
        }

        items.sort { $0.bytes > $1.bytes }
        return DiskSweepTargetResult(target: target, totalBytes: total, items: items, scannedAt: now)
    }

    /// Computes APFS allocated disk usage of a file or directory without following symlinks.
    public func allocatedSize(of url: URL, fileManager: FileManager = .default) -> Int64 {
        let keys: Set<URLResourceKey> = [
            .isRegularFileKey,
            .isDirectoryKey,
            .isSymbolicLinkKey,
            .totalFileAllocatedSizeKey,
            .fileAllocatedSizeKey,
            .fileSizeKey
        ]
        guard let rootValues = try? url.resourceValues(forKeys: keys) else { return 0 }
        if rootValues.isSymbolicLink == true { return 0 }
        if rootValues.isDirectory != true {
            return Int64(rootValues.totalFileAllocatedSize ?? rootValues.fileAllocatedSize ?? rootValues.fileSize ?? 0)
        }

        guard let enumerator = fileManager.enumerator(
            at: url,
            includingPropertiesForKeys: Array(keys),
            options: []
        ) else {
            return 0
        }

        var sum: Int64 = 0
        var visited = 0
        while let fileURL = enumerator.nextObject() as? URL {
            visited += 1
            if visited > maxEntriesPerTarget { break }
            if visited.isMultiple(of: 2048), Task.isCancelled { break }
            guard let values = try? fileURL.resourceValues(forKeys: keys) else { continue }
            if values.isSymbolicLink == true {
                enumerator.skipDescendants()
                continue
            }
            if values.isRegularFile == true {
                sum += Int64(values.totalFileAllocatedSize ?? values.fileAllocatedSize ?? values.fileSize ?? 0)
            }
        }
        return sum
    }

    // MARK: - Cleaning

    public func clean(
        results: [DiskSweepTargetResult],
        dryRun: Bool = false,
        trashHandler: ((URL) throws -> Void)? = nil
    ) -> DiskSweepCleanSummary {
        let fm = FileManager.default
        var bytesFreed: Int64 = 0
        var itemsRemoved = 0
        var errors: [String] = []
        var cleanedTitles: [String] = []

        for result in results {
            guard result.target.safety != .inspectOnly, result.target.deletionMode != .readOnly else {
                continue
            }
            var targetRemovedAny = false
            for item in result.items {
                let url = URL(fileURLWithPath: item.path)
                guard isSafeToDelete(url) else {
                    errors.append("Bloqueado por segurança: \(item.displayName)")
                    continue
                }
                if dryRun {
                    bytesFreed += item.bytes
                    itemsRemoved += 1
                    targetRemovedAny = true
                    continue
                }
                do {
                    switch result.target.deletionMode {
                    case .permanent:
                        try fm.removeItem(at: url)
                    case .trash:
                        if let trashHandler {
                            try trashHandler(url)
                        } else {
                            try fm.trashItem(at: url, resultingItemURL: nil)
                        }
                    case .readOnly:
                        continue
                    }
                    bytesFreed += item.bytes
                    itemsRemoved += 1
                    targetRemovedAny = true
                } catch {
                    errors.append("\(item.displayName): \(error.localizedDescription)")
                }
            }
            if targetRemovedAny {
                cleanedTitles.append(result.target.title)
            }
        }

        return DiskSweepCleanSummary(
            bytesFreed: bytesFreed,
            itemsRemoved: itemsRemoved,
            errors: errors,
            targetTitles: cleanedTitles,
            isDryRun: dryRun
        )
    }

    // MARK: - Scheduler Decision (Pure Logic)

    /// Returns whether automatic safe cleanup should trigger right now.
    public static func shouldRunAutoClean(
        enabled: Bool,
        schedule: DiskSweepSchedule,
        lowDiskThresholdGB: Int,
        volume: DiskVolumeSnapshot,
        lastAutoCleanAt: Date?,
        now: Date = Date()
    ) -> Bool {
        guard enabled else { return false }
        let minimumCooldown: TimeInterval = 3600 // never run more than once per hour even when low on disk
        if let last = lastAutoCleanAt, now.timeIntervalSince(last) < minimumCooldown {
            return false
        }
        if volume.totalBytes > 0, volume.availableGB < Double(lowDiskThresholdGB) {
            return true
        }
        guard let last = lastAutoCleanAt else { return true }
        return now.timeIntervalSince(last) >= schedule.intervalSeconds
    }

    /// Returns whether a proactive Veto Radar health alert should fire (with 2h cooldown so it never spams).
    public static func shouldPostRadarAlert(
        radarReportsEnabled: Bool,
        volume: DiskVolumeSnapshot,
        pulse: MacSystemPulseSnapshot,
        lowDiskThresholdGB: Int,
        lastAlertAt: Date?,
        now: Date = Date()
    ) -> Bool {
        guard radarReportsEnabled else { return false }
        if let last = lastAlertAt, now.timeIntervalSince(last) < 7200 {
            return false
        }
        let diskLow = volume.totalBytes > 0 && volume.availableGB < Double(lowDiskThresholdGB)
        let systemHot = pulse.health == .critical || (pulse.bootedSimulators.count >= 3 && pulse.swapUsedGB >= 8)
        return diskLow || systemHot
    }
}
