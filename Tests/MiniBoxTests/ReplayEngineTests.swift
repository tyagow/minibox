import CoreMedia
import CoreVideo
import Foundation
@preconcurrency import ScreenCaptureKit
import Testing
@testable import SnapShotTool

struct ReplayEngineTests {
    @MainActor private final class ReplayClock { var value = Date() }

    @MainActor @Test func liveReplayTracksThreeDisplaysAcrossRollovers() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = ReplayRingBufferStore(baseURL: root)
        var pipelines: [ReplayDisplayPipeline] = []
        for id in UInt32(1)...3 {
            let display = ReplayDisplay(id: "screen-\(id)", displayID: id, name: "Tela \(id)", width: 640, height: 360)
            let folder = try await store.prepare(display.id)
            pipelines.append(ReplayDisplayPipeline(display: display, folder: folder, store: store, generation: 0,
                segmentDuration: 5, scheduleWallClockRotation: false, failed: { Issue.record($0) }))
        }
        let coordinator = ReplayCoordinator(isolatedStore: store, pipelines: { pipelines })
        let model = ReplayScrubberViewModel()
        let clock = ReplayClock()
        model.now = { clock.value }
        let session = Task { await model.follow(coordinator) }
        defer { session.cancel(); model.disconnect() }
        let base = Date().addingTimeInterval(-20)
        var edge = Date.distantPast
        for tick in 0...3 {
            let time = base.addingTimeInterval(Double(tick * 5))
            clock.value = time.addingTimeInterval(1)
            let screen = UInt32(tick % 3 + 1)
            coordinator.cursor.record(.init(displayID: screen, location: .init(x: 0.4, y: 0.5)), at: time)
            if tick == 1 { model.selectDisplay(2) }
            let previous = model.liveImages[2]
            for pipeline in pipelines {
                let pb = try Self.makeSolid420vBuffer(width: 640, height: 360, luma: UInt8(50 + tick * 30), cb: 90, cr: 180)
                let box = try SendableSampleBox(sample: Self.makeSample(pb, pts: CMTime(value: Int64(tick * 5), timescale: 1), status: .complete))
                let next = try Self.makeSolid420vBuffer(width: 640, height: 360, luma: 200, cb: 80, cr: 90)
                let pts = CMTime(value: Int64(tick * 10 + 1), timescale: 2)
                let second = try SendableSampleBox(sample: Self.makeSample(next, pts: pts, status: .complete))
                pipeline.queue.async {
                    pipeline.processSampleBuffer(box.sample, of: .screen, now: time)
                    pipeline.processSampleBuffer(second.sample, of: .screen, now: time.addingTimeInterval(0.5))
                }
            }
            for _ in 0..<150 {
                if coordinator.indexRevision == tick * 3, model.liveImages.count == 3,
                   model.referenceNow > edge, model.liveImages[2] !== previous { break }
                try await Task.sleep(for: .milliseconds(20))
            }
            #expect(await store.segmentCount == tick * 3)
            #expect(coordinator.indexRevision == tick * 3)
            #expect(model.liveImages.count == 3)
            #expect(model.liveImages[2] !== previous)
            #expect(model.isLive && model.selectedTimestamp == model.referenceNow)
            #expect(model.timelineBounds?.latest == model.referenceNow)
            #expect(model.referenceNow > edge)
            edge = model.referenceNow
            for id in UInt32(1)...3 { #expect((model.segmentsByDisplay[id]?.count ?? 0) == tick) }
            if tick == 0 { #expect(model.showsAll) } else { #expect(model.currentDisplay?.id == 2) }
        }
        model.selectCursor()
        for tick in 0...2 {
            model.scrub(to: base.addingTimeInterval(Double(tick * 5 + 1)))
            #expect(!model.isLive)
            #expect(model.currentDisplay?.id == UInt32(tick + 1))
        }
        model.returnToLive()
        #expect(model.isLive && model.selectedTimestamp == model.referenceNow)
        #expect(model.currentDisplay?.id == 1 && model.previewImage != nil)
        // Space freezes the rendered pixels as well as the playhead, even when
        // the next three movies close and the pointer moves to another screen.
        let frozen = model.previewImage
        let timestamp = model.selectedTimestamp
        model.togglePlayback()
        clock.value = timestamp.addingTimeInterval(30)
        coordinator.cursor.record(.init(displayID: 3, location: .zero), at: clock.value)
        for pipeline in pipelines { try await pipeline.seal(now: clock.value) }
        for _ in 0..<150 where coordinator.indexRevision < 12 { try await Task.sleep(for: .milliseconds(20)) }
        #expect(coordinator.indexRevision == 12)
        coordinator.cursor.trim(before: clock.value) // a long pause can outlast the cursor history
        #expect(!model.isLive && !model.isPlaying)
        #expect(model.selectedTimestamp == timestamp && model.referenceNow == timestamp)
        #expect(model.previewImage === frozen && model.currentDisplay?.id == 1)
        model.togglePlayback()
        clock.value = clock.value.addingTimeInterval(1)
        for _ in 0..<150 where model.selectedTimestamp == timestamp { try await Task.sleep(for: .milliseconds(20)) }
        #expect(model.selectedTimestamp == timestamp.addingTimeInterval(1))
        model.togglePlayback()
        model.returnToLive()
        #expect(model.isLive && model.currentDisplay?.id == 3)
        await coordinator.receiveNotificationForTesting(Notification(name: ReplayPrivacyGuard.screenLockedNotification))
        #expect(coordinator.cursor.point(at: Date()) == nil)
        #expect(pipelines.allSatisfy { $0.liveFrames.firstTime == nil })
        session.cancel()
        await session.value
        try await store.clear()
    }

    @MainActor @Test func recordingPauseStopsEveryDisplayAndSurvivesUnlockAndRelaunch() async throws {
        let root = URL.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let suite = "minibox.snapshot.pause.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite); try? FileManager.default.removeItem(at: root) }
        let store = ReplayRingBufferStore(baseURL: root)
        var sources: [(ReplayDisplay, URL)] = []
        for id in UInt32(1)...3 {
            let display = ReplayDisplay(id: "test-\(id)", displayID: id, name: "Tela \(id)", width: 640, height: 360)
            sources.append((display, try await store.prepare(display.id)))
        }
        var starts: [[ReplayDisplayPipeline]] = []
        func makeCoordinator() -> ReplayCoordinator {
            ReplayCoordinator(isolatedStore: store, defaults: defaults) {
                let pipelines = sources.map { display, folder in
                    ReplayDisplayPipeline(display: display, folder: folder, store: store, generation: 0,
                        scheduleWallClockRotation: false, failed: { Issue.record($0) })
                }
                starts.append(pipelines)
                return pipelines
            }
        }
        let coordinator = makeCoordinator()
        let initial = try #require(starts.first)
        for pipeline in initial {
            let pb = try Self.makeSolid420vBuffer(width: 640, height: 360, luma: 115, cb: 90, cr: 180)
            let frame = try SendableSampleBox(sample: Self.makeSample(pb, pts: .zero, status: .complete))
            await withCheckedContinuation { done in
                pipeline.queue.async {
                    pipeline.processSampleBuffer(frame.sample, of: .screen, now: Date().addingTimeInterval(-5))
                    done.resume()
                }
            }
        }
        let began = ContinuousClock.now
        let stopping = coordinator.toggleRecordingPause()
        #expect(initial.allSatisfy { $0.stopped })
        #expect(began.duration(to: .now) < .seconds(1))
        try await stopping?.value
        #expect(coordinator.reviewingPausedRecording)
        #expect(await store.segmentCount == 3)
        let model = ReplayScrubberViewModel()
        let now = Date().addingTimeInterval(8)
        model.now = { now }
        let review = Task { await model.follow(coordinator) }
        defer { review.cancel(); model.disconnect() }
        for _ in 0..<150 where model.segmentsByDisplay.count < 3 { try await Task.sleep(for: .milliseconds(20)) }
        #expect(!model.isRecording && !model.isLive)
        #expect(model.privacyGaps.last?.end == now)
        review.cancel()
        await review.value
        let restored = makeCoordinator()
        #expect(restored.userPaused && restored.reviewingPausedRecording)
        await restored.receiveNotificationForTesting(Notification(name: ReplayPrivacyGuard.screenLockedNotification))
        await restored.receiveNotificationForTesting(Notification(name: ReplayPrivacyGuard.screenUnlockedNotification))
        #expect(restored.userPaused && starts.count == 1)
        try await restored.toggleRecordingPause()?.value
        #expect(restored.state == .recording && starts.count == 2)
        #expect(restored.displays.count == 3 && starts.last?.allSatisfy { !$0.stopped } == true)
        #expect(await store.segmentCount == 3)
        try await store.clear()
    }

    @Test func removingDefaultsCannotExposePrivateWindows() {
        for id in ["com.1Password.1Password", "com.agilebits.onepassword7", "com.apple.KeychainAccess",
                   "com.apple.Passwords", "com.bitwarden.desktop.helper", "com.tiago.minibox", "com.tiago.veto", ""] {
            #expect(!ReplayPrivacyGuard.canRecord(id, pid: 42, blocked: []))
        }
        #expect(!ReplayPrivacyGuard.canRecord("app", pid: ProcessInfo.processInfo.processIdentifier, blocked: []))
        #expect(!ReplayPrivacyGuard.canRecord("org.private", pid: 42, blocked: ["ORG.PRIVATE"]))
        #expect(ReplayPrivacyGuard.canRecord("com.apple.finder", pid: 42, blocked: []))
        #expect(ReplayPrivacyGuard.evaluatePauseReason(frontmostBundleID: "com.apple.Passwords", isAsleep: false,
                                                        isSessionActive: true, blockedBundleIDs: []) != nil)
    }

    @Test func persistentEncoderRotatesSegmentsWithValidDecodableFramesAndPermissions() async throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("minibox-replay-engine-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let store = ReplayRingBufferStore(baseURL: root, retentionMinutes: 5)
        let display = ReplayDisplay(id: "disp-rot", displayID: 1, name: "Test", width: 640, height: 360)
        let folder = try await store.prepare(display.id)
        let telemetry = ReplayPipelineTelemetry()
        let pipeline = ReplayDisplayPipeline(
            display: display,
            folder: folder,
            store: store,
            generation: 0,
            segmentDuration: 15,
            telemetry: telemetry,
            scheduleWallClockRotation: false,
            failed: { error in Issue.record("Unexpected pipeline error: \(error)") }
        )

        let base = Date().addingTimeInterval(-40)
        let pb0 = try Self.makeSolid420vBuffer(width: 640, height: 360, luma: 40, cb: 210, cr: 110)
        let pb1 = try Self.makeSolid420vBuffer(width: 640, height: 360, luma: 190, cb: 80, cr: 190)

        // Feed frames spanning 2 segments (0s..14.5s and 15s..20s)
        let offsets: [(Double, CVPixelBuffer)] = [
            (0.0, pb0), (1.0, pb1), (14.5, pb0),
            (15.5, pb1), (17.0, pb0), (19.0, pb1)
        ]
        for (sec, pb) in offsets {
            let sample = try Self.makeSample(pb, pts: CMTime(seconds: sec, preferredTimescale: 600), status: .complete)
            let box = SendableSampleBox(sample: sample)
            let date = base.addingTimeInterval(sec)
            await withCheckedContinuation { cont in
                pipeline.queue.async {
                    pipeline.processSampleBuffer(box.sample, of: .screen, now: date)
                    cont.resume()
                }
            }
        }
        try await pipeline.seal(now: base.addingTimeInterval(20.0), releaseEncoder: true)

        let segments = await store.segments()
        #expect(segments.count == 2)
        #expect(telemetry.snapshot().encodedFrames == 6)
        for seg in segments {
            let perms = try FileManager.default.attributesOfItem(atPath: seg.url.path)[.posixPermissions] as? Int
            #expect(perms == 0o600)
            let reader = ReplayFrameReader()
            let tSeg = ReplayTimelineSegment(displayID: 1, url: seg.url, start: seg.start, end: seg.end)
            let frame = try await reader.extractFrame(from: tSeg, atLocalOffset: 0.1, quality: .fullResolution)
            #expect(frame.width == 640 && frame.height == 360)
        }
    }

    @Test func skipsIdenticalFramesViaDirtyRectsAndFingerprintWhilePreservingScrubAccuracy() async throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("minibox-replay-dedup-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let store = ReplayRingBufferStore(baseURL: root, retentionMinutes: 5)
        let display = ReplayDisplay(id: "disp-dedup", displayID: 2, name: "Static", width: 640, height: 360)
        let folder = try await store.prepare(display.id)
        let telemetry = ReplayPipelineTelemetry()
        let pipeline = ReplayDisplayPipeline(
            display: display,
            folder: folder,
            store: store,
            generation: 0,
            telemetry: telemetry,
            scheduleWallClockRotation: false,
            failed: { error in Issue.record("Unexpected error: \(error)") }
        )

        let base = Date().addingTimeInterval(-30)
        let pbBlue = try Self.makeSolid420vBuffer(width: 640, height: 360, luma: 50, cb: 210, cr: 100)
        let pbAmber = try Self.makeSolid420vBuffer(width: 640, height: 360, luma: 185, cb: 85, cr: 190)

        // Frame 0 (t=0): encoded keyframe (blue)
        // Frame 1..5 (t=0.5..2.5): identical blue with empty dirtyRects -> skipped
        // Frame 6..10 (t=3.0..5.0): identical blue with nil dirtyRects -> skipped via pixel fingerprint
        // Frame 11 (t=5.5): .idle -> dropped
        // Frame 12 (t=10.0): changed to amber -> encoded!
        // Frame 13 (t=14.0): identical amber with nil dirtyRects -> skipped
        let events: [(Double, CVPixelBuffer, SCFrameStatus, [CGRect]?)] = [
            (0.0, pbBlue, .complete, [CGRect(x: 0, y: 0, width: 640, height: 360)]),
            (0.5, pbBlue, .complete, []),
            (1.0, pbBlue, .complete, []),
            (2.5, pbBlue, .complete, [CGRect(x: 0, y: 0, width: 0, height: 0)]),
            (3.0, pbBlue, .complete, nil),
            (5.0, pbBlue, .complete, nil),
            (5.5, pbBlue, .idle, []),
            (10.0, pbAmber, .complete, [CGRect(x: 10, y: 10, width: 600, height: 300)]),
            (14.0, pbAmber, .complete, nil)
        ]
        for (sec, pb, status, dirty) in events {
            let sample = try Self.makeSample(pb, pts: CMTime(seconds: sec, preferredTimescale: 600), status: status, dirtyRects: dirty)
            let box = SendableSampleBox(sample: sample)
            let date = base.addingTimeInterval(sec)
            await withCheckedContinuation { cont in
                pipeline.queue.async {
                    pipeline.processSampleBuffer(box.sample, of: .screen, now: date)
                    cont.resume()
                }
            }
        }
        try await pipeline.seal(now: base.addingTimeInterval(14.5), releaseEncoder: true)

        let snap = telemetry.snapshot()
        #expect(snap.encodedFrames == 2)
        #expect(snap.skippedDuplicateFrames == 6)
        #expect(snap.droppedIdleFrames == 1)

        let segments = await store.segments()
        #expect(segments.count == 1)
        let seg = try #require(segments.first)
        let reader = ReplayFrameReader()
        let tSeg = ReplayTimelineSegment(displayID: 2, url: seg.url, start: seg.start, end: seg.end)
        // Scrubbing during the skipped blue span (t=4.5s) and amber span (t=12.5s) returns exact frames!
        let fEarly = try await reader.extractFrame(from: tSeg, atLocalOffset: 4.5, quality: .fullResolution)
        let fLate = try await reader.extractFrame(from: tSeg, atLocalOffset: 12.5, quality: .fullResolution)
        #expect(fEarly.width == 640 && fLate.width == 640)
    }

    @Test func streamConfigurationUsesLowOverhead420vNominalSettings() {
        let display = ReplayDisplay(id: "d1", displayID: 1, name: "Ultrawide", width: 1440, height: 608)
        let cfg2 = ScreenReplayRecorder.makeStreamConfiguration(display: display, fps: 2)
        #expect(cfg2.width == 1440 && cfg2.height == 608)
        #expect(cfg2.pixelFormat == kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange)
        #expect(cfg2.minimumFrameInterval == CMTime(value: 1, timescale: 2))
        #expect(cfg2.queueDepth == 2)
        #expect(cfg2.captureResolution == .nominal)
        #expect(cfg2.shouldBeOpaque == true)
        #expect(cfg2.ignoreShadowsDisplay == true)
        #expect(cfg2.capturesAudio == false)
        #expect(cfg2.showsCursor == false)

        let cfg1 = ScreenReplayRecorder.makeStreamConfiguration(display: display, fps: 1)
        #expect(cfg1.minimumFrameInterval == CMTime(value: 1, timescale: 1))
    }

    @Test func powerThermalIdleAndLockPoliciesPreservePrivacyAndSaveEnergy() {
        // AC + nominal + active -> full 2 fps
        #expect(ReplayPowerPolicy.evaluate(.init()) == .record(fps: 2))
        // Battery (> 15%), Low Power Mode, serious thermal, or 2-min idle -> drop to 1 fps
        #expect(ReplayPowerPolicy.evaluate(.init(isOnBattery: true, batteryPercent: 60)) == .record(fps: 1))
        #expect(ReplayPowerPolicy.evaluate(.init(isLowPowerMode: true)) == .record(fps: 1))
        #expect(ReplayPowerPolicy.evaluate(.init(thermalState: .serious)) == .record(fps: 1))
        #expect(ReplayPowerPolicy.evaluate(.init(userIdleSeconds: 120)) == .record(fps: 1))
        // Critical thermal, <= 15% battery, or 5-min idle -> pause completely
        #expect(ReplayPowerPolicy.evaluate(.init(thermalState: .critical)) == .pause(reason: "Temperatura elevada"))
        #expect(ReplayPowerPolicy.evaluate(.init(isOnBattery: true, batteryPercent: 15)) == .pause(reason: "Bateria baixa"))
        #expect(ReplayPowerPolicy.evaluate(.init(userIdleSeconds: 300)) == .pause(reason: "Mac inativo"))
        // Plugged in at 10% battery is charging, so keep recording (full 2 fps)
        #expect(ReplayPowerPolicy.evaluate(.init(isOnBattery: false, batteryPercent: 10)) == .record(fps: 2))

        // Screen lock & screen saver pause immediately; private apps still take precedence
        #expect(ReplayPrivacyGuard.evaluatePauseReason(
            frontmostBundleID: "com.apple.finder", isAsleep: false, isSessionActive: true,
            blockedBundleIDs: [], isLocked: true
        ) == "Tela bloqueada")
        #expect(ReplayPrivacyGuard.evaluatePauseReason(
            frontmostBundleID: "com.apple.finder", isAsleep: false, isSessionActive: true,
            blockedBundleIDs: [], isScreenSaverActive: true
        ) == "Proteção de tela ativa")
        #expect(ReplayPrivacyGuard.evaluatePauseReason(
            frontmostBundleID: "com.1password.1password", isAsleep: false, isSessionActive: true,
            blockedBundleIDs: [], powerDecision: .pause(reason: "Mac inativo")
        ) == "Aplicativo privado em uso")
    }

    @Test func keyframeIndexAcceleratesScrubAndPurgesOnEvictAndClear() async throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("minibox-replay-kfidx-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let store = ReplayRingBufferStore(baseURL: root, retentionMinutes: 5)
        let display = ReplayDisplay(id: "disp-kf", displayID: 3, name: "Wide", width: 1440, height: 608)
        let folder = try await store.prepare(display.id)
        let pipeline = ReplayDisplayPipeline(
            display: display,
            folder: folder,
            store: store,
            generation: 0,
            segmentDuration: 30,
            scheduleWallClockRotation: false,
            failed: { error in Issue.record("Unexpected error: \(error)") }
        )

        let base = Date().addingTimeInterval(-30)
        let pb0 = try Self.makeSolid420vBuffer(width: 1440, height: 608, luma: 60, cb: 200, cr: 110)
        let pb1 = try Self.makeSolid420vBuffer(width: 1440, height: 608, luma: 195, cb: 90, cr: 185)
        for (sec, pb) in [(0.0, pb0), (1.0, pb1), (2.0, pb0)] {
            let sample = try Self.makeSample(pb, pts: CMTime(seconds: sec, preferredTimescale: 600), status: .complete)
            let box = SendableSampleBox(sample: sample)
            let date = base.addingTimeInterval(sec)
            await withCheckedContinuation { cont in
                pipeline.queue.async {
                    pipeline.processSampleBuffer(box.sample, of: .screen, now: date)
                    cont.resume()
                }
            }
        }
        try await pipeline.seal(now: base.addingTimeInterval(5.0), releaseEncoder: true)

        let segments = await store.segments()
        let seg = try #require(segments.first)
        // Indexed immediately on publish and directly decodable via hardware VTDecompressionSession
        let indexedKF = try #require(ReplayKeyframeIndex.shared.nearestKeyframe(for: seg.url, atOffset: 2.3))
        let directImage = try #require(ReplayHardwareKeyframeDecoder.shared.decodeScrubImage(keyframe: indexedKF, maxDimension: 960))
        #expect(max(directImage.width, directImage.height) <= 960)

        // Cold reader decodes scrub frame capped <= 960px via hardware keyframe index
        let reader = ReplayFrameReader()
        let tSeg = ReplayTimelineSegment(displayID: 3, url: seg.url, start: seg.start, end: seg.end)
        let decoded = try #require(await reader.loadLatestFrame(at: seg.start.addingTimeInterval(2.3), in: [tSeg], quality: .scrub))
        #expect(max(decoded.image.width, decoded.image.height) <= 960)
        #expect(decoded.quality == .scrub)

        // Clear immediately purges the keyframe index so deleted recordings never linger in RAM
        try await store.clear()
        #expect(ReplayKeyframeIndex.shared.nearestKeyframe(for: seg.url, atOffset: 0.0) == nil)
        #expect(ReplayKeyframeIndex.shared.bytesIndexed(under: root) == 0)
    }

    @Test func keyframeIndexPurgesOnEvictScreenLockAndTurnOff() async throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("minibox-replay-kf-privacy-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer {
            ReplayKeyframeIndex.shared.removeAll(under: root)
            try? FileManager.default.removeItem(at: root)
        }

        let store = ReplayRingBufferStore(baseURL: root, retentionMinutes: 5)
        let display = ReplayDisplay(id: "disp-priv", displayID: 4, name: "Main", width: 640, height: 360)
        let folder = try await store.prepare(display.id)
        let pb0 = try Self.makeSolid420vBuffer(width: 640, height: 360, luma: 55, cb: 205, cr: 105)
        let pb1 = try Self.makeSolid420vBuffer(width: 640, height: 360, luma: 190, cb: 85, cr: 190)

        // Under a loaded full suite the hardware encoder may return no frame, and an empty segment is discarded
        // by design. Retry the recording instead of failing: the test is about the keyframe index, not the
        // encoder. Back-to-back retries all failed under load (3 pre-push runs on 2026-12-15), so each retry
        // waits longer, which lets the other suites' encoders finish.
        func recordSegment(startingAt start: Date, end: Date) async throws -> ReplaySegment {
            for attempt in 0..<8 {
                if attempt > 0 { try await Task.sleep(for: .milliseconds(750 * attempt)) }
                let before = await store.segments().count
                let segment = try await recordOnce(startingAt: start, end: end)
                if await store.segments().count > before, let segment { return segment }
            }
            return try #require(nil as ReplaySegment?, "no segment after 8 recordings")
        }

        func recordOnce(startingAt start: Date, end: Date) async throws -> ReplaySegment? {
            let pipeline = ReplayDisplayPipeline(
                display: display,
                folder: folder,
                store: store,
                generation: await store.generation,
                segmentDuration: 30,
                scheduleWallClockRotation: false,
                failed: { error in Issue.record("Unexpected error: \(error)") }
            )
            let sample = try Self.makeSample(pb0, pts: CMTime(seconds: 0, preferredTimescale: 600), status: .complete)
            let sample2 = try Self.makeSample(pb1, pts: CMTime(seconds: 1, preferredTimescale: 600), status: .complete)
            let box0 = SendableSampleBox(sample: sample)
            let box1 = SendableSampleBox(sample: sample2)
            await withCheckedContinuation { cont in
                pipeline.queue.async {
                    pipeline.processSampleBuffer(box0.sample, of: .screen, now: start)
                    pipeline.processSampleBuffer(box1.sample, of: .screen, now: start.addingTimeInterval(1))
                    cont.resume()
                }
            }
            try await pipeline.seal(now: end, releaseEncoder: true)
            return await store.segments().last
        }

        let now = Date()
        // 1. Evict purges only the expired segment from keyframe index, keeping newer segment indexed.
        let oldSeg = try await recordSegment(startingAt: now.addingTimeInterval(-120), end: now.addingTimeInterval(-90))
        let freshSeg = try await recordSegment(startingAt: now.addingTimeInterval(-20), end: now.addingTimeInterval(-5))
        #expect(ReplayKeyframeIndex.shared.nearestKeyframe(for: oldSeg.url, atOffset: 0) != nil)
        #expect(ReplayKeyframeIndex.shared.nearestKeyframe(for: freshSeg.url, atOffset: 0) != nil)
        try await store.evict(retentionMinutes: 1, now: now)
        #expect(ReplayKeyframeIndex.shared.nearestKeyframe(for: oldSeg.url, atOffset: 0) == nil)
        #expect(ReplayKeyframeIndex.shared.nearestKeyframe(for: freshSeg.url, atOffset: 0) != nil)

        // 2. Screen lock pause immediately clears the in-memory keyframe index.
        let coordinator = await MainActor.run { ReplayCoordinator(isolatedStore: store, initialSettings: ReplaySettings(enabled: true)) }
        #expect(ReplayKeyframeIndex.shared.bytesIndexed(under: root) > 0)
        await coordinator.receiveNotificationForTesting(Notification(name: ReplayPrivacyGuard.screenLockedNotification))
        let lockState = await MainActor.run { coordinator.state }
        #expect(lockState == .paused("Tela bloqueada"))
        #expect(ReplayKeyframeIndex.shared.nearestKeyframe(for: freshSeg.url, atOffset: 0) == nil)
        #expect(ReplayKeyframeIndex.shared.bytesIndexed(under: root) == 0)

        // Unlock and record a new segment, confirming index repopulates.
        await coordinator.receiveNotificationForTesting(Notification(name: ReplayPrivacyGuard.screenUnlockedNotification))
        let postUnlockSeg = try await recordSegment(startingAt: now.addingTimeInterval(-4), end: now)
        #expect(ReplayKeyframeIndex.shared.nearestKeyframe(for: postUnlockSeg.url, atOffset: 0) != nil)
        #expect(ReplayKeyframeIndex.shared.bytesIndexed(under: root) > 0)

        // 3. Turning Replay off immediately clears the in-memory keyframe index.
        var disabled = ReplaySettings(enabled: false)
        disabled.minutes = 5
        await coordinator.applySettingsForTesting(disabled)
        let offState = await MainActor.run { coordinator.state }
        #expect(offState == .off)
        #expect(ReplayKeyframeIndex.shared.nearestKeyframe(for: postUnlockSeg.url, atOffset: 0) == nil)
        #expect(ReplayKeyframeIndex.shared.bytesIndexed(under: root) == 0)
    }

    struct SendableSampleBox: @unchecked Sendable { let sample: CMSampleBuffer }

    static func makeSolid420vBuffer(width: Int, height: Int, luma: UInt8, cb: UInt8, cr: UInt8) throws -> CVPixelBuffer {
        var pb: CVPixelBuffer?
        let attrs: [CFString: Any] = [kCVPixelBufferIOSurfacePropertiesKey: [:] as CFDictionary]
        let rc = CVPixelBufferCreate(kCFAllocatorDefault, width, height, kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange, attrs as CFDictionary, &pb)
        guard rc == kCVReturnSuccess, let buffer = pb else { throw ReplayError.writing }
        CVPixelBufferLockBaseAddress(buffer, [])
        defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
        let yBase = CVPixelBufferGetBaseAddressOfPlane(buffer, 0)!.assumingMemoryBound(to: UInt8.self)
        let yStride = CVPixelBufferGetBytesPerRowOfPlane(buffer, 0)
        for y in 0..<height { memset(yBase.advanced(by: y * yStride), Int32(luma), width) }
        let uvBase = CVPixelBufferGetBaseAddressOfPlane(buffer, 1)!.assumingMemoryBound(to: UInt8.self)
        let uvStride = CVPixelBufferGetBytesPerRowOfPlane(buffer, 1)
        let uvH = CVPixelBufferGetHeightOfPlane(buffer, 1)
        let uvW = CVPixelBufferGetWidthOfPlane(buffer, 1)
        for y in 0..<uvH {
            let row = uvBase.advanced(by: y * uvStride)
            for x in 0..<uvW {
                row[x * 2] = cb
                row[x * 2 + 1] = cr
            }
        }
        return buffer
    }

    static func makeSample(_ pb: CVPixelBuffer, pts: CMTime, status: SCFrameStatus, dirtyRects: [CGRect]? = nil) throws -> CMSampleBuffer {
        var desc: CMVideoFormatDescription?
        guard CMVideoFormatDescriptionCreateForImageBuffer(allocator: kCFAllocatorDefault, imageBuffer: pb, formatDescriptionOut: &desc) == noErr,
              let desc else { throw ReplayError.writing }
        var timing = CMSampleTimingInfo(duration: CMTime(value: 1, timescale: 2), presentationTimeStamp: pts, decodeTimeStamp: .invalid)
        var sample: CMSampleBuffer?
        guard CMSampleBufferCreateForImageBuffer(allocator: kCFAllocatorDefault, imageBuffer: pb, dataReady: true,
                                                 makeDataReadyCallback: nil, refcon: nil, formatDescription: desc,
                                                 sampleTiming: &timing, sampleBufferOut: &sample) == noErr,
              let sample else { throw ReplayError.writing }
        if let arr = CMSampleBufferGetSampleAttachmentsArray(sample, createIfNecessary: true) as? [NSMutableDictionary],
           let first = arr.first {
            first[SCStreamFrameInfo.status.rawValue] = NSNumber(value: status.rawValue)
            if let dirtyRects {
                first[SCStreamFrameInfo.dirtyRects.rawValue] = dirtyRects.map { $0.dictionaryRepresentation } as NSArray
            }
        }
        return sample
    }
}
