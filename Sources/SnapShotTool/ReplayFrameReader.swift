@preconcurrency import AVFoundation
import CoreGraphics
import CoreMedia
import CoreVideo
import Darwin
import Foundation
import VideoToolbox
import os

// MARK: - Immutable Timeline Models

/// Self-contained display descriptor for the Replay timeline and monitor switcher.
/// Maps 1:1 to Track 2's `ReplayCoordinator` displays without cross-file coupling.
public struct ReplayTimelineDisplay: Identifiable, Equatable, Hashable, Sendable {
    public let id: CGDirectDisplayID
    public let name: String
    public let width: Int
    public let height: Int

    public init(id: CGDirectDisplayID, name: String, width: Int, height: Int) {
        self.id = id
        self.name = name
        self.width = width
        self.height = height
    }

    /// Uppercase Cinema header label (e.g., `"LG ULTRAWIDE"`).
    public var ribbonLabel: String {
        name.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
    }

    /// Compact resolution label (e.g., `"2560×1080"`).
    public var resolutionLabel: String {
        "\(width)×\(height)"
    }
}

/// Self-contained recorded HEVC `.mov` segment on disk for one display.
public struct ReplayTimelineSegment: Identifiable, Equatable, Hashable, Sendable {
    public let id: String
    public let displayID: CGDirectDisplayID
    public let url: URL
    public let start: Date
    public let end: Date

    public init(
        id: String? = nil,
        displayID: CGDirectDisplayID,
        url: URL,
        start: Date,
        end: Date
    ) {
        self.id = id ?? url.path
        self.displayID = displayID
        self.url = url
        self.start = start
        self.end = end
    }

    public var duration: TimeInterval {
        max(0, end.timeIntervalSince(start))
    }
}

/// Represents an uncovered interval between recorded segments (e.g. privacy pause).
public struct ReplayTimelineGap: Identifiable, Equatable, Hashable, Sendable {
    public let id: String
    public let start: Date
    public let end: Date

    public init(start: Date, end: Date) {
        self.id = "\(start.timeIntervalSinceReferenceDate)-\(end.timeIntervalSinceReferenceDate)"
        self.start = start
        self.end = end
    }

    public var duration: TimeInterval {
        max(0, end.timeIntervalSince(start))
    }
}

/// Decoded frame paired with its source timestamp, display, and extraction quality.
public struct ReplayDecodedFrame: Sendable {
    public let image: CGImage
    public let timestamp: Date
    public let displayID: CGDirectDisplayID
    public let quality: ReplayFrameQuality

    public init(image: CGImage, timestamp: Date, displayID: CGDirectDisplayID, quality: ReplayFrameQuality) {
        self.image = image
        self.timestamp = timestamp
        self.displayID = displayID
        self.quality = quality
    }
}

/// Extraction quality preset for `ReplayFrameReader`.
public enum ReplayFrameQuality: String, Equatable, Hashable, Sendable {
    /// Fast 60fps-friendly preview decode (`maximumSize: 960×960`, keyframe-tolerant).
    case scrub
    /// Full native Retina resolution with exact zero-tolerance frame extraction for freeze/export.
    case fullResolution
}

// MARK: - Pure Timeline Math

/// Deterministic pure math for Replay timeline bounds, segment lookup, privacy-gap detection,
/// relative Direction D timestamp formatting, and timestamp-preserving monitor switching.
public enum ReplayTimelineMath {
    /// Returns the earliest start and latest end across valid segments (`end >= start`).
    public static func timelineBounds(segments: [ReplayTimelineSegment]) -> (earliest: Date, latest: Date)? {
        var earliest: Date?
        var latest: Date?
        for seg in segments where seg.end >= seg.start {
            if let e = earliest {
                if seg.start < e { earliest = seg.start }
            } else {
                earliest = seg.start
            }
            if let l = latest {
                if seg.end > l { latest = seg.end }
            } else {
                latest = seg.end
            }
        }
        guard let earliest, let latest else { return nil }
        return (earliest, latest)
    }

    /// Finds the recorded segment containing `timestamp` and computes its local offset in seconds.
    /// If two adjacent segments overlap at a rollover seam, prefers the newer segment.
    public static func segment(
        containing timestamp: Date,
        in segments: [ReplayTimelineSegment]
    ) -> (segment: ReplayTimelineSegment, localOffset: TimeInterval)? {
        var chosen: ReplayTimelineSegment?
        for seg in segments where seg.end >= seg.start && timestamp >= seg.start && timestamp <= seg.end {
            if let current = chosen {
                if seg.start > current.start || (seg.start == current.start && seg.end > current.end) {
                    chosen = seg
                }
            } else {
                chosen = seg
            }
        }
        guard let chosen else { return nil }
        let rawOffset = timestamp.timeIntervalSince(chosen.start)
        let clampedOffset = max(0, min(chosen.duration, rawOffset))
        return (chosen, clampedOffset)
    }

    /// Formats a timestamp relative to `referenceNow` matching Direction D's Cinema Time-Ribbon:
    /// `"Agora"` (< 1s), `"−00:08"`, `"−02:45"`, `"−14:20"`, or `"−1:05:12"` (>= 1h).
    /// Uses true typographic minus (`\u{2212}`).
    public static func formatRelativeOffset(timestamp: Date, referenceNow: Date) -> String {
        let delta = max(0, referenceNow.timeIntervalSince(timestamp))
        if delta < 1.0 {
            return "Agora"
        }
        let totalSeconds = Int(delta.rounded(.down))
        let hours = totalSeconds / 3600
        let minutes = (totalSeconds % 3600) / 60
        let seconds = totalSeconds % 60
        if hours > 0 {
            return String(format: "\u{2212}%d:%02d:%02d", hours, minutes, seconds)
        }
        return String(format: "\u{2212}%02d:%02d", minutes, seconds)
    }

    /// Returns `true` when `timestamp` lies within the recorded timeline span but inside an
    /// uncovered pause/privacy gap between segments. Guarantees UI never leaks a stale frame.
    public static func isPrivacyGap(timestamp: Date, in segments: [ReplayTimelineSegment]) -> Bool {
        guard let bounds = timelineBounds(segments: segments) else { return false }
        guard timestamp >= bounds.earliest, timestamp <= bounds.latest else { return false }
        return segment(containing: timestamp, in: segments) == nil
    }

    /// Computes all uncovered privacy-gap intervals between sorted segments so the Cinema
    /// Time-Ribbon can render honest visual cutouts along the scrubber track.
    public static func privacyGaps(
        in segments: [ReplayTimelineSegment],
        minimumGapSeconds: TimeInterval = 0.75
    ) -> [ReplayTimelineGap] {
        let sorted = segments
            .filter { $0.end >= $0.start }
            .sorted { $0.start < $1.start }
        guard sorted.count >= 2 else { return [] }

        var gaps: [ReplayTimelineGap] = []
        var watermark = sorted[0].end
        for seg in sorted.dropFirst() {
            let gapDuration = seg.start.timeIntervalSince(watermark)
            if gapDuration >= minimumGapSeconds {
                gaps.append(ReplayTimelineGap(start: watermark, end: seg.start))
            }
            if seg.end > watermark {
                watermark = seg.end
            }
        }
        return gaps
    }

    /// Maps `timestamp` into normalized scrubber progress `0.0...1.0`.
    public static func normalizedPosition(
        for timestamp: Date,
        in bounds: (earliest: Date, latest: Date)
    ) -> Double {
        let span = bounds.latest.timeIntervalSince(bounds.earliest)
        guard span > 0 else { return 1.0 }
        let raw = timestamp.timeIntervalSince(bounds.earliest) / span
        return min(1.0, max(0.0, raw))
    }

    /// Maps a normalized scrubber position `0.0...1.0` back into a `Date`.
    public static func timestamp(
        forNormalizedPosition progress: Double,
        in bounds: (earliest: Date, latest: Date)
    ) -> Date {
        let clamped = min(1.0, max(0.0, progress))
        let span = max(0, bounds.latest.timeIntervalSince(bounds.earliest))
        return bounds.earliest.addingTimeInterval(span * clamped)
    }

    /// Preserves the exact selected timestamp when switching displays.
    /// If the target display's recorded window covers `currentTimestamp` (including if it lands
    /// inside a privacy gap on the target display), `currentTimestamp` is returned untouched;
    /// otherwise clamps cleanly to the target display's earliest/latest boundary.
    public static func preserveTimestampOnDisplaySwitch(
        currentTimestamp: Date,
        targetSegments: [ReplayTimelineSegment]
    ) -> Date {
        guard let bounds = timelineBounds(segments: targetSegments) else {
            return currentTimestamp
        }
        if currentTimestamp < bounds.earliest { return bounds.earliest }
        if currentTimestamp > bounds.latest { return bounds.latest }
        return currentTimestamp
    }
}

// MARK: - Frame Extraction Errors

public enum ReplayFrameReaderError: Error, LocalizedError, Equatable, Sendable {
    case segmentNotFound
    case privacyGap
    case fileMissing(URL)
    case decodeFailed(String)

    public var errorDescription: String? {
        switch self {
        case .segmentNotFound:
            return "Nenhum segmento do Replay encontrado para este instante."
        case .privacyGap:
            return "Pausado por privacidade neste instante."
        case .fileMissing(let url):
            return "Arquivo de vídeo não encontrado: \(url.lastPathComponent)"
        case .decodeFailed(let message):
            return "Falha ao decodificar quadro do Replay: \(message)"
        }
    }
}

// MARK: - Privacy-Safe Bounded Keyframe Index & Hardware Scrub Decoder

/// Lightweight reference to an already-encoded HEVC IDR keyframe (`CMSampleBuffer`, ~10-20 KB).
/// Retained in memory only while its parent segment lives in `ReplayRingBufferStore` — purged
/// immediately on eviction or clear so deleted/private recordings never linger in RAM.
struct ReplayIndexedKeyframe: @unchecked Sendable {
    let offsetSeconds: Double
    let sample: CMSampleBuffer
    let byteSize: Int
}

/// Process-wide, memory-capped (`<= 4 MB`, `<= 64` segments) in-memory keyframe index populated
/// at zero extra encode cost during recording and cleared synchronously on evict/wipe.
final class ReplayKeyframeIndex: @unchecked Sendable {
    static let shared = ReplayKeyframeIndex()
    static let maxSegments = 128
    static let maxTotalBytes = 6 * 1024 * 1024

    private struct Entry {
        let keyframes: [ReplayIndexedKeyframe]
        let totalBytes: Int
    }

    private struct State {
        var entries: [URL: Entry] = [:]
        var lru: [URL] = []
        var totalBytes: Int = 0
    }

    private let state = OSAllocatedUnfairLock(initialState: State())

    private init() {}

    var indexedSegmentCount: Int {
        state.withLock { $0.entries.count }
    }

    var totalIndexedBytes: Int {
        state.withLock { $0.totalBytes }
    }

    func bytesIndexed(under baseURL: URL) -> Int {
        let prefix = baseURL.standardizedFileURL.path
        return state.withLock { st in
            var sum = 0
            for (url, entry) in st.entries {
                let path = url.standardizedFileURL.path
                if path == prefix || path.hasPrefix(prefix + "/") {
                    sum += entry.totalBytes
                }
            }
            return sum
        }
    }

    func store(keyframes: [ReplayIndexedKeyframe], for url: URL) {
        guard !keyframes.isEmpty else { return }
        let sorted = keyframes.sorted { $0.offsetSeconds < $1.offsetSeconds }
        let bytes = sorted.reduce(0) { $0 + max(1, $1.byteSize) }
        guard bytes <= Self.maxTotalBytes else { return }

        state.withLock { st in
            if let existing = st.entries.removeValue(forKey: url) {
                st.totalBytes -= existing.totalBytes
                if let idx = st.lru.firstIndex(of: url) { st.lru.remove(at: idx) }
            }
            st.entries[url] = Entry(keyframes: sorted, totalBytes: bytes)
            st.lru.append(url)
            st.totalBytes += bytes

            while st.lru.count > Self.maxSegments || st.totalBytes > Self.maxTotalBytes {
                let oldest = st.lru.removeFirst()
                if let removed = st.entries.removeValue(forKey: oldest) {
                    st.totalBytes -= removed.totalBytes
                }
            }
        }
    }

    /// Returns the latest keyframe at or before `offsetSeconds` (or the first keyframe if before all).
    func nearestKeyframe(for url: URL, atOffset offsetSeconds: TimeInterval) -> ReplayIndexedKeyframe? {
        state.withLock { st in
            guard let entry = st.entries[url], !entry.keyframes.isEmpty else { return nil }
            let list = entry.keyframes
            // Binary search for largest offsetSeconds <= target.
            var lo = 0
            var hi = list.count
            while lo < hi {
                let mid = lo + ((hi - lo) >> 1)
                if list[mid].offsetSeconds <= offsetSeconds + 0.05 {
                    lo = mid + 1
                } else {
                    hi = mid
                }
            }
            let idx = max(0, lo - 1)
            return list[idx]
        }
    }

    func remove(url: URL) {
        state.withLock { st in
            if let removed = st.entries.removeValue(forKey: url) {
                st.totalBytes -= removed.totalBytes
            }
            if let idx = st.lru.firstIndex(of: url) {
                st.lru.remove(at: idx)
            }
        }
    }

    func removeAll(under baseURL: URL) {
        let prefix = baseURL.standardizedFileURL.path
        state.withLock { st in
            st.lru.removeAll { url in
                let path = url.standardizedFileURL.path
                if path == prefix || path.hasPrefix(prefix + "/") {
                    if let removed = st.entries.removeValue(forKey: url) {
                        st.totalBytes -= removed.totalBytes
                    }
                    return true
                }
                return false
            }
        }
    }
}

/// Persistent hardware `VTDecompressionSession` + `VTPixelTransferSession` + `CVPixelBufferPool`
/// decoder for sub-millisecond scrub previews from indexed HEVC IDR keyframes.
final class ReplayHardwareKeyframeDecoder: @unchecked Sendable {
    static let shared = ReplayHardwareKeyframeDecoder()

    private struct SessionKey: Hashable {
        let width: Int32
        let height: Int32
        let codec: FourCharCode
    }

    private struct PoolKey: Hashable {
        let width: Int
        let height: Int
    }

    private struct State: @unchecked Sendable {
        var sessions: [SessionKey: VTDecompressionSession] = [:]
        var sessionLRU: [SessionKey] = []
        var transferSession: VTPixelTransferSession?
        var pools: [PoolKey: CVPixelBufferPool] = [:]
        var poolLRU: [PoolKey] = []
    }

    private final class DecodeOutputBox {
        var buffer: CVPixelBuffer?
        var status: OSStatus = noErr
    }

    private let state = OSAllocatedUnfairLock(uncheckedState: State())

    private init() {}

    deinit {
        purge()
    }

    /// Releases cached decompression sessions, pixel transfer session, and IOSurface pools.
    func purge() {
        state.withLockUnchecked { st in
            for session in st.sessions.values { VTDecompressionSessionInvalidate(session) }
            st.sessions.removeAll()
            st.sessionLRU.removeAll()
            if let transfer = st.transferSession { VTPixelTransferSessionInvalidate(transfer) }
            st.transferSession = nil
            st.pools.removeAll()
            st.poolLRU.removeAll()
        }
    }

    private static let outputCallback: VTDecompressionOutputCallback = {
        _, sourceFrameRefCon, status, _, imageBuffer, _, _ in
        guard let sourceFrameRefCon else { return }
        let box = Unmanaged<DecodeOutputBox>.fromOpaque(sourceFrameRefCon).takeUnretainedValue()
        box.status = status
        if status == noErr, let imageBuffer {
            box.buffer = imageBuffer
        }
    }

    func decodeScrubImage(keyframe: ReplayIndexedKeyframe, maxDimension: CGFloat) -> CGImage? {
        decode(keyframe.sample, maxDimension: maxDimension)
    }

    func decode(_ sample: CMSampleBuffer, after prefix: ArraySlice<ReplayLiveFrames.Frame> = [],
                maxDimension: CGFloat) -> CGImage? {
        guard let fmtDesc = CMSampleBufferGetFormatDescription(sample) else { return nil }
        let dims = CMVideoFormatDescriptionGetDimensions(fmtDesc)
        guard dims.width > 0 && dims.height > 0 else { return nil }
        let codec = CMFormatDescriptionGetMediaSubType(fmtDesc)
        let sessionKey = SessionKey(width: dims.width, height: dims.height, codec: codec)

        return state.withLockUnchecked { st -> CGImage? in
            guard let session = ensureSession(for: sessionKey, formatDescription: fmtDesc, state: &st) else {
                return nil
            }
            let box = DecodeOutputBox()
            let boxPtr = Unmanaged.passUnretained(box).toOpaque()
            // Only a live P-frame needs its short reference chain. Scrub IDRs
            // go directly to the original hardware decode path.
            for frame in prefix {
                guard VTDecompressionSessionDecodeFrame(session, sampleBuffer: frame.sample,
                    flags: [._DoNotOutputFrame], frameRefcon: boxPtr, infoFlagsOut: nil) == noErr else { return nil }
            }
            let status = VTDecompressionSessionDecodeFrame(
                session,
                sampleBuffer: sample,
                flags: [],
                frameRefcon: boxPtr,
                infoFlagsOut: nil
            )
            guard status == noErr else { return nil }
            let waitStatus = VTDecompressionSessionWaitForAsynchronousFrames(session)
            guard waitStatus == noErr, box.status == noErr, let decoded = box.buffer else {
                return nil
            }

            let srcW = CVPixelBufferGetWidth(decoded)
            let srcH = CVPixelBufferGetHeight(decoded)
            let maxEdge = CGFloat(max(srcW, srcH))
            let scale = maxEdge > maxDimension ? (maxDimension / maxEdge) : 1.0
            let dstW = max(2, Int((CGFloat(srcW) * scale / 2.0).rounded()) * 2)
            let dstH = max(2, Int((CGFloat(srcH) * scale / 2.0).rounded()) * 2)

            guard scale < 1, let transfer = ensureTransferSession(state: &st),
                  let pool = ensurePixelBufferPool(width: dstW, height: dstH, state: &st) else {
                var fallback: CGImage?
                VTCreateCGImageFromCVPixelBuffer(decoded, options: nil, imageOut: &fallback)
                return fallback
            }

            var dstBuffer: CVPixelBuffer?
            guard CVPixelBufferPoolCreatePixelBuffer(kCFAllocatorDefault, pool, &dstBuffer) == kCVReturnSuccess,
                  let dstBuffer else {
                return nil
            }
            guard VTPixelTransferSessionTransferImage(transfer, from: decoded, to: dstBuffer) == noErr else {
                return nil
            }

            var cgImage: CGImage?
            guard VTCreateCGImageFromCVPixelBuffer(dstBuffer, options: nil, imageOut: &cgImage) == noErr else {
                return nil
            }
            return cgImage
        }
    }

    private func ensureSession(
        for key: SessionKey,
        formatDescription: CMVideoFormatDescription,
        state st: inout State
    ) -> VTDecompressionSession? {
        if let existing = st.sessions[key] {
            if VTDecompressionSessionCanAcceptFormatDescription(existing, formatDescription: formatDescription) {
                return existing
            }
            VTDecompressionSessionInvalidate(existing)
            st.sessions.removeValue(forKey: key)
            if let idx = st.sessionLRU.firstIndex(of: key) { st.sessionLRU.remove(at: idx) }
        }

        let spec: [CFString: Any] = [
            kVTVideoDecoderSpecification_EnableHardwareAcceleratedVideoDecoder: kCFBooleanTrue!
        ]
        let dstAttrs: [CFString: Any] = [
            kCVPixelBufferPixelFormatTypeKey: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange,
            kCVPixelBufferIOSurfacePropertiesKey: [:] as CFDictionary
        ]
        var callbackRecord = VTDecompressionOutputCallbackRecord(
            decompressionOutputCallback: Self.outputCallback,
            decompressionOutputRefCon: nil
        )
        var created: VTDecompressionSession?
        let status = VTDecompressionSessionCreate(
            allocator: kCFAllocatorDefault,
            formatDescription: formatDescription,
            decoderSpecification: spec as CFDictionary,
            imageBufferAttributes: dstAttrs as CFDictionary,
            outputCallback: &callbackRecord,
            decompressionSessionOut: &created
        )
        guard status == noErr, let created else { return nil }
        st.sessions[key] = created
        st.sessionLRU.append(key)
        while st.sessionLRU.count > 3 {
            let oldest = st.sessionLRU.removeFirst()
            if let evicted = st.sessions.removeValue(forKey: oldest) {
                VTDecompressionSessionInvalidate(evicted)
            }
        }
        return created
    }

    private func ensureTransferSession(state st: inout State) -> VTPixelTransferSession? {
        if let existing = st.transferSession { return existing }
        var created: VTPixelTransferSession?
        guard VTPixelTransferSessionCreate(allocator: kCFAllocatorDefault, pixelTransferSessionOut: &created) == noErr,
              let created else { return nil }
        VTSessionSetProperty(created, key: kVTPixelTransferPropertyKey_ScalingMode, value: kVTScalingMode_Trim)
        st.transferSession = created
        return created
    }

    private func ensurePixelBufferPool(width: Int, height: Int, state st: inout State) -> CVPixelBufferPool? {
        let key = PoolKey(width: width, height: height)
        if let existing = st.pools[key] { return existing }
        let poolAttrs: [CFString: Any] = [
            kCVPixelBufferPoolMinimumBufferCountKey: 2
        ]
        let pbAttrs: [CFString: Any] = [
            kCVPixelBufferPixelFormatTypeKey: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey: width,
            kCVPixelBufferHeightKey: height,
            kCVPixelBufferIOSurfacePropertiesKey: [:] as CFDictionary,
            kCVPixelBufferCGImageCompatibilityKey: kCFBooleanTrue!
        ]
        var created: CVPixelBufferPool?
        guard CVPixelBufferPoolCreate(
            kCFAllocatorDefault,
            poolAttrs as CFDictionary,
            pbAttrs as CFDictionary,
            &created
        ) == kCVReturnSuccess, let created else { return nil }

        st.pools[key] = created
        st.poolLRU.append(key)
        while st.poolLRU.count > 4 {
            let oldest = st.poolLRU.removeFirst()
            st.pools.removeValue(forKey: oldest)
        }
        return created
    }
}

// MARK: - Bounded-LRU Latest-Wins Frame Reader

/// Fast, memory-bounded `AVAssetImageGenerator` reader for HEVC Replay `.mov` segments.
/// - Fast scrub mode (`maximumSize = 960×960`, tolerant keyframe lookup) for responsive 60fps scrubbing.
/// - Full-resolution exact mode (`maximumSize = .zero`, zero tolerance) for freeze/crop/AI Studio export.
/// - Latest-request-wins cancellation prevents scrub backlogs.
/// - Strict LRU cache capped at `<= 12` frames so RAM never balloons.
public actor ReplayFrameReader {
    public static let maxAllowedCacheCapacity = 12
    public static let scrubMaximumSize = CGSize(width: 960, height: 960)
    public static let scrubToleranceSeconds: TimeInterval = 0.35
    private static let scrubKeyframeToleranceBeforeSeconds: TimeInterval = 2.0
    private static let maxPooledGenerators = 4

    private struct CacheKey: Hashable, Sendable {
        let url: URL
        let bucketMs: Int
        let quality: ReplayFrameQuality
    }

    private struct GeneratorKey: Hashable, Sendable {
        let url: URL
        let quality: ReplayFrameQuality
    }

    private let cacheCapacity: Int
    private var cache: [CacheKey: CGImage] = [:]
    private var lruOrder: [CacheKey] = []

    private var generatorPool: [GeneratorKey: CancelableImageGeneratorBox] = [:]
    private var generatorLRU: [GeneratorKey] = []

    private var activeScrubGeneration: UInt64 = 0
    private var activeScrubTask: Task<CGImage, Error>?

    public init(maxCacheEntries: Int = maxAllowedCacheCapacity) {
        self.cacheCapacity = max(1, min(Self.maxAllowedCacheCapacity, maxCacheEntries))
    }

    /// Current number of cached frames (always `<= 12`).
    public var cachedFrameCount: Int {
        cache.count
    }

    /// Maximum LRU capacity enforced by this reader.
    public var maxCacheEntries: Int {
        cacheCapacity
    }

    /// Evicts all cached frames and pooled generators and cancels any in-flight scrub decode.
    public func clearCache() {
        activeScrubTask?.cancel()
        activeScrubTask = nil
        cache.removeAll()
        lruOrder.removeAll()
        for box in generatorPool.values {
            box.cancel()
        }
        generatorPool.removeAll()
        generatorLRU.removeAll()
    }

    func decodeLive(_ group: ArraySlice<ReplayLiveFrames.Frame>) -> CGImage? {
        guard !Task.isCancelled, let last = group.last else { return nil }
        return ReplayHardwareKeyframeDecoder.shared.decode(last.sample, after: group.dropLast(), maxDimension: 1440)
    }

    /// Cancels any currently running scrub extraction.
    public func cancelPendingScrub() {
        activeScrubGeneration &+= 1
        activeScrubTask?.cancel()
        activeScrubTask = nil
    }

    /// Latest-request-wins frame loader for interactive timeline scrubbing and freeze/export.
    /// Returns `nil` when `timestamp` lands inside a privacy gap or outside recorded segments,
    /// guaranteeing stale frames are never leaked across privacy pauses.
    public func loadLatestFrame(
        at timestamp: Date,
        in segments: [ReplayTimelineSegment],
        quality: ReplayFrameQuality = .scrub
    ) async throws -> ReplayDecodedFrame? {
        guard let match = ReplayTimelineMath.segment(containing: timestamp, in: segments) else {
            if quality == .scrub {
                cancelPendingScrub()
            }
            return nil
        }

        let key = makeCacheKey(url: match.segment.url, localOffset: match.localOffset, quality: quality)
        if let cached = readCache(for: key) {
            return ReplayDecodedFrame(
                image: cached,
                timestamp: timestamp,
                displayID: match.segment.displayID,
                quality: quality
            )
        }

        if quality == .scrub {
            // Fast path: in-memory keyframe index + persistent hardware VTDecompressionSession
            // bypasses AVURLAsset/moov parsing and AVAssetImageGenerator setup completely.
            if Self.fileExistsFast(match.segment.url),
               let indexed = ReplayKeyframeIndex.shared.nearestKeyframe(
                for: match.segment.url,
                atOffset: match.localOffset
            ) {
                let kfKey = makeCacheKey(url: match.segment.url, localOffset: indexed.offsetSeconds, quality: .scrub)
                if let cached = readCache(for: kfKey) {
                    return ReplayDecodedFrame(
                        image: cached,
                        timestamp: timestamp,
                        displayID: match.segment.displayID,
                        quality: .scrub
                    )
                }
                activeScrubGeneration &+= 1
                let generation = activeScrubGeneration
                activeScrubTask?.cancel()
                let maxDim = max(Self.scrubMaximumSize.width, Self.scrubMaximumSize.height)
                if let image = ReplayHardwareKeyframeDecoder.shared.decodeScrubImage(
                    keyframe: indexed,
                    maxDimension: maxDim
                ) {
                    guard generation == activeScrubGeneration else { return nil }
                    activeScrubTask = nil
                    storeCache(image, for: kfKey)
                    return ReplayDecodedFrame(
                        image: image,
                        timestamp: timestamp,
                        displayID: match.segment.displayID,
                        quality: .scrub
                    )
                }
            }

            activeScrubGeneration &+= 1
            let generation = activeScrubGeneration
            activeScrubTask?.cancel()

            let url = match.segment.url
            let offset = match.localOffset
            let generatorBox = try pooledGenerator(for: url, quality: .scrub)
            let decodeTask = Task.detached(priority: .userInitiated) {
                try await Self.decodeCGImage(using: generatorBox, localOffset: offset)
            }
            activeScrubTask = decodeTask

            let image: CGImage
            do {
                image = try await decodeTask.value
            } catch is CancellationError {
                return nil
            } catch {
                evictGenerator(for: url, quality: .scrub)
                if generation != activeScrubGeneration {
                    return nil
                }
                throw error
            }

            guard generation == activeScrubGeneration else {
                return nil
            }
            activeScrubTask = nil
            storeCache(image, for: key)
            return ReplayDecodedFrame(
                image: image,
                timestamp: timestamp,
                displayID: match.segment.displayID,
                quality: .scrub
            )
        } else {
            let image = try await extractFrame(
                from: match.segment,
                atLocalOffset: match.localOffset,
                quality: .fullResolution
            )
            return ReplayDecodedFrame(
                image: image,
                timestamp: timestamp,
                displayID: match.segment.displayID,
                quality: .fullResolution
            )
        }
    }

    /// Extracts a frame directly from a segment at `localOffset` seconds.
    public func extractFrame(
        from segment: ReplayTimelineSegment,
        atLocalOffset localOffset: TimeInterval,
        quality: ReplayFrameQuality = .fullResolution
    ) async throws -> CGImage {
        let clampedOffset = max(0, min(segment.duration > 0 ? segment.duration : localOffset, localOffset))
        let key = makeCacheKey(url: segment.url, localOffset: clampedOffset, quality: quality)
        if let cached = readCache(for: key) {
            return cached
        }

        let generatorBox = try pooledGenerator(for: segment.url, quality: quality)
        do {
            let image = try await Self.decodeCGImage(using: generatorBox, localOffset: clampedOffset)
            storeCache(image, for: key)
            return image
        } catch {
            evictGenerator(for: segment.url, quality: quality)
            throw error
        }
    }

    // MARK: - Pooled AVAssetImageGenerator Cache

    private func pooledGenerator(for url: URL, quality: ReplayFrameQuality) throws -> CancelableImageGeneratorBox {
        let genKey = GeneratorKey(url: url, quality: quality)
        if let existing = generatorPool[genKey] {
            if let idx = generatorLRU.firstIndex(of: genKey) {
                generatorLRU.remove(at: idx)
            }
            generatorLRU.append(genKey)
            return existing
        }

        guard Self.fileExistsFast(url) else {
            throw ReplayFrameReaderError.fileMissing(url)
        }

        let options: [String: Any] = [
            AVURLAssetPreferPreciseDurationAndTimingKey: quality == .fullResolution
        ]
        let asset = AVURLAsset(url: url, options: options)
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true

        switch quality {
        case .scrub:
            generator.maximumSize = Self.scrubMaximumSize
            generator.requestedTimeToleranceBefore = CMTime(
                seconds: Self.scrubKeyframeToleranceBeforeSeconds,
                preferredTimescale: 600
            )
            generator.requestedTimeToleranceAfter = CMTime(
                seconds: Self.scrubToleranceSeconds,
                preferredTimescale: 600
            )
        case .fullResolution:
            generator.maximumSize = .zero
            generator.requestedTimeToleranceBefore = .zero
            generator.requestedTimeToleranceAfter = .zero
        }

        let box = CancelableImageGeneratorBox(generator: generator)
        generatorPool[genKey] = box
        generatorLRU.append(genKey)
        while generatorLRU.count > Self.maxPooledGenerators {
            let evictedKey = generatorLRU.removeFirst()
            generatorPool.removeValue(forKey: evictedKey)?.cancel()
        }
        return box
    }

    private func evictGenerator(for url: URL, quality: ReplayFrameQuality) {
        let genKey = GeneratorKey(url: url, quality: quality)
        generatorPool.removeValue(forKey: genKey)?.cancel()
        if let idx = generatorLRU.firstIndex(of: genKey) {
            generatorLRU.remove(at: idx)
        }
    }

    private static func fileExistsFast(_ url: URL) -> Bool {
        url.withUnsafeFileSystemRepresentation { ptr -> Bool in
            guard let ptr else { return false }
            return Darwin.access(ptr, R_OK) == 0
        }
    }

    // MARK: - LRU Cache

    private func makeCacheKey(url: URL, localOffset: TimeInterval, quality: ReplayFrameQuality) -> CacheKey {
        // 250 ms quantization matches 2 fps capture cadence without redundant re-decodes during drags.
        let quantizationMs = quality == .scrub ? 250 : 10
        let rawMs = max(0, Int((localOffset * 1000.0).rounded()))
        let bucket = (rawMs / quantizationMs) * quantizationMs
        return CacheKey(url: url, bucketMs: bucket, quality: quality)
    }

    private func readCache(for key: CacheKey) -> CGImage? {
        guard let image = cache[key] else { return nil }
        if let index = lruOrder.firstIndex(of: key) {
            lruOrder.remove(at: index)
        }
        lruOrder.append(key)
        return image
    }

    private func storeCache(_ image: CGImage, for key: CacheKey) {
        cache[key] = image
        if let index = lruOrder.firstIndex(of: key) {
            lruOrder.remove(at: index)
        }
        lruOrder.append(key)

        while lruOrder.count > cacheCapacity {
            let oldest = lruOrder.removeFirst()
            cache.removeValue(forKey: oldest)
        }
    }

    // MARK: - AVAssetImageGenerator Extraction

    private static func decodeCGImage(
        using box: CancelableImageGeneratorBox,
        localOffset: TimeInterval
    ) async throws -> CGImage {
        try Task.checkCancellation()
        let targetTime = CMTime(seconds: max(0, localOffset), preferredTimescale: 600)

        return try await withTaskCancellationHandler {
            try Task.checkCancellation()
            do {
                let (image, _) = try await box.generator.image(at: targetTime)
                try Task.checkCancellation()
                return image
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                if Task.isCancelled {
                    throw CancellationError()
                }
                throw ReplayFrameReaderError.decodeFailed(error.localizedDescription)
            }
        } onCancel: {
            box.cancel()
        }
    }
}

/// Thread-safe cancellation handle around `AVAssetImageGenerator` (`cancelAllCGImageGeneration()`
/// is documented thread-safe by AVFoundation).
private final class CancelableImageGeneratorBox: @unchecked Sendable {
    let generator: AVAssetImageGenerator

    init(generator: AVAssetImageGenerator) {
        self.generator = generator
    }

    func cancel() {
        generator.cancelAllCGImageGeneration()
    }
}
