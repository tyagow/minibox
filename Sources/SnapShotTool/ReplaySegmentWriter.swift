@preconcurrency import AVFoundation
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

// Confined to the stream's serial queue until seal transfers ownership to finish().
final class ReplaySegmentWriter: @unchecked Sendable {
    let start: Date
    let url: URL
    private let session: VTCompressionSession
    private let writer: AVAssetWriter
    private let input = AVAssetWriterInput(mediaType: .video, outputSettings: nil)
    private var firstPTS: CMTime?
    private var lastPTS = CMTime.zero

    init(folder: URL, display: ReplayDisplay, start: Date = Date()) throws {
        self.start = start
        var encoder: VTCompressionSession?
        let spec = [kVTVideoEncoderSpecification_RequireHardwareAcceleratedVideoEncoder: true] as CFDictionary
        guard VTCompressionSessionCreate(allocator: nil, width: Int32(display.width), height: Int32(display.height),
            codecType: kCMVideoCodecType_HEVC, encoderSpecification: spec, imageBufferAttributes: nil,
            compressedDataAllocator: nil, outputCallback: nil, refcon: nil, compressionSessionOut: &encoder) == noErr,
            let encoder else { throw ReplayError.encoder }
        session = encoder
        let properties: [CFString: Any] = [
            kVTCompressionPropertyKey_RealTime: true, kVTCompressionPropertyKey_AllowFrameReordering: false,
            kVTCompressionPropertyKey_ExpectedFrameRate: 2, kVTCompressionPropertyKey_AverageBitRate: 267_000,
            kVTCompressionPropertyKey_MaxKeyFrameInterval: 10, kVTCompressionPropertyKey_MaxKeyFrameIntervalDuration: 5
        ]
        guard VTSessionSetProperties(encoder, propertyDictionary: properties as CFDictionary) == noErr,
              VTCompressionSessionPrepareToEncodeFrames(encoder) == noErr else { throw ReplayError.encoder }
        url = folder.appendingPathComponent("\(UUID()).partial.mov")
        writer = try AVAssetWriter(outputURL: url, fileType: .mov)
        input.expectsMediaDataInRealTime = true
        guard writer.canAdd(input) else { throw ReplayError.writing }
        writer.add(input)
    }

    deinit {
        VTCompressionSessionInvalidate(session)
        if writer.status == .writing { writer.cancelWriting() }
        if writer.status != .completed { try? FileManager.default.removeItem(at: url) }
    }

    func append(_ image: CVPixelBuffer, pts: CMTime, telemetry: ReplayPipelineTelemetry? = nil) throws {
        // Drain one frame at a time at 2 fps. VT may invoke its handler on another thread.
        let encodeWallStart = telemetry != nil ? ReplayPipelineTelemetry.uptimeNowNs() : 0
        let encodeCpuStart = telemetry != nil ? ReplayPipelineTelemetry.threadCpuNowNs() : 0
        let result = OSAllocatedUnfairLock<CMSampleBuffer?>(uncheckedState: nil)
        let options = firstPTS == nil ? [kVTEncodeFrameOptionKey_ForceKeyFrame: true] as CFDictionary : nil
        let status = VTCompressionSessionEncodeFrame(session, imageBuffer: image, presentationTimeStamp: pts,
            duration: CMTime(value: 1, timescale: 2), frameProperties: options, infoFlagsOut: nil) { code, _, sample in
                if code == noErr { result.withLockUnchecked { $0 = sample } }
            }
        guard status == noErr, VTCompressionSessionCompleteFrames(session, untilPresentationTimeStamp: .invalid) == noErr,
              let sample = result.withLockUnchecked({ $0 }) else { throw ReplayError.encoder }
        if let telemetry {
            telemetry.recordEncode(
                cpuNs: ReplayPipelineTelemetry.threadCpuNowNs() &- encodeCpuStart,
                wallLatencyNs: ReplayPipelineTelemetry.uptimeNowNs() &- encodeWallStart
            )
        }
        let writeCpuStart = telemetry != nil ? ReplayPipelineTelemetry.threadCpuNowNs() : 0
        if firstPTS == nil {
            guard writer.startWriting() else { throw writer.error ?? ReplayError.writing }
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
            writer.startSession(atSourceTime: pts)
            firstPTS = pts
        }
        guard input.isReadyForMoreMediaData, input.append(sample) else { throw writer.error ?? ReplayError.writing }
        lastPTS = pts
        if let telemetry {
            telemetry.recordWrite(cpuNs: ReplayPipelineTelemetry.threadCpuNowNs() &- writeCpuStart)
        }
    }

    func finish(end: Date, telemetry: ReplayPipelineTelemetry? = nil) async throws {
        guard let firstPTS else { throw ReplayError.writing }
        let writeCpuStart = telemetry != nil ? ReplayPipelineTelemetry.threadCpuNowNs() : 0
        let elapsed = CMTime(seconds: end.timeIntervalSince(start), preferredTimescale: 600)
        writer.endSession(atSourceTime: max(firstPTS + elapsed, lastPTS + CMTime(value: 1, timescale: 600)))
        input.markAsFinished()
        if let telemetry {
            telemetry.recordWrite(cpuNs: ReplayPipelineTelemetry.threadCpuNowNs() &- writeCpuStart)
        }
        await writer.finishWriting()
        guard writer.status == .completed else { throw writer.error ?? ReplayError.writing }
    }
}
