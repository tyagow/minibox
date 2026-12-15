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

// MARK: - Launch reconcile: the index matches the disk, and running it twice changes nothing

extension ReplayMissingSegmentTests {
    /// Records one real HEVC segment per display through the live pipeline.
    static func recordSegment(_ store: ReplayRingBufferStore, display id: String, at base: Date) async throws {
        let display = ReplayDisplay(id: id, displayID: 1, name: "Tela", width: 320, height: 180)
        let folder = try await store.prepare(id)
        let pipeline = ReplayDisplayPipeline(display: display, folder: folder, store: store, generation: await store.generation,
            segmentDuration: 30, scheduleWallClockRotation: false, failed: { Issue.record($0) })
        try await feed(pipeline, luma: 70, pts: .zero, now: base)
        try await feed(pipeline, luma: 170, pts: CMTime(value: 1, timescale: 2), now: base.addingTimeInterval(0.5))
        try await pipeline.seal(now: base.addingTimeInterval(1), releaseEncoder: true)
    }

    static func setModified(_ url: URL, _ date: Date) throws {
        try FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: url.path)
    }

    @Test func restoreKeepsAnotherProcesssLivePartialAndDiscardsStaleOrphans() async throws {
        let root = URL.temporaryDirectory.appendingPathComponent("minibox.test.replay.\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let live = ReplayRingBufferStore(baseURL: root)
        let folder = try await live.prepare("screen-1")
        let writing = folder.appendingPathComponent("\(UUID()).partial.mov")
        let orphan = folder.appendingPathComponent("\(UUID()).partial.mov")
        for file in [writing, orphan] { try Data([0, 0, 0, 8]).write(to: file) }
        try Self.setModified(orphan, Date().addingTimeInterval(-600))

        // A second MiniBox (reinstall overlap) reconciles the same cache.
        let relaunched = ReplayRingBufferStore(baseURL: root)
        try await relaunched.restore()
        #expect(FileManager.default.fileExists(atPath: writing.path), "a partial still being written must survive")
        #expect(!FileManager.default.fileExists(atPath: orphan.path), "an orphan partial can never be finalized")
        #expect(await relaunched.segmentCount == 0)
    }

    @Test func restoreIsIdempotentAndDropsSegmentsWhoseFilesLeftTheDisk() async throws {
        let root = URL.temporaryDirectory.appendingPathComponent("minibox.test.replay.\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let recorder = ReplayRingBufferStore(baseURL: root)
        let base = Date().addingTimeInterval(-30)
        try await Self.recordSegment(recorder, display: "left", at: base)
        try await Self.recordSegment(recorder, display: "right", at: base.addingTimeInterval(2))
        #expect(await recorder.segmentCount == 2)

        let store = ReplayRingBufferStore(baseURL: root)
        try await store.restore()
        try await store.restore()
        #expect(await store.segmentCount == 2, "a second reconcile must not index the same movies again")
        let bytes = await store.bytesOnDisk
        #expect(bytes > 0)

        let gone = try #require(await store.segments().first)
        try FileManager.default.removeItem(at: gone.url)
        try await store.restore()
        let left = await store.segments()
        #expect(left.count == 1 && !left.contains { $0.url == gone.url })
        #expect(await store.bytesOnDisk == bytes - gone.bytes)
        #expect(left.allSatisfy { FileManager.default.fileExists(atPath: $0.url.path) })
    }

    @Test func oneUnreadableDisplayFolderDoesNotBreakTheLaunchRestore() async throws {
        let root = URL.temporaryDirectory.appendingPathComponent("minibox.test.replay.\(UUID().uuidString)")
        let locked = root.appendingPathComponent("locked")
        defer {
            try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: locked.path)
            try? FileManager.default.removeItem(at: root)
        }
        let recorder = ReplayRingBufferStore(baseURL: root)
        try await Self.recordSegment(recorder, display: "ok", at: Date().addingTimeInterval(-20))
        try FileManager.default.createDirectory(at: locked, withIntermediateDirectories: true)
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: locked.path)

        let store = ReplayRingBufferStore(baseURL: root)
        await #expect(throws: Never.self) { try await store.restore() }
        #expect(await store.segmentCount == 1)
    }
}

// MARK: - A display folder removed behind Replay's back is recreated

extension ReplayMissingSegmentTests {
    @Test func removedDisplayFolderIsRecreatedForTheNextSegment() async throws {
        let root = URL.temporaryDirectory.appendingPathComponent("minibox.test.replay.\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let store = ReplayRingBufferStore(baseURL: root)
        let display = ReplayDisplay(id: "screen-1", displayID: 1, name: "Tela 1", width: 320, height: 180)
        let folder = try await store.prepare(display.id)
        let failures = FailureLog()
        let pipeline = ReplayDisplayPipeline(display: display, folder: folder, store: store, generation: 0,
            segmentDuration: 30, scheduleWallClockRotation: false, failed: { failures.record($0) })
        let base = Date().addingTimeInterval(-20)
        try FileManager.default.removeItem(at: root) // e.g. a cache cleaner emptied ~/Library/Caches

        try await Self.feed(pipeline, luma: 60, pts: .zero, now: base)
        try await Self.feed(pipeline, luma: 160, pts: CMTime(value: 1, timescale: 2), now: base.addingTimeInterval(0.5))
        try await pipeline.seal(now: base.addingTimeInterval(1))
        #expect(failures.all.isEmpty, "\(failures.all)")
        #expect(await store.segmentCount == 1)
        #expect(try FileManager.default.attributesOfItem(atPath: folder.path)[.posixPermissions] as? Int == 0o700)
    }
}

// MARK: - The Replay screen never shows a raw file-system message

extension ReplayMissingSegmentTests {
    @Test @MainActor func fileErrorsBecomePlainPortuguese() {
        let raw: [Error] = [
            CocoaError(.fileNoSuchFile, userInfo: [NSFilePathErrorKey: "/x/A.partial.mov"]),
            CocoaError(.fileReadNoSuchFile),
            NSError(domain: NSPOSIXErrorDomain, code: Int(ENOENT)),
            NSError(domain: AVFoundationErrorDomain, code: AVError.Code.unknown.rawValue),
        ]
        for error in raw {
            let message = ReplayCoordinator.message(for: error)
            #expect(message == ReplayError.writing.errorDescription)
            #expect(!message.contains(".mov") && !message.localizedCaseInsensitiveContains("não existe"))
        }
        #expect(ReplayCoordinator.message(for: ReplayError.permission) == ReplayError.permission.errorDescription)
    }
}
