import CoreGraphics
import Foundation
import Observation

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

    @ObservationIgnored var now: () -> Date = Date.init
    @ObservationIgnored private var playbackTask: Task<Void, Never>?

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
        self.isLive = isRecording && displays.isEmpty
        self.recordingStatusLabel = recordingStatusLabel
        self.displays = displays
        self.selectedDisplayID = selectedDisplayID
        self.segmentsByDisplay = segmentsByDisplay
        self.selectedTimestamp = selectedTimestamp
        self.referenceNow = referenceNow
        self.previewImage = previewImage
        self.frameReader = frameReader
    }

    private(set) var isLive = false
    private var frozenPointer: ReplayCursorTimeline.Point?
    private var frozenBounds: (earliest: Date, latest: Date)?
    private(set) var followsCursor = false
    var zoomCursor = true
    private(set) var liveImages: [UInt32: CGImage] = [:]
    private var history: [UInt32: CGImage] = [:]
    private var tracks: [UInt32: ReplayLiveFrames] = [:]
    private var cursor: ReplayCursorTimeline?
    @ObservationIgnored private var loadTask: Task<Void, Never>?

    var showsAll: Bool { !followsCursor && selectedDisplayID == nil }
    var pointer: ReplayCursorTimeline.Point? { frozenPointer ?? cursor?.point(at: selectedTimestamp) }
    public var currentDisplay: ReplayTimelineDisplay? {
        if followsCursor { return displays.first { $0.id == pointer?.displayID } }
        return displays.first { $0.id == selectedDisplayID } ?? displays.first
    }

    public var currentSegments: [ReplayTimelineSegment] {
        guard let id = currentDisplay?.id else { return [] }
        return segmentsByDisplay[id] ?? []
    }

    private var visible: [ReplayTimelineDisplay] {
        showsAll ? displays : [currentDisplay].compactMap { $0 }
    }

    public var timelineBounds: (earliest: Date, latest: Date)? {
        if let frozenBounds { return frozenBounds }
        let starts = segmentsByDisplay.values.compactMap { $0.first?.start } + tracks.values.compactMap(\.firstTime)
        guard let first = starts.min() else { return nil }
        let end = tracks.isEmpty && isRecording ? segmentsByDisplay.values.compactMap { $0.last?.end }.max() : referenceNow
        return (first, end ?? referenceNow)
    }

    public var privacyGaps: [ReplayTimelineGap] {
        let segments = showsAll || followsCursor ? segmentsByDisplay.values.flatMap { $0 } : currentSegments
        var gaps = ReplayTimelineMath.privacyGaps(in: segments)
        // The final movie is sealed when recording stops. Show the open gap
        // immediately, without waiting for the first post-resume movie to close.
        if let last = segments.map(\.end).max() {
            let next = tracks.values.compactMap(\.firstTime).filter { $0 > last }.min()
            if let end = isRecording ? next : referenceNow, end.timeIntervalSince(last) >= 0.75 {
                gaps.append(.init(start: last, end: end))
            }
        }
        return gaps
    }

    public var isAtPrivacyGap: Bool {
        guard !isLive, !visible.isEmpty else { return false }
        if privacyGaps.contains(where: { selectedTimestamp > $0.start && selectedTimestamp < $0.end }) { return true }
        return visible.allSatisfy { display in
            let segments = segmentsByDisplay[display.id] ?? []
            return ReplayTimelineMath.isPrivacyGap(timestamp: selectedTimestamp, in: segments)
        }
    }

    public var relativeTimestampLabel: String {
        ReplayTimelineMath.formatRelativeOffset(timestamp: selectedTimestamp, referenceNow: referenceNow)
    }

    public var normalizedProgress: Double {
        guard let bounds = timelineBounds else { return 1 }
        return ReplayTimelineMath.normalizedPosition(for: selectedTimestamp, in: bounds)
    }

    public var canExportCurrentFrame: Bool {
        isReplayEnabled && !isLoadingFrame && !isAtPrivacyGap && previewImage != nil && currentDisplay != nil
            && (!showsAll || displays.count == 1)
    }

    func image(for id: UInt32) -> CGImage? {
        if isLive { return liveImages[id] }
        return history[id] ?? (currentDisplay?.id == id ? previewImage : nil)
    }

    /// The view owns this clock. Hidden views do no polling, movie reads or preview decoding.
    func follow(_ coordinator: ReplayCoordinator) async {
        let session = coordinator.revision
        let screens = coordinator.displays
        let ids = Dictionary(uniqueKeysWithValues: screens.map { ($0.id, $0.displayID) })
        displays = screens.map { .init(id: $0.displayID, name: $0.name, width: $0.width, height: $0.height) }
        tracks = coordinator.liveFrames
        cursor = coordinator.cursor
        var revision = -1
        var decodedTimes: [UInt32: Date] = [:]
        isRecording = coordinator.state == .recording
        if !isRecording {
            isLive = false
            followsCursor = false
            frozenBounds = nil
        }
        while !Task.isCancelled, coordinator.revision == session,
              coordinator.state == .recording || coordinator.reviewingPausedRecording {
            if let update = await coordinator.snapshot(after: revision) {
                guard !Task.isCancelled, coordinator.revision == session else { return }
                let initial = revision == -1
                revision = update.revision
                var byDisplay: [UInt32: [ReplayTimelineSegment]] = [:]
                for segment in update.segments {
                    guard let id = ids[segment.displayID] else { continue }
                    byDisplay[id, default: []].append(.init(id: segment.id.uuidString, displayID: id,
                        url: segment.url, start: segment.start, end: segment.end))
                }
                segmentsByDisplay = byDisplay
                if initial && !isLive {
                    if !isRecording, let end = update.segments.map(\.end).max() {
                        selectedTimestamp = min(selectedTimestamp, end.addingTimeInterval(-0.05))
                    }
                    loadCurrentFrame(quality: .fullResolution)
                }
            }
            guard !Task.isCancelled, coordinator.revision == session else { return }
            let instant = now()
            if frozenBounds == nil { referenceNow = instant }
            if isLive { selectedTimestamp = referenceNow }
            for (id, track) in tracks {
                guard let group = track.group(at: instant, unlessCurrent: decodedTimes[id]),
                      let image = await frameReader.decodeLive(group) else { continue }
                guard !Task.isCancelled, coordinator.revision == session else { return }
                decodedTimes[id] = group.last?.time
                liveImages[id] = image
            }
            if isLive {
                let next = currentDisplay.flatMap { liveImages[$0.id] }
                if previewImage !== next { previewImage = next }
            }
            try? await Task.sleep(for: .milliseconds(isRecording ? (followsCursor && isLive ? 100 : 250) : 500))
        }
    }

    func disconnect() {
        stopPlayback()
        loadTask?.cancel()
        tracks = [:]
        cursor = nil
        frozenPointer = nil
        liveImages = [:]
        history = [:]
        previewImage = nil
        segmentsByDisplay = [:]
        Task { [frameReader] in await frameReader.clearCache() }
    }

    func returnToLive() {
        guard isRecording else { return }
        stopPlayback()
        frozenBounds = nil
        frozenPointer = nil
        referenceNow = now()
        isLive = true
        selectedTimestamp = referenceNow
        loadCurrentFrame()
    }

    public func selectDisplay(_ displayID: UInt32?) {
        if let displayID, !displays.contains(where: { $0.id == displayID }) { return }
        selectedDisplayID = displayID
        followsCursor = false
        loadCurrentFrame(quality: .fullResolution)
    }

    func selectCursor() {
        followsCursor = true
        selectedDisplayID = nil
        loadCurrentFrame(quality: .fullResolution)
    }

    public func scrub(to timestamp: Date, quality: ReplayFrameQuality = .scrub) {
        isLive = false
        frozenPointer = nil
        if let bounds = timelineBounds {
            selectedTimestamp = min(bounds.latest, max(bounds.earliest, timestamp))
        } else {
            selectedTimestamp = timestamp
        }
        loadCurrentFrame(quality: quality)
    }

    public func step(by delta: TimeInterval) {
        stopPlayback()
        scrub(to: selectedTimestamp.addingTimeInterval(delta), quality: .fullResolution)
    }

    public func togglePlayback() {
        if isLive || isPlaying {
            // Freeze the actual pixels. An async re-read can select a newer
            // sample at the same wall time or lose the frame to eviction.
            frozenPointer = pointer
            frozenBounds = timelineBounds
            if isLive { history = liveImages }
            isLive = false
            stopPlayback()
            loadTask?.cancel()
            isLoadingFrame = false
            return
        }
        guard isReplayEnabled, timelineBounds != nil else { return }
        frozenBounds = nil
        frozenPointer = nil
        referenceNow = now()
        isPlaying = true
        let start = selectedTimestamp
        let began = now()
        playbackTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(500))
                guard !Task.isCancelled, let self, self.isPlaying else { break }
                // A quick pause/resume can be shorter than the preview refresh interval.
                let instant = self.now()
                self.referenceNow = instant
                let next = start.addingTimeInterval(instant.timeIntervalSince(began))
                let end = self.isRecording ? instant : self.segmentsByDisplay.values.compactMap { $0.last?.end }.max()
                guard let end, next <= end else {
                    self.stopPlayback()
                    break
                }
                self.scrub(to: next, quality: .fullResolution)
            }
        }
    }

    public func stopPlayback() {
        isPlaying = false
        playbackTask?.cancel()
        playbackTask = nil
    }

    public func loadCurrentFrame(quality: ReplayFrameQuality = .scrub) {
        loadTask?.cancel()
        isLoadingFrame = false
        if isLive {
            history = [:]
            previewImage = currentDisplay.flatMap { liveImages[$0.id] }
            return
        }
        let time = selectedTimestamp
        let targets = visible
        guard isReplayEnabled, !targets.isEmpty, !isAtPrivacyGap else {
            history = [:]
            previewImage = nil
            return
        }
        isLoadingFrame = true
        let segments = segmentsByDisplay
        let sources = tracks
        loadTask = Task { [weak self, frameReader] in
            var images: [UInt32: CGImage] = [:]
            for display in targets {
                guard !Task.isCancelled else { return }
                let list = segments[display.id] ?? []
                guard !ReplayTimelineMath.isPrivacyGap(timestamp: time, in: list) else { continue }
                if let group = sources[display.id]?.group(at: time) {
                    images[display.id] = await frameReader.decodeLive(group)
                } else {
                    let frame = try? await frameReader.loadLatestFrame(at: time, in: list, quality: quality)
                    images[display.id] = frame?.image
                }
            }
            guard !Task.isCancelled, let self else { return }
            self.history = images
            self.previewImage = self.currentDisplay.flatMap { images[$0.id] }
            self.isLoadingFrame = false
        }
    }
}
