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
