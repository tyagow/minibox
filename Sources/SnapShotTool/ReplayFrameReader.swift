@preconcurrency import AVFoundation
import CoreGraphics
import CoreMedia
import Foundation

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
        let valid = segments.filter { $0.end >= $0.start }
        guard let first = valid.first else { return nil }
        var earliest = first.start
        var latest = first.end
        for seg in valid.dropFirst() {
            if seg.start < earliest { earliest = seg.start }
            if seg.end > latest { latest = seg.end }
        }
        return (earliest, latest)
    }

    /// Finds the recorded segment containing `timestamp` and computes its local offset in seconds.
    /// If two adjacent segments overlap at a rollover seam, prefers the newer segment.
    public static func segment(
        containing timestamp: Date,
        in segments: [ReplayTimelineSegment]
    ) -> (segment: ReplayTimelineSegment, localOffset: TimeInterval)? {
        let matching = segments.filter { $0.end >= $0.start && timestamp >= $0.start && timestamp <= $0.end }
        guard let chosen = matching.max(by: { lhs, rhs in
            if lhs.start != rhs.start { return lhs.start < rhs.start }
            return lhs.end < rhs.end
        }) else {
            return nil
        }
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

    private struct CacheKey: Hashable, Sendable {
        let url: URL
        let bucketMs: Int
        let quality: ReplayFrameQuality
    }

    private let cacheCapacity: Int
    private var cache: [CacheKey: CGImage] = [:]
    private var lruOrder: [CacheKey] = []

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

    /// Evicts all cached frames and cancels any in-flight scrub decode.
    public func clearCache() {
        activeScrubTask?.cancel()
        activeScrubTask = nil
        cache.removeAll()
        lruOrder.removeAll()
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
        if ReplayTimelineMath.isPrivacyGap(timestamp: timestamp, in: segments) {
            if quality == .scrub {
                cancelPendingScrub()
            }
            return nil
        }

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
            activeScrubGeneration &+= 1
            let generation = activeScrubGeneration
            activeScrubTask?.cancel()

            let url = match.segment.url
            let offset = match.localOffset
            let decodeTask = Task.detached(priority: .userInitiated) {
                try await Self.decodeCGImage(url: url, localOffset: offset, quality: .scrub)
            }
            activeScrubTask = decodeTask

            let image: CGImage
            do {
                image = try await decodeTask.value
            } catch is CancellationError {
                return nil
            } catch {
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

        let image = try await Self.decodeCGImage(url: segment.url, localOffset: clampedOffset, quality: quality)
        storeCache(image, for: key)
        return image
    }

    // MARK: - LRU Cache

    private func makeCacheKey(url: URL, localOffset: TimeInterval, quality: ReplayFrameQuality) -> CacheKey {
        let quantizationMs = quality == .scrub ? 100 : 10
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
        url: URL,
        localOffset: TimeInterval,
        quality: ReplayFrameQuality
    ) async throws -> CGImage {
        try Task.checkCancellation()
        guard FileManager.default.fileExists(atPath: url.path) else {
            throw ReplayFrameReaderError.fileMissing(url)
        }

        let asset = AVURLAsset(url: url)
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true

        switch quality {
        case .scrub:
            generator.maximumSize = scrubMaximumSize
            let tolerance = CMTime(seconds: scrubToleranceSeconds, preferredTimescale: 600)
            generator.requestedTimeToleranceBefore = tolerance
            generator.requestedTimeToleranceAfter = tolerance
        case .fullResolution:
            generator.maximumSize = .zero
            generator.requestedTimeToleranceBefore = .zero
            generator.requestedTimeToleranceAfter = .zero
        }

        let targetTime = CMTime(seconds: max(0, localOffset), preferredTimescale: 600)
        let box = CancelableImageGeneratorBox(generator: generator)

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
