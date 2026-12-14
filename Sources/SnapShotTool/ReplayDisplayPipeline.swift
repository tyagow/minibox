@preconcurrency import ScreenCaptureKit
import Foundation
import os

// Only the stop timestamp crosses queues. The stream queue owns the persistent encoder, writer and rotation.
final class ReplayDisplayPipeline: NSObject, SCStreamOutput, SCStreamDelegate, @unchecked Sendable {
    let queue: DispatchQueue
    let display: ReplayDisplay
    private let folder: URL
    private let store: ReplayRingBufferStore
    private let generation: Int
    private let failed: @Sendable (Error) -> Void
    private let telemetry: ReplayPipelineTelemetry?
    private let scheduleWallClockRotation: Bool
    private var encoder: ReplayHEVCEncoder?
    private var writer: ReplaySegmentWriter?
    private var nextSegmentID = 1
    private var frameDuration = CMTime(value: 1, timescale: 2)
    private var expectedFPS = 2
    private var pending: Task<Void, Error>?
    private let haltedAt = OSAllocatedUnfairLock<Date?>(initialState: nil)
    private var stopped: Bool { haltedAt.withLock { $0 != nil } }

    init(display: ReplayDisplay, folder: URL, store: ReplayRingBufferStore, generation: Int,
         telemetry: ReplayPipelineTelemetry? = nil, scheduleWallClockRotation: Bool = true,
         failed: @escaping @Sendable (Error) -> Void) {
        self.queue = DispatchQueue(label: "minibox.snapshot.replay.video.\(display.displayID)", qos: .utility)
        self.display = display
        self.folder = folder
        self.store = store
        self.generation = generation
        self.telemetry = telemetry
        self.scheduleWallClockRotation = scheduleWallClockRotation
        self.failed = failed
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
        guard !stopped, type == .screen, sample.isValid,
              let frames = CMSampleBufferGetSampleAttachmentsArray(sample, createIfNecessary: false) as? [[SCStreamFrameInfo: Any]],
              let status = frames.first?[.status] as? Int, status == SCFrameStatus.complete.rawValue,
              let image = sample.imageBuffer else {
            if let telemetry {
                telemetry.recordDroppedIdle(captureCpuNs: ReplayPipelineTelemetry.threadCpuNowNs() &- captureCpuStart)
            }
            return
        }
        do {
            if let writer, now.timeIntervalSince(writer.start) >= 15 { rotate(now: now) }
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
                let next = try ReplaySegmentWriter(id: segID, folder: folder, start: now)
                activeEncoder.attachWriter(next)
                writer = next
                activeWriter = next
                isFirstFrameInSegment = true
                if scheduleWallClockRotation {
                    queue.asyncAfter(deadline: .now() + 15) { [weak self, weak next] in
                        if let self, let next, self.writer === next { self.rotate() }
                    }
                }
            }
            let pts = sample.presentationTimeStamp
            activeWriter.markCoverage(pts: pts, now: now)
            try activeEncoder.encode(
                image,
                pts: pts,
                duration: frameDuration,
                forceKeyFrame: isFirstFrameInSegment,
                segmentID: activeWriter.id
            )
        } catch {
            halt()
            writer = nil
            encoder?.invalidate()
            encoder = nil
            failed(error)
        }
    }

    private func rotate(now: Date = Date()) {
        guard let current = writer else { return }
        writer = nil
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
                                        end: end, generation: generation, telemetry: telemetry)
            } catch {
                try? FileManager.default.removeItem(at: current.url)
                failed(error)
                throw error
            }
        }
    }

    func halt() {
        haltedAt.withLock { if $0 == nil { $0 = Date() } }
    }

    func seal(now: Date = Date(), releaseEncoder: Bool = false) async throws {
        let task = await withCheckedContinuation { continuation in
            queue.async { [self] in
                rotate(now: now)
                if releaseEncoder {
                    encoder?.invalidate()
                    encoder = nil
                }
                continuation.resume(returning: pending)
            }
        }
        try await task?.value
    }
}
