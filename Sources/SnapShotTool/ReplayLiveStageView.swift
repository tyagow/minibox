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
            } else {
                switch coordinator.state {
                case .recording:
                    RecordingStage(coordinator: coordinator, onCropFrame: onCropFrame, onOpenInStudio: onOpenInStudio)
                        .id(coordinator.revision)
                case .failed(let message):
                    Text(message)
                case .paused(let reason):
                    Label(reason, systemImage: "pause.circle")
                case .off, .starting:
                    ProgressView("Iniciando Replay…")
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(.miniboxPageCanvas)
        .foregroundStyle(.white)
        .preferredColorScheme(.dark)
    }
}

// A recording session owns its reader, preview and playback. Dropping the session
// on pause, clear or reconfiguration prevents a previous decode resurfacing.
private struct RecordingStage: View {
    let coordinator: ReplayCoordinator
    let onCropFrame: (CGImage) -> Void
    let onOpenInStudio: (CGImage, String) -> Void
    @State private var viewModel = ReplayScrubberViewModel()

    var body: some View {
        ReplayScrubberStageView(
            viewModel: viewModel,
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
