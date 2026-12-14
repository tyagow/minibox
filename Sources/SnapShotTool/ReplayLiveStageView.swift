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

    @State private var viewModel = ReplayScrubberViewModel(
        isReplayEnabled: false,
        isRecording: false,
        recordingStatusLabel: "Replay desativado"
    )

    private var coordinator: ReplayCoordinator { .shared }

    var body: some View {
        ReplayScrubberStageView(
            viewModel: viewModel,
            onEnableReplay: {
                var next = coordinator.settings
                next.enabled = true
                coordinator.apply(next)
                Task { await refreshFromCoordinator(seal: false) }
            },
            onCropFrame: { _, _, image in
                onCropFrame(image)
            },
            onOpenInStudio: { timestamp, displayID, image in
                let displayName = viewModel.displays.first(where: { $0.id == displayID })?.name ?? "Replay"
                let offset = ReplayTimelineMath.formatRelativeOffset(timestamp: timestamp, referenceNow: viewModel.referenceNow)
                onOpenInStudio(image, "Veto Replay · \(displayName) · \(offset)")
            }
        )
        .task {
            await refreshFromCoordinator(seal: true)
        }
        .onChange(of: coordinator.state) { _, _ in
            Task { await refreshFromCoordinator(seal: false) }
        }
        .onChange(of: coordinator.bytesOnDisk) { _, _ in
            Task { await refreshFromCoordinator(seal: false) }
        }
    }

    private func refreshFromCoordinator(seal: Bool) async {
        if seal, coordinator.settings.enabled {
            try? await coordinator.sealCurrentSegments()
        }
        let now = Date()
        let displays = coordinator.displays.map { d in
            ReplayTimelineDisplay(id: CGDirectDisplayID(d.displayID), name: d.name, width: d.width, height: d.height)
        }
        let rawSegments = await coordinator.allSegments()
        var byDisplay: [CGDirectDisplayID: [ReplayTimelineSegment]] = [:]
        let uuidToCGID = Dictionary(uniqueKeysWithValues: coordinator.displays.map { ($0.id, CGDirectDisplayID($0.displayID)) })
        for seg in rawSegments {
            guard let cgID = uuidToCGID[seg.displayID] else { continue }
            byDisplay[cgID, default: []].append(
                ReplayTimelineSegment(id: seg.id.uuidString, displayID: cgID, url: seg.url, start: seg.start, end: seg.end)
            )
        }
        for key in byDisplay.keys {
            byDisplay[key]?.sort { $0.start < $1.start }
        }

        viewModel.isReplayEnabled = coordinator.settings.enabled
        switch coordinator.state {
        case .recording:
            viewModel.isRecording = true
            viewModel.recordingStatusLabel = "Gravando 2 fps HEVC · \(coordinator.settings.minutes) min"
        case .starting:
            viewModel.isRecording = false
            viewModel.recordingStatusLabel = "Iniciando HEVC…"
        case .paused(let reason):
            viewModel.isRecording = false
            viewModel.recordingStatusLabel = "Pausado · \(reason)"
        case .failed(let message):
            viewModel.isRecording = false
            viewModel.recordingStatusLabel = message
        case .off:
            viewModel.isRecording = false
            viewModel.recordingStatusLabel = "Replay desativado"
        }
        viewModel.displays = displays
        if viewModel.selectedDisplayID == nil || !displays.contains(where: { $0.id == viewModel.selectedDisplayID }) {
            viewModel.selectedDisplayID = displays.first?.id
        }
        viewModel.segmentsByDisplay = byDisplay
        viewModel.referenceNow = now
        if let activeID = viewModel.selectedDisplayID,
           let bounds = ReplayTimelineMath.timelineBounds(segments: byDisplay[activeID] ?? []) {
            let clamped = min(max(viewModel.selectedTimestamp, bounds.earliest), bounds.latest)
            viewModel.scrub(to: clamped, quality: .fullResolution)
        }
    }
}
