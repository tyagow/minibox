@preconcurrency import AVFoundation
import CoreMedia
import Darwin
import VideoToolbox
import os

enum ReplayError: LocalizedError {
    case encoder, writing, displays, permission

    var errorDescription: String? {
        switch self {
        case .encoder: "O codificador HEVC de hardware não está disponível."
        case .writing: "Não foi possível salvar a gravação."
        case .displays: "Nenhuma tela disponível."
        case .permission: "Permita a gravação da tela nos Ajustes do Sistema."
        }
    }
}

/// Lightweight per-segment `.mov` writer that receives already-compressed HEVC
/// sample buffers from a long-lived `ReplayHEVCEncoder`. Rotating segments never
/// tears down or reallocates the hardware `VTCompressionSession`.
final class ReplaySegmentWriter: @unchecked Sendable {
    let id: Int
    let start: Date
    let url: URL
    private let liveFrames: ReplayLiveFrames
    private let writer: AVAssetWriter
    private let input: AVAssetWriterInput
    private var firstPTS: CMTime?
    private var lastPTS = CMTime.zero
    private var lastFrameDate: Date
    private var frameCount = 0
    private var writeFailed: Error?
    private(set) var keyframes: [ReplayIndexedKeyframe] = []

    var hasFrames: Bool { frameCount > 0 }
    var effectiveEnd: Date { lastFrameDate }

    init(id: Int = 0, folder: URL, start: Date = Date(), liveFrames: ReplayLiveFrames) throws {
        self.liveFrames = liveFrames
        self.id = id
        self.start = start
        self.lastFrameDate = start
        self.url = folder.appendingPathComponent("\(UUID()).partial.mov")
        try Self.ensureFolder(folder)
        let assetWriter = try AVAssetWriter(outputURL: url, fileType: .mov)
        assetWriter.shouldOptimizeForNetworkUse = false
        assetWriter.movieFragmentInterval = .invalid
        let videoInput = AVAssetWriterInput(mediaType: .video, outputSettings: nil)
        videoInput.expectsMediaDataInRealTime = true
        guard assetWriter.canAdd(videoInput) else { throw ReplayError.writing }
        assetWriter.add(videoInput)
        self.writer = assetWriter
        self.input = videoInput
    }

    /// The cache can be emptied behind Replay's back (a cleaner app, another process). One `mkdir`
    /// per 30 s segment recreates the private folder instead of failing every later segment.
    private static func ensureFolder(_ folder: URL) throws {
        let rc = folder.withUnsafeFileSystemRepresentation { ptr -> Int32 in
            guard let ptr else { return -1 }
            return Darwin.mkdir(ptr, 0o700)
        }
        if rc == 0 || errno == EEXIST { return }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
    }

    deinit {
        if writer.status == .writing { writer.cancelWriting() }
        if writer.status != .completed { try? FileManager.default.removeItem(at: url) }
    }

    func markCoverage(pts: CMTime, now: Date) {
        if pts.isValid && pts > lastPTS {
            lastPTS = pts
        }
        if now > lastFrameDate {
            lastFrameDate = now
        }
    }

    /// Appends an encoded HEVC sample buffer delivered by VideoToolbox's serial output callback.
    func appendEncoded(_ sample: CMSampleBuffer, telemetry: ReplayPipelineTelemetry? = nil) throws {
        if let writeFailed { throw writeFailed }
        let writeCpuStart = telemetry != nil ? ReplayPipelineTelemetry.threadCpuNowNs() : 0
        let pts = sample.presentationTimeStamp
        if firstPTS == nil {
            guard writer.startWriting() else {
                let err = writer.error ?? ReplayError.writing
                writeFailed = err
                throw err
            }
            let chmodOK = url.withUnsafeFileSystemRepresentation { ptr -> Bool in
                guard let ptr else { return false }
                return Darwin.chmod(ptr, 0o600) == 0
            }
            if !chmodOK {
                try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
            }
            writer.startSession(atSourceTime: pts)
            firstPTS = pts
        }
        guard input.isReadyForMoreMediaData, input.append(sample) else {
            let err = writer.error ?? ReplayError.writing
            writeFailed = err
            throw err
        }
        if let firstPTS {
            let rawOffset = (pts - firstPTS).seconds
            let offset = rawOffset.isFinite ? max(0, rawOffset) : 0
            let sync = Self.isSyncSample(sample)
            liveFrames.append(sample, time: start.addingTimeInterval(offset), sync: sync)
            // Keep keyframe index compact: always index t=0 and keyframes spaced >= 3s apart.
            if sync, keyframes.isEmpty || (offset - keyframes[keyframes.count - 1].offsetSeconds) >= 3.0 {
                let sampleBytes = CMSampleBufferGetTotalSampleSize(sample)
                keyframes.append(ReplayIndexedKeyframe(
                    offsetSeconds: offset,
                    sample: sample,
                    byteSize: sampleBytes
                ))
            }
        }
        if pts > lastPTS { lastPTS = pts }
        frameCount += 1
        if let telemetry {
            telemetry.recordWrite(cpuNs: ReplayPipelineTelemetry.threadCpuNowNs() &- writeCpuStart)
        }
    }

    private nonisolated(unsafe) static let notSyncKeyCF: CFString = kCMSampleAttachmentKey_NotSync

    private static func isSyncSample(_ sample: CMSampleBuffer) -> Bool {
        guard let attachments = CMSampleBufferGetSampleAttachmentsArray(sample, createIfNecessary: false),
              CFArrayGetCount(attachments) > 0,
              let rawDict = CFArrayGetValueAtIndex(attachments, 0) else {
            return true
        }
        let dict = Unmanaged<CFDictionary>.fromOpaque(rawDict).takeUnretainedValue()
        guard let rawNotSync = CFDictionaryGetValue(dict, Unmanaged.passUnretained(notSyncKeyCF).toOpaque()) else {
            return true
        }
        let cfBool = Unmanaged<CFBoolean>.fromOpaque(rawNotSync).takeUnretainedValue()
        return !CFBooleanGetValue(cfBool)
    }

    func finish(end: Date, telemetry: ReplayPipelineTelemetry? = nil) async throws {
        if let writeFailed { throw writeFailed }
        guard let firstPTS else { throw ReplayError.writing }
        let writeCpuStart = telemetry != nil ? ReplayPipelineTelemetry.threadCpuNowNs() : 0
        let elapsed = CMTime(seconds: max(0, end.timeIntervalSince(start)), preferredTimescale: 600)
        writer.endSession(atSourceTime: max(firstPTS + elapsed, lastPTS + CMTime(value: 1, timescale: 600)))
        input.markAsFinished()
        if let telemetry {
            telemetry.recordWrite(cpuNs: ReplayPipelineTelemetry.threadCpuNowNs() &- writeCpuStart)
        }
        await writer.finishWriting()
        guard writer.status == .completed else { throw writer.error ?? ReplayError.writing }
    }
}

/// Persistent hardware HEVC `VTCompressionSession` owned per display pipeline.
/// Uses a zero-allocation C output callback (`VTCompressionOutputCallback`), pre-built
/// keyframe options dictionary, low-power background hardware encoding, and hard data-rate
/// limits so segment rotation incurs zero encoder creation/teardown overhead.
final class ReplayHEVCEncoder: @unchecked Sendable {
    static let defaultQuality: Float = 0.28      // Constant quality (VFR-safe; avoids ABR inflation on sparse frames)
    static let defaultMaxBytesPerSecond = 25_000 // ~200 kbps ceiling on heavy motion
    static let defaultKeyFrameInterval = 8       // Cap decode chain at <= 8 encoded frames for fast scrub
    static let defaultKeyFrameDuration = 30.0    // Don't force redundant IDRs across VFR static gaps within a segment

    private static let forceKeyFrameOptions: CFDictionary = [
        kVTEncodeFrameOptionKey_ForceKeyFrame: kCFBooleanTrue!
    ] as CFDictionary

    private struct CallbackState {
        var activeWriter: ReplaySegmentWriter?
        var activeSegmentID: Int = 0
        var lastError: Error?
        // Fixed 64-slot circular queue of submit timestamps for zero-alloc latency telemetry.
        var submitTimes = [UInt64](repeating: 0, count: 64)
        var submitHead: Int = 0
        var submitTail: Int = 0

        mutating func pushSubmitTime(_ ns: UInt64) {
            submitTimes[submitTail & 63] = ns
            submitTail &+= 1
        }

        mutating func popSubmitTime() -> UInt64 {
            guard submitHead != submitTail else { return 0 }
            let value = submitTimes[submitHead & 63]
            submitHead &+= 1
            return value
        }
    }

    private var session: VTCompressionSession?
    private let state = OSAllocatedUnfairLock(initialState: CallbackState())
    private let telemetry: ReplayPipelineTelemetry?
    private var currentExpectedFPS: Int

    init(display: ReplayDisplay, expectedFPS: Int = 2, telemetry: ReplayPipelineTelemetry? = nil) throws {
        self.telemetry = telemetry
        self.currentExpectedFPS = max(1, expectedFPS)

        let initCpuStart = telemetry != nil ? ReplayPipelineTelemetry.threadCpuNowNs() : 0
        var created: VTCompressionSession?
        let spec: [CFString: Any] = [
            kVTVideoEncoderSpecification_RequireHardwareAcceleratedVideoEncoder: kCFBooleanTrue!
        ]
        let refcon = Unmanaged.passUnretained(self).toOpaque()
        let status = VTCompressionSessionCreate(
            allocator: kCFAllocatorDefault,
            width: Int32(display.width),
            height: Int32(display.height),
            codecType: kCMVideoCodecType_HEVC,
            encoderSpecification: spec as CFDictionary,
            imageBufferAttributes: nil,
            compressedDataAllocator: kCFAllocatorDefault,
            outputCallback: Self.compressionOutputCallback,
            refcon: refcon,
            compressionSessionOut: &created
        )
        guard status == noErr, let created else { throw ReplayError.encoder }

        let properties: [CFString: Any] = [
            kVTCompressionPropertyKey_RealTime: kCFBooleanFalse!,
            kVTCompressionPropertyKey_MaximizePowerEfficiency: kCFBooleanTrue!,
            kVTCompressionPropertyKey_ProfileLevel: kVTProfileLevel_HEVC_Main_AutoLevel,
            kVTCompressionPropertyKey_AllowFrameReordering: kCFBooleanFalse!,
            kVTCompressionPropertyKey_AllowOpenGOP: kCFBooleanFalse!,
            kVTCompressionPropertyKey_PreserveAlphaChannel: kCFBooleanFalse!,
            kVTCompressionPropertyKey_MaxFrameDelayCount: 1,
            kVTCompressionPropertyKey_ExpectedFrameRate: currentExpectedFPS,
            kVTCompressionPropertyKey_Quality: Self.defaultQuality,
            kVTCompressionPropertyKey_DataRateLimits: [Self.defaultMaxBytesPerSecond, 1] as [NSNumber],
            kVTCompressionPropertyKey_MaxKeyFrameInterval: Self.defaultKeyFrameInterval,
            kVTCompressionPropertyKey_MaxKeyFrameIntervalDuration: Self.defaultKeyFrameDuration
        ]
        guard VTSessionSetProperties(created, propertyDictionary: properties as CFDictionary) == noErr,
              VTCompressionSessionPrepareToEncodeFrames(created) == noErr else {
            VTCompressionSessionInvalidate(created)
            throw ReplayError.encoder
        }
        self.session = created
        if let telemetry {
            telemetry.recordEncoderSetup(cpuNs: ReplayPipelineTelemetry.threadCpuNowNs() &- initCpuStart)
        }
    }

    deinit {
        invalidate()
    }

    func updateExpectedFrameRate(_ fps: Int) {
        let clamped = max(1, fps)
        guard clamped != currentExpectedFPS, let session else { return }
        currentExpectedFPS = clamped
        VTSessionSetProperty(session, key: kVTCompressionPropertyKey_ExpectedFrameRate, value: NSNumber(value: clamped))
    }

    func attachWriter(_ writer: ReplaySegmentWriter) {
        state.withLock {
            $0.activeWriter = writer
            $0.activeSegmentID = writer.id
            $0.lastError = nil
        }
    }

    func encode(_ image: CVPixelBuffer, pts: CMTime, duration: CMTime, forceKeyFrame: Bool, segmentID: Int) throws {
        guard let session else { throw ReplayError.encoder }
        if let err = state.withLock({ $0.lastError }) { throw err }

        let encodeCpuStart = telemetry != nil ? ReplayPipelineTelemetry.threadCpuNowNs() : 0
        if telemetry != nil {
            let nowNs = ReplayPipelineTelemetry.uptimeNowNs()
            state.withLock { $0.pushSubmitTime(nowNs) }
        }

        let options = forceKeyFrame ? Self.forceKeyFrameOptions : nil
        let frameRefcon = UnsafeMutableRawPointer(bitPattern: segmentID)
        let status = VTCompressionSessionEncodeFrame(
            session,
            imageBuffer: image,
            presentationTimeStamp: pts,
            duration: duration,
            frameProperties: options,
            sourceFrameRefcon: frameRefcon,
            infoFlagsOut: nil
        )
        if let telemetry {
            telemetry.recordEncoderSetup(cpuNs: ReplayPipelineTelemetry.threadCpuNowNs() &- encodeCpuStart)
        }
        guard status == noErr else { throw ReplayError.encoder }
        if let err = state.withLock({ $0.lastError }) { throw err }
    }

    /// Flushes any in-flight hardware frame for the current segment (called only on segment rotation / seal).
    func flushAndDetachWriter() throws {
        guard let session else { return }
        let flushCpuStart = telemetry != nil ? ReplayPipelineTelemetry.threadCpuNowNs() : 0
        let status = VTCompressionSessionCompleteFrames(session, untilPresentationTimeStamp: .invalid)
        if let telemetry {
            telemetry.recordEncoderSetup(cpuNs: ReplayPipelineTelemetry.threadCpuNowNs() &- flushCpuStart)
        }
        let callbackErr: Error? = state.withLock {
            $0.activeWriter = nil
            $0.activeSegmentID = 0
            let err = $0.lastError
            $0.lastError = nil
            return err
        }
        if status != noErr { throw ReplayError.encoder }
        if let callbackErr { throw callbackErr }
    }

    func invalidate() {
        guard let active = session else { return }
        session = nil
        VTCompressionSessionInvalidate(active)
        state.withLock {
            $0.activeWriter = nil
            $0.activeSegmentID = 0
        }
    }

    private static let compressionOutputCallback: VTCompressionOutputCallback = {
        outputCallbackRefCon, sourceFrameRefCon, status, infoFlags, sampleBuffer in
        guard let outputCallbackRefCon else { return }
        let encoder = Unmanaged<ReplayHEVCEncoder>.fromOpaque(outputCallbackRefCon).takeUnretainedValue()
        encoder.handleEncodedOutput(
            segmentID: sourceFrameRefCon.map { Int(bitPattern: $0) } ?? 0,
            status: status,
            infoFlags: infoFlags,
            sampleBuffer: sampleBuffer
        )
    }

    private func handleEncodedOutput(
        segmentID: Int,
        status: OSStatus,
        infoFlags: VTEncodeInfoFlags,
        sampleBuffer: CMSampleBuffer?
    ) {
        let cbCpuStart = telemetry != nil ? ReplayPipelineTelemetry.threadCpuNowNs() : 0
        let submitNs: UInt64 = telemetry != nil ? state.withLock { $0.popSubmitTime() } : 0
        if infoFlags.contains(.frameDropped) {
            return
        }
        guard status == noErr, let sampleBuffer else {
            state.withLock { if $0.lastError == nil { $0.lastError = ReplayError.encoder } }
            return
        }
        let writer: ReplaySegmentWriter? = state.withLock {
            guard $0.activeSegmentID == segmentID else { return nil }
            return $0.activeWriter
        }
        if let telemetry {
            let wallLatency = submitNs > 0 ? (ReplayPipelineTelemetry.uptimeNowNs() &- submitNs) : 0
            telemetry.recordEncode(
                cpuNs: ReplayPipelineTelemetry.threadCpuNowNs() &- cbCpuStart,
                wallLatencyNs: wallLatency
            )
        }
        guard let writer else { return }
        do {
            try writer.appendEncoded(sampleBuffer, telemetry: telemetry)
        } catch {
            state.withLock { if $0.lastError == nil { $0.lastError = error } }
        }
    }
}
