@preconcurrency import ScreenCaptureKit
import Foundation
import os

// Only the stop timestamp crosses queues. The stream queue owns the writer and rotation.
final class ReplayDisplayPipeline: NSObject, SCStreamOutput, SCStreamDelegate, @unchecked Sendable {
    let queue = DispatchQueue(label: "minibox.snapshot.replay.video", qos: .utility)
    let display: ReplayDisplay
    private let folder: URL
    private let store: ReplayRingBufferStore
    private let generation: Int
    private let failed: @Sendable (Error) -> Void
    private let telemetry: ReplayPipelineTelemetry?
    private let scheduleWallClockRotation: Bool
    private var writer: ReplaySegmentWriter?
    private var pending: Task<Void, Error>?
    private let haltedAt = OSAllocatedUnfairLock<Date?>(initialState: nil)
    private var stopped: Bool { haltedAt.withLock { $0 != nil } }

    init(display: ReplayDisplay, folder: URL, store: ReplayRingBufferStore, generation: Int,
         telemetry: ReplayPipelineTelemetry? = nil, scheduleWallClockRotation: Bool = true,
         failed: @escaping @Sendable (Error) -> Void) {
        self.display = display
        self.folder = folder
        self.store = store
        self.generation = generation
        self.telemetry = telemetry
        self.scheduleWallClockRotation = scheduleWallClockRotation
        self.failed = failed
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
            if writer == nil {
                let initCpuStart = telemetry != nil ? ReplayPipelineTelemetry.threadCpuNowNs() : 0
                let next = try ReplaySegmentWriter(folder: folder, display: display, start: now)
                if let telemetry {
                    telemetry.recordEncoderSetup(cpuNs: ReplayPipelineTelemetry.threadCpuNowNs() &- initCpuStart)
                }
                writer = next
                if scheduleWallClockRotation {
                    queue.asyncAfter(deadline: .now() + 15) { [weak self, weak next] in
                        if let self, let next, self.writer === next { self.rotate() }
                    }
                }
            }
            try writer?.append(image, pts: sample.presentationTimeStamp, telemetry: telemetry)
        } catch {
            halt()
            writer = nil
            failed(error)
        }
    }

    private func rotate(now: Date = Date()) {
        guard let current = writer else { return }
        writer = nil
        telemetry?.recordRotation()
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

    func seal(now: Date = Date()) async throws {
        let task = await withCheckedContinuation { continuation in
            queue.async { [self] in
                rotate(now: now)
                continuation.resume(returning: pending)
            }
        }
        try await task?.value
    }
}
