import Foundation
import Testing
@testable import SnapShotTool
@testable import MiniBoxApp

struct ReplayRingBufferTests {
    @Test func publishRestoreCleanupAndRetention() async throws {
        let root = URL.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = ReplayRingBufferStore(baseURL: root, retentionMinutes: 60)
        let folder = try await store.prepare("left")
        let orphan = folder.appendingPathComponent("lost.partial.mov")
        let corrupt = folder.appendingPathComponent("broken.mov")
        for file in [orphan, corrupt] { try Data([1]).write(to: file) }
        // A crash orphan is older than one rotation; a fresh partial may belong to a live process.
        try FileManager.default.setAttributes([.modificationDate: Date().addingTimeInterval(-600)], ofItemAtPath: orphan.path)
        try await store.restore()
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path).isEmpty)
        let now = Date()
        for (display, age) in [("left", 3601), ("left", 900), ("right", 120), ("left", 10)] {
            let temp = try await store.prepare(display).appendingPathComponent("test.partial.mov")
            try Data([1, 2]).write(to: temp)
            let end = now.addingTimeInterval(-Double(age))
            try await store.publish(tempURL: temp, displayID: display, start: end.addingTimeInterval(-15), end: end, generation: 0)
            #expect(!FileManager.default.fileExists(atPath: temp.path))
        }
        #expect(await store.bytesOnDisk == 6)
        let before = await store.segments()
        #expect(before.count == 3)
        let first = try #require(before.first)
        #expect(try FileManager.default.attributesOfItem(atPath: first.url.path)[.posixPermissions] as? Int == 0o600)
        #expect(try FileManager.default.attributesOfItem(atPath: folder.path)[.posixPermissions] as? Int == 0o700)
        try await store.evict(retentionMinutes: 5, now: now)
        #expect(await store.bytesOnDisk == 4)
        try await store.evict(retentionMinutes: 1, now: now)
        #expect(await store.segments() == Array(before.suffix(1)))
        #expect(before.dropLast().allSatisfy { !FileManager.default.fileExists(atPath: $0.url.path) })
    }

    @Test func clearInvalidatesPublishers() async throws {
        let root = URL.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = ReplayRingBufferStore(baseURL: root)
        let epoch = await store.generation
        let temp = try await store.prepare("left").appendingPathComponent("frame.partial.mov")
        try Data([1]).write(to: temp)
        async let publish: Void = store.publish(tempURL: temp, displayID: "left", start: Date(), end: Date(), generation: epoch)
        try await store.clear()
        try await publish
        let late = try await store.prepare("left").appendingPathComponent("late.partial.mov")
        try Data([2]).write(to: late)
        try await store.publish(tempURL: late, displayID: "left", start: Date(), end: Date(), generation: epoch)
        #expect(!FileManager.default.fileExists(atPath: late.path))
        #expect(await store.segments().isEmpty)
        #expect(await store.bytesOnDisk == 0)
    }

    @Test func dimensionsAndBudget() {
        #expect(ReplayDisplay.dimensions(width: 3024, height: 1964) == (1440, 936))
        #expect(ReplayDisplay.dimensions(width: 2560, height: 1080) == (1440, 608))
        #expect(ReplayDisplay.dimensions(width: 1080, height: 1920) == (810, 1440))
        #expect(ReplaySettings().estimatedMegabytes() == 30)
        #expect(ReplaySettings(minutes: 65).estimatedMegabytes(displayCount: 1) == 120)
    }

    @Test func privacy() {
        func reason(_ app: String?, sleep: Bool = false, active: Bool = true) -> String? {
            ReplayPrivacyGuard.evaluatePauseReason(frontmostBundleID: app, isAsleep: sleep, isSessionActive: active,
                                                   blockedBundleIDs: ReplaySettings().blockedBundleIDs)
        }
        for id in ["com.1password.1password", "com.agilebits.onepassword7", "com.apple.keychainaccess",
                   "com.apple.Passwords", "com.bitwarden.desktop"] { #expect(reason(id) != nil) }
        #expect(reason(nil) != nil)
        #expect(reason("com.apple.finder", sleep: true) != nil)
        #expect(reason("com.apple.finder", active: false) != nil)
        #expect(reason("com.apple.finder") == nil)
    }

    @MainActor @Test func preferencesAndSearch() {
        let desk = SettingsDesk()
        #expect(!ReplaySettings.load(from: desk.defaults).enabled)
        var settings = ReplaySettings(enabled: true, minutes: 37, wipeOnQuit: true, wipeOnSleep: true, blockedBundleIDs: ["app"])
        settings.save(to: desk.defaults)
        #expect(desk.defaults.data(forKey: "minibox.snapshot.replay.settings") != nil)
        #expect(ReplaySettings.load(from: desk.defaults) == settings)
        settings.minutes = 0
        #expect(settings.minutes == 1)
        for query in ["replay", "voltar no tempo", "gravacao"] {
            #expect(desk.navigation.results(query).contains { $0.id == "replay" && $0.pane == .snapshot })
        }
    }

    @Test func ringBufferAmortizedO1EvictionAndOutOfOrderInsertions() async throws {
        let root = URL.temporaryDirectory.appendingPathComponent("minibox-ring-o1-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let store = ReplayRingBufferStore(baseURL: root, retentionMinutes: 10)
        let now = Date()

        // Publish 150 segments including out-of-order end timestamps across 3 displays.
        for i in 0..<150 {
            let display = "d\(i % 3)"
            let temp = try await store.prepare(display).appendingPathComponent("s\(i).partial.mov")
            try Data([UInt8(i & 0xFF), 1, 2, 3]).write(to: temp)
            // Older segments from -500s to -50s, with slight out-of-order jitter.
            let jitter = Double((i % 5) - 2)
            let end = now.addingTimeInterval(-500.0 + Double(i) * 3.0 + jitter)
            try await store.publish(tempURL: temp, displayID: display, start: end.addingTimeInterval(-30), end: end, generation: 0)
        }

        #expect(await store.segmentCount == 150)
        #expect(await store.bytesOnDisk == 600)
        let firstOldest = try #require(await store.oldestSegmentEnd)
        let delay = try #require(await store.nextExpirationDelay(retentionMinutes: 10, now: now))
        #expect(abs(delay - firstOldest.addingTimeInterval(600).timeIntervalSince(now)) < 0.01)

        // Evict down to 3 minutes -> should drop all segments with end <= now - 180s and trigger ring compaction.
        try await store.evict(retentionMinutes: 3, now: now)
        let remaining = await store.segments()
        #expect(!remaining.isEmpty && remaining.count < 70)
        #expect(remaining.allSatisfy { $0.end > now.addingTimeInterval(-180) })
        #expect(await store.bytesOnDisk == Int64(remaining.count * 4))
        // Verify segmentDuration heuristic
        #expect(ReplayDisplayPipeline.segmentDuration(forRetentionMinutes: 1) == 15)
        #expect(ReplayDisplayPipeline.segmentDuration(forRetentionMinutes: 5) == 30)
    }
}
