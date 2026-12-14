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
                VStack(spacing: 16) {
                    Image(systemName: "clock.arrow.circlepath").font(.system(size: 36, weight: .light))
                    Text("Volte no tempo em qualquer monitor").font(.headline)
                    Text("Gravação local, sem áudio, por até \(coordinator.settings.minutes) min.")
                        .foregroundStyle(.secondary)
                    Button {
                        var settings = coordinator.settings
                        settings.enabled = true
                        coordinator.apply(settings)
                    } label: {
                        Label("Ligar Replay (2 fps HEVC)", systemImage: "record.circle")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(.black).padding(.horizontal, 18).frame(height: 36)
                            .background(.white, in: Capsule())
                    }
                    .buttonStyle(.plain)
                }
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
        .background(Color(red: 5 / 255, green: 5 / 255, blue: 7 / 255))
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
    @State private var sealed = false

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
        .task(id: coordinator.indexRevision) {
            if !sealed {
                sealed = true
                try? await coordinator.sealCurrentSegments()
            }
            await refreshFromCoordinator()
        }
        .onChange(of: coordinator.settings.minutes, initial: true) { _, minutes in
            viewModel.recordingStatusLabel = "Gravando 2 fps HEVC · \(minutes) min"
        }
        .onDisappear {
            viewModel.stopPlayback()
            viewModel.segmentsByDisplay = [:]
            viewModel.loadCurrentFrame()
        }
    }

    private func refreshFromCoordinator() async {
        let rawSegments = await coordinator.allSegments()
        guard !Task.isCancelled, coordinator.state == .recording else { return }
        let displays = coordinator.displays.map { d in
            ReplayTimelineDisplay(id: CGDirectDisplayID(d.displayID), name: d.name, width: d.width, height: d.height)
        }
        var byDisplay: [CGDirectDisplayID: [ReplayTimelineSegment]] = [:]
        let uuidToCGID = Dictionary(coordinator.displays.map { ($0.id, CGDirectDisplayID($0.displayID)) },
                                    uniquingKeysWith: { first, _ in first })
        for seg in rawSegments {
            guard let cgID = uuidToCGID[seg.displayID] else { continue }
            byDisplay[cgID, default: []].append(
                ReplayTimelineSegment(id: seg.id.uuidString, displayID: cgID, url: seg.url, start: seg.start, end: seg.end)
            )
        }
        for key in byDisplay.keys {
            byDisplay[key]?.sort { $0.start < $1.start }
        }

        viewModel.displays = displays
        if viewModel.selectedDisplayID == nil || !displays.contains(where: { $0.id == viewModel.selectedDisplayID }) {
            viewModel.selectedDisplayID = displays.first?.id
        }
        viewModel.segmentsByDisplay = byDisplay
        viewModel.referenceNow = Date()
        if let activeID = viewModel.selectedDisplayID,
           let bounds = ReplayTimelineMath.timelineBounds(segments: byDisplay[activeID] ?? []) {
            let clamped = min(max(viewModel.selectedTimestamp, bounds.earliest), bounds.latest)
            if clamped != viewModel.selectedTimestamp { viewModel.previewImage = nil }
            viewModel.scrub(to: clamped, quality: .fullResolution)
        } else {
            viewModel.stopPlayback()
            viewModel.loadCurrentFrame()
        }
    }
}
