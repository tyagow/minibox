import AppKit
import CoreGraphics
import Foundation
import MiniBoxCore
@preconcurrency import ScreenCaptureKit
import Vision

// MARK: - 2h · Vigia: pure change detection

/// The result of comparing one sample of a watched region with its baseline.
public struct RegionSampleComparison: Equatable, Sendable {
    /// Share of the compared grid (0...1) whose pixels moved past the channel tolerance.
    public let changedRatio: Double
    /// True when `changedRatio` reaches the ratio threshold.
    public let isSignificantChange: Bool

    public init(changedRatio: Double, isSignificantChange: Bool) {
        self.changedRatio = changedRatio
        self.isSignificantChange = isSignificantChange
    }
}

/// Compares two pictures of the same region on a small RGBA grid.
/// The channel tolerance absorbs antialiasing and colour noise; the ratio threshold absorbs a cursor or a caret.
public enum RegionChangeDetector {
    /// Longest side of the comparison grid, in pixels. Both pictures are drawn into the same grid.
    public static let gridEdge = 128

    public static func compare(
        baseline: CGImage,
        current: CGImage,
        channelTolerance: UInt8 = 16,
        ratioThreshold: Double = 0.015
    ) -> RegionSampleComparison {
        let size = gridSize(for: baseline)
        guard let before = rgba(baseline, width: size.width, height: size.height),
              let after = rgba(current, width: size.width, height: size.height),
              before.count == after.count, !before.isEmpty else {
            // A picture that cannot be read is not evidence of a change.
            return RegionSampleComparison(changedRatio: 0, isSignificantChange: false)
        }

        let tolerance = Int(channelTolerance)
        let pixelCount = before.count / 4
        var changed = 0
        before.withUnsafeBufferPointer { lhs in
            after.withUnsafeBufferPointer { rhs in
                var offset = 0
                while offset < lhs.count {
                    let dr = abs(Int(lhs[offset]) - Int(rhs[offset]))
                    let dg = abs(Int(lhs[offset + 1]) - Int(rhs[offset + 1]))
                    let db = abs(Int(lhs[offset + 2]) - Int(rhs[offset + 2]))
                    let da = abs(Int(lhs[offset + 3]) - Int(rhs[offset + 3]))
                    if max(dr, dg, db, da) > tolerance { changed += 1 }
                    offset += 4
                }
            }
        }

        let ratio = Double(changed) / Double(pixelCount)
        return RegionSampleComparison(changedRatio: ratio, isSignificantChange: ratio > 0 && ratio >= ratioThreshold)
    }

    static func gridSize(for image: CGImage) -> (width: Int, height: Int) {
        let width = max(image.width, 1)
        let height = max(image.height, 1)
        let longest = max(width, height)
        guard longest > gridEdge else { return (width, height) }
        let scale = Double(gridEdge) / Double(longest)
        return (max(1, Int((Double(width) * scale).rounded())), max(1, Int((Double(height) * scale).rounded())))
    }

    private static func rgba(_ image: CGImage, width: Int, height: Int) -> [UInt8]? {
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        let drawn = pixels.withUnsafeMutableBytes { buffer -> Bool in
            guard let context = CGContext(
                data: buffer.baseAddress,
                width: width,
                height: height,
                bitsPerComponent: 8,
                bytesPerRow: width * 4,
                space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            ) else { return false }
            context.interpolationQuality = .medium
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        return drawn ? pixels : nil
    }
}

/// Fires only after N significant samples in a row, so a single flicker, a tooltip or a cursor pass never alerts.
public struct RegionPersistenceTracker: Sendable {
    public let requiredConsecutiveMatches: Int
    public private(set) var consecutiveMatches = 0
    public private(set) var hasFired = false

    public init(requiredConsecutiveMatches: Int = 2) {
        self.requiredConsecutiveMatches = max(1, requiredConsecutiveMatches)
    }

    /// Records one sample. Returns true exactly once: on the sample that completes the streak.
    public mutating func record(_ comparison: RegionSampleComparison) -> Bool {
        guard !hasFired else { return false }
        guard comparison.isSignificantChange else {
            consecutiveMatches = 0
            return false
        }
        consecutiveMatches += 1
        if consecutiveMatches >= requiredConsecutiveMatches {
            hasFired = true
            return true
        }
        return false
    }

    public mutating func reset() {
        consecutiveMatches = 0
        hasFired = false
    }
}

// MARK: - Literal text diff (no invented meaning)

/// Builds the literal before → after text of a region. It reports what Vision read, never what it means.
public enum RegionTextDiff {
    static let maxSideLength = 120

    public static func literalDiff(before: String?, after: String?) -> String? {
        let old = lines(before)
        let new = lines(after)
        guard !(old.isEmpty && new.isEmpty) else { return nil }
        let removed = old.filter { !new.contains($0) }
        let added = new.filter { !old.contains($0) }
        switch (removed.isEmpty, added.isEmpty) {
        case (true, true):
            return nil
        case (false, false):
            return "\(join(removed)) → \(join(added))"
        case (true, false):
            return "novo texto: \(join(added))"
        case (false, true):
            return "texto sumiu: \(join(removed))"
        }
    }

    private static func lines(_ text: String?) -> [String] {
        (text ?? "").split(whereSeparator: \.isNewline)
            .map { $0.split(whereSeparator: \.isWhitespace).joined(separator: " ") }
            .filter { !$0.isEmpty }
    }

    private static func join(_ parts: [String]) -> String {
        let joined = parts.joined(separator: " / ")
        return joined.count > maxSideLength ? String(joined.prefix(maxSideLength - 1)) + "…" : joined
    }
}

/// Reads the visible text of a picture on device with Vision. Shared by Vigia and Raio-X.
public enum RegionTextReader {
    nonisolated public static func recognizeText(in image: CGImage) async -> String? {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.automaticallyDetectsLanguage = true
        do {
            try VNImageRequestHandler(cgImage: image).perform([request])
        } catch {
            return nil
        }
        let text = (request.results ?? []).compactMap { $0.topCandidates(1).first?.string }
            .joined(separator: "\n")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty ? nil : text
    }
}

// MARK: - Watched region model

public struct WatchedRegionSpec: Identifiable, Sendable {
    public let id: UUID
    public let displayID: CGDirectDisplayID
    /// Region in AppKit global points (bottom-left origin), the same space as `NSScreen.frame`.
    public let screenRect: CGRect
    public let label: String
    public let intervalSeconds: TimeInterval
    public let expiresAfterSeconds: TimeInterval

    public init(
        id: UUID = UUID(),
        displayID: CGDirectDisplayID,
        screenRect: CGRect,
        label: String,
        intervalSeconds: TimeInterval = 2.0,
        expiresAfterSeconds: TimeInterval = 900
    ) {
        self.id = id
        self.displayID = displayID
        self.screenRect = screenRect
        self.label = label
        self.intervalSeconds = intervalSeconds
        self.expiresAfterSeconds = expiresAfterSeconds
    }
}

public struct WatchAlertEvent: Equatable, Sendable {
    public let label: String
    public let changedRatio: Double
    public let beforeOCR: String?
    public let afterOCR: String?
    public let detectedAt: Date
    public let summaryPTBR: String

    public init(label: String, changedRatio: Double, beforeOCR: String?, afterOCR: String?, detectedAt: Date, summaryPTBR: String) {
        self.label = label
        self.changedRatio = changedRatio
        self.beforeOCR = beforeOCR
        self.afterOCR = afterOCR
        self.detectedAt = detectedAt
        self.summaryPTBR = summaryPTBR
    }

    /// The only claim Vigia makes: the pixels changed, plus the literal text Vision read before and after.
    public static func makeSummaryPTBR(label: String, changedRatio: Double, beforeOCR: String?, afterOCR: String?) -> String {
        let percent = max(1, Int((changedRatio * 100).rounded()))
        var summary = "Mudança detectada na região “\(label)” · \(percent)% da área mudou"
        if let diff = RegionTextDiff.literalDiff(before: beforeOCR, after: afterOCR) {
            summary += " · Texto: \(diff)"
        }
        return summary
    }
}

public enum WatchStopReason: String, Equatable, Sendable {
    case fired
    case expired
    case cancelled
    case replaced
    case captureFailed
}

// MARK: - Region capture

public enum RegionCaptureError: Error, LocalizedError {
    case displayNotFound
    case emptyRegion

    public var errorDescription: String? {
        switch self {
        case .displayNotFound: return "O monitor da região não está ligado."
        case .emptyRegion: return "A região vigiada está vazia."
        }
    }
}

public enum RegionCapture {
    /// Converts a global AppKit rect into the display-local, top-left rect `SCStreamConfiguration.sourceRect` expects.
    public static func displayLocalSourceRect(screenRect: CGRect, screenFrame: CGRect) -> CGRect {
        let clipped = screenRect.intersection(screenFrame)
        guard !clipped.isNull, clipped.width > 0, clipped.height > 0 else { return .null }
        return CGRect(
            x: clipped.minX - screenFrame.minX,
            y: screenFrame.maxY - clipped.maxY,
            width: clipped.width,
            height: clipped.height
        )
    }

    /// Captures only the watched rect of its display, without the cursor and without MiniBox's own windows.
    @MainActor
    public static func captureRegion(_ spec: WatchedRegionSpec) async throws -> CGImage {
        guard let screen = NSScreen.screens.first(where: { $0.displayID == spec.displayID }) else {
            throw RegionCaptureError.displayNotFound
        }
        let source = displayLocalSourceRect(screenRect: spec.screenRect, screenFrame: screen.frame)
        guard !source.isNull else { throw RegionCaptureError.emptyRegion }

        let content: SCShareableContent
        do {
            content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        } catch {
            if !CGPreflightScreenCaptureAccess() { throw ScreenCaptureError.permissionDenied }
            throw ScreenCaptureError.captureFailed(error.localizedDescription)
        }
        guard let display = content.displays.first(where: { $0.displayID == spec.displayID }) else {
            throw RegionCaptureError.displayNotFound
        }
        let currentPID = ProcessInfo.processInfo.processIdentifier
        let ownWindows = content.windows.filter { $0.owningApplication?.processID == currentPID }
        let filter = SCContentFilter(display: display, excludingWindows: ownWindows)
        let scale = screen.backingScaleFactor
        let config = SCStreamConfiguration()
        config.sourceRect = source
        config.width = max(1, Int((source.width * scale).rounded()))
        config.height = max(1, Int((source.height * scale).rounded()))
        config.showsCursor = false
        config.capturesAudio = false
        return try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
    }
}

// MARK: - Active watcher

/// Watches one screen region at a time and alerts the Veto Radar when it stays changed.
@MainActor
public final class RegionWatcherService {
    public typealias CaptureProvider = @MainActor (WatchedRegionSpec) async throws -> CGImage
    public typealias TextRecognizer = @Sendable (CGImage) async -> String?
    public typealias AlertSink = @MainActor (WatchAlertEvent) -> Void
    public typealias Sleeper = @Sendable (TimeInterval) async throws -> Void
    /// Receives the watcher's own status notices (expired, capture failing): title and subtitle.
    public typealias NoticeSink = @MainActor (String, String) -> Void

    public static let shared = RegionWatcherService()
    public static let maxConsecutiveCaptureFailures = 3

    public private(set) var isWatching = false
    public private(set) var activeLabel: String?
    public private(set) var activeSpec: WatchedRegionSpec?
    public private(set) var lastAlert: WatchAlertEvent?
    public private(set) var lastStopReason: WatchStopReason?

    private let requiredConsecutiveMatches: Int
    private let textRecognizer: TextRecognizer
    private let alertSink: AlertSink
    private let sleeper: Sleeper
    private let noticeSink: NoticeSink
    private let now: @MainActor () -> Date
    private var watchTask: Task<Void, Never>?
    private var generation: UInt64 = 0

    public init(
        requiredConsecutiveMatches: Int = 2,
        textRecognizer: @escaping TextRecognizer = { await RegionTextReader.recognizeText(in: $0) },
        alertSink: AlertSink? = nil,
        sleeper: @escaping Sleeper = { try await Task.sleep(nanoseconds: UInt64(max(0, $0) * 1_000_000_000)) },
        noticeSink: NoticeSink? = nil,
        now: @escaping @MainActor () -> Date = { Date() }
    ) {
        self.noticeSink = noticeSink ?? { title, subtitle in
            ToastHUD.shared.show(title: title, subtitle: subtitle, symbolName: "eye.slash",
                                 accent: MiniBoxTheme.signalAmber, duration: 2.5)
        }
        self.requiredConsecutiveMatches = requiredConsecutiveMatches
        self.textRecognizer = textRecognizer
        self.alertSink = alertSink ?? RegionWatcherService.deliverToRadar
        self.sleeper = sleeper
        self.now = now
    }

    /// Starts watching `spec`. A watcher already running is stopped first: only one region is watched at a time.
    public func startWatching(
        spec: WatchedRegionSpec,
        baselineImage: CGImage,
        captureProvider: CaptureProvider? = nil
    ) {
        if isWatching { stop(reason: .replaced) }
        generation &+= 1
        let token = generation
        isWatching = true
        activeLabel = spec.label
        activeSpec = spec
        lastStopReason = nil
        let capture = captureProvider ?? { try await RegionCapture.captureRegion($0) }
        watchTask = Task { @MainActor [weak self] in
            await self?.run(spec: spec, baseline: baselineImage, capture: capture, token: token)
        }
    }

    public func stopWatching() {
        guard isWatching else { return }
        stop(reason: .cancelled)
    }

    /// Waits for the running watch loop to end. Used by callers that must sequence after a watch.
    public func waitUntilStopped() async {
        await watchTask?.value
    }

    private func stop(reason: WatchStopReason) {
        generation &+= 1
        watchTask?.cancel()
        watchTask = nil
        finish(reason)
    }

    private func finish(_ reason: WatchStopReason) {
        isWatching = false
        activeLabel = nil
        activeSpec = nil
        lastStopReason = reason
    }

    private func isCurrent(_ token: UInt64) -> Bool {
        token == generation && !Task.isCancelled
    }

    private func run(spec: WatchedRegionSpec, baseline: CGImage, capture: CaptureProvider, token: UInt64) async {
        let deadline = now().addingTimeInterval(spec.expiresAfterSeconds)
        var tracker = RegionPersistenceTracker(requiredConsecutiveMatches: requiredConsecutiveMatches)
        var failures = 0

        while isCurrent(token) {
            do { try await sleeper(spec.intervalSeconds) } catch { return }
            guard isCurrent(token) else { return }

            if now() >= deadline {
                finish(.expired)
                let minutes = max(1, Int((spec.expiresAfterSeconds / 60).rounded()))
                noticeSink("Vigia encerrada", "\(spec.label) · \(minutes) min sem mudança")
                return
            }

            let sample: CGImage
            do {
                sample = try await capture(spec)
                failures = 0
            } catch {
                guard isCurrent(token) else { return }
                failures += 1
                if failures >= Self.maxConsecutiveCaptureFailures {
                    finish(.captureFailed)
                    noticeSink("Vigia parada", "\(spec.label) · a captura falhou \(failures) vezes seguidas")
                    return
                }
                continue
            }
            guard isCurrent(token) else { return }

            let comparison = RegionChangeDetector.compare(baseline: baseline, current: sample)
            guard tracker.record(comparison) else { continue }

            let beforeOCR = await textRecognizer(baseline)
            let afterOCR = await textRecognizer(sample)
            guard isCurrent(token) else { return }
            let event = WatchAlertEvent(
                label: spec.label,
                changedRatio: comparison.changedRatio,
                beforeOCR: beforeOCR,
                afterOCR: afterOCR,
                detectedAt: now(),
                summaryPTBR: WatchAlertEvent.makeSummaryPTBR(
                    label: spec.label, changedRatio: comparison.changedRatio, beforeOCR: beforeOCR, afterOCR: afterOCR)
            )
            lastAlert = event
            finish(.fired)
            alertSink(event)
            return
        }
    }

    /// Default alert: one Radar card with the literal evidence, plus a toast.
    public static func deliverToRadar(_ event: WatchAlertEvent) {
        var details = ["Região: \(event.label)",
                       "Área alterada: \(String(format: "%.1f", event.changedRatio * 100))%",
                       "Detectado em: \(ISO8601DateFormatter().string(from: event.detectedAt))"]
        details.append("Texto antes (OCR): \(event.beforeOCR ?? "nenhum texto lido")")
        details.append("Texto depois (OCR): \(event.afterOCR ?? "nenhum texto lido")")
        let entity = MiniBoxEntity.text(
            event.summaryPTBR,
            title: "Vigia · \(event.label)",
            details: details.joined(separator: "\n"),
            sourceAppID: "snapshot",
            sourceName: "SnapShot · Vigia"
        )
        let delivered = MiniBoxHandoff.shared.broadcastToTicker(entity)
        ToastHUD.shared.show(
            title: "Vigia: mudança detectada",
            subtitle: delivered ? event.label : "\(event.label) · o Radar está desligado",
            symbolName: "eye.fill",
            accent: MiniBoxTheme.signalAmber,
            duration: 3
        )
    }
}
