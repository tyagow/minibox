import CoreGraphics
import Foundation
import MiniBoxCore
import Observation
import SwiftUI

// MARK: - Direction D Cinema Darkroom Palette

private enum CinemaDarkroomPalette {
    /// The deep-navy card of the main window glass (`GlassShell.card`), so Replay's bars read like every other place.
    static let ribbonGlass = MiniBoxTheme.GlassShell.card
    static let controlSurface = Color.white.opacity(0.09)
    static let activeSegmentSurface = Color.white.opacity(0.15)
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
                with: .color(MiniBoxTheme.actionToken(for: .warning).backgroundColor.opacity(0.88))
            )
            context.stroke(
                Path(roundedRect: cutoutRect, cornerRadius: 2.5),
                with: .color(MiniBoxTheme.actionToken(for: .warning).foregroundColor.opacity(0.45)),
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
    public let bounds: (earliest: Date, latest: Date)?
    public let referenceNow: Date
    public let displayName: String
    public let privacyGaps: [ReplayTimelineGap]
    public let isPrivacyGap: Bool
    public let isPlaybackPaused: Bool
    public let onScrub: (Date) -> Void
    public let onScrubEnded: ((Date) -> Void)?

    public init(
        timestamp: Date,
        bounds: (earliest: Date, latest: Date)?,
        referenceNow: Date,
        displayName: String,
        privacyGaps: [ReplayTimelineGap] = [],
        isPrivacyGap: Bool = false,
        isPlaybackPaused: Bool = false,
        onScrub: @escaping (Date) -> Void,
        onScrubEnded: ((Date) -> Void)? = nil
    ) {
        self.timestamp = timestamp
        self.bounds = bounds
        self.referenceNow = referenceNow
        self.displayName = displayName
        self.privacyGaps = privacyGaps
        self.isPrivacyGap = isPrivacyGap
        self.isPlaybackPaused = isPlaybackPaused
        self.onScrub = onScrub
        self.onScrubEnded = onScrubEnded
    }

    private var relativeLabel: String {
        if isPlaybackPaused && referenceNow.timeIntervalSince(timestamp) < 1 { return "Quadro pausado" }
        return bounds == nil ? "−−:−−" : ReplayTimelineMath.formatRelativeOffset(timestamp: timestamp, referenceNow: referenceNow)
    }

    private var progress: Double {
        bounds.map { ReplayTimelineMath.normalizedPosition(for: timestamp, in: $0) } ?? 0
    }

    public var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: metrics.space(6)) {
                if let bounds {
                    Text(ReplayTimelineMath.formatRelativeOffset(timestamp: bounds.earliest, referenceNow: referenceNow))
                    Spacer(minLength: 4)
                }
                if !displayName.isEmpty {
                    Text(displayName)
                    Text("·")
                }
                Text(isPrivacyGap ? "Intervalo sem gravação" : relativeLabel)
                    .foregroundStyle(MiniBoxTheme.Obsidian.ink)
                if bounds != nil {
                    Spacer(minLength: 4)
                    Text(referenceNow, format: .dateTime.hour(.twoDigits(amPM: .omitted)).minute().second())
                }
            }
            .font(metrics.font(12, weight: .medium, design: .monospaced))
            .foregroundStyle(MiniBoxTheme.Obsidian.ink)
            .lineLimit(1)
            .minimumScaleFactor(0.8)

            ReplayTimelineRulerTrack(
                progress: progress,
                bounds: bounds,
                privacyGaps: privacyGaps,
                isInteractive: bounds != nil,
                compact: true,
                onScrubProgress: { newProgress in
                    guard let bounds else { return }
                    onScrub(ReplayTimelineMath.timestamp(forNormalizedPosition: newProgress, in: bounds))
                },
                onScrubEnded: { finalProgress in
                    guard let bounds else { return }
                    onScrubEnded?(ReplayTimelineMath.timestamp(forNormalizedPosition: finalProgress, in: bounds))
                }
            )
        }
        .padding(.horizontal, metrics.space(14))
        .padding(.top, metrics.space(8))
        .padding(.bottom, metrics.space(7))
        .background(
            RoundedRectangle(cornerRadius: metrics.corner(MiniBoxTheme.Radius.panel), style: .continuous)
                .fill(CinemaDarkroomPalette.ribbonGlass)
        )
        .overlay(
            RoundedRectangle(cornerRadius: metrics.corner(MiniBoxTheme.Radius.panel), style: .continuous)
                .strokeBorder(CinemaDarkroomPalette.glassRim, lineWidth: 1)
                .allowsHitTesting(false)
        )
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Veto Replay, \(relativeLabel), \(displayName)")
    }
}

public struct ReplayScrubberStageView: View {
    @Environment(\.miniboxScale) private var metrics
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.miniboxIsGlassShell) private var isGlassShell

    @Bindable public var viewModel: ReplayScrubberViewModel
    private let retentionMinutes: Int?
    private let onToggleRecording: (@MainActor () -> Void)?
    public var onEnableReplay: (@MainActor () -> Void)?
    public var onCropFrame: (@MainActor (Date, CGDirectDisplayID, CGImage) -> Void)?
    public var onOpenInStudio: (@MainActor (Date, CGDirectDisplayID, CGImage) -> Void)?
    /// Replay search: the magnifier opens it; the mark outlines the found words on the frame it opened.
    var onSearch: (@MainActor () -> Void)?
    var searchMark: ReplaySearchMark?

    public init(
        viewModel: ReplayScrubberViewModel,
        retentionMinutes: Int? = nil,
        onEnableReplay: (@MainActor () -> Void)? = nil,
        onToggleRecording: (@MainActor () -> Void)? = nil,
        onCropFrame: (@MainActor (Date, CGDirectDisplayID, CGImage) -> Void)? = nil,
        onOpenInStudio: (@MainActor (Date, CGDirectDisplayID, CGImage) -> Void)? = nil
    ) {
        self.viewModel = viewModel
        self.retentionMinutes = retentionMinutes
        self.onEnableReplay = onEnableReplay
        self.onToggleRecording = onToggleRecording
        self.onCropFrame = onCropFrame
        self.onOpenInStudio = onOpenInStudio
    }

    public var body: some View {
        VStack(spacing: metrics.space(14)) {
            if viewModel.isReplayEnabled { topBar }
            centerStage.frame(maxWidth: .infinity, maxHeight: .infinity)
            if viewModel.isReplayEnabled {
                timeRibbon
                bottomActions
            }
        }
        .padding(.horizontal, metrics.space(20))
        .padding(.vertical, metrics.space(14))
        .background {
            // Inside the main window its glass is already behind the stage (and follows Estilo e tema).
            // Anywhere else the stage wears the same window glass.
            if !isGlassShell { MiniBoxGlassBackdrop(.window, blurs: false) }
        }
        .preferredColorScheme(.dark)
    }

    private var spring: Animation? {
        reduceMotion ? nil : MiniBoxTheme.Motion.settle
    }

    private var topBar: some View {
        HStack(spacing: metrics.space(12)) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: metrics.space(5)) {
                    mode("Todas", "rectangle.grid.2x2", selected: viewModel.showsAll) {
                        viewModel.selectDisplay(nil)
                    }
                    ForEach(viewModel.displays) { display in
                        mode(display.name, "display", display: display, selected: viewModel.selectedDisplayID == display.id) {
                            viewModel.selectDisplay(display.id)
                        }
                    }
                    mode("Onde está o cursor", "cursorarrow.motionlines", selected: viewModel.followsCursor) {
                        viewModel.selectCursor()
                    }
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            if viewModel.followsCursor {
                Button {
                    withAnimation(spring) { viewModel.zoomCursor.toggle() }
                } label: {
                    Label(viewModel.zoomCursor ? "Zoom no cursor" : "Tela inteira",
                          systemImage: viewModel.zoomCursor ? "plus.magnifyingglass" : "rectangle.expand.vertical")
                        .font(metrics.font(12, weight: .semibold))
                        .padding(.horizontal, metrics.space(12))
                        .frame(minHeight: metrics.space(36))
                        .background(Color.white.opacity(0.10), in: Capsule())
                }
                .buttonStyle(.plain)
                .fixedSize()
                .miniBoxTooltip(viewModel.zoomCursor ? "Mostrar tela inteira" : "Aplicar zoom no cursor", side: .bottom)
            }
            if let onSearch {
                Button(action: onSearch) {
                    Image(systemName: "magnifyingglass").font(metrics.font(14, weight: .semibold))
                        .frame(width: metrics.space(36), height: metrics.space(36))
                        .background(Color.white.opacity(0.10), in: Circle())
                }
                .buttonStyle(.plain)
                .anchorPreference(key: ReplaySearchAnchorKey.self, value: .bounds) { $0 }
                .miniBoxIconLabel(name: "Buscar no Replay", shortcut: "⌘F", side: .bottom)
            }
            recordingStatus
        }
        .foregroundStyle(MiniBoxTheme.Obsidian.ink)
        .padding(metrics.space(8))
        .background(glassPanel)
        .miniBoxWindowDragHandle(zoomOnDoubleClick: true)
    }

    private var glassPanel: some View {
        RoundedRectangle(cornerRadius: MiniBoxTheme.Radius.panel, style: .continuous)
            .fill(CinemaDarkroomPalette.ribbonGlass)
            .overlay(MiniBoxTheme.GlassShell.sheen.clipShape(RoundedRectangle(cornerRadius: MiniBoxTheme.Radius.panel)))
            .overlay(RoundedRectangle(cornerRadius: MiniBoxTheme.Radius.panel).strokeBorder(MiniBoxTheme.GlassShell.cardRim, lineWidth: 1))
    }

    private var recordingStatus: some View {
        let count = viewModel.displays.count
        let title = count == 1 ? "Gravando 1 tela" : "Gravando \(count) telas"
        let recording = viewModel.isRecording
        let action = recording ? "Pausar gravação" : "Retomar gravação"
        let ink = MiniBoxTheme.actionToken(for: recording ? .positive : .warning).foregroundColor
        return HStack(spacing: metrics.space(8)) {
            Label(recording ? title : "Gravação pausada", systemImage: recording ? "record.circle" : "pause.circle")
                .font(metrics.font(12, weight: .semibold))
                .foregroundStyle(ink)
            if let onToggleRecording {
                Button(action: onToggleRecording) {
                    HStack(spacing: metrics.space(5)) {
                        Image(systemName: recording ? "pause.fill" : "record.circle")
                        Text(recording ? "Pausar gravação" : "Retomar")
                    }
                    .font(metrics.font(12, weight: .semibold))
                    .foregroundStyle(MiniBoxTheme.Obsidian.ink)
                    .padding(.horizontal, metrics.space(10))
                    .frame(minHeight: metrics.space(34))
                    .background(.white.opacity(0.10), in: Capsule())
                    .overlay(Capsule().strokeBorder(MiniBoxTheme.GlassShell.cardRim))
                }
                .buttonStyle(.plain)
                .accessibilityLabel(action)
                .miniBoxTooltip(action + " em todas as telas", side: .bottom)
            }
        }
        .fixedSize()
    }

    private func mode(_ title: String, _ symbol: String, display: ReplayTimelineDisplay? = nil,
                      selected: Bool, action: @escaping () -> Void) -> some View {
        Button {
            withAnimation(spring) { action() }
        } label: {
            HStack(spacing: metrics.space(6)) {
                if let display, let image = viewModel.isRecording ? viewModel.liveImages[display.id] : viewModel.image(for: display.id) {
                    Image(decorative: image, scale: 1).resizable().scaledToFit()
                        .frame(width: metrics.space(54), height: metrics.space(34))
                        .clipShape(RoundedRectangle(cornerRadius: MiniBoxTheme.Radius.card))
                } else {
                    Image(systemName: symbol).font(metrics.font(16, weight: .medium))
                        .frame(width: display == nil ? nil : metrics.space(54))
                }
                if display != nil {
                    Circle().fill(viewModel.isRecording ? MiniBoxTheme.signalGreen : MiniBoxTheme.signalAmber)
                        .frame(width: 7, height: 7)
                }
                Text(title).font(metrics.font(12.5, weight: .semibold)).lineLimit(1)
            }
            .padding(.horizontal, metrics.space(9))
            .frame(minHeight: metrics.space(48))
            .background(.white.opacity(selected ? 0.18 : 0.035), in: RoundedRectangle(cornerRadius: MiniBoxTheme.Radius.card))
            .overlay(RoundedRectangle(cornerRadius: MiniBoxTheme.Radius.card).strokeBorder(selected ? SnapShotPage.color : .white.opacity(0.1)))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .miniBoxTooltip(display.map { "Ver \($0.name) · \($0.resolutionLabel)" } ?? title, side: .bottom)
    }

    var timeRibbon: ReplayCompactTimeRibbonView {
        ReplayCompactTimeRibbonView(
            timestamp: viewModel.selectedTimestamp,
            bounds: viewModel.isReplayEnabled ? viewModel.timelineBounds : nil,
            referenceNow: viewModel.referenceNow,
            displayName: viewModel.showsAll ? "Todas as telas" : viewModel.currentDisplay?.name ?? "",
            privacyGaps: viewModel.privacyGaps,
            isPrivacyGap: viewModel.isAtPrivacyGap,
            isPlaybackPaused: !viewModel.isLive && !viewModel.isPlaying,
            onScrub: { timestamp in
                viewModel.stopPlayback()
                viewModel.scrub(to: timestamp, quality: .scrub)
            },
            onScrubEnded: { viewModel.scrub(to: $0, quality: .fullResolution) }
        )
    }

    @ViewBuilder
    private var centerStage: some View {
        if !viewModel.isReplayEnabled {
            replayDisabledEmptyState
        } else if viewModel.followsCursor && viewModel.pointer == nil {
            Label("Sem posição do cursor neste instante", systemImage: "cursorarrow").modifier(StateCard(panel: glassPanel))
        } else if viewModel.isAtPrivacyGap {
            privacyGapCurtain
        } else if viewModel.showsAll && viewModel.displays.count > 1 {
            mosaic
        } else if let image = viewModel.previewImage {
            ReplayCamera(image: image, point: viewModel.followsCursor ? viewModel.pointer?.location : nil,
                         zoom: viewModel.followsCursor && viewModel.zoomCursor, mark: searchOutline)
        } else if viewModel.isLoadingFrame {
            loadingFrameState
        } else if viewModel.isLive {
            waitingForFramesEmptyState
        } else {
            Label("Sem quadro neste instante", systemImage: "film").modifier(StateCard(panel: glassPanel))
        }
    }

    /// The found words, while the playhead stays on the frame the search opened.
    private var searchOutline: CGRect? {
        guard let searchMark, !viewModel.followsCursor, viewModel.currentDisplay?.id == searchMark.displayID,
              abs(viewModel.selectedTimestamp.timeIntervalSince(searchMark.time)) < 0.75 else { return nil }
        return searchMark.box
    }

    private var mosaic: some View {
        // Give a lone ultrawide the full row when there is an odd display count.
        let screens = viewModel.displays.sorted { Double($0.width) / Double(max($0.height, 1)) < Double($1.width) / Double(max($1.height, 1)) }
        let split = (screens.count + 1) / 2
        return GeometryReader { proxy in
            let gap = metrics.space(16)
            let height = (proxy.size.height - gap) / 2
            VStack(spacing: gap) {
                screenRow(screens.prefix(split)).frame(height: height)
                screenRow(screens.dropFirst(split)).frame(height: height)
            }
            .frame(width: proxy.size.width)
        }
    }

    private func screenRow(_ screens: ArraySlice<ReplayTimelineDisplay>) -> some View {
        HStack(spacing: metrics.space(16)) {
            ForEach(screens) { display in
                Button {
                    withAnimation(spring) { viewModel.selectDisplay(display.id) }
                } label: {
                    VStack(spacing: metrics.space(7)) {
                        if let image = viewModel.image(for: display.id) {
                            ReplayCamera(image: image, point: nil, zoom: false)
                        } else {
                            Label("Sem quadro", systemImage: "display")
                                .frame(maxWidth: .infinity, maxHeight: .infinity)
                        }
                        Text(display.name).font(metrics.font(12, weight: .semibold))
                            .padding(.horizontal, metrics.space(12)).frame(minHeight: metrics.space(26))
                            .background(CinemaDarkroomPalette.ribbonGlass, in: Capsule())
                    }
                    .foregroundStyle(MiniBoxTheme.Obsidian.ink)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .miniBoxTooltip("Ampliar \(display.name)", side: .top)
            }
        }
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

            Text("Sem gravação neste instante")
                .font(metrics.font(15, weight: .semibold))
                .foregroundStyle(MiniBoxTheme.Obsidian.ink)

            Text("A gravação estava pausada. Escolha outro instante na linha do tempo.")
                .font(metrics.font(12.5, weight: .regular))
                .foregroundStyle(MiniBoxTheme.Obsidian.muted)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 420)
        }
        .padding(metrics.space(28))
        .background(glassPanel)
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

                Text(retentionMinutes.map { "Gravação local em todas as telas, sem áudio, por até \($0) min." } ?? "Gravação local em todas as telas, sem áudio. Nada sai do seu Mac.")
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
        .background(glassPanel)
    }

    private var waitingForFramesEmptyState: some View {
        VStack(spacing: metrics.space(10)) {
            Image(systemName: "film.stack")
                .font(metrics.font(24, weight: .medium))
                .foregroundStyle(MiniBoxTheme.Obsidian.muted)

            Text("Aguardando os primeiros quadros")
                .font(metrics.font(14.5, weight: .semibold))
                .foregroundStyle(MiniBoxTheme.Obsidian.ink)

            Text("A prévia aparecerá assim que a tela enviar o primeiro quadro.")
                .font(metrics.font(12, weight: .regular))
                .foregroundStyle(MiniBoxTheme.Obsidian.muted)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 380)
        }
        .padding(metrics.space(24))
        .background(glassPanel)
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
        .modifier(StateCard(panel: glassPanel))
    }

    // MARK: - Playback and frame actions

    private var bottomActions: some View {
        HStack(spacing: metrics.space(12)) {
            transportControls
            Spacer(minLength: metrics.space(12))
            if viewModel.showsAll && viewModel.displays.count > 1 {
                Text("Clique em uma tela para ampliá-la")
                    .font(metrics.font(12, weight: .medium))
                    .lineLimit(1)
            } else {
                actionControls
            }
        }
        .foregroundStyle(MiniBoxTheme.Obsidian.ink)
        .padding(metrics.space(10))
        .background(glassPanel)
        .animation(spring, value: viewModel.isPlaying)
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
            .keyboardShortcut(.leftArrow, modifiers: [])

            Button {
                viewModel.togglePlayback()
            } label: {
                Image(systemName: viewModel.isPlaying || viewModel.isLive ? "pause.fill" : "play.fill")
                    .font(metrics.font(12, weight: .semibold))
                    .foregroundStyle(canNavigate ? MiniBoxTheme.Obsidian.ink : MiniBoxTheme.Obsidian.faint)
                    .frame(width: metrics.space(34), height: metrics.space(32))
                    .background(
                        RoundedRectangle(cornerRadius: MiniBoxTheme.Radius.card, style: .continuous)
                            .fill(CinemaDarkroomPalette.activeSegmentSurface)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: MiniBoxTheme.Radius.card, style: .continuous)
                            .strokeBorder(Color.white.opacity(0.14), lineWidth: 1)
                    )
            }
            .buttonStyle(.plain)
            .disabled(!canNavigate && !viewModel.isLive)
            .keyboardShortcut(.space, modifiers: [])
            .miniBoxIconLabel(name: viewModel.isPlaying || viewModel.isLive ? "Pausar" : "Reproduzir", shortcut: "Espaço")

            transportButton(
                symbol: "chevron.right",
                help: "Avançar 500 ms",
                enabled: canNavigate
            ) {
                viewModel.step(by: 0.5)
            }
            .keyboardShortcut(.rightArrow, modifiers: [])

            Text(formattedWallClock(viewModel.selectedTimestamp))
                .font(metrics.font(11.5, weight: .medium, design: .monospaced))
                .monospacedDigit()
                .foregroundStyle(MiniBoxTheme.Obsidian.ink)
                .padding(.leading, metrics.space(6))

            if !viewModel.isLive && !viewModel.isPlaying {
                Text("Reprodução pausada")
                    .font(metrics.font(12, weight: .semibold))
                    .foregroundStyle(MiniBoxTheme.actionToken(for: .warning).foregroundColor)
                    .lineLimit(1)
            }
            if viewModel.isRecording {
                liveButton
            }
        }
    }

    private var liveButton: some View {
        let live = viewModel.isLive
        let token = MiniBoxTheme.actionToken(for: live ? .positive : .primaryMint)
        return Button { viewModel.returnToLive() } label: {
            Label(live ? "AO VIVO" : "Voltar ao vivo", systemImage: "dot.radiowaves.left.and.right")
                .font(metrics.font(12, weight: .semibold))
                .foregroundStyle(token.foregroundColor)
                .padding(.horizontal, metrics.space(12))
                .frame(minHeight: metrics.space(32))
                .background(token.backgroundColor, in: Capsule())
                .overlay(Capsule().strokeBorder(token.borderColor))
        }
        .buttonStyle(.plain)
        .fixedSize()
        .keyboardShortcut("l", modifiers: [])
        .miniBoxTooltip("Voltar ao vivo (L)", side: .top)
    }

    private func transportButton(symbol: String, help: String, enabled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(metrics.font(12, weight: .semibold))
                .foregroundStyle(enabled ? MiniBoxTheme.Obsidian.ink : MiniBoxTheme.Obsidian.faint)
                .frame(width: metrics.space(30), height: metrics.space(32))
                .background(
                    RoundedRectangle(cornerRadius: MiniBoxTheme.Radius.card, style: .continuous)
                        .fill(CinemaDarkroomPalette.controlSurface)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: MiniBoxTheme.Radius.card, style: .continuous)
                        .strokeBorder(CinemaDarkroomPalette.hairline, lineWidth: 1)
                )
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .miniBoxIconLabel(name: help, shortcut: symbol == "chevron.left" ? "←" : "→")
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
                    Text("Recortar")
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
            .miniBoxTooltip("Abrir este quadro no recorte rápido", side: .top)

            Button {
                guard let displayID = viewModel.currentDisplay?.id,
                      let image = viewModel.previewImage else { return }
                onOpenInStudio?(viewModel.selectedTimestamp, displayID, image)
            } label: {
                HStack(spacing: metrics.space(6)) {
                    Image(systemName: "sparkles")
                        .font(metrics.font(12, weight: .semibold))
                    Text("Abrir no Estúdio")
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
            .miniBoxTooltip("Enviar este quadro em resolução nativa para o Estúdio IA", side: .top)
        }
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

/// Transform the fitted image, so the camera never reveals a margin at screen edges.
/// A short Replay state on the same glass card as the bars, so its words stay legible at every Estilo e tema step.
private struct StateCard<Panel: View>: ViewModifier {
    let panel: Panel
    @Environment(\.miniboxScale) private var metrics

    func body(content: Content) -> some View {
        content.padding(.horizontal, metrics.space(18)).padding(.vertical, metrics.space(14))
            .foregroundStyle(MiniBoxTheme.Obsidian.ink)
            .background(panel)
    }
}

private struct ReplayCamera: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let image: CGImage
    let point: CGPoint?
    let zoom: Bool
    var mark: CGRect?

    var body: some View {
        let ratio = CGFloat(image.width) / CGFloat(image.height)
        GeometryReader { proxy in
            let size = proxy.size
            let factor: CGFloat = zoom ? 2 : 1
            let target = point ?? CGPoint(x: 0.5, y: 0.5)
            let x = offset(target.x, factor: factor) * size.width
            let y = offset(target.y, factor: factor) * size.height
            ZStack(alignment: .topLeading) {
                Image(decorative: image, scale: 1).resizable()
                    .frame(width: size.width * factor, height: size.height * factor)
                    .offset(x: x, y: y)
                if let mark {
                    RoundedRectangle(cornerRadius: MiniBoxTheme.Radius.small).strokeBorder(MiniBoxTheme.PlaceAccent.snapshot.color, lineWidth: 2)
                        .frame(width: mark.width * size.width * factor + 8, height: mark.height * size.height * factor + 6)
                        .offset(x: mark.minX * size.width * factor + x - 4, y: mark.minY * size.height * factor + y - 3)
                        .shadow(color: .black.opacity(0.5), radius: 3)
                        .allowsHitTesting(false)
                }
                if let point {
                    Image(systemName: "cursorarrow")
                        .font(.system(size: 22, weight: .bold))  // fixed: pointer drawn on a screen picture, sized to the picture not the reading scale
                        .foregroundStyle(.white)
                        .shadow(color: .black, radius: 2)
                        .offset(x: point.x * size.width * factor + x, y: point.y * size.height * factor + y)
                }
            }
            .animation(reduceMotion ? nil : MiniBoxTheme.Motion.settle, value: target)
            .animation(reduceMotion ? nil : MiniBoxTheme.Motion.settle, value: zoom)
        }
        .aspectRatio(ratio, contentMode: .fit)
        .clipShape(RoundedRectangle(cornerRadius: MiniBoxTheme.Radius.panel))
        .overlay(RoundedRectangle(cornerRadius: MiniBoxTheme.Radius.panel).strokeBorder(MiniBoxTheme.GlassShell.cardRim))
    }

    private func offset(_ value: CGFloat, factor: CGFloat) -> CGFloat {
        min(0, max(1 - factor, 0.5 - value * factor))
    }
}
