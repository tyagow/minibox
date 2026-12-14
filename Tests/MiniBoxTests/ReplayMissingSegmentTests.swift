import AVFoundation
import CoreMedia
import Foundation
import Testing
@testable import SnapShotTool

/// Regressions for "o replay quebrou, diz que o arquivo não existe" (2026-12-14).
struct ReplayMissingSegmentTests {
    /// A test process must never bootstrap `ReplayCoordinator.shared` on the owner's real cache:
    /// its `restore()` unlinks every `.partial.mov`, including the ones the installed app is writing.
    @Test @MainActor func testProcessIsDetectedSoTheRealCacheIsNeverTouched() {
        #expect(ReplayPrivacyGuard.suppressed)
    }
}

extension ReplayMissingSegmentTests {
    @Test @MainActor func sharedCoordinatorInATestProcessNeverPointsAtTheRealCache() {
        let real = ReplayRingBufferStore.cache.standardizedFileURL.path
        #expect(!ReplayCoordinator.shared.cacheRoot.standardizedFileURL.path.hasPrefix(real))
    }
}

// MARK: - Live pipeline: a segment file that vanishes is skipped, never fatal

extension ReplayMissingSegmentTests {
    final class FailureLog: @unchecked Sendable {
        private let lock = NSLock()
        private var errors: [Error] = []
        func record(_ error: Error) { lock.withLock { errors.append(error) } }
        var all: [Error] { lock.withLock { errors } }
    }

    static func feed(_ pipeline: ReplayDisplayPipeline, luma: UInt8, pts: CMTime, now: Date) async throws {
        let buffer = try ReplayEngineTests.makeSolid420vBuffer(width: 320, height: 180, luma: luma, cb: 90, cr: 180)
        let box = try ReplayEngineTests.SendableSampleBox(
            sample: ReplayEngineTests.makeSample(buffer, pts: pts, status: .complete))
        await withCheckedContinuation { done in
            pipeline.queue.async {
                pipeline.processSampleBuffer(box.sample, of: .screen, now: now)
                done.resume()
            }
        }
    }

    static func partials(in folder: URL) -> [URL] {
        ((try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? [])
            .filter { $0.lastPathComponent.hasSuffix(".partial.mov") }
    }

    static func waitForPartial(in folder: URL) async throws -> URL {
        for _ in 0..<150 {
            if let url = partials(in: folder).first { return url }
            try await Task.sleep(for: .milliseconds(20))
        }
        throw ReplayError.writing
    }

    /// Reproduces the owner's failure: another process unlinked the `.partial.mov` while the
    /// installed app was writing it. Sealing must drop that one segment and keep recording.
    @Test func vanishedPartialIsSkippedAndRecordingContinues() async throws {
        let root = URL.temporaryDirectory.appendingPathComponent("minibox.test.replay.\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let store = ReplayRingBufferStore(baseURL: root)
        let display = ReplayDisplay(id: "screen-1", displayID: 1, name: "Tela 1", width: 320, height: 180)
        let folder = try await store.prepare(display.id)
        let failures = FailureLog()
        let pipeline = ReplayDisplayPipeline(display: display, folder: folder, store: store, generation: 0,
            segmentDuration: 30, scheduleWallClockRotation: false, failed: { failures.record($0) })
        let base = Date().addingTimeInterval(-20)

        try await Self.feed(pipeline, luma: 60, pts: .zero, now: base)
        try await Self.feed(pipeline, luma: 160, pts: CMTime(value: 1, timescale: 2), now: base.addingTimeInterval(0.5))
        let partial = try await Self.waitForPartial(in: folder)
        try FileManager.default.removeItem(at: partial)

        try await pipeline.seal(now: base.addingTimeInterval(1))
        #expect(failures.all.isEmpty, "a vanished segment must not stop Replay: \(failures.all)")
        #expect(!pipeline.stopped)
        #expect(await store.segmentCount == 0)

        try await Self.feed(pipeline, luma: 90, pts: CMTime(value: 4, timescale: 2), now: base.addingTimeInterval(2))
        try await Self.feed(pipeline, luma: 200, pts: CMTime(value: 5, timescale: 2), now: base.addingTimeInterval(2.5))
        try await pipeline.seal(now: base.addingTimeInterval(3))
        #expect(failures.all.isEmpty)
        #expect(await store.segmentCount == 1)
        let segment = try #require(await store.segments().first)
        #expect(FileManager.default.fileExists(atPath: segment.url.path))
    }
}
