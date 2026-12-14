import AppKit
import DiskSweepTool
import Foundation
import MiniBoxCore
import Testing

@Suite("DiskSweep Mini-App Tests")
struct DiskSweepTests {

    @Test("DiskSweepMiniApp satisfies MiniBox contract invariants and valid SF Symbols")
    @MainActor
    func contractValidation() {
        let suite = "com.tiago.minibox.test.disk-sweep.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }

        let store = DiskSweepStore(defaults: defaults, targets: DiskSweepCatalog.defaultTargets)
        let app = DiskSweepMiniApp(store: store, registerMCPTools: false)
        let violations = MiniAppContractValidator.validate([app])
        #expect(violations.isEmpty, "Violations: \(violations)")
        #expect(app.defaultHotkey == nil)
        #expect(app.supportsStandaloneWindow)

        for target in DiskSweepCatalog.defaultTargets {
            #expect(
                NSImage(systemSymbolName: target.symbolName, accessibilityDescription: nil) != nil,
                "Missing SF Symbol '\(target.symbolName)' on target '\(target.id)'"
            )
        }
    }

    @Test("Path safety guardrail blocks system paths, home root, protected folders, and symlink escapes")
    func pathSafetyGuardrails() throws {
        let fm = FileManager.default
        let base = fm.temporaryDirectory.appendingPathComponent("minibox.disksweep.safety.\(UUID().uuidString)")
        let home = base.appendingPathComponent("home")
        let outside = base.appendingPathComponent("outside-secret")
        defer { try? fm.removeItem(at: base) }

        try fm.createDirectory(at: home.appendingPathComponent("Library/Caches/TestApp"), withIntermediateDirectories: true)
        try fm.createDirectory(at: home.appendingPathComponent("Documents"), withIntermediateDirectories: true)
        try fm.createDirectory(at: outside, withIntermediateDirectories: true)

        let escapeLink = home.appendingPathComponent("Library/Caches/escape-link")
        try fm.createSymbolicLink(at: escapeLink, withDestinationURL: outside)

        let scanner = DiskSweepScanner(homeURL: home)

        // Forbidden paths
        #expect(!scanner.isSafeToDelete(URL(fileURLWithPath: "/")))
        #expect(!scanner.isSafeToDelete(URL(fileURLWithPath: "/System/Library")))
        #expect(!scanner.isSafeToDelete(URL(fileURLWithPath: "/Applications")))
        #expect(!scanner.isSafeToDelete(home))
        #expect(!scanner.isSafeToDelete(home.appendingPathComponent("Documents")))
        #expect(!scanner.isSafeToDelete(home.appendingPathComponent("Library")))
        #expect(!scanner.isSafeToDelete(escapeLink))

        // Allowed cache path strictly inside home
        #expect(scanner.isSafeToDelete(home.appendingPathComponent("Library/Caches/TestApp")))
    }

    @Test("Scanner measures caches, respects stale age filter on worktree builds, and cleans safely")
    func scanAndCleanEndToEnd() async throws {
        let fm = FileManager.default
        let home = fm.temporaryDirectory.appendingPathComponent("minibox.disksweep.e2e.\(UUID().uuidString)")
        defer { try? fm.removeItem(at: home) }

        // 1. Safe cache directory
        let cacheDir = home.appendingPathComponent("Library/Caches/Homebrew")
        try fm.createDirectory(at: cacheDir, withIntermediateDirectories: true)
        let cacheFile = cacheDir.appendingPathComponent("bottle.tar.gz")
        try Data(repeating: 0xAB, count: 64 * 1024).write(to: cacheFile)

        // 2. Worktrees: one stale .build (5 days old) and one fresh .build (today)
        let staleBuild = home.appendingPathComponent(".t3/worktrees/mi-ai/old-wt/projects/minibox/.build")
        let freshBuild = home.appendingPathComponent(".t3/worktrees/mi-ai/new-wt/projects/minibox/.build")
        try fm.createDirectory(at: staleBuild, withIntermediateDirectories: true)
        try fm.createDirectory(at: freshBuild, withIntermediateDirectories: true)
        try Data(repeating: 0xCD, count: 48 * 1024).write(to: staleBuild.appendingPathComponent("artifact.o"))
        try Data(repeating: 0xEF, count: 48 * 1024).write(to: freshBuild.appendingPathComponent("artifact.o"))

        let now = Date()
        let fiveDaysAgo = now.addingTimeInterval(-5 * 86_400)
        try fm.setAttributes([.modificationDate: fiveDaysAgo], ofItemAtPath: staleBuild.path)

        // 3. Old download (trash deletion mode)
        let downloads = home.appendingPathComponent("Downloads")
        try fm.createDirectory(at: downloads, withIntermediateDirectories: true)
        let oldDmg = downloads.appendingPathComponent("old-installer.dmg")
        try Data(repeating: 0x11, count: 32 * 1024).write(to: oldDmg)
        try fm.setAttributes([.modificationDate: now.addingTimeInterval(-45 * 86_400)], ofItemAtPath: oldDmg.path)

        // 4. Inspect-only model folder (must NEVER be deleted)
        let modelDir = home.appendingPathComponent(".omlx")
        try fm.createDirectory(at: modelDir, withIntermediateDirectories: true)
        let modelFile = modelDir.appendingPathComponent("model.safetensors")
        try Data(repeating: 0x22, count: 32 * 1024).write(to: modelFile)

        let targets = [
            DiskSweepTarget(
                id: "brew",
                title: "Homebrew",
                detail: "Cache",
                symbolName: "mug",
                safety: .safeAuto,
                deletionMode: .permanent,
                matcher: .directoryContents(["Library/Caches/Homebrew"]),
                defaultAutoClean: true
            ),
            DiskSweepTarget(
                id: "wt-builds",
                title: "Worktree builds",
                detail: "Old .build",
                symbolName: "hammer",
                safety: .safeAuto,
                deletionMode: .permanent,
                matcher: .namedSubdirectories(root: ".t3/worktrees", names: [".build"], maxDepth: 5, minAgeDays: 2),
                defaultAutoClean: true
            ),
            DiskSweepTarget(
                id: "old-dl",
                title: "Old Downloads",
                detail: "30+ days",
                symbolName: "arrow.down.circle",
                safety: .manualReview,
                deletionMode: .trash,
                matcher: .staleChildren(root: "Downloads", minAgeDays: 30)
            ),
            DiskSweepTarget(
                id: "models",
                title: "Models",
                detail: "Read-only",
                symbolName: "cpu",
                safety: .inspectOnly,
                deletionMode: .readOnly,
                matcher: .inspectPaths([".omlx"])
            )
        ]

        let scanner = DiskSweepScanner(homeURL: home)
        let results = await scanner.scanAll(targets: targets, now: now)

        let brewResult = try #require(results.first { $0.id == "brew" })
        #expect(brewResult.totalBytes >= 64 * 1024)
        #expect(brewResult.items.count == 1)

        let wtResult = try #require(results.first { $0.id == "wt-builds" })
        #expect(wtResult.items.count == 1, "Fresh .build must be skipped while 5-day-old .build is matched")
        #expect(wtResult.items.first?.path == staleBuild.path)

        let dlResult = try #require(results.first { $0.id == "old-dl" })
        #expect(dlResult.items.count == 1)

        let modelsResult = try #require(results.first { $0.id == "models" })
        #expect(modelsResult.totalBytes >= 32 * 1024)

        // Dry run deletes nothing
        let drySummary = scanner.clean(results: results, dryRun: true)
        #expect(drySummary.isDryRun)
        #expect(drySummary.itemsRemoved == 3)
        #expect(fm.fileExists(atPath: cacheFile.path))
        #expect(fm.fileExists(atPath: staleBuild.path))

        // Real clean removes cache + stale build, trashes old download, and preserves fresh build + inspect-only models
        var trashedPaths: [String] = []
        let summary = scanner.clean(results: results, dryRun: false) { url in
            trashedPaths.append(url.path)
            try fm.removeItem(at: url)
        }

        #expect(summary.errors.isEmpty, "Unexpected errors: \(summary.errors)")
        #expect(summary.itemsRemoved == 3)
        #expect(!fm.fileExists(atPath: cacheFile.path))
        #expect(!fm.fileExists(atPath: staleBuild.path))
        #expect(fm.fileExists(atPath: freshBuild.path), "Fresh .build must never be deleted")
        #expect(fm.fileExists(atPath: modelFile.path), "Inspect-only models must never be deleted")
        #expect(trashedPaths == [oldDmg.path])
    }

    @Test("Auto-clean scheduler triggers on interval elapsed or low free space, and honors cooldown")
    func autoCleanSchedulerLogic() {
        let now = Date()
        let healthyVolume = DiskVolumeSnapshot(totalBytes: 1_000_000_000_000, availableBytes: 200_000_000_000)
        let lowVolume = DiskVolumeSnapshot(totalBytes: 1_000_000_000_000, availableBytes: 25_000_000_000)

        // Disabled never triggers
        #expect(!DiskSweepScanner.shouldRunAutoClean(
            enabled: false, schedule: .daily, lowDiskThresholdGB: 40,
            volume: lowVolume, lastAutoCleanAt: nil, now: now
        ))

        // Enabled with no prior run triggers immediately
        #expect(DiskSweepScanner.shouldRunAutoClean(
            enabled: true, schedule: .daily, lowDiskThresholdGB: 40,
            volume: healthyVolume, lastAutoCleanAt: nil, now: now
        ))

        // Healthy disk cleaned 4h ago on daily schedule does not trigger
        #expect(!DiskSweepScanner.shouldRunAutoClean(
            enabled: true, schedule: .daily, lowDiskThresholdGB: 40,
            volume: healthyVolume, lastAutoCleanAt: now.addingTimeInterval(-4 * 3600), now: now
        ))

        // Low disk cleaned 2h ago DOES trigger (past 1h cooldown)
        #expect(DiskSweepScanner.shouldRunAutoClean(
            enabled: true, schedule: .daily, lowDiskThresholdGB: 40,
            volume: lowVolume, lastAutoCleanAt: now.addingTimeInterval(-2 * 3600), now: now
        ))

        // Low disk cleaned 15 min ago respects 1h cooldown
        #expect(!DiskSweepScanner.shouldRunAutoClean(
            enabled: true, schedule: .daily, lowDiskThresholdGB: 40,
            volume: lowVolume, lastAutoCleanAt: now.addingTimeInterval(-900), now: now
        ))

        // Healthy disk cleaned 25h ago on daily schedule triggers
        #expect(DiskSweepScanner.shouldRunAutoClean(
            enabled: true, schedule: .daily, lowDiskThresholdGB: 40,
            volume: healthyVolume, lastAutoCleanAt: now.addingTimeInterval(-25 * 3600), now: now
        ))
    }

    @Test("Preferences persist under minibox.disk-sweep.* keys")
    @MainActor
    func preferencesPersistence() {
        let suite = "com.tiago.minibox.test.disk-sweep.prefs.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }

        let store = DiskSweepStore(defaults: defaults, targets: [])
        store.autoCleanEnabled = true
        store.schedule = .every6Hours
        store.lowDiskThresholdGB = 80

        #expect(defaults.bool(forKey: "minibox.disk-sweep.autoCleanEnabled") == true)
        #expect(defaults.integer(forKey: "minibox.disk-sweep.scheduleHours") == 6)
        #expect(defaults.integer(forKey: "minibox.disk-sweep.lowDiskThresholdGB") == 80)

        let reloaded = DiskSweepStore(defaults: defaults, targets: [])
        #expect(reloaded.autoCleanEnabled == true)
        #expect(reloaded.schedule == .every6Hours)
        #expect(reloaded.lowDiskThresholdGB == 80)
    }
}
