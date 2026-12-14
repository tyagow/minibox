import CoreGraphics
import Foundation
import MiniBoxCore
import SwiftUI

/// Live bridge binding `ReplayCoordinator.shared` (hardware HEVC multi-monitor ring buffer)
/// to `ReplayScrubberStageView` (Direction D Cinema Darkroom Time-Machine UI).
@MainActor
struct ReplayLiveStageView: View {
    let onCropFrame: (CGImage) -> Void
    let onOpenInStudio: (CGImage, String) -> Void

    @State private var viewModel = ReplayScrubberViewModel()
    private var coordinator: ReplayCoordinator { .shared }

    var body: some View {
        Group {
            if !coordinator.settings.enabled {
                ReplayScrubberStageView(
                    viewModel: ReplayScrubberViewModel(isReplayEnabled: false, isRecording: false),
                    retentionMinutes: coordinator.settings.minutes,
                    onEnableReplay: {
                        var settings = coordinator.settings
                        settings.enabled = true
                        coordinator.apply(settings)
                    }
                )
            } else if coordinator.state == .recording || coordinator.reviewingPausedRecording {
                RecordingStage(coordinator: coordinator, onCropFrame: onCropFrame,
                               onOpenInStudio: onOpenInStudio, viewModel: viewModel)
                    .id(coordinator.revision)
            } else {
                switch coordinator.state {
                case .failed(let message):
                    ReplayStateNotice(symbol: "exclamationmark.triangle", text: message, tone: .warning)
                case .paused(let reason):
                    ReplayStateNotice(symbol: "pause.circle", text: reason)
                case .recording, .off, .starting:
                    ReplayStateNotice(symbol: nil, text: "Iniciando Replay…")
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(.miniboxPageCanvas)
        .foregroundStyle(MiniBoxTheme.Obsidian.ink)
        .preferredColorScheme(.dark)
    }
}

/// Replay starting, paused or failed: one line on the main window's glass card, never bare text on black.
struct ReplayStateNotice: View {
    enum Tone { case normal, warning }

    let symbol: String?
    let text: String
    var tone: Tone = .normal

    @Environment(\.miniboxScale) private var metrics

    var body: some View {
        HStack(spacing: metrics.space(10)) {
            if let symbol {
                Image(systemName: symbol).font(metrics.font(15, weight: .semibold))
                    .foregroundStyle(tone == .warning ? MiniBoxTheme.actionToken(for: .warning).foregroundColor : MiniBoxTheme.Obsidian.muted)
            } else {
                ProgressView().controlSize(.small)
            }
            Text(text).font(metrics.font(13, weight: .medium)).foregroundStyle(MiniBoxTheme.Obsidian.ink)
                .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, metrics.space(16))
        .frame(minHeight: metrics.space(44))
        .frame(maxWidth: metrics.space(520))
        .background(MiniBoxTheme.GlassShell.card, in: RoundedRectangle(cornerRadius: MiniBoxTheme.Radius.panel, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: MiniBoxTheme.Radius.panel, style: .continuous)
            .strokeBorder(MiniBoxTheme.GlassShell.cardRim, lineWidth: 1))
        .accessibilityElement(children: .combine)
    }
}

// Keep the playhead across recorder changes. Disconnect drops the old session’s
// images and pending decodes, including when the privacy guard takes over.
private struct RecordingStage: View {
    let coordinator: ReplayCoordinator
    let onCropFrame: (CGImage) -> Void
    let onOpenInStudio: (CGImage, String) -> Void
    let viewModel: ReplayScrubberViewModel

    var body: some View {
        ReplayScrubberStageView(
            viewModel: viewModel,
            onToggleRecording: { coordinator.toggleRecordingPause() },
            onCropFrame: { _, _, image in
                onCropFrame(image)
            },
            onOpenInStudio: { timestamp, displayID, image in
                let displayName = viewModel.displays.first(where: { $0.id == displayID })?.name ?? "Replay"
                let offset = ReplayTimelineMath.formatRelativeOffset(timestamp: timestamp, referenceNow: viewModel.referenceNow)
                onOpenInStudio(image, "Veto Replay · \(displayName) · \(offset)")
            }
        )
        .task { await viewModel.follow(coordinator) }
        .onDisappear { viewModel.disconnect() }
    }
}
