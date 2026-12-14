@preconcurrency import AVFoundation
import CoreGraphics
import CoreMedia
import CoreVideo
import Darwin
import Foundation
@preconcurrency import ScreenCaptureKit
@testable import SnapShotTool
import Testing

// MARK: - Process / Kernel Telemetry Probes (Darwin)

private enum ReplayBenchProbes {
    static let timebase: mach_timebase_info_data_t = {
        var info = mach_timebase_info_data_t()
        mach_timebase_info(&info)
        return info
    }()

    static func machTicksToNs(_ ticks: UInt64) -> UInt64 {
        let (q, r) = ticks.quotientAndRemainder(dividingBy: UInt64(timebase.denom))
        return q &* UInt64(timebase.numer) &+ (r &* UInt64(timebase.numer)) / UInt64(timebase.denom)
    }

    struct ProcessSnapshot {
        let userCpuNs: UInt64
        let systemCpuNs: UInt64
        let instructions: UInt64
        let interruptWakeups: UInt64
        let pkgIdleWakeups: UInt64
        let logicalWritesBytes: UInt64
        let diskWrittenBytes: UInt64
        let physFootprintBytes: UInt64
        let residentBytes: UInt64
        let uptimeNs: UInt64

        var totalCpuNs: UInt64 { userCpuNs &+ systemCpuNs }
        var totalWakeups: UInt64 { interruptWakeups &+ pkgIdleWakeups }
    }

    static func snapshotProcess() -> ProcessSnapshot {
        var rinfo = rusage_info_v4()
        _ = withUnsafeMutablePointer(to: &rinfo) { ptr in
            ptr.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { rptr in
                proc_pid_rusage(getpid(), RUSAGE_INFO_V4, rptr)
            }
        }

        var vmInfo = task_vm_info_data_t()
        var vmCount = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
        _ = withUnsafeMutablePointer(to: &vmInfo) { ptr in
            ptr.withMemoryRebound(to: integer_t.self, capacity: Int(vmCount)) { iptr in
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), iptr, &vmCount)
            }
        }

        var basicInfo = mach_task_basic_info()
        var basicCount = mach_msg_type_number_t(MemoryLayout<mach_task_basic_info>.size / MemoryLayout<natural_t>.size)
        _ = withUnsafeMutablePointer(to: &basicInfo) { ptr in
            ptr.withMemoryRebound(to: integer_t.self, capacity: Int(basicCount)) { iptr in
                task_info(mach_task_self_, task_flavor_t(MACH_TASK_BASIC_INFO), iptr, &basicCount)
            }
        }

        return ProcessSnapshot(
            userCpuNs: machTicksToNs(rinfo.ri_user_time),
            systemCpuNs: machTicksToNs(rinfo.ri_system_time),
            instructions: rinfo.ri_instructions,
            interruptWakeups: rinfo.ri_interrupt_wkups,
            pkgIdleWakeups: rinfo.ri_pkg_idle_wkups,
            logicalWritesBytes: rinfo.ri_logical_writes,
            diskWrittenBytes: rinfo.ri_diskio_byteswritten,
            physFootprintBytes: UInt64(vmInfo.phys_footprint),
            residentBytes: UInt64(basicInfo.resident_size),
            uptimeNs: clock_gettime_nsec_np(CLOCK_UPTIME_RAW)
        )
    }

    static func threadCpuUs(_ thread: thread_t) -> UInt64 {
        var info = thread_basic_info()
        var count = mach_msg_type_number_t(MemoryLayout<thread_basic_info>.size / MemoryLayout<natural_t>.size)
        let kr = withUnsafeMutablePointer(to: &info) { ptr in
            ptr.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { iptr in
                thread_info(thread, thread_flavor_t(THREAD_BASIC_INFO), iptr, &count)
            }
        }
        guard kr == KERN_SUCCESS else { return 0 }
        let userUs = UInt64(info.user_time.seconds) * 1_000_000 + UInt64(info.user_time.microseconds)
        let sysUs = UInt64(info.system_time.seconds) * 1_000_000 + UInt64(info.system_time.microseconds)
        return userUs + sysUs
    }
}

// MARK: - Allocation Counter via Darwin malloc_logger

private typealias MallocLoggerFn = @convention(c) (UInt32, UInt, UInt, UInt, UInt, UInt32) -> Void

private enum ReplayBenchAllocCounter {
    private nonisolated(unsafe) static let lock = UnsafeMutablePointer<os_unfair_lock>.allocate(capacity: 1)
    private nonisolated(unsafe) static var initialized = false
    private nonisolated(unsafe) static var allocCount: UInt64 = 0
    private nonisolated(unsafe) static var allocBytes: UInt64 = 0
    private nonisolated(unsafe) static var previousLogger: MallocLoggerFn?

    private static let loggerCallback: MallocLoggerFn = { type, arg1, arg2, arg3, result, _ in
        // MALLOC_LOG_TYPE_ALLOCATE = 0x2, MALLOC_LOG_TYPE_DEALLOCATE = 0x4
        // Exclude pure free (0x4 without 0x2) and count malloc/calloc/realloc.
        let isAlloc = (type & 0x2) != 0
        if isAlloc && result != 0 {
            let size: UInt
            if (type & 0x4) != 0 {
                // realloc(zone, ptr, newSize) -> arg3 is new size
                size = arg3
            } else {
                // malloc(zone, size) or calloc -> arg2 is size
                size = arg2
            }
            os_unfair_lock_lock(lock)
            allocCount &+= 1
            allocBytes &+= UInt64(size)
            os_unfair_lock_unlock(lock)
        }
    }

    private static func resetAndInstall(_ loggerPtr: UnsafeMutablePointer<MallocLoggerFn?>) {
        if !initialized {
            lock.initialize(to: os_unfair_lock())
            initialized = true
        }
        os_unfair_lock_lock(lock)
        allocCount = 0
        allocBytes = 0
        previousLogger = loggerPtr.pointee
        os_unfair_lock_unlock(lock)
        loggerPtr.pointee = loggerCallback
    }

    private static func uninstallAndRead(_ loggerPtr: UnsafeMutablePointer<MallocLoggerFn?>) -> (UInt64, UInt64) {
        loggerPtr.pointee = previousLogger
        os_unfair_lock_lock(lock)
        let count = allocCount
        let bytes = allocBytes
        os_unfair_lock_unlock(lock)
        return (count, bytes)
    }

    static func measure<T>(_ body: () async throws -> T) async rethrows -> (result: T, count: UInt64, bytes: UInt64) {
        guard let sym = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "malloc_logger") else {
            let value = try await body()
            return (value, 0, 0)
        }
        let loggerPtr = sym.assumingMemoryBound(to: Optional<MallocLoggerFn>.self)
        resetAndInstall(loggerPtr)
        do {
            let value = try await body()
            let (count, bytes) = uninstallAndRead(loggerPtr)
            return (value, count, bytes)
        } catch {
            _ = uninstallAndRead(loggerPtr)
            throw error
        }
    }
}

// MARK: - Synthetic 420v IOSurface Frame Generator

private enum SyntheticReplayFixtures {
    struct DisplaySpec {
        let name: String
        let nativeWidth: Int
        let nativeHeight: Int
        let activePercent: Int   // % of ticks with pixel changes
        let staticPercent: Int   // % of ticks with .complete but unchanged pixels
        // remaining % are .idle status ticks
    }

    static let displays: [DisplaySpec] = [
        .init(name: "Display1-5K2K", nativeWidth: 5120, nativeHeight: 2160, activePercent: 60, staticPercent: 25),
        .init(name: "Display2-MBP", nativeWidth: 3024, nativeHeight: 1964, activePercent: 25, staticPercent: 50),
        .init(name: "Display3-QHD", nativeWidth: 2560, nativeHeight: 1440, activePercent: 10, staticPercent: 65)
    ]

    /// Creates an IOSurface-backed 420v CVPixelBuffer with realistic dark-mode desktop detail
    /// (sidebar, code lines, status bar, shifting scroll band and highlight per variant).
    static func makeDesktop420vBuffer(width: Int, height: Int, variant: Int, seed: Int) throws -> CVPixelBuffer {
        let attrs: [CFString: Any] = [
            kCVPixelBufferIOSurfacePropertiesKey: [:] as CFDictionary,
            kCVPixelBufferWidthKey: width,
            kCVPixelBufferHeightKey: height,
            kCVPixelBufferPixelFormatTypeKey: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange
        ]
        var pb: CVPixelBuffer?
        let status = CVPixelBufferCreate(
            kCFAllocatorDefault,
            width,
            height,
            kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange,
            attrs as CFDictionary,
            &pb
        )
        guard status == kCVReturnSuccess, let buffer = pb else {
            throw ReplayError.writing
        }

        CVPixelBufferLockBaseAddress(buffer, [])
        defer { CVPixelBufferUnlockBaseAddress(buffer, []) }

        // Fill Y plane (plane 0) with high-frequency UI/code-line pattern
        let yBase = CVPixelBufferGetBaseAddressOfPlane(buffer, 0)!.assumingMemoryBound(to: UInt8.self)
        let yStride = CVPixelBufferGetBytesPerRowOfPlane(buffer, 0)
        let sidebarW = width / 6
        let scrollOffset = (variant * 17 + seed * 31) % 256
        let highlightBandStart = (variant * 53 + seed * 19) % max(1, height - 120)
        let highlightBandEnd = highlightBandStart + 96

        for y in 0..<height {
            let row = yBase.advanced(by: y * yStride)
            let isTopBar = y < 28
            let isLineText = ((y + scrollOffset) % 14) < 6
            let inHighlight = y >= highlightBandStart && y < highlightBandEnd
            let lineLen = sidebarW + 40 + (((y + scrollOffset) * 37 + seed * 13) % max(64, width - sidebarW - 80))

            for x in 0..<width {
                let luma: UInt8
                if isTopBar {
                    luma = (x % 48 < 3) ? 180 : 32
                } else if x < sidebarW {
                    luma = ((y % 24 < 8) && x > 18 && x < sidebarW - 24) ? 140 : 24
                } else if inHighlight && x > sidebarW + 24 && x < width - 40 {
                    let pattern = ((x ^ (y + scrollOffset)) & 0x1F)
                    luma = UInt8(min(235, 70 + pattern * 4))
                } else if isLineText && x > sidebarW + 24 && x < lineLen {
                    let glyph = ((x + variant * 7) % 9 < 6)
                    luma = glyph ? UInt8(165 + ((x * 5 + y) & 0x2F)) : 20
                } else {
                    luma = 18
                }
                row[x] = luma
            }
        }

        // Fill CbCr plane (plane 1) with syntax-accent chroma bands
        let uvBase = CVPixelBufferGetBaseAddressOfPlane(buffer, 1)!.assumingMemoryBound(to: UInt8.self)
        let uvStride = CVPixelBufferGetBytesPerRowOfPlane(buffer, 1)
        let uvHeight = CVPixelBufferGetHeightOfPlane(buffer, 1)
        let uvWidth = CVPixelBufferGetWidthOfPlane(buffer, 1)
        let accentCb = UInt8(96 + ((variant * 19 + seed * 29) % 80))
        let accentCr = UInt8(96 + ((variant * 31 + seed * 17) % 80))

        for y in 0..<uvHeight {
            let row = uvBase.advanced(by: y * uvStride)
            let inHighlight = (y * 2) >= highlightBandStart && (y * 2) < highlightBandEnd
            for x in 0..<uvWidth {
                let idx = x * 2
                if inHighlight && (x * 2) > sidebarW + 24 {
                    row[idx] = accentCb
                    row[idx + 1] = accentCr
                } else {
                    row[idx] = 128
                    row[idx + 1] = 128
                }
            }
        }

        return buffer
    }

    static func makeSampleBuffer(
        pixelBuffer: CVPixelBuffer,
        pts: CMTime,
        status: SCFrameStatus,
        dirtyRects: [CGRect]?
    ) throws -> CMSampleBuffer {
        var formatDesc: CMVideoFormatDescription?
        let fmtStatus = CMVideoFormatDescriptionCreateForImageBuffer(
            allocator: kCFAllocatorDefault,
            imageBuffer: pixelBuffer,
            formatDescriptionOut: &formatDesc
        )
        guard fmtStatus == noErr, let formatDesc else { throw ReplayError.writing }

        var timing = CMSampleTimingInfo(
            duration: CMTime(value: 1, timescale: 2),
            presentationTimeStamp: pts,
            decodeTimeStamp: .invalid
        )
        var sample: CMSampleBuffer?
        let sbStatus = CMSampleBufferCreateForImageBuffer(
            allocator: kCFAllocatorDefault,
            imageBuffer: pixelBuffer,
            dataReady: true,
            makeDataReadyCallback: nil,
            refcon: nil,
            formatDescription: formatDesc,
            sampleTiming: &timing,
            sampleBufferOut: &sample
        )
        guard sbStatus == noErr, let sample else { throw ReplayError.writing }

        if let attachments = CMSampleBufferGetSampleAttachmentsArray(sample, createIfNecessary: true) as? [NSMutableDictionary],
           let first = attachments.first {
            first[SCStreamFrameInfo.status.rawValue] = NSNumber(value: status.rawValue)
            if let dirtyRects {
                let dicts = dirtyRects.map { $0.dictionaryRepresentation }
                first[SCStreamFrameInfo.dirtyRects.rawValue] = dicts as NSArray
            }
        }
        return sample
    }
}

// MARK: - Benchmark Suite (Gated by MINIBOX_REPLAY_BENCH=1)

@Suite("Replay Performance Benchmark")
struct ReplayPerformanceBenchmarkTests {
    private static var isEnabled: Bool {
        ProcessInfo.processInfo.environment["MINIBOX_REPLAY_BENCH"] == "1"
    }

    @Test("120s 3-display synthetic benchmark + real-time wakeup probe + -02:45 scrub latency")
    func runFullReplayBenchmark() async throws {
        guard Self.isEnabled else { return }

        let tempRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("minibox-replay-bench-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempRoot, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempRoot) }

        // Resolve main thread mach port once before timed section.
        let mainThreadPort: thread_t = DispatchQueue.main.sync {
            pthread_mach_thread_np(pthread_self())
        }

        // Pre-build 3 displays matching owner's real monitors: 5120x2160, 3024x1964, 2560x1440.
        let durationSeconds = 120
        let fps = 2
        let ticksPerDisplay = durationSeconds * fps // 240
        let variantCount = 12
        let baseDate = Date().addingTimeInterval(-Double(durationSeconds) - 5.0)

        struct SampleEntry: @unchecked Sendable {
            let sample: CMSampleBuffer
            let date: Date
        }

        struct PreparedDisplay: @unchecked Sendable {
            let display: ReplayDisplay
            let spec: SyntheticReplayFixtures.DisplaySpec
            let buffers: [CVPixelBuffer]
            let samples: [SampleEntry]
            let activeSamples: [SampleEntry]
        }

        var prepared: [PreparedDisplay] = []
        for (idx, spec) in SyntheticReplayFixtures.displays.enumerated() {
            let dims = ReplayDisplay.dimensions(width: spec.nativeWidth, height: spec.nativeHeight)
            let display = ReplayDisplay(
                id: "bench-display-\(idx + 1)",
                displayID: UInt32(idx + 1),
                name: spec.name,
                width: dims.width,
                height: dims.height
            )
            var buffers: [CVPixelBuffer] = []
            for v in 0..<variantCount {
                buffers.append(try SyntheticReplayFixtures.makeDesktop420vBuffer(
                    width: dims.width,
                    height: dims.height,
                    variant: v,
                    seed: idx + 1
                ))
            }

            // Build deterministic 120s realistic workload samples (pre-allocated before timing).
            var samples: [SampleEntry] = []
            samples.reserveCapacity(ticksPerDisplay)
            var currentVariant = 0
            for tick in 0..<ticksPerDisplay {
                let pts = CMTime(value: Int64(tick), timescale: Int32(fps))
                let date = baseDate.addingTimeInterval(Double(tick) / Double(fps))
                let bucket = (tick * 37 + idx * 13) % 100
                let status: SCFrameStatus
                let dirtyRects: [CGRect]?
                if tick == 0 || bucket < spec.activePercent {
                    if tick > 0 { currentVariant = (currentVariant + 1) % variantCount }
                    status = .complete
                    dirtyRects = [CGRect(x: 120, y: 80, width: dims.width / 2, height: 140)]
                } else if bucket < spec.activePercent + spec.staticPercent {
                    status = .complete
                    // Half have empty dirtyRects (SCStream zero-change), half have nil dirtyRects (compositor refresh).
                    dirtyRects = (tick % 2 == 0) ? [] : nil
                } else {
                    status = .idle
                    dirtyRects = []
                }
                let sb = try SyntheticReplayFixtures.makeSampleBuffer(
                    pixelBuffer: buffers[currentVariant],
                    pts: pts,
                    status: status,
                    dirtyRects: dirtyRects
                )
                samples.append(SampleEntry(sample: sb, date: date))
            }

            // Build 30s 100%-active worst-case samples (60 ticks per display, every frame changes).
            var activeSamples: [SampleEntry] = []
            activeSamples.reserveCapacity(60)
            for tick in 0..<60 {
                let pts = CMTime(value: Int64(tick), timescale: Int32(fps))
                let date = baseDate.addingTimeInterval(Double(tick) / Double(fps))
                let sb = try SyntheticReplayFixtures.makeSampleBuffer(
                    pixelBuffer: buffers[tick % variantCount],
                    pts: pts,
                    status: .complete,
                    dirtyRects: [CGRect(x: 0, y: 0, width: dims.width, height: dims.height)]
                )
                activeSamples.append(SampleEntry(sample: sb, date: date))
            }

            prepared.append(PreparedDisplay(
                display: display,
                spec: spec,
                buffers: buffers,
                samples: samples,
                activeSamples: activeSamples
            ))
        }

        // Warm up VideoToolbox framework once so dyld/codec-registry load doesn't skew baseline vs later.
        let warmupStore = ReplayRingBufferStore(baseURL: tempRoot.appendingPathComponent("warmup"), retentionMinutes: 5)
        let warmupFolder = try await warmupStore.prepare("warmup")
        let warmupPipeline = ReplayDisplayPipeline(
            display: prepared[0].display,
            folder: warmupFolder,
            store: warmupStore,
            generation: 0,
            scheduleWallClockRotation: false,
            failed: { _ in }
        )
        let warmupEntry = prepared[0].samples[0]
        await withCheckedContinuation { cont in
            warmupPipeline.queue.async {
                warmupPipeline.processSampleBuffer(warmupEntry.sample, of: .screen, now: baseDate)
                cont.resume()
            }
        }
        try await warmupPipeline.seal(now: baseDate.addingTimeInterval(1.0))

        // =========================================================================
        // 1. PRIMARY 120s 3-DISPLAY REALISTIC WORKLOAD BENCHMARK (3x median)
        // =========================================================================
        struct MainRunMetrics {
            let encodedFrames: Int
            let skippedDuplicateFrames: Int
            let droppedIdleFrames: Int
            let segmentRotations: Int
            let procCpuUsPerFrame: Double
            let instrKPerFrame: Double
            let mainCpuUsPerFrame: Double
            let captureUsPerFrame: Double
            let convertUsPerFrame: Double
            let encodeUsPerFrame: Double
            let writeUsPerFrame: Double
            let encodeP50Ms: Double
            let encodeP95Ms: Double
            let steadyRssMB: Double
            let peakRssMB: Double
            let baselineFootprintMB: Double
            let steadyFootprintMB: Double
            let peakFootprintMB: Double
            let allocsPerFrame: Double
            let allocKBPerFrame: Double
            let diskBytesPerMin: Double
            let logicalWriteBytesPerMin: Double
            let wakeupsPerSimSec: Double
            let keyframeIndexKB: Double
        }

        let trials = 3
        let totalFrames = Double(ticksPerDisplay * prepared.count) // 720
        var mainRuns: [MainRunMetrics] = []
        var lastSegments: [ReplaySegment] = []
        var lastStore: ReplayRingBufferStore?

        for trial in 0..<trials {
            let mainStoreRoot = tempRoot.appendingPathComponent("main-120s-\(trial)")
            let store = ReplayRingBufferStore(baseURL: mainStoreRoot, retentionMinutes: 5)
            let telemetry = ReplayPipelineTelemetry()
            let generation = await store.generation
            var pipelines: [ReplayDisplayPipeline] = []
            for item in prepared {
                let folder = try await store.prepare(item.display.id)
                pipelines.append(ReplayDisplayPipeline(
                    display: item.display,
                    folder: folder,
                    store: store,
                    generation: generation,
                    telemetry: telemetry,
                    scheduleWallClockRotation: false,
                    failed: { error in
                        Issue.record("Pipeline failure during benchmark: \(error)")
                    }
                ))
            }

            var rssSamplesBytes: [UInt64] = []
            var footprintSamplesBytes: [UInt64] = []
            let preSnap = ReplayBenchProbes.snapshotProcess()
            let preMainCpuUs = ReplayBenchProbes.threadCpuUs(mainThreadPort)

            let (_, allocCount, allocBytes) = try await ReplayBenchAllocCounter.measure {
                for tick in 0..<ticksPerDisplay {
                    for d in 0..<prepared.count {
                        let pipeline = pipelines[d]
                        let entry = prepared[d].samples[tick]
                        pipeline.queue.async {
                            pipeline.processSampleBuffer(entry.sample, of: .screen, now: entry.date)
                        }
                    }
                    if tick % 30 == 29 {
                        await withTaskGroup(of: Void.self) { group in
                            for pipeline in pipelines {
                                group.addTask {
                                    await withCheckedContinuation { cont in
                                        pipeline.queue.async { cont.resume() }
                                    }
                                }
                            }
                        }
                        let mid = ReplayBenchProbes.snapshotProcess()
                        rssSamplesBytes.append(mid.residentBytes)
                        footprintSamplesBytes.append(mid.physFootprintBytes)
                    }
                }

                let endDate = baseDate.addingTimeInterval(Double(durationSeconds))
                for pipeline in pipelines {
                    try await pipeline.seal(now: endDate)
                }
            }

            let postSnap = ReplayBenchProbes.snapshotProcess()
            let postMainCpuUs = ReplayBenchProbes.threadCpuUs(mainThreadPort)
            let tSnap = telemetry.snapshot()
            lastSegments = await store.segments()
            lastStore = store
            let totalDiskBytes = await store.bytesOnDisk
            let indexBytes = ReplayKeyframeIndex.shared.bytesIndexed(under: mainStoreRoot)
            let sortedEnc = tSnap.encodeLatenciesNs.sorted()

            mainRuns.append(MainRunMetrics(
                encodedFrames: tSnap.encodedFrames,
                skippedDuplicateFrames: tSnap.skippedDuplicateFrames,
                droppedIdleFrames: tSnap.droppedIdleFrames,
                segmentRotations: tSnap.segmentRotations,
                procCpuUsPerFrame: Double(postSnap.totalCpuNs &- preSnap.totalCpuNs) / 1000.0 / totalFrames,
                instrKPerFrame: Double(postSnap.instructions &- preSnap.instructions) / 1000.0 / totalFrames,
                mainCpuUsPerFrame: Double(postMainCpuUs &- preMainCpuUs) / totalFrames,
                captureUsPerFrame: Double(tSnap.captureHandlingCpuNs) / 1000.0 / totalFrames,
                convertUsPerFrame: Double(tSnap.conversionCpuNs) / 1000.0 / totalFrames,
                encodeUsPerFrame: Double(tSnap.encodeCpuNs) / 1000.0 / totalFrames,
                writeUsPerFrame: Double(tSnap.writeCpuNs) / 1000.0 / totalFrames,
                encodeP50Ms: Self.percentile(sortedEnc, 0.50) / 1_000_000.0,
                encodeP95Ms: Self.percentile(sortedEnc, 0.95) / 1_000_000.0,
                steadyRssMB: Double(Self.median(rssSamplesBytes)) / (1024.0 * 1024.0),
                peakRssMB: Double(max(rssSamplesBytes.max() ?? postSnap.residentBytes, postSnap.residentBytes)) / (1024.0 * 1024.0),
                baselineFootprintMB: Double(preSnap.physFootprintBytes) / (1024.0 * 1024.0),
                steadyFootprintMB: Double(Self.median(footprintSamplesBytes)) / (1024.0 * 1024.0),
                peakFootprintMB: Double(max(footprintSamplesBytes.max() ?? postSnap.physFootprintBytes, postSnap.physFootprintBytes)) / (1024.0 * 1024.0),
                allocsPerFrame: Double(allocCount) / totalFrames,
                allocKBPerFrame: Double(allocBytes) / 1024.0 / totalFrames,
                diskBytesPerMin: Double(totalDiskBytes) / (Double(durationSeconds) / 60.0),
                logicalWriteBytesPerMin: Double(postSnap.logicalWritesBytes &- preSnap.logicalWritesBytes) / (Double(durationSeconds) / 60.0),
                wakeupsPerSimSec: Double(postSnap.totalWakeups &- preSnap.totalWakeups) / Double(durationSeconds),
                keyframeIndexKB: Double(indexBytes) / 1024.0
            ))
            if trial < trials - 1 {
                try? await store.clear()
                try? FileManager.default.removeItem(at: mainStoreRoot)
            }
        }

        let segments = lastSegments
        let procCpuUsPerFrame = Self.medianDouble(mainRuns.map(\.procCpuUsPerFrame))
        let instrKPerFrame = Self.medianDouble(mainRuns.map(\.instrKPerFrame))
        let mainCpuUsPerFrame = Self.medianDouble(mainRuns.map(\.mainCpuUsPerFrame))
        let captureUsPerFrame = Self.medianDouble(mainRuns.map(\.captureUsPerFrame))
        let convertUsPerFrame = Self.medianDouble(mainRuns.map(\.convertUsPerFrame))
        let encodeUsPerFrame = Self.medianDouble(mainRuns.map(\.encodeUsPerFrame))
        let writeUsPerFrame = Self.medianDouble(mainRuns.map(\.writeUsPerFrame))
        let encodeP50Ms = Self.medianDouble(mainRuns.map(\.encodeP50Ms))
        let encodeP95Ms = Self.medianDouble(mainRuns.map(\.encodeP95Ms))
        let steadyRssMB = Self.medianDouble(mainRuns.map(\.steadyRssMB))
        let peakRssMB = Self.medianDouble(mainRuns.map(\.peakRssMB))
        let baselineFootprintMB = Self.medianDouble(mainRuns.map(\.baselineFootprintMB))
        let steadyFootprintMB = Self.medianDouble(mainRuns.map(\.steadyFootprintMB))
        let peakFootprintMB = Self.medianDouble(mainRuns.map(\.peakFootprintMB))
        let allocsPerFrame = Self.medianDouble(mainRuns.map(\.allocsPerFrame))
        let allocKBPerFrame = Self.medianDouble(mainRuns.map(\.allocKBPerFrame))
        let diskBytesPerMin = Self.medianDouble(mainRuns.map(\.diskBytesPerMin))
        let logicalWriteBytesPerMin = Self.medianDouble(mainRuns.map(\.logicalWriteBytesPerMin))
        let wakeupsPerSimSec = Self.medianDouble(mainRuns.map(\.wakeupsPerSimSec))
        let keyframeIndexKB = Self.medianDouble(mainRuns.map(\.keyframeIndexKB))
        let repRun = mainRuns[trials / 2]

        // =========================================================================
        // 2. 100%-ACTIVE WORST-CASE STRESS PASS (3 displays × 30s @ 2fps = 180 frames, 3x median)
        // =========================================================================
        let activeFrames = Double(60 * prepared.count) // 180
        var activeCpuList: [Double] = []
        var activeInstrKList: [Double] = []
        var activeAllocsList: [Double] = []
        var activeDiskList: [Double] = []
        var activeEncP50List: [Double] = []
        var activeEncP95List: [Double] = []

        for trial in 0..<trials {
            let activeRoot = tempRoot.appendingPathComponent("active-30s-\(trial)")
            let activeStore = ReplayRingBufferStore(baseURL: activeRoot, retentionMinutes: 5)
            let activeTelemetry = ReplayPipelineTelemetry()
            var activePipelines: [ReplayDisplayPipeline] = []
            for item in prepared {
                let folder = try await activeStore.prepare(item.display.id)
                activePipelines.append(ReplayDisplayPipeline(
                    display: item.display,
                    folder: folder,
                    store: activeStore,
                    generation: 0,
                    telemetry: activeTelemetry,
                    scheduleWallClockRotation: false,
                    failed: { error in Issue.record("Active pass error: \(error)") }
                ))
            }
            let preActive = ReplayBenchProbes.snapshotProcess()
            let (_, activeAllocs, _) = try await ReplayBenchAllocCounter.measure {
                for tick in 0..<60 {
                    for d in 0..<prepared.count {
                        let pipeline = activePipelines[d]
                        let entry = prepared[d].activeSamples[tick]
                        pipeline.queue.async {
                            pipeline.processSampleBuffer(entry.sample, of: .screen, now: entry.date)
                        }
                    }
                }
                for pipeline in activePipelines {
                    try await pipeline.seal(now: baseDate.addingTimeInterval(30.0))
                }
            }
            let postActive = ReplayBenchProbes.snapshotProcess()
            let activeTSnap = activeTelemetry.snapshot()
            let activeEncSorted = activeTSnap.encodeLatenciesNs.sorted()
            activeCpuList.append(Double(postActive.totalCpuNs &- preActive.totalCpuNs) / 1000.0 / activeFrames)
            activeInstrKList.append(Double(postActive.instructions &- preActive.instructions) / 1000.0 / activeFrames)
            activeAllocsList.append(Double(activeAllocs) / activeFrames)
            activeDiskList.append(Double(await activeStore.bytesOnDisk) / 0.5)
            activeEncP50List.append(Self.percentile(activeEncSorted, 0.50) / 1_000_000.0)
            activeEncP95List.append(Self.percentile(activeEncSorted, 0.95) / 1_000_000.0)
            try? await activeStore.clear()
            try? FileManager.default.removeItem(at: activeRoot)
        }
        let activeCpuUsPerFrame = Self.medianDouble(activeCpuList)
        let activeInstrKPerFrame = Self.medianDouble(activeInstrKList)
        let activeAllocsPerFrame = Self.medianDouble(activeAllocsList)
        let activeDiskBytesPerMin = Self.medianDouble(activeDiskList)
        let activeEncP50Ms = Self.medianDouble(activeEncP50List)
        let activeEncP95Ms = Self.medianDouble(activeEncP95List)

        // =========================================================================
        // 3. REAL-TIME PACED WAKEUPS/SEC PROBE (3s @ real 2fps across 3 displays, 3x median)
        // =========================================================================
        var pacedWakeupsList: [Double] = []
        for trial in 0..<trials {
            let pacedRoot = tempRoot.appendingPathComponent("paced-3s-\(trial)")
            let pacedStore = ReplayRingBufferStore(baseURL: pacedRoot, retentionMinutes: 5)
            var pacedPipelines: [ReplayDisplayPipeline] = []
            for item in prepared {
                let folder = try await pacedStore.prepare(item.display.id)
                pacedPipelines.append(ReplayDisplayPipeline(
                    display: item.display,
                    folder: folder,
                    store: pacedStore,
                    generation: 0,
                    scheduleWallClockRotation: true,
                    failed: { _ in }
                ))
            }
            let prePaced = ReplayBenchProbes.snapshotProcess()
            for tick in 0..<6 {
                for d in 0..<prepared.count {
                    let pipeline = pacedPipelines[d]
                    let entry = prepared[d].samples[tick]
                    pipeline.queue.async {
                        pipeline.processSampleBuffer(entry.sample, of: .screen, now: Date())
                    }
                }
                try await Task.sleep(for: .milliseconds(500))
            }
            for pipeline in pacedPipelines {
                try await pipeline.seal()
            }
            let postPaced = ReplayBenchProbes.snapshotProcess()
            let pacedWallSec = max(0.1, Double(postPaced.uptimeNs &- prePaced.uptimeNs) / 1_000_000_000.0)
            pacedWakeupsList.append(Double(postPaced.totalWakeups &- prePaced.totalWakeups) / pacedWallSec)
            try? await pacedStore.clear()
            try? FileManager.default.removeItem(at: pacedRoot)
        }
        let pacedWakeupsPerSec = Self.medianDouble(pacedWakeupsList)

        // =========================================================================
        // 4. SCRUB LATENCY & CPU BENCHMARK AT -02:45 (165s back in a 180s timeline, 3x median)
        // =========================================================================
        let display1Segments = segments.filter { $0.displayID == prepared[0].display.id }.sorted { $0.start < $1.start }
        #expect(!display1Segments.isEmpty)

        let timelineStart = baseDate
        let timelineSegments: [ReplayTimelineSegment] = (0..<12).map { idx in
            let source = display1Segments[idx % display1Segments.count]
            let segStart = timelineStart.addingTimeInterval(Double(idx) * 15.0)
            let segEnd = segStart.addingTimeInterval(15.0)
            return ReplayTimelineSegment(
                id: "scrub-seg-\(idx)",
                displayID: 1,
                url: source.url,
                start: segStart,
                end: segEnd
            )
        }
        // referenceNow = timelineStart + 182.3s -> -02:45 (165s back) lands at t = 17.3s (offset 2.3s into seg 1).
        let referenceNow = timelineStart.addingTimeInterval(182.3)
        let targetMinus0245 = referenceNow.addingTimeInterval(-165.0)
        #expect(ReplayTimelineMath.formatRelativeOffset(timestamp: targetMinus0245, referenceNow: referenceNow) == "\u{2212}02:45")

        // Cold scrub (-02:45, .scrub quality, 3 fresh readers -> median CPU + wall)
        var coldScrubWallMsList: [Double] = []
        var coldScrubCpuUsList: [Double] = []
        var coldScrubAllocsList: [Double] = []
        for _ in 0..<trials {
            let reader = ReplayFrameReader()
            let pre = ReplayBenchProbes.snapshotProcess()
            let (frame, allocs, _) = try await ReplayBenchAllocCounter.measure {
                try await reader.loadLatestFrame(at: targetMinus0245, in: timelineSegments, quality: .scrub)
            }
            let post = ReplayBenchProbes.snapshotProcess()
            #expect(frame != nil)
            coldScrubWallMsList.append(Double(post.uptimeNs &- pre.uptimeNs) / 1_000_000.0)
            coldScrubCpuUsList.append(Double(post.totalCpuNs &- pre.totalCpuNs) / 1000.0)
            coldScrubAllocsList.append(Double(allocs))
        }
        let coldScrubMs = Self.medianDouble(coldScrubWallMsList)
        let coldScrubCpuUs = Self.medianDouble(coldScrubCpuUsList)
        let coldScrubAllocs = Self.medianDouble(coldScrubAllocsList)

        // Cold full-res (-02:45, .fullResolution quality, 3 fresh readers -> median CPU + wall)
        var coldFullWallMsList: [Double] = []
        var coldFullCpuUsList: [Double] = []
        for _ in 0..<trials {
            let reader = ReplayFrameReader()
            let pre = ReplayBenchProbes.snapshotProcess()
            let frame = try await reader.loadLatestFrame(at: targetMinus0245, in: timelineSegments, quality: .fullResolution)
            let post = ReplayBenchProbes.snapshotProcess()
            #expect(frame != nil)
            coldFullWallMsList.append(Double(post.uptimeNs &- pre.uptimeNs) / 1_000_000.0)
            coldFullCpuUsList.append(Double(post.totalCpuNs &- pre.totalCpuNs) / 1000.0)
        }
        let coldFullMs = Self.medianDouble(coldFullWallMsList)
        let coldFullCpuUs = Self.medianDouble(coldFullCpuUsList)

        // Interactive 20-step scrub sweep around -02:45 (3 trials -> median CPU/step, allocs/step, wall p50/p95)
        var sweepCpuPerStepList: [Double] = []
        var sweepAllocsPerStepList: [Double] = []
        var sweepP50List: [Double] = []
        var sweepP95List: [Double] = []
        for _ in 0..<trials {
            let sweepReader = ReplayFrameReader()
            var sweepNs: [UInt64] = []
            let pre = ReplayBenchProbes.snapshotProcess()
            let (_, allocs, _) = try await ReplayBenchAllocCounter.measure {
                for step in 0..<20 {
                    let ts = targetMinus0245.addingTimeInterval(Double(step) * 0.5)
                    let t0 = ReplayPipelineTelemetry.uptimeNowNs()
                    let frame = try await sweepReader.loadLatestFrame(at: ts, in: timelineSegments, quality: .scrub)
                    let dt = ReplayPipelineTelemetry.uptimeNowNs() &- t0
                    #expect(frame != nil)
                    sweepNs.append(dt)
                }
            }
            let post = ReplayBenchProbes.snapshotProcess()
            sweepNs.sort()
            sweepCpuPerStepList.append(Double(post.totalCpuNs &- pre.totalCpuNs) / 1000.0 / 20.0)
            sweepAllocsPerStepList.append(Double(allocs) / 20.0)
            sweepP50List.append(Self.percentile(sweepNs, 0.50) / 1_000_000.0)
            sweepP95List.append(Self.percentile(sweepNs, 0.95) / 1_000_000.0)
        }
        let sweepCpuPerStepUs = Self.medianDouble(sweepCpuPerStepList)
        let sweepAllocsPerStep = Self.medianDouble(sweepAllocsPerStepList)
        let sweepP50Ms = Self.medianDouble(sweepP50List)
        let sweepP95Ms = Self.medianDouble(sweepP95List)

        // Clean up the last trial's store & in-memory keyframe index now that scrub benchmarks finished.
        if let lastStore {
            try? await lastStore.clear()
        }

        // =========================================================================
        // 5. PRINT STRUCTURED BENCHMARK REPORT (3x MEDIAN)
        // =========================================================================
        let report = """

        ================================================================================
        VETO REPLAY BENCHMARK REPORT (3x median | 3 displays: 5120x2160, 3024x1964, 2560x1440 @ 2fps x 120s)
        ================================================================================
        Workload frames:        \(Int(totalFrames)) total | \(repRun.encodedFrames) encoded | \(repRun.skippedDuplicateFrames) skipped-dup | \(repRun.droppedIdleFrames) dropped-idle | \(repRun.segmentRotations) rotations
        Process CPU / frame:    \(Self.fmt(procCpuUsPerFrame, 1)) us  (instructions/frame: \(Self.fmt(instrKPerFrame, 1)) K)
          - Capture handling:   \(Self.fmt(captureUsPerFrame, 1)) us/frame
          - Conversion:         \(Self.fmt(convertUsPerFrame, 1)) us/frame
          - Encode (incl init): \(Self.fmt(encodeUsPerFrame, 1)) us/frame
          - Write + publish:    \(Self.fmt(writeUsPerFrame, 1)) us/frame
        Main-thread CPU/frame:  \(Self.fmt(mainCpuUsPerFrame, 2)) us
        Encode latency p50/p95: \(Self.fmt(encodeP50Ms, 2)) ms / \(Self.fmt(encodeP95Ms, 2)) ms (under load)
        RSS steady / peak:      \(Self.fmt(steadyRssMB, 1)) MB / \(Self.fmt(peakRssMB, 1)) MB
        Footprint pre/std/peak: \(Self.fmt(baselineFootprintMB, 1)) MB / \(Self.fmt(steadyFootprintMB, 1)) MB / \(Self.fmt(peakFootprintMB, 1)) MB (delta peak: +\(Self.fmt(max(0, peakFootprintMB - baselineFootprintMB), 1)) MB)
        Keyframe index RAM:     \(Self.fmt(keyframeIndexKB, 1)) KB (\(Self.fmt(keyframeIndexKB / 1024.0, 2)) MB)
        Allocations / frame:    \(Self.fmt(allocsPerFrame, 1)) allocs (\(Self.fmt(allocKBPerFrame, 1)) KB/frame)
        Disk bytes / minute:    \(Self.fmt(diskBytesPerMin / 1024.0, 1)) KB/min (\(Self.fmt(diskBytesPerMin / (1024.0 * 1024.0), 2)) MB/min) | logical writes: \(Self.fmt(logicalWriteBytesPerMin / 1024.0, 1)) KB/min
        Wakeups / second:       \(Self.fmt(wakeupsPerSimSec, 2)) /sim-s  |  \(Self.fmt(pacedWakeupsPerSec, 2)) /real-s (3s paced, under load)
        Scrub -02:45 cold:      \(Self.fmt(coldScrubCpuUs, 1)) us CPU / \(Self.fmt(coldScrubAllocs, 0)) allocs / \(Self.fmt(coldScrubMs, 2)) ms wall (under load) [.scrub]
                                \(Self.fmt(coldFullCpuUs, 1)) us CPU / \(Self.fmt(coldFullMs, 2)) ms wall (under load) [.fullResolution]
        Scrub sweep 20x:        \(Self.fmt(sweepCpuPerStepUs, 1)) us CPU/step / \(Self.fmt(sweepAllocsPerStep, 0)) allocs/step / p50 \(Self.fmt(sweepP50Ms, 2)) ms, p95 \(Self.fmt(sweepP95Ms, 2)) ms (under load)
        --- 100%-Active 30s Worst-Case (180 frames, all changing, 3x median) ---
        Active CPU / frame:     \(Self.fmt(activeCpuUsPerFrame, 1)) us (instr: \(Self.fmt(activeInstrKPerFrame, 1)) K) | allocs/frame: \(Self.fmt(activeAllocsPerFrame, 1))
        Active encode p50/p95:  \(Self.fmt(activeEncP50Ms, 2)) ms / \(Self.fmt(activeEncP95Ms, 2)) ms (under load)
        Active disk / minute:   \(Self.fmt(activeDiskBytesPerMin / 1024.0, 1)) KB/min (\(Self.fmt(activeDiskBytesPerMin / (1024.0 * 1024.0), 2)) MB/min)
        ================================================================================
        """
        print(report)
        #expect(segments.count >= 3)
        #expect(mainCpuUsPerFrame < 50.0)
    }

    private static func percentile(_ sorted: [UInt64], _ p: Double) -> Double {
        guard !sorted.isEmpty else { return 0 }
        let idx = min(sorted.count - 1, max(0, Int((Double(sorted.count - 1) * p).rounded())))
        return Double(sorted[idx])
    }

    private static func median(_ values: [UInt64]) -> UInt64 {
        guard !values.isEmpty else { return 0 }
        let s = values.sorted()
        return s[s.count / 2]
    }

    private static func medianDouble(_ values: [Double]) -> Double {
        guard !values.isEmpty else { return 0 }
        let s = values.sorted()
        return s[s.count / 2]
    }

    private static func fmt(_ value: Double, _ decimals: Int) -> String {
        String(format: "%.\(decimals)f", value)
    }
}
