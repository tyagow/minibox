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

        #expect(!scanner.isSafeToDelete(URL(fileURLWithPath: "/")))
        #expect(!scanner.isSafeToDelete(URL(fileURLWithPath: "/System/Library")))
        #expect(!scanner.isSafeToDelete(URL(fileURLWithPath: "/Applications")))
        #expect(!scanner.isSafeToDelete(home))
        #expect(!scanner.isSafeToDelete(home.appendingPathComponent("Documents")))
        #expect(!scanner.isSafeToDelete(home.appendingPathComponent("Library")))
        #expect(!scanner.isSafeToDelete(escapeLink))

        #expect(scanner.isSafeToDelete(home.appendingPathComponent("Library/Caches/TestApp")))
    }

    @Test("Scanner respects 2h idle window, protects active-process worktrees, and cleans safely")
    func scanAndCleanEndToEnd() async throws {
        let fm = FileManager.default
        let home = fm.temporaryDirectory.appendingPathComponent("minibox.disksweep.e2e.\(UUID().uuidString)")
        defer { try? fm.removeItem(at: home) }

        // 1. Safe cache directory
        let cacheDir = home.appendingPathComponent("Library/Caches/Homebrew")
        try fm.createDirectory(at: cacheDir, withIntermediateDirectories: true)
        let cacheFile = cacheDir.appendingPathComponent("bottle.tar.gz")
        try Data(repeating: 0xAB, count: 64 * 1024).write(to: cacheFile)

        // 2. Worktrees:
        //    - idle 4h old (should match!)
        //    - old 6h BUT referenced by active process (MUST be protected!)
        //    - fresh 15m old (MUST be skipped!)
        let idleBuild = home.appendingPathComponent(".t3/worktrees/mi-ai/idle-wt/projects/minibox/.build")
        let activeBuild = home.appendingPathComponent(".t3/worktrees/mi-ai/active-wt/projects/minibox/.build")
        let freshBuild = home.appendingPathComponent(".t3/worktrees/mi-ai/fresh-wt/projects/minibox/.build")
        for dir in [idleBuild, activeBuild, freshBuild] {
            try fm.createDirectory(at: dir, withIntermediateDirectories: true)
            try Data(repeating: 0xCD, count: 48 * 1024).write(to: dir.appendingPathComponent("artifact.o"))
        }

        let now = Date()
        try fm.setAttributes([.modificationDate: now.addingTimeInterval(-4 * 3600)], ofItemAtPath: idleBuild.path)
        try fm.setAttributes([.modificationDate: now.addingTimeInterval(-6 * 3600)], ofItemAtPath: activeBuild.path)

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
                detail: "Idle 2h+",
                symbolName: "hammer",
                safety: .safeAuto,
                deletionMode: .permanent,
                matcher: .namedSubdirectories(root: ".t3/worktrees", names: [".build"], maxDepth: 5, minIdleHours: 2),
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
        let fakePSArgs = "/usr/bin/swift-test \(scanner.homeURL.appendingPathComponent(".t3/worktrees/mi-ai/active-wt").path)/projects/minibox"
        let results = await scanner.scanAll(targets: targets, activeProcessArgsText: fakePSArgs, now: now)

        let brewResult = try #require(results.first { $0.id == "brew" })
        #expect(brewResult.totalBytes >= 64 * 1024)

        let wtResult = try #require(results.first { $0.id == "wt-builds" })
        #expect(wtResult.items.count == 1, "Only the 4h-idle inactive .build should match; active-wt and fresh-wt must be protected")
        #expect(wtResult.items.first?.displayName.contains("idle-wt") == true)

        // Dry run deletes nothing
        let drySummary = scanner.clean(results: results, dryRun: true)
        #expect(drySummary.isDryRun)
        #expect(drySummary.itemsRemoved == 3)
        #expect(fm.fileExists(atPath: cacheFile.path))
        #expect(fm.fileExists(atPath: idleBuild.path))

        // Real clean removes cache + idle build, trashes old download, preserves active/fresh builds & inspect-only models
        var trashedPaths: [String] = []
        let summary = scanner.clean(results: results, dryRun: false) { url in
            trashedPaths.append(url.path)
            try fm.removeItem(at: url)
        }

        #expect(summary.errors.isEmpty, "Unexpected errors: \(summary.errors)")
        #expect(summary.itemsRemoved == 3)
        #expect(!fm.fileExists(atPath: cacheFile.path))
        #expect(!fm.fileExists(atPath: idleBuild.path))
        #expect(fm.fileExists(atPath: activeBuild.path), "Active worktree .build must never be deleted")
        #expect(fm.fileExists(atPath: freshBuild.path), "Fresh .build must never be deleted")
        #expect(fm.fileExists(atPath: modelFile.path), "Inspect-only models must never be deleted")
        #expect(trashedPaths == [oldDmg.path])
    }

    @Test("MacSystemPulseCollector parses grouped CPU/RAM, active Swift builds, and booted simulators")
    func systemPulseParsers() {
        let samplePS = """
          PID  %CPU    RSS     ELAPSED COMM ARGS
          101  45.0 200000    00:05:12 /usr/bin/swift-frontend /usr/bin/swift-frontend -c Foo.swift
          102  55.5 300000    00:05:10 /usr/bin/swift-frontend /usr/bin/swift-frontend -c Bar.swift
          201  12.0 100000    00:08:01 /Library/Developer/CommandLineTools/usr/bin/swift-test /Library/Developer/CommandLineTools/usr/bin/swift-test /tmp/test-home/.t3/worktrees/mi-ai/t3-abc123/projects/minibox
          301   2.0 150000    01:00:00 /var/run/CoreSimulator/launchd_sim /var/run/CoreSimulator/launchd_sim
        """
        let parsed = MacSystemPulseCollector.parseProcessTable(samplePS)
        #expect(parsed.totalCount == 4)
        #expect(parsed.topByCPU.first?.name == "swift-frontend")
        #expect(parsed.topByCPU.first?.count == 2)
        #expect((parsed.topByCPU.first?.totalCPUPercent ?? 0) > 100.0)
        #expect(parsed.activeBuilds.count == 1)
        #expect(parsed.activeBuilds.first?.pid == 201)
        #expect(parsed.activeBuilds.first?.tool == "swift-test")
        #expect(parsed.activeBuilds.first?.workspaceLabel.contains("t3-abc123") == true)

        let simJSON = """
        {
          "devices": {
            "com.apple.CoreSimulator.SimRuntime.iOS-27-2": [
              {"udid": "AAA-111", "name": "iPhone 18 Pro", "state": "Booted"},
              {"udid": "BBB-222", "name": "iPhone SE", "state": "Shutdown"}
            ]
          }
        }
        """
        let sims = MacSystemPulseCollector.parseBootedSimulatorsJSON(simJSON)
        #expect(sims.count == 1)
        #expect(sims.first?.udid == "AAA-111")
        #expect(sims.first?.name == "iPhone 18 Pro")
        #expect(sims.first?.runtime == "iOS 27 2")
    }

    @Test("Report builder and Radar alert cooldown produce structured Markdown and prevent spam")
    func reportsAndRadarAlerts() {
        let now = Date()
        let before = DiskVolumeSnapshot(totalBytes: 1_000_000_000_000, availableBytes: 25_000_000_000)
        let after = DiskVolumeSnapshot(totalBytes: 1_000_000_000_000, availableBytes: 115_000_000_000)
        let summary = DiskSweepCleanSummary(
            bytesFreed: 90_000_000_000,
            itemsRemoved: 67,
            errors: [],
            targetTitles: ["Builds inativos em worktrees (2h+)"],
            isDryRun: false
        )
        let hotPulse = MacSystemPulseSnapshot(
            cpuCoreCount: 14,
            load1m: 120,
            swapTotalBytes: 24_000_000_000,
            swapUsedBytes: 18_000_000_000,
            totalProcessCount: 2200,
            bootedSimulators: [
                MacBootedSimulator(udid: "1", name: "iPhone 18 Pro", runtime: "iOS 27.2"),
                MacBootedSimulator(udid: "2", name: "W10x iPhone SE", runtime: "iOS 27.2"),
                MacBootedSimulator(udid: "3", name: "W12m iPhone SE", runtime: "iOS 27.2"),
                MacBootedSimulator(udid: "4", name: "Veto iPhone 16", runtime: "iOS 27.2")
            ]
        )

        let receipt = DiskSweepReportBuilder.cleanupReport(
            summary: summary,
            mode: .automatic,
            volumeBefore: before,
            volumeAfter: after,
            inspectResults: [],
            pulse: hotPulse
        )
        #expect(receipt.markdown.contains("Antes"))
        #expect(receipt.markdown.contains("Builds inativos em worktrees (2h+)"))
        #expect(receipt.markdown.contains("Simuladores ligados (4)"))
        #expect(!receipt.isAlert)

        let badge = MacHealthBadgeState(volume: after, pulse: hotPulse, lowDiskThresholdGB: 40)
        #expect(badge.health == .critical)
        #expect(badge.showsAlertDot)
        #expect(badge.tooltip.contains("4 sims"))

        // Radar alert fires when hot and outside 2h cooldown, suppressed inside cooldown
        #expect(DiskSweepScanner.shouldPostRadarAlert(
            radarReportsEnabled: true, volume: after, pulse: hotPulse, lowDiskThresholdGB: 40, lastAlertAt: nil, now: now
        ))
        #expect(!DiskSweepScanner.shouldPostRadarAlert(
            radarReportsEnabled: true, volume: after, pulse: hotPulse, lowDiskThresholdGB: 40,
            lastAlertAt: now.addingTimeInterval(-1800), now: now
        ))
    }

    @Test("Auto-clean scheduler triggers on interval elapsed or low free space, and honors cooldown")
    func autoCleanSchedulerLogic() {
        let now = Date()
        let healthyVolume = DiskVolumeSnapshot(totalBytes: 1_000_000_000_000, availableBytes: 200_000_000_000)
        let lowVolume = DiskVolumeSnapshot(totalBytes: 1_000_000_000_000, availableBytes: 25_000_000_000)

        #expect(!DiskSweepScanner.shouldRunAutoClean(
            enabled: false, schedule: .daily, lowDiskThresholdGB: 40,
            volume: lowVolume, lastAutoCleanAt: nil, now: now
        ))
        #expect(DiskSweepScanner.shouldRunAutoClean(
            enabled: true, schedule: .daily, lowDiskThresholdGB: 40,
            volume: healthyVolume, lastAutoCleanAt: nil, now: now
        ))
        #expect(!DiskSweepScanner.shouldRunAutoClean(
            enabled: true, schedule: .daily, lowDiskThresholdGB: 40,
            volume: healthyVolume, lastAutoCleanAt: now.addingTimeInterval(-4 * 3600), now: now
        ))
        #expect(DiskSweepScanner.shouldRunAutoClean(
            enabled: true, schedule: .daily, lowDiskThresholdGB: 40,
            volume: lowVolume, lastAutoCleanAt: now.addingTimeInterval(-2 * 3600), now: now
        ))
        #expect(!DiskSweepScanner.shouldRunAutoClean(
            enabled: true, schedule: .daily, lowDiskThresholdGB: 40,
            volume: lowVolume, lastAutoCleanAt: now.addingTimeInterval(-900), now: now
        ))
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
        store.radarReportsEnabled = false
        store.schedule = .every6Hours
        store.lowDiskThresholdGB = 80

        #expect(defaults.bool(forKey: "minibox.disk-sweep.autoCleanEnabled") == true)
        #expect(defaults.bool(forKey: "minibox.disk-sweep.radarReportsEnabled") == false)
        #expect(defaults.integer(forKey: "minibox.disk-sweep.scheduleHours") == 6)
        #expect(defaults.integer(forKey: "minibox.disk-sweep.lowDiskThresholdGB") == 80)

        let reloaded = DiskSweepStore(defaults: defaults, targets: [])
        #expect(reloaded.autoCleanEnabled == true)
        #expect(reloaded.radarReportsEnabled == false)
        #expect(reloaded.schedule == .every6Hours)
        #expect(reloaded.lowDiskThresholdGB == 80)
    }
}
