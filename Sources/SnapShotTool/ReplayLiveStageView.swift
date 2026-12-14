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
    @Environment(\.miniboxScale) private var metrics
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let coordinator: ReplayCoordinator
    let onCropFrame: (CGImage) -> Void
    let onOpenInStudio: (CGImage, String) -> Void
    let viewModel: ReplayScrubberViewModel
    @State private var search: ReplaySearchModel?
    @State private var searchMark: ReplaySearchMark?

    var body: some View {
        var stage = ReplayScrubberStageView(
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
        if coordinator.isSearchEnabled { stage.onSearch = toggleSearch }
        stage.searchMark = searchMark
        // While the search is open its field owns the keys: Space and the arrows type, they do not play or step.
        return stage
            .disabled(search != nil)
            .background {
                Button("", action: toggleSearch).keyboardShortcut("f", modifiers: .command)
                    .disabled(!coordinator.isSearchEnabled)
                    .frame(width: 0, height: 0).opacity(0.001).accessibilityHidden(true)
            }
            .overlayPreferenceValue(ReplaySearchAnchorKey.self) { anchor in searchLayer(anchor) }
            .onChange(of: coordinator.search.revision) { search?.refresh() }
            .task { await viewModel.follow(coordinator) }
            .onDisappear { viewModel.disconnect() }
    }

    private func toggleSearch() {
        withAnimation(reduceMotion ? nil : MiniBoxTheme.Motion.settle) {
            if let search { search.focusTrigger += 1 } else { search = ReplaySearchModel(coordinator: coordinator) }
        }
    }

    private func closeSearch() {
        withAnimation(reduceMotion ? nil : MiniBoxTheme.Motion.fade) { search = nil }
    }

    private func open(_ result: ReplaySearchResult) {
        guard let display = coordinator.displays.first(where: { $0.id == result.displayID }) else { return }
        closeSearch()
        viewModel.jump(to: result, displayID: display.displayID)
        searchMark = ReplaySearchMark(displayID: display.displayID, time: viewModel.selectedTimestamp, box: result.box?.rect)
    }

    @ViewBuilder private func searchLayer(_ anchor: Anchor<CGRect>?) -> some View {
        if let search {
            GeometryReader { proxy in
                let start = anchor.map { proxy[$0] }
                let frame = MiniBoxFloatingPanelLayout.frame(anchor: start, in: proxy.size, preferredWidth: metrics.space(560),
                                                             attachment: .below)
                // Hang from the magnifier's right edge: it sits at the right of the top bar.
                let x = start.map { min(max(MiniBoxFloatingPanelLayout.margin, $0.maxX - frame.width),
                                        proxy.size.width - MiniBoxFloatingPanelLayout.margin - frame.width) } ?? frame.minX
                ZStack(alignment: .topLeading) {
                    // A click outside closes the panel. Nothing dims: the frame stays readable.
                    Color.clear.contentShape(Rectangle()).onTapGesture { closeSearch() }
                        .accessibilityHidden(true)
                    ReplaySearchPanel(model: search, maxHeight: frame.height, onOpen: open, onClose: closeSearch)
                        .frame(width: frame.width)
                        .fixedSize(horizontal: false, vertical: true)
                        .offset(x: x, y: frame.minY)
                }
                .frame(width: proxy.size.width, height: proxy.size.height, alignment: .topLeading)
            }
            .transition(reduceMotion ? .opacity : .opacity.combined(with: .scale(scale: 0.985, anchor: .topTrailing)))
        }
    }
}
