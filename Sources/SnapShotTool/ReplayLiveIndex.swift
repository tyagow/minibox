@preconcurrency import AVFoundation
import os

/// The open movie has no playable index yet. Retain only compressed samples,
/// never a ScreenCaptureKit surface (the stream has just two slots).
final class ReplayLiveFrames: Sendable {
    struct Frame: @unchecked Sendable {
        let time: Date
        let sync: Bool
        let sample: CMSampleBuffer
    }

    private let frames = OSAllocatedUnfairLock<[Frame]?>(initialState: [])

    func append(_ sample: CMSampleBuffer, time: Date, sync: Bool) {
        let frame = Frame(time: time, sync: sync, sample: sample)
        frames.withLock { list in
            guard list != nil else { return }
            // Keep one rotation plus the preceding sync frame through publication.
            if sync, let start = list?.lastIndex(where: { $0.sync && time.timeIntervalSince($0.time) >= 32 }) {
                list?.removeFirst(start)
            }
            list?.append(frame)
        }
    }

    var firstTime: Date? { frames.withLock { $0?.first?.time } }

    func group(at time: Date, unlessCurrent previous: Date? = nil) -> ArraySlice<Frame>? {
        frames.withLock { list in
            guard let list, let last = list.lastIndex(where: { $0.time <= time }),
                  list[last].time != previous, let start = list[...last].lastIndex(where: { $0.sync }) else { return nil }
            return list[start...last]
        }
    }

    func halt() { frames.withLock { $0 = nil } }
}

/// Like the keyframe index, the cursor track is memory-only and discarded on privacy pauses.
@MainActor
final class ReplayCursorTimeline {
    struct Point: Equatable {
        let displayID: UInt32
        let location: CGPoint // normalized from top left, independent of Retina scale
    }

    private var samples: [(time: Date, point: Point)] = []
    nonisolated init() {}

    func record(_ point: Point, at time: Date) {
        guard samples.last?.point != point else { return }
        samples.append((time, point))
    }

    func point(at time: Date) -> Point? {
        var lo = 0, hi = samples.count
        while lo < hi {
            let mid = (lo + hi) / 2
            if samples[mid].time <= time { lo = mid + 1 } else { hi = mid }
        }
        return lo > 0 ? samples[lo - 1].point : nil
    }

    func trim(before cutoff: Date) {
        // A stationary pointer still covers the start of the retained interval.
        if let index = samples.lastIndex(where: { $0.time <= cutoff }), index > 0 {
            samples.removeFirst(index)
        }
    }

    func clear() { samples.removeAll() }
}
