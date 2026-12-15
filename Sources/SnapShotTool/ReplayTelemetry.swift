import Darwin
import Foundation
import os

/// Optional, zero-overhead-when-nil instrumentation collector used by the Replay
/// performance benchmark harness to attribute CPU time and encode latency by phase.
final class ReplayPipelineTelemetry: @unchecked Sendable {
    struct Snapshot: Sendable {
        var totalFrames: Int = 0
        var droppedIdleFrames: Int = 0
        var skippedDuplicateFrames: Int = 0
        var encodedFrames: Int = 0
        var segmentRotations: Int = 0
        var captureHandlingCpuNs: UInt64 = 0
        var conversionCpuNs: UInt64 = 0
        var encodeCpuNs: UInt64 = 0
        var writeCpuNs: UInt64 = 0
        var encodeLatenciesNs: [UInt64] = []
    }

    private let state = OSAllocatedUnfairLock(initialState: Snapshot())

    @inline(__always)
    static func threadCpuNowNs() -> UInt64 {
        clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID)
    }

    @inline(__always)
    static func uptimeNowNs() -> UInt64 {
        clock_gettime_nsec_np(CLOCK_UPTIME_RAW)
    }

    func recordFrameReceived() {
        state.withLock { $0.totalFrames += 1 }
    }

    func recordDroppedIdle(captureCpuNs: UInt64) {
        state.withLock {
            $0.droppedIdleFrames += 1
            $0.captureHandlingCpuNs &+= captureCpuNs
        }
    }

    func recordSkippedDuplicate(captureCpuNs: UInt64) {
        state.withLock {
            $0.skippedDuplicateFrames += 1
            $0.captureHandlingCpuNs &+= captureCpuNs
        }
    }

    func recordCaptureHandling(cpuNs: UInt64) {
        state.withLock { $0.captureHandlingCpuNs &+= cpuNs }
    }

    func recordConversion(cpuNs: UInt64) {
        state.withLock { $0.conversionCpuNs &+= cpuNs }
    }

    func recordEncoderSetup(cpuNs: UInt64) {
        state.withLock { $0.encodeCpuNs &+= cpuNs }
    }

    func recordEncode(cpuNs: UInt64, wallLatencyNs: UInt64) {
        state.withLock {
            $0.encodedFrames += 1
            $0.encodeCpuNs &+= cpuNs
            $0.encodeLatenciesNs.append(wallLatencyNs)
        }
    }

    func recordWrite(cpuNs: UInt64) {
        state.withLock { $0.writeCpuNs &+= cpuNs }
    }

    func recordRotation() {
        state.withLock { $0.segmentRotations += 1 }
    }

    func snapshot() -> Snapshot {
        state.withLock { $0 }
    }
}
