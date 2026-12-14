import CoreGraphics
import Foundation
import MiniBoxCore
import Observation
import SwiftUI

// MARK: - Direction D Cinema Darkroom Palette

private enum CinemaDarkroomPalette {
    /// Pure OLED `#050507` darkroom stage background.
    static let oledBackground = Color(red: 5.0 / 255.0, green: 5.0 / 255.0, blue: 7.0 / 255.0)
    /// Ultra-dark translucent ribbon capsule backing.
    static let ribbonGlass = Color(red: 12.0 / 255.0, green: 13.0 / 255.0, blue: 17.0 / 255.0).opacity(0.94)
    /// Elevated control surface (`#14171F`).
    static let controlSurface = Color(red: 20.0 / 255.0, green: 23.0 / 255.0, blue: 31.0 / 255.0)
    /// Active segment fill (`#1D212C`).
    static let activeSegmentSurface = Color(red: 29.0 / 255.0, green: 33.0 / 255.0, blue: 44.0 / 255.0)
    /// Warm white playhead core (`#FFFDF6`).
    static let playheadCore = Color(red: 1.0, green: 0.992, blue: 0.965)
    /// Luminous cinema amber-gold highlight (`#F3C87B`).
    static let warmAmberGlow = Color(red: 0.953, green: 0.784, blue: 0.482)
    /// Soft amber ribbon wash (`#D99D4E`).
    static let warmAmberDeep = Color(red: 0.851, green: 0.616, blue: 0.306)
    /// Crisp white CTA background (`#FFFFFF`) paired exclusively with `Obsidian.darkInk` (`#071013` -> 19.6:1 WCAG).
    static let primaryPillFill = Color.white
    /// Subtle hairline border for darkroom frames and chrome.
    static let hairline = Color.white.opacity(0.10)
    /// Top specular rim for floating cinema glass.
    static let glassRim = LinearGradient(
        stops: [
            .init(color: Color.white.opacity(0.18), location: 0.0),
            .init(color: Color.white.opacity(0.07), location: 0.48),
            .init(color: Color.white.opacity(0.05), location: 1.0)
        ],
        startPoint: .top,
        endPoint: .bottom
    )
}

// MARK: - Shared Interactive Cinema Ruler Track

/// Pure SwiftUI Direction D ruler scrubber track with fine tick marks, privacy-gap cutouts,
/// and a luminous warm-white/amber playhead glow + circular handle.
public struct ReplayTimelineRulerTrack: View {
    public let progress: Double
    public let bounds: (earliest: Date, latest: Date)?
    public let privacyGaps: [ReplayTimelineGap]
    public let isInteractive: Bool
    public let compact: Bool
    public let onScrubProgress: (Double) -> Void
    public let onScrubEnded: ((Double) -> Void)?

    @State private var isDragging = false

    public init(
        progress: Double,
        bounds: (earliest: Date, latest: Date)?,
        privacyGaps: [ReplayTimelineGap] = [],
        isInteractive: Bool = true,
        compact: Bool = false,
        onScrubProgress: @escaping (Double) -> Void,
        onScrubEnded: ((Double) -> Void)? = nil
    ) {
        self.progress = min(1.0, max(0.0, progress))
        self.bounds = bounds
        self.privacyGaps = privacyGaps
        self.isInteractive = isInteractive
        self.compact = compact
        self.onScrubProgress = onScrubProgress
        self.onScrubEnded = onScrubEnded
    }

    public var body: some View {
        GeometryReader { proxy in
            let width = max(proxy.size.width, 1)
            let height = max(proxy.size.height, compact ? 18 : 28)
            let inset: CGFloat = compact ? 7 : 9
            let usableWidth = max(width - inset * 2, 1)
            let handleX = inset + usableWidth * CGFloat(progress)
            let baselineY = height - (compact ? 4 : 7)

            ZStack(alignment: .leading) {
                Canvas { context, size in
                    drawRuler(
                        in: &context,
                        size: size,
                        inset: inset,
                        usableWidth: usableWidth,
                        baselineY: baselineY
                    )
                }

                // Luminous warm-white / amber glow bar + circular scrubber thumb (shown only when timeline is active)
                if isInteractive {
                    let glowSpan = min(usableWidth * 0.24, compact ? 96 : 140)
                    let glowX = max(inset, min(width - inset - glowSpan, handleX - glowSpan * 0.5))
                    Capsule(style: .continuous)
                        .fill(
                            LinearGradient(
                                stops: [
                                    .init(color: CinemaDarkroomPalette.warmAmberDeep.opacity(0.0), location: 0.0),
                                    .init(color: CinemaDarkroomPalette.warmAmberGlow.opacity(0.55), location: 0.30),
                                    .init(color: CinemaDarkroomPalette.playheadCore.opacity(0.95), location: 0.50),
                                    .init(color: CinemaDarkroomPalette.warmAmberGlow.opacity(0.55), location: 0.70),
                                    .init(color: CinemaDarkroomPalette.warmAmberDeep.opacity(0.0), location: 1.0)
                                ],
                                startPoint: .leading,
                                endPoint: .trailing
                            )
                        )
                        .frame(width: glowSpan, height: compact ? 2.0 : 2.5)
                        .position(x: glowX + glowSpan * 0.5, y: baselineY)
                        .shadow(color: CinemaDarkroomPalette.warmAmberGlow.opacity(0.55), radius: 5, x: 0, y: 0)
                        .allowsHitTesting(false)

                    // Luminous circular scrubber thumb
                    let thumbDiameter: CGFloat = compact ? (isDragging ? 11 : 9) : (isDragging ? 13 : 11)
                    ZStack {
                        Circle()
                            .fill(CinemaDarkroomPalette.warmAmberGlow.opacity(isDragging ? 0.45 : 0.30))
                            .frame(width: thumbDiameter + 8, height: thumbDiameter + 8)
                            .blur(radius: 3)

                        Circle()
                            .fill(CinemaDarkroomPalette.playheadCore)
                            .frame(width: thumbDiameter, height: thumbDiameter)
                            .overlay(
                                Circle()
                                    .strokeBorder(CinemaDarkroomPalette.warmAmberGlow.opacity(0.75), lineWidth: 1)
                            )
                            .shadow(color: CinemaDarkroomPalette.warmAmberGlow.opacity(0.65), radius: 6, x: 0, y: 0)
                    }
                    .position(x: handleX, y: baselineY)
                    .allowsHitTesting(false)
                }
            }
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        guard isInteractive else { return }
                        isDragging = true
                        let normalized = Double((value.location.x - inset) / usableWidth)
                        onScrubProgress(min(1.0, max(0.0, normalized)))
                    }
                    .onEnded { value in
                        guard isInteractive else { return }
                        isDragging = false
                        let normalized = Double((value.location.x - inset) / usableWidth)
                        let clamped = min(1.0, max(0.0, normalized))
                        onScrubProgress(clamped)
                        onScrubEnded?(clamped)
                    }
            )
        }
        .frame(height: compact ? 20 : 30)
    }

    private func drawRuler(
        in context: inout GraphicsContext,
        size: CGSize,
        inset: CGFloat,
        usableWidth: CGFloat,
        baselineY: CGFloat
    ) {
        // Hairline rail along the base
        var baseline = Path()
        baseline.move(to: CGPoint(x: inset, y: baselineY))
        baseline.addLine(to: CGPoint(x: inset + usableWidth, y: baselineY))
        context.stroke(baseline, with: .color(Color.white.opacity(0.14)), lineWidth: 1)

        // Compute normalized privacy-gap ranges so tick marks break honestly inside gaps
        let gapRanges: [ClosedRange<Double>]
        if let bounds {
            gapRanges = privacyGaps.map { gap in
                let startP = ReplayTimelineMath.normalizedPosition(for: gap.start, in: bounds)
                let endP = ReplayTimelineMath.normalizedPosition(for: gap.end, in: bounds)
                return min(startP, endP)...max(startP, endP)
            }
        } else {
            gapRanges = []
        }

        // Draw crisp privacy-gap cutouts
        for range in gapRanges {
            let startX = inset + usableWidth * CGFloat(range.lowerBound)
            let endX = inset + usableWidth * CGFloat(range.upperBound)
            let gapWidth = max(4, endX - startX)
            let cutoutRect = CGRect(
                x: startX,
                y: baselineY - (compact ? 7 : 11),
                width: gapWidth,
                height: compact ? 9 : 14
            )
            context.fill(
                Path(roundedRect: cutoutRect, cornerRadius: 2.5),
                with: .color(Color(red: 0.169, green: 0.118, blue: 0.047).opacity(0.88))
            )
            context.stroke(
                Path(roundedRect: cutoutRect, cornerRadius: 2.5),
                with: .color(Color(red: 0.988, green: 0.827, blue: 0.302).opacity(0.45)),
                style: StrokeStyle(lineWidth: 0.75, dash: [2.5, 2.0])
            )
        }

        // Fine Cinema ruler ticks
        let tickSpacing: CGFloat = compact ? 5.0 : 5.5
        let tickCount = max(20, Int((usableWidth / tickSpacing).rounded(.down)))
        let majorHeight: CGFloat = compact ? 8.5 : 12.0
        let minorHeight: CGFloat = compact ? 4.0 : 5.5

        for index in 0...tickCount {
            let p = Double(index) / Double(tickCount)
            if gapRanges.contains(where: { $0.contains(p) }) {
                continue
            }
            let x = inset + usableWidth * CGFloat(p)
            let isMajor = index % 5 == 0
            let h = isMajor ? majorHeight : minorHeight
            let distanceFromPlayhead = abs(p - progress)
            let proximityBoost = max(0, 1.0 - (distanceFromPlayhead / 0.11))

            var tick = Path()
            tick.move(to: CGPoint(x: x, y: baselineY))
            tick.addLine(to: CGPoint(x: x, y: baselineY - h))

            let tickColor: Color
            if isInteractive, proximityBoost > 0.25 {
                tickColor = CinemaDarkroomPalette.warmAmberGlow.opacity(0.40 + 0.55 * proximityBoost)
            } else {
                tickColor = Color.white.opacity(isMajor ? (isInteractive ? 0.34 : 0.22) : (isInteractive ? 0.17 : 0.11))
            }
            context.stroke(tick, with: .color(tickColor), lineWidth: isMajor ? 1.0 : 0.75)
        }
    }
}

// MARK: - 1. Compact Top Cinema Time-Ribbon (Direction D Top Edge Dock)

/// Ultra-thin pure OLED dark glass Time-Ribbon (`VETO REPLAY · −02:45 · LG ULTRAWIDE`)
/// with fine tick marks and a luminous warm-white/amber scrubber handle, designed to dock
/// cleanly at the top edge of the Darkroom Image Studio.
public struct ReplayCompactTimeRibbonView: View {
    @Environment(\.miniboxScale) private var metrics

    public let timestamp: Date
    public let bounds: (earliest: Date, latest: Date)
    public let referenceNow: Date
    public let displayName: String
    public let privacyGaps: [ReplayTimelineGap]
    public let isPrivacyGap: Bool
    public let onScrub: (Date) -> Void
    public let onScrubEnded: ((Date) -> Void)?

    public init(
        timestamp: Date,
        bounds: (earliest: Date, latest: Date),
        referenceNow: Date,
        displayName: String,
        privacyGaps: [ReplayTimelineGap] = [],
        isPrivacyGap: Bool = false,
        onScrub: @escaping (Date) -> Void,
        onScrubEnded: ((Date) -> Void)? = nil
    ) {
        self.timestamp = timestamp
        self.bounds = bounds
        self.referenceNow = referenceNow
        self.displayName = displayName
        self.privacyGaps = privacyGaps
        self.isPrivacyGap = isPrivacyGap
        self.onScrub = onScrub
        self.onScrubEnded = onScrubEnded
    }

    private var relativeLabel: String {
        ReplayTimelineMath.formatRelativeOffset(timestamp: timestamp, referenceNow: referenceNow)
    }

    private var progress: Double {
        ReplayTimelineMath.normalizedPosition(for: timestamp, in: bounds)
    }

    public var body: some View {
        VStack(spacing: metrics.space(4)) {
            HStack(spacing: metrics.space(6)) {
                Text("VETO REPLAY")
                    .font(metrics.font(10.5, weight: .semibold, design: .monospaced))
                    .tracking(1.1)
                    .foregroundStyle(MiniBoxTheme.Obsidian.muted)

                Text("·")
                    .font(metrics.font(10.5, weight: .medium))
                    .foregroundStyle(MiniBoxTheme.Obsidian.faint)

                Text(relativeLabel)
                    .font(metrics.font(10.5, weight: .semibold, design: .monospaced))
                    .monospacedDigit()
                    .foregroundStyle(MiniBoxTheme.Obsidian.ink)

                if !displayName.isEmpty {
                    Text("·")
                        .font(metrics.font(10.5, weight: .medium))
                        .foregroundStyle(MiniBoxTheme.Obsidian.faint)

                    Text(displayName.uppercased())
                        .font(metrics.font(10.5, weight: .medium, design: .monospaced))
                        .tracking(0.9)
                        .foregroundStyle(MiniBoxTheme.Obsidian.muted)
                        .lineLimit(1)
                }

                if isPrivacyGap {
                    Text("·")
                        .font(metrics.font(10.5, weight: .medium))
                        .foregroundStyle(MiniBoxTheme.Obsidian.faint)

                    Text("PRIVACIDADE")
                        .font(metrics.font(10, weight: .semibold, design: .monospaced))
                        .tracking(0.8)
                        .foregroundStyle(MiniBoxTheme.actionToken(for: .warning).foregroundColor)
                }
            }

            ReplayTimelineRulerTrack(
                progress: progress,
                bounds: bounds,
                privacyGaps: privacyGaps,
                isInteractive: true,
                compact: true,
                onScrubProgress: { newProgress in
                    onScrub(ReplayTimelineMath.timestamp(forNormalizedPosition: newProgress, in: bounds))
                },
                onScrubEnded: { finalProgress in
                    onScrubEnded?(ReplayTimelineMath.timestamp(forNormalizedPosition: finalProgress, in: bounds))
                }
            )
        }
        .padding(.horizontal, metrics.space(14))
        .padding(.top, metrics.space(8))
        .padding(.bottom, metrics.space(7))
        .background(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .fill(CinemaDarkroomPalette.ribbonGlass)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .strokeBorder(CinemaDarkroomPalette.glassRim, lineWidth: 1)
                .allowsHitTesting(false)
        )
        .shadow(color: Color.black.opacity(0.45), radius: 14, x: 0, y: 6)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Veto Replay, \(relativeLabel), \(displayName)")
    }
}

// MARK: - Full Time-Machine Scrubber ViewModel

/// Lightweight `@Observable` state adapter for `ReplayScrubberStageView`.
/// Connects in ~10 lines to Track 2's `ReplayCoordinator` while working 100% standalone
/// for offline tests and previews.
@MainActor
@Observable
public final class ReplayScrubberViewModel {
    public var isReplayEnabled: Bool
    public var isRecording: Bool
    public var recordingStatusLabel: String
    public var displays: [ReplayTimelineDisplay]
    public var selectedDisplayID: CGDirectDisplayID?
    public var segmentsByDisplay: [CGDirectDisplayID: [ReplayTimelineSegment]]
    public var selectedTimestamp: Date
    public var referenceNow: Date
    public var isPlaying: Bool = false
    public var previewImage: CGImage?
    public var isLoadingFrame: Bool = false

    public let frameReader: ReplayFrameReader

    @ObservationIgnored private var playbackTask: Task<Void, Never>?
    @ObservationIgnored private var loadTask: Task<Void, Never>?

    public init(
        isReplayEnabled: Bool = true,
        isRecording: Bool = true,
        recordingStatusLabel: String = "Gravando 2 fps HEVC",
        displays: [ReplayTimelineDisplay] = [],
        selectedDisplayID: CGDirectDisplayID? = nil,
        segmentsByDisplay: [CGDirectDisplayID: [ReplayTimelineSegment]] = [:],
        selectedTimestamp: Date = Date(),
        referenceNow: Date = Date(),
        previewImage: CGImage? = nil,
        frameReader: ReplayFrameReader = ReplayFrameReader()
    ) {
        self.isReplayEnabled = isReplayEnabled
        self.isRecording = isRecording
        self.recordingStatusLabel = recordingStatusLabel
        self.displays = displays
        self.selectedDisplayID = selectedDisplayID ?? displays.first?.id
        self.segmentsByDisplay = segmentsByDisplay
        self.selectedTimestamp = selectedTimestamp
        self.referenceNow = referenceNow
        self.previewImage = previewImage
        self.frameReader = frameReader
    }

    public var currentDisplay: ReplayTimelineDisplay? {
        if let selectedDisplayID, let match = displays.first(where: { $0.id == selectedDisplayID }) {
            return match
        }
        return displays.first
    }

    public var currentSegments: [ReplayTimelineSegment] {
        guard let id = currentDisplay?.id else { return [] }
        return segmentsByDisplay[id] ?? []
    }

    public var timelineBounds: (earliest: Date, latest: Date)? {
        ReplayTimelineMath.timelineBounds(segments: currentSegments)
    }

    public var privacyGaps: [ReplayTimelineGap] {
        ReplayTimelineMath.privacyGaps(in: currentSegments)
    }

    public var isAtPrivacyGap: Bool {
        ReplayTimelineMath.isPrivacyGap(timestamp: selectedTimestamp, in: currentSegments)
    }

    public var relativeTimestampLabel: String {
        ReplayTimelineMath.formatRelativeOffset(timestamp: selectedTimestamp, referenceNow: referenceNow)
    }

    public var normalizedProgress: Double {
        guard let bounds = timelineBounds else { return 1.0 }
        return ReplayTimelineMath.normalizedPosition(for: selectedTimestamp, in: bounds)
    }

    public var canExportCurrentFrame: Bool {
        isReplayEnabled && !isAtPrivacyGap && previewImage != nil && currentDisplay != nil
    }

    /// Switches monitors while preserving the exact selected timestamp (`ReplayTimelineMath.preserveTimestampOnDisplaySwitch`).
    public func selectDisplay(_ displayID: CGDirectDisplayID) {
        guard displays.contains(where: { $0.id == displayID }) else { return }
        selectedDisplayID = displayID
        let targetSegments = segmentsByDisplay[displayID] ?? []
        selectedTimestamp = ReplayTimelineMath.preserveTimestampOnDisplaySwitch(
            currentTimestamp: selectedTimestamp,
            targetSegments: targetSegments
        )
        loadCurrentFrame(quality: .scrub)
    }

    /// Updates `selectedTimestamp` during scrubbing and schedules a latest-wins frame decode.
    /// Clears `previewImage` immediately on privacy gaps so a previous frame is NEVER leaked.
    public func scrub(to timestamp: Date, quality: ReplayFrameQuality = .scrub) {
        if let bounds = timelineBounds {
            selectedTimestamp = min(bounds.latest, max(bounds.earliest, timestamp))
        } else {
            selectedTimestamp = timestamp
        }
        loadCurrentFrame(quality: quality)
    }

    /// Steps backward or forward (typically `-0.5` or `+0.5` seconds for 2fps replay frames).
    public func step(by delta: TimeInterval) {
        stopPlayback()
        scrub(to: selectedTimestamp.addingTimeInterval(delta), quality: .fullResolution)
    }

    /// Toggles smooth 2fps replay playback (`Space`).
    public func togglePlayback() {
        if isPlaying {
            stopPlayback()
        } else {
            startPlayback()
        }
    }

    public func stopPlayback() {
        isPlaying = false
        playbackTask?.cancel()
        playbackTask = nil
    }

    private func startPlayback() {
        guard isReplayEnabled, let bounds = timelineBounds else { return }
        if selectedTimestamp >= bounds.latest.addingTimeInterval(-0.25) {
            selectedTimestamp = bounds.earliest
        }
        isPlaying = true
        playbackTask?.cancel()
        playbackTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(500))
                guard !Task.isCancelled, let self, self.isPlaying else { break }
                guard let currentBounds = self.timelineBounds else {
                    self.stopPlayback()
                    break
                }
                let next = self.selectedTimestamp.addingTimeInterval(0.5)
                if next >= currentBounds.latest {
                    self.scrub(to: currentBounds.latest, quality: .fullResolution)
                    self.stopPlayback()
                    break
                }
                self.scrub(to: next, quality: .scrub)
            }
        }
    }

    /// Triggers an asynchronous decode for the current display & timestamp.
    public func loadCurrentFrame(quality: ReplayFrameQuality = .scrub) {
        loadTask?.cancel()
        let segments = currentSegments
        let targetTimestamp = selectedTimestamp

        if !isReplayEnabled || ReplayTimelineMath.isPrivacyGap(timestamp: targetTimestamp, in: segments) {
            previewImage = nil
            isLoadingFrame = false
            let reader = frameReader
            Task { await reader.cancelPendingScrub() }
            return
        }

        guard ReplayTimelineMath.segment(containing: targetTimestamp, in: segments) != nil else {
            previewImage = nil
            isLoadingFrame = false
            return
        }

        isLoadingFrame = true
        let reader = frameReader
        loadTask = Task { @MainActor [weak self] in
            do {
                let decoded = try await reader.loadLatestFrame(at: targetTimestamp, in: segments, quality: quality)
                guard !Task.isCancelled, let self else { return }
                if let decoded {
                    self.previewImage = decoded.image
                } else if self.isAtPrivacyGap {
                    self.previewImage = nil
                }
                self.isLoadingFrame = false
            } catch {
                guard !Task.isCancelled, let self else { return }
                self.isLoadingFrame = false
            }
        }
    }
}

// MARK: - 2. Full Time-Machine Scrubber Stage (Direction D Cinema Darkroom)

/// Full-bleed OLED `#050507` Cinema Darkroom Replay Scrubber Stage:
/// - Top bar: recording status pill (`● Gravando 2 fps HEVC` / `Pausado`) + multi-monitor switcher
/// - Center 80%: crisp preview frame, honest privacy-gap curtain, or 1-click `Ativar Replay` empty state
/// - Bottom cinema scrubber: full ruler with privacy cutouts, `‹` / `▶⏸` / `›` transport,
///   `Recortar este frame` (ghost) + `Abrir no Estúdio IA` (crisp white primary pill)
public struct ReplayScrubberStageView: View {
    @Environment(\.miniboxScale) private var metrics
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @Bindable public var viewModel: ReplayScrubberViewModel
    public var onEnableReplay: (@MainActor () -> Void)?
    public var onCropFrame: (@MainActor (Date, CGDirectDisplayID, CGImage) -> Void)?
    public var onOpenInStudio: (@MainActor (Date, CGDirectDisplayID, CGImage) -> Void)?

    public init(
        viewModel: ReplayScrubberViewModel,
        onEnableReplay: (@MainActor () -> Void)? = nil,
        onCropFrame: (@MainActor (Date, CGDirectDisplayID, CGImage) -> Void)? = nil,
        onOpenInStudio: (@MainActor (Date, CGDirectDisplayID, CGImage) -> Void)? = nil
    ) {
        self.viewModel = viewModel
        self.onEnableReplay = onEnableReplay
        self.onCropFrame = onCropFrame
        self.onOpenInStudio = onOpenInStudio
    }

    public var body: some View {
        VStack(spacing: 0) {
            topBar
                .padding(.horizontal, metrics.space(20))
                .padding(.top, metrics.space(14))
                .padding(.bottom, metrics.space(12))

            centerStage
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .padding(.horizontal, metrics.space(20))

            bottomScrubberDock
                .padding(.horizontal, metrics.space(20))
                .padding(.top, metrics.space(12))
                .padding(.bottom, metrics.space(16))
        }
        .background(CinemaDarkroomPalette.oledBackground)
        .preferredColorScheme(.dark)
    }

    // MARK: - Top Bar

    private var topBar: some View {
        HStack(spacing: metrics.space(12)) {
            recordingStatusPill

            Spacer(minLength: metrics.space(12))

            if !viewModel.displays.isEmpty {
                monitorSwitcher
            }
        }
    }

    private var recordingStatusPill: some View {
        let positive = MiniBoxTheme.actionToken(for: .positive)
        let warning = MiniBoxTheme.actionToken(for: .warning)
        let secondary = MiniBoxTheme.actionToken(for: .secondary)

        let dotColor: Color
        let labelText: String
        let textColor: Color
        let bgColor: Color
        let borderColor: Color

        if !viewModel.isReplayEnabled {
            dotColor = MiniBoxTheme.Obsidian.faint
            labelText = "Replay desativado"
            textColor = secondary.foregroundColor
            bgColor = secondary.backgroundColor
            borderColor = secondary.borderColor
        } else if viewModel.isRecording {
            dotColor = MiniBoxTheme.signalGreen
            labelText = viewModel.recordingStatusLabel
            textColor = positive.foregroundColor
            bgColor = positive.backgroundColor
            borderColor = positive.borderColor
        } else {
            dotColor = warning.foregroundColor
            labelText = "Pausado"
            textColor = warning.foregroundColor
            bgColor = warning.backgroundColor
            borderColor = warning.borderColor
        }

        return HStack(spacing: metrics.space(7)) {
            Circle()
                .fill(dotColor)
                .frame(width: 7, height: 7)
                .shadow(color: viewModel.isReplayEnabled && viewModel.isRecording ? dotColor.opacity(0.65) : .clear, radius: 4)

            Text(labelText)
                .font(metrics.font(11.5, weight: .semibold))
                .foregroundStyle(textColor)
                .lineLimit(1)
        }
        .padding(.horizontal, metrics.space(11))
        .frame(minHeight: metrics.space(28))
        .background(Capsule(style: .continuous).fill(bgColor))
        .overlay(Capsule(style: .continuous).strokeBorder(borderColor, lineWidth: 1))
    }

    private var monitorSwitcher: some View {
        HStack(spacing: metrics.space(3)) {
            ForEach(viewModel.displays) { display in
                let isSelected = viewModel.currentDisplay?.id == display.id
                Button {
                    viewModel.selectDisplay(display.id)
                } label: {
                    HStack(spacing: metrics.space(5)) {
                        Image(systemName: "display")
                            .font(metrics.font(11, weight: isSelected ? .semibold : .medium))
                            .foregroundStyle(isSelected ? CinemaDarkroomPalette.warmAmberGlow : MiniBoxTheme.Obsidian.faint)

                        Text(display.name)
                            .font(metrics.font(12, weight: isSelected ? .semibold : .medium))
                            .foregroundStyle(isSelected ? MiniBoxTheme.Obsidian.ink : MiniBoxTheme.Obsidian.muted)
                            .lineLimit(1)
                    }
                    .padding(.horizontal, metrics.space(11))
                    .frame(minHeight: metrics.space(28))
                    .background(
                        Capsule(style: .continuous)
                            .fill(isSelected ? CinemaDarkroomPalette.activeSegmentSurface : Color.clear)
                    )
                    .overlay(
                        Capsule(style: .continuous)
                            .strokeBorder(
                                isSelected ? Color.white.opacity(0.16) : Color.clear,
                                lineWidth: 1
                            )
                    )
                    .contentShape(Capsule(style: .continuous))
                }
                .buttonStyle(.plain)
                .help("\(display.name) (\(display.resolutionLabel))")
            }
        }
        .padding(metrics.space(3))
        .background(
            Capsule(style: .continuous)
                .fill(CinemaDarkroomPalette.ribbonGlass)
        )
        .overlay(
            Capsule(style: .continuous)
                .strokeBorder(CinemaDarkroomPalette.glassRim, lineWidth: 1)
                .allowsHitTesting(false)
        )
    }

    // MARK: - Center 80% Darkroom Stage

    @ViewBuilder
    private var centerStage: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(Color(red: 9.0 / 255.0, green: 10.0 / 255.0, blue: 13.0 / 255.0))
                .overlay(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .strokeBorder(CinemaDarkroomPalette.hairline, lineWidth: 1)
                )

            if !viewModel.isReplayEnabled {
                replayDisabledEmptyState
            } else if viewModel.isAtPrivacyGap {
                privacyGapCurtain
            } else if let cgImage = viewModel.previewImage {
                previewFrameViewport(cgImage)
            } else if viewModel.currentSegments.isEmpty {
                waitingForFramesEmptyState
            } else {
                loadingFrameState
            }
        }
    }

    private func previewFrameViewport(_ cgImage: CGImage) -> some View {
        ZStack {
            Image(decorative: cgImage, scale: 1.0)
                .resizable()
                .interpolation(.high)
                .aspectRatio(contentMode: .fit)
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(Color.white.opacity(0.08), lineWidth: 1)
                )
                .shadow(color: Color.black.opacity(0.65), radius: 22, x: 0, y: 10)
                .padding(metrics.space(12))

            // Sleek Direction D corner pills (display metadata left, relative offset right)
            VStack {
                HStack {
                    if let display = viewModel.currentDisplay {
                        stageOverlayBadge("\(display.name) · \(display.resolutionLabel)")
                    }
                    Spacer()
                    stageOverlayBadge(viewModel.relativeTimestampLabel, monospaced: true)
                }
                .padding(metrics.space(20))
                Spacer()
            }
            .allowsHitTesting(false)
        }
    }

    private func stageOverlayBadge(_ text: String, monospaced: Bool = false) -> some View {
        Text(text)
            .font(metrics.font(11, weight: .medium, design: monospaced ? .monospaced : .default))
            .monospacedDigit()
            .foregroundStyle(MiniBoxTheme.Obsidian.ink)
            .padding(.horizontal, metrics.space(10))
            .padding(.vertical, metrics.space(5))
            .background(
                Capsule(style: .continuous)
                    .fill(Color.black.opacity(0.66))
            )
            .overlay(
                Capsule(style: .continuous)
                    .strokeBorder(Color.white.opacity(0.14), lineWidth: 1)
            )
    }

    private var privacyGapCurtain: some View {
        let warning = MiniBoxTheme.actionToken(for: .warning)
        return VStack(spacing: metrics.space(12)) {
            ZStack {
                Circle()
                    .fill(warning.backgroundColor)
                    .frame(width: 48, height: 48)
                    .overlay(Circle().strokeBorder(warning.borderColor, lineWidth: 1))

                Image(systemName: "eye.slash")
                    .font(metrics.font(20, weight: .semibold))
                    .foregroundStyle(warning.foregroundColor)
            }

            Text("Pausado por privacidade neste instante")
                .font(metrics.font(15, weight: .semibold))
                .foregroundStyle(MiniBoxTheme.Obsidian.ink)

            Text("Um app protegido ou campo sensível estava ativo — nenhum quadro foi gravado nesta janela.")
                .font(metrics.font(12.5, weight: .regular))
                .foregroundStyle(MiniBoxTheme.Obsidian.muted)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 420)
        }
        .padding(metrics.space(28))
    }

    private var replayDisabledEmptyState: some View {
        VStack(spacing: metrics.space(14)) {
            ZStack {
                Circle()
                    .fill(CinemaDarkroomPalette.controlSurface)
                    .frame(width: 52, height: 52)
                    .overlay(Circle().strokeBorder(CinemaDarkroomPalette.hairline, lineWidth: 1))

                Image(systemName: "clock.arrow.circlepath")
                    .font(metrics.font(22, weight: .medium))
                    .foregroundStyle(CinemaDarkroomPalette.warmAmberGlow)
            }

            VStack(spacing: metrics.space(6)) {
                Text("Volte no tempo em qualquer monitor")
                    .font(metrics.font(16, weight: .semibold))
                    .foregroundStyle(MiniBoxTheme.Obsidian.ink)

                Text("Gravação local em 2 fps HEVC com buffer circular privado no seu Mac. Nada sai da máquina.")
                    .font(metrics.font(12.5, weight: .regular))
                    .foregroundStyle(MiniBoxTheme.Obsidian.muted)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 420)
            }

            Button {
                viewModel.isReplayEnabled = true
                onEnableReplay?()
            } label: {
                HStack(spacing: metrics.space(7)) {
                    Image(systemName: "record.circle")
                        .font(metrics.font(12.5, weight: .semibold))
                    Text("Ativar Replay")
                        .font(metrics.font(13, weight: .semibold))
                }
                .foregroundStyle(MiniBoxTheme.Obsidian.darkInk)
                .padding(.horizontal, metrics.space(18))
                .frame(minHeight: metrics.space(34))
                .background(
                    Capsule(style: .continuous)
                        .fill(CinemaDarkroomPalette.primaryPillFill)
                )
                .shadow(color: Color.white.opacity(0.16), radius: 10, x: 0, y: 3)
            }
            .buttonStyle(.plain)
            .padding(.top, metrics.space(4))
        }
        .padding(metrics.space(28))
    }

    private var waitingForFramesEmptyState: some View {
        VStack(spacing: metrics.space(10)) {
            Image(systemName: "film.stack")
                .font(metrics.font(24, weight: .medium))
                .foregroundStyle(MiniBoxTheme.Obsidian.muted)

            Text("Aguardando os primeiros quadros")
                .font(metrics.font(14.5, weight: .semibold))
                .foregroundStyle(MiniBoxTheme.Obsidian.ink)

            Text("Assim que o Replay gravar o primeiro segmento deste monitor, você poderá voltar no tempo aqui.")
                .font(metrics.font(12, weight: .regular))
                .foregroundStyle(MiniBoxTheme.Obsidian.muted)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 380)
        }
        .padding(metrics.space(24))
    }

    private var loadingFrameState: some View {
        VStack(spacing: metrics.space(10)) {
            ProgressView()
                .controlSize(.small)
                .tint(CinemaDarkroomPalette.warmAmberGlow)
            Text("Decodificando quadro...")
                .font(metrics.font(12, weight: .medium))
                .foregroundStyle(MiniBoxTheme.Obsidian.muted)
        }
    }

    // MARK: - Bottom Cinema Scrubber Dock

    private var bottomScrubberDock: some View {
        VStack(spacing: metrics.space(10)) {
            // Cinema Time-Ribbon full track
            VStack(spacing: metrics.space(5)) {
                HStack {
                    Text(earliestEdgeLabel)
                        .font(metrics.font(10.5, weight: .medium, design: .monospaced))
                        .monospacedDigit()
                        .foregroundStyle(MiniBoxTheme.Obsidian.faint)

                    Spacer()

                    HStack(spacing: metrics.space(6)) {
                        Text("VETO REPLAY")
                            .font(metrics.font(10, weight: .semibold, design: .monospaced))
                            .tracking(1.1)
                            .foregroundStyle(MiniBoxTheme.Obsidian.muted)
                        Text("·")
                            .foregroundStyle(MiniBoxTheme.Obsidian.faint)
                        Text(viewModel.relativeTimestampLabel)
                            .font(metrics.font(11, weight: .semibold, design: .monospaced))
                            .monospacedDigit()
                            .foregroundStyle(MiniBoxTheme.Obsidian.ink)
                        if let display = viewModel.currentDisplay {
                            Text("·")
                                .foregroundStyle(MiniBoxTheme.Obsidian.faint)
                            Text(display.ribbonLabel)
                                .font(metrics.font(10, weight: .medium, design: .monospaced))
                                .tracking(0.9)
                                .foregroundStyle(MiniBoxTheme.Obsidian.muted)
                        }
                    }

                    Spacer()

                    Text(latestEdgeLabel)
                        .font(metrics.font(10.5, weight: .medium, design: .monospaced))
                        .monospacedDigit()
                        .foregroundStyle(MiniBoxTheme.Obsidian.faint)
                }

                ReplayTimelineRulerTrack(
                    progress: viewModel.normalizedProgress,
                    bounds: viewModel.timelineBounds,
                    privacyGaps: viewModel.privacyGaps,
                    isInteractive: viewModel.isReplayEnabled && viewModel.timelineBounds != nil,
                    compact: false,
                    onScrubProgress: { progress in
                        guard let bounds = viewModel.timelineBounds else { return }
                        let ts = ReplayTimelineMath.timestamp(forNormalizedPosition: progress, in: bounds)
                        viewModel.stopPlayback()
                        viewModel.scrub(to: ts, quality: .scrub)
                    },
                    onScrubEnded: { progress in
                        guard let bounds = viewModel.timelineBounds else { return }
                        let ts = ReplayTimelineMath.timestamp(forNormalizedPosition: progress, in: bounds)
                        viewModel.scrub(to: ts, quality: .fullResolution)
                    }
                )
            }
            .padding(.horizontal, metrics.space(14))
            .padding(.vertical, metrics.space(10))
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(CinemaDarkroomPalette.ribbonGlass)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(CinemaDarkroomPalette.glassRim, lineWidth: 1)
                    .allowsHitTesting(false)
            )

            // Transport controls + 2 clean primary/ghost actions
            HStack(spacing: metrics.space(12)) {
                transportControls

                Spacer(minLength: metrics.space(12))

                actionControls
            }
        }
        .animation(reduceMotion ? .easeOut(duration: 0.1) : .easeOut(duration: 0.16), value: viewModel.isPlaying)
    }

    private var transportControls: some View {
        let canNavigate = viewModel.isReplayEnabled && viewModel.timelineBounds != nil
        return HStack(spacing: metrics.space(6)) {
            transportButton(
                symbol: "chevron.left",
                help: "Voltar 500 ms",
                enabled: canNavigate
            ) {
                viewModel.step(by: -0.5)
            }

            Button {
                viewModel.togglePlayback()
            } label: {
                Image(systemName: viewModel.isPlaying ? "pause.fill" : "play.fill")
                    .font(metrics.font(12, weight: .semibold))
                    .foregroundStyle(canNavigate ? MiniBoxTheme.Obsidian.ink : MiniBoxTheme.Obsidian.faint)
                    .frame(width: metrics.space(34), height: metrics.space(32))
                    .background(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(CinemaDarkroomPalette.activeSegmentSurface)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .strokeBorder(Color.white.opacity(0.14), lineWidth: 1)
                    )
            }
            .buttonStyle(.plain)
            .disabled(!canNavigate)
            .keyboardShortcut(.space, modifiers: [])
            .help(viewModel.isPlaying ? "Pausar (Espaço)" : "Reproduzir (Espaço)")

            transportButton(
                symbol: "chevron.right",
                help: "Avançar 500 ms",
                enabled: canNavigate
            ) {
                viewModel.step(by: 0.5)
            }

            Text(formattedWallClock(viewModel.selectedTimestamp))
                .font(metrics.font(11.5, weight: .medium, design: .monospaced))
                .monospacedDigit()
                .foregroundStyle(MiniBoxTheme.Obsidian.muted)
                .padding(.leading, metrics.space(6))
        }
    }

    private func transportButton(symbol: String, help: String, enabled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(metrics.font(12, weight: .semibold))
                .foregroundStyle(enabled ? MiniBoxTheme.Obsidian.ink : MiniBoxTheme.Obsidian.faint)
                .frame(width: metrics.space(30), height: metrics.space(32))
                .background(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(CinemaDarkroomPalette.controlSurface)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .strokeBorder(CinemaDarkroomPalette.hairline, lineWidth: 1)
                )
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .help(help)
    }

    private var actionControls: some View {
        let ready = viewModel.canExportCurrentFrame
        let secondary = MiniBoxTheme.actionToken(for: .secondary)

        return HStack(spacing: metrics.space(8)) {
            Button {
                guard let displayID = viewModel.currentDisplay?.id,
                      let image = viewModel.previewImage else { return }
                onCropFrame?(viewModel.selectedTimestamp, displayID, image)
            } label: {
                HStack(spacing: metrics.space(6)) {
                    Image(systemName: "crop")
                        .font(metrics.font(12, weight: .medium))
                    Text("Recortar este frame")
                        .font(metrics.font(12.5, weight: .medium))
                        .lineLimit(1)
                }
                .foregroundStyle(ready ? secondary.foregroundColor : MiniBoxTheme.Obsidian.faint)
                .padding(.horizontal, metrics.space(14))
                .frame(minHeight: metrics.space(34))
                .background(
                    Capsule(style: .continuous)
                        .fill(secondary.backgroundColor)
                )
                .overlay(
                    Capsule(style: .continuous)
                        .strokeBorder(secondary.borderColor, lineWidth: 1)
                )
            }
            .buttonStyle(.plain)
            .disabled(!ready)
            .help("Abrir este quadro no recorte rápido")

            Button {
                guard let displayID = viewModel.currentDisplay?.id,
                      let image = viewModel.previewImage else { return }
                onOpenInStudio?(viewModel.selectedTimestamp, displayID, image)
            } label: {
                HStack(spacing: metrics.space(6)) {
                    Image(systemName: "sparkles")
                        .font(metrics.font(12, weight: .semibold))
                    Text("Abrir no Estúdio IA")
                        .font(metrics.font(12.5, weight: .semibold))
                        .lineLimit(1)
                }
                .foregroundStyle(ready ? MiniBoxTheme.Obsidian.darkInk : MiniBoxTheme.Obsidian.faint)
                .padding(.horizontal, metrics.space(16))
                .frame(minHeight: metrics.space(34))
                .background(
                    Capsule(style: .continuous)
                        .fill(ready ? CinemaDarkroomPalette.primaryPillFill : CinemaDarkroomPalette.controlSurface)
                )
                .overlay(
                    Capsule(style: .continuous)
                        .strokeBorder(ready ? Color.clear : CinemaDarkroomPalette.hairline, lineWidth: 1)
                )
                .shadow(color: ready ? Color.white.opacity(0.14) : .clear, radius: 10, x: 0, y: 2)
            }
            .buttonStyle(.plain)
            .disabled(!ready)
            .help("Enviar este quadro em resolução nativa para o Estúdio IA")
        }
    }

    private var earliestEdgeLabel: String {
        guard let bounds = viewModel.timelineBounds else { return "−−:−−" }
        return ReplayTimelineMath.formatRelativeOffset(timestamp: bounds.earliest, referenceNow: viewModel.referenceNow)
    }

    private var latestEdgeLabel: String {
        guard let bounds = viewModel.timelineBounds else { return "Agora" }
        return ReplayTimelineMath.formatRelativeOffset(timestamp: bounds.latest, referenceNow: viewModel.referenceNow)
    }

    private func formattedWallClock(_ date: Date) -> String {
        Self.wallClockFormatter.string(from: date)
    }

    private static let wallClockFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm:ss"
        return formatter
    }()
}
