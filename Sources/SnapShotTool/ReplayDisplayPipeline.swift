import CoreGraphics
@preconcurrency import ScreenCaptureKit
import Foundation
import os
import zlib

/// Zero-allocation CoreFoundation sample attachment parser and IOSurface pixel fingerprinter.
enum ReplayFrameFilter {
    enum Inspection {
        case drop       // Non-complete status (.idle, .blank, .suspended, etc.) or invalid sample
        case unchanged  // Complete status but ScreenCaptureKit explicitly reported zero dirty area
        case changed    // Complete status with dirty area or no dirty-rect metadata
    }

    private nonisolated(unsafe) static let statusKeyCF: CFString = SCStreamFrameInfo.status.rawValue as CFString
    private nonisolated(unsafe) static let dirtyRectsKeyCF: CFString = SCStreamFrameInfo.dirtyRects.rawValue as CFString

    static func inspect(_ sample: CMSampleBuffer) -> Inspection {
        guard sample.isValid,
              let attachments = CMSampleBufferGetSampleAttachmentsArray(sample, createIfNecessary: false),
              CFArrayGetCount(attachments) > 0,
              let rawDict = CFArrayGetValueAtIndex(attachments, 0) else {
            return .drop
        }
        let dict = Unmanaged<CFDictionary>.fromOpaque(rawDict).takeUnretainedValue()
        guard let rawStatus = CFDictionaryGetValue(dict, Unmanaged.passUnretained(statusKeyCF).toOpaque()) else {
            return .drop
        }
        let statusNum = Unmanaged<CFNumber>.fromOpaque(rawStatus).takeUnretainedValue()
        var statusRaw: Int = -1
        guard CFNumberGetValue(statusNum, .nsIntegerType, &statusRaw),
              statusRaw == SCFrameStatus.complete.rawValue else {
            return .drop
        }

        if let rawDirty = CFDictionaryGetValue(dict, Unmanaged.passUnretained(dirtyRectsKeyCF).toOpaque()) {
            let dirtyArray = Unmanaged<CFArray>.fromOpaque(rawDirty).takeUnretainedValue()
            let count = CFArrayGetCount(dirtyArray)
            if count == 0 {
                return .unchanged
            }
            var hasDirtyArea = false
            for i in 0..<count {
                guard let elem = CFArrayGetValueAtIndex(dirtyArray, i) else { continue }
                let obj = Unmanaged<AnyObject>.fromOpaque(elem).takeUnretainedValue()
                if CFGetTypeID(obj) == CFDictionaryGetTypeID() {
                    let rectDict = Unmanaged<CFDictionary>.fromOpaque(elem).takeUnretainedValue()
                    if let rect = CGRect(dictionaryRepresentation: rectDict), rect.width > 0 && rect.height > 0 {
                        hasDirtyArea = true
                        break
                    }
                } else if let val = obj as? NSValue {
                    let rect = val.rectValue
                    if rect.width > 0 && rect.height > 0 {
                        hasDirtyArea = true
                        break
                    }
                } else {
                    hasDirtyArea = true
                    break
                }
            }
            if !hasDirtyArea {
                return .unchanged
            }
        }
        return .changed
    }

    /// Computes a fast, zero-allocation 64-bit content fingerprint directly from a read-only locked
    /// IOSurface-backed 420v/420f or BGRA `CVPixelBuffer` using hardware-accelerated `zlib.crc32`.
    static func pixelFingerprint(_ buffer: CVPixelBuffer) -> UInt64 {
        guard CVPixelBufferLockBaseAddress(buffer, .readOnly) == kCVReturnSuccess else { return 0 }
        defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }

        let planeCount = CVPixelBufferGetPlaneCount(buffer)
        var crcY: uLong = crc32(0, nil, 0)
        var crcUV: uLong = crc32(0, nil, 0)

        if planeCount >= 1, let base = CVPixelBufferGetBaseAddressOfPlane(buffer, 0) {
            let width = CVPixelBufferGetWidthOfPlane(buffer, 0)
            let height = CVPixelBufferGetHeightOfPlane(buffer, 0)
            let stride = CVPixelBufferGetBytesPerRowOfPlane(buffer, 0)
            let len = uInt(width)
            let rowStep = max(1, height / 48)
            let ptr = base.assumingMemoryBound(to: Bytef.self)

            var y = 0
            while y < height {
                crcY = crc32(crcY, ptr.advanced(by: y * stride), len)
                y += rowStep
            }
            if height > 1 {
                crcY = crc32(crcY, ptr.advanced(by: (height - 1) * stride), len)
            }

            if planeCount >= 2, let uvBase = CVPixelBufferGetBaseAddressOfPlane(buffer, 1) {
                let uvHeight = CVPixelBufferGetHeightOfPlane(buffer, 1)
                let uvStride = CVPixelBufferGetBytesPerRowOfPlane(buffer, 1)
                let uvLen = uInt(CVPixelBufferGetWidthOfPlane(buffer, 1) * 2)
                let uvRowStep = max(1, uvHeight / 12)
                let uvPtr = uvBase.assumingMemoryBound(to: Bytef.self)

                var uvy = 0
                while uvy < uvHeight {
                    crcUV = crc32(crcUV, uvPtr.advanced(by: uvy * uvStride), uvLen)
                    uvy += uvRowStep
                }
            }
        } else if let base = CVPixelBufferGetBaseAddress(buffer) {
            let width = CVPixelBufferGetWidth(buffer)
            let height = CVPixelBufferGetHeight(buffer)
            let stride = CVPixelBufferGetBytesPerRow(buffer)
            let len = uInt(width * 4)
            let rowStep = max(1, height / 48)
            let ptr = base.assumingMemoryBound(to: Bytef.self)

            var y = 0
            while y < height {
                crcY = crc32(crcY, ptr.advanced(by: y * stride), len)
                y += rowStep
            }
        }

        let combined = (UInt64(crcY) &<< 32) | UInt64(crcUV & 0xFFFF_FFFF)
        return combined == 0 ? 1 : combined
    }
}

// Only the stop timestamp crosses queues. The stream queue owns the persistent encoder, writer and rotation.
final class ReplayDisplayPipeline: NSObject, SCStreamOutput, SCStreamDelegate, @unchecked Sendable {
    static let defaultSegmentDuration: TimeInterval = 30

    static func segmentDuration(forRetentionMinutes minutes: Int) -> TimeInterval {
        minutes <= 1 ? 15 : defaultSegmentDuration
    }

    let queue: DispatchQueue
    let display: ReplayDisplay
    let liveFrames = ReplayLiveFrames()
    let segmentDuration: TimeInterval
    private let folder: URL
    private let store: ReplayRingBufferStore
    private let generation: Int
    private let failed: @Sendable (Error) -> Void
    private let telemetry: ReplayPipelineTelemetry?
    private let scheduleWallClockRotation: Bool
    private var rotationTimer: DispatchSourceTimer?
    private var encoder: ReplayHEVCEncoder?
    private var writer: ReplaySegmentWriter?
    private var submittedFramesInSegment = 0
    private var lastEncodedFingerprint: UInt64 = 0
    private var nextSegmentID = 1
    private var frameDuration = CMTime(value: 1, timescale: 2)
    private var expectedFPS = 2
    private var pending: Task<Void, Error>?
    private let haltedAt = OSAllocatedUnfairLock<Date?>(initialState: nil)
    var stopped: Bool { haltedAt.withLock { $0 != nil } }

    init(display: ReplayDisplay, folder: URL, store: ReplayRingBufferStore, generation: Int,
         segmentDuration: TimeInterval = ReplayDisplayPipeline.defaultSegmentDuration,
         telemetry: ReplayPipelineTelemetry? = nil, scheduleWallClockRotation: Bool = true,
         failed: @escaping @Sendable (Error) -> Void) {
        self.queue = DispatchQueue(label: "minibox.snapshot.replay.video.\(display.displayID)", qos: .utility)
        self.display = display
        self.segmentDuration = max(5, segmentDuration)
        self.folder = folder
        self.store = store
        self.generation = generation
        self.telemetry = telemetry
        self.scheduleWallClockRotation = scheduleWallClockRotation
        self.failed = failed
    }

    deinit {
        rotationTimer?.cancel()
    }

    func updateTargetFrameRate(_ fps: Int) {
        let clamped = max(1, fps)
        queue.async { [self] in
            expectedFPS = clamped
            frameDuration = CMTime(value: 1, timescale: CMTimeScale(clamped))
            encoder?.updateExpectedFrameRate(clamped)
        }
    }

    func stream(_ stream: SCStream, didStopWithError error: Error) {
        queue.async { [self] in if !stopped { failed(error) } }
    }

    func stream(_ stream: SCStream, didOutputSampleBuffer sample: CMSampleBuffer, of type: SCStreamOutputType) {
        processSampleBuffer(sample, of: type)
    }

    func processSampleBuffer(_ sample: CMSampleBuffer, of type: SCStreamOutputType, now: Date = Date()) {
        let captureCpuStart = telemetry != nil ? ReplayPipelineTelemetry.threadCpuNowNs() : 0
        telemetry?.recordFrameReceived()
        guard !stopped, type == .screen else {
            if let telemetry {
                telemetry.recordDroppedIdle(captureCpuNs: ReplayPipelineTelemetry.threadCpuNowNs() &- captureCpuStart)
            }
            return
        }

        let inspection = ReplayFrameFilter.inspect(sample)
        guard inspection != .drop, let image = sample.imageBuffer else {
            if let telemetry {
                telemetry.recordDroppedIdle(captureCpuNs: ReplayPipelineTelemetry.threadCpuNowNs() &- captureCpuStart)
            }
            return
        }

        do {
            if let writer, now.timeIntervalSince(writer.start) >= segmentDuration { rotate(now: now) }

            let pts = sample.presentationTimeStamp
            // Fast path 1: ScreenCaptureKit explicitly reported zero dirty rects and current segment already has a keyframe.
            if inspection == .unchanged, let activeWriter = writer, submittedFramesInSegment > 0 {
                activeWriter.markCoverage(pts: pts, now: now)
                if let telemetry {
                    telemetry.recordSkippedDuplicate(captureCpuNs: ReplayPipelineTelemetry.threadCpuNowNs() &- captureCpuStart)
                }
                return
            }

            // Fast path 2: Zero-copy pixel fingerprint detects identical frames even without dirtyRects metadata.
            let fingerprint = ReplayFrameFilter.pixelFingerprint(image)
            if fingerprint != 0, fingerprint == lastEncodedFingerprint,
               let activeWriter = writer, submittedFramesInSegment > 0 {
                activeWriter.markCoverage(pts: pts, now: now)
                if let telemetry {
                    telemetry.recordSkippedDuplicate(captureCpuNs: ReplayPipelineTelemetry.threadCpuNowNs() &- captureCpuStart)
                }
                return
            }

            if let telemetry {
                telemetry.recordCaptureHandling(cpuNs: ReplayPipelineTelemetry.threadCpuNowNs() &- captureCpuStart)
            }

            let activeEncoder: ReplayHEVCEncoder
            if let existing = encoder {
                activeEncoder = existing
            } else {
                let created = try ReplayHEVCEncoder(display: display, expectedFPS: expectedFPS, telemetry: telemetry)
                encoder = created
                activeEncoder = created
            }

            let isFirstFrameInSegment: Bool
            let activeWriter: ReplaySegmentWriter
            if let existing = writer {
                activeWriter = existing
                isFirstFrameInSegment = false
            } else {
                let segID = nextSegmentID
                nextSegmentID &+= 1
                if nextSegmentID == 0 { nextSegmentID = 1 }
                let next = try ReplaySegmentWriter(id: segID, folder: folder, start: now, liveFrames: liveFrames)
                activeEncoder.attachWriter(next)
                writer = next
                activeWriter = next
                submittedFramesInSegment = 0
                isFirstFrameInSegment = true
                if scheduleWallClockRotation {
                    armRotationTimer(for: next)
                }
            }

            activeWriter.markCoverage(pts: pts, now: now)
            try activeEncoder.encode(
                image,
                pts: pts,
                duration: frameDuration,
                forceKeyFrame: isFirstFrameInSegment,
                segmentID: activeWriter.id
            )
            submittedFramesInSegment += 1
            if fingerprint != 0 {
                lastEncodedFingerprint = fingerprint
            }
        } catch {
            halt()
            writer = nil
            submittedFramesInSegment = 0
            encoder?.invalidate()
            encoder = nil
            failed(error)
        }
    }

    private func armRotationTimer(for expectedWriter: ReplaySegmentWriter) {
        let timer: DispatchSourceTimer
        if let existing = rotationTimer {
            timer = existing
        } else {
            let created = DispatchSource.makeTimerSource(queue: queue)
            rotationTimer = created
            created.resume()
            timer = created
        }
        timer.setEventHandler { [weak self, weak expectedWriter] in
            if let self, let expectedWriter, self.writer === expectedWriter {
                self.rotate()
            }
        }
        // Coalesce across displays with 2s leeway to minimize idle timer wakeups.
        timer.schedule(deadline: .now() + segmentDuration, leeway: .seconds(2))
    }

    private func rotate(now: Date = Date()) {
        guard let current = writer else { return }
        writer = nil
        submittedFramesInSegment = 0
        rotationTimer?.setEventHandler {}
        telemetry?.recordRotation()
        do {
            try encoder?.flushAndDetachWriter()
        } catch {
            halt()
            encoder?.invalidate()
            encoder = nil
            try? FileManager.default.removeItem(at: current.url)
            failed(error)
            return
        }
        guard current.hasFrames else {
            try? FileManager.default.removeItem(at: current.url)
            return
        }
        let end = max(current.start, haltedAt.withLock { $0 } ?? now)
        pending = Task { [pending, store, display, generation, failed, telemetry] in
            do {
                try await pending?.value
                try await current.finish(end: end, telemetry: telemetry)
                try await store.publish(tempURL: current.url, displayID: display.id, start: current.start,
                                        end: end, generation: generation, keyframes: current.keyframes,
                                        telemetry: telemetry)
            } catch {
                // A movie that left the disk while closing costs one segment, not the whole Replay.
                let vanished = !FileManager.default.fileExists(atPath: current.url.path)
                try? FileManager.default.removeItem(at: current.url)
                if vanished { return }
                failed(error)
                throw error
            }
        }
    }

    func halt() {
        liveFrames.halt()
        haltedAt.withLock { if $0 == nil { $0 = Date() } }
    }

    func seal(now: Date = Date(), releaseEncoder: Bool = false) async throws {
        let task = await withCheckedContinuation { continuation in
            queue.async { [self] in
                rotate(now: now)
                if releaseEncoder {
                    rotationTimer?.cancel()
                    rotationTimer = nil
                    encoder?.invalidate()
                    encoder = nil
                }
                continuation.resume(returning: pending)
            }
        }
        try await task?.value
    }
}
