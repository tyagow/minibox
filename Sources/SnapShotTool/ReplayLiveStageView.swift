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
                    Text(message)
                case .paused(let reason):
                    Label(reason, systemImage: "pause.circle")
                case .recording, .off, .starting:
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
