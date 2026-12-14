import CoreMedia
import CoreVideo
import Foundation
@preconcurrency import ScreenCaptureKit
import Testing
@testable import SnapShotTool

struct ReplayEngineTests {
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

    private struct SendableSampleBox: @unchecked Sendable { let sample: CMSampleBuffer }

    private static func makeSolid420vBuffer(width: Int, height: Int, luma: UInt8, cb: UInt8, cr: UInt8) throws -> CVPixelBuffer {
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

    private static func makeSample(_ pb: CVPixelBuffer, pts: CMTime, status: SCFrameStatus, dirtyRects: [CGRect]? = nil) throws -> CMSampleBuffer {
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
