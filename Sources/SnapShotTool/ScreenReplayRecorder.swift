import AppKit
@preconcurrency import ScreenCaptureKit

@MainActor
final class ScreenReplayRecorder {
    private var streams: [(stream: SCStream, display: SCDisplay, pipeline: ReplayDisplayPipeline)] = []
    private var cursorTask: Task<Void, Never>?
    private(set) var pipelines: [ReplayDisplayPipeline]

    init(pipelines: [ReplayDisplayPipeline] = []) {
        self.pipelines = pipelines
    }
    private var halted = false
    private var targetFPS = 2

    nonisolated static func makeStreamConfiguration(display: ReplayDisplay, fps: Int = 2) -> SCStreamConfiguration {
        let clampedFPS = max(1, fps)
        let config = SCStreamConfiguration()
        config.width = display.width
        config.height = display.height
        config.pixelFormat = kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange
        config.minimumFrameInterval = CMTime(value: 1, timescale: CMTimeScale(clampedFPS))
        // At <= 2 fps (500ms+ cadence), 2 IOSurface slots suffice and cut capture buffer RAM by 33%.
        config.queueDepth = 2
        config.showsCursor = false
        config.capturesAudio = false
        config.scalesToFit = true
        // Nominal capture avoids 2x Retina supersampling in WindowServer before downscaling to <= 1440px.
        config.captureResolution = .nominal
        config.shouldBeOpaque = true
        config.ignoreShadowsDisplay = true
        return config
    }

    func start(store: ReplayRingBufferStore, blocked: Set<String>, retentionMinutes: Int = 5, fps: Int = 2,
               failed: @escaping @Sendable (Error) -> Void) async throws {
        guard CGPreflightScreenCaptureAccess() else { throw ReplayError.permission }
        targetFPS = max(1, fps)
        let segmentDuration = ReplayDisplayPipeline.segmentDuration(forRetentionMinutes: retentionMinutes)
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: false)
        guard !halted else { throw CancellationError() }
        // New processes are invisible until the launch notification refreshes this list.
        let included = content.applications.filter {
            ReplayPrivacyGuard.canRecord($0.bundleIdentifier, pid: $0.processID, blocked: blocked)
        }
        let generation = await store.generation
        for source in content.displays where CGDisplayIsActive(source.displayID) != 0 {
            guard let uuid = CGDisplayCreateUUIDFromDisplayID(source.displayID)?.takeRetainedValue() else { continue }
            let screen = NSScreen.screens.first { ($0.deviceDescription[.init("NSScreenNumber")] as? UInt32) == source.displayID }
            let size = ReplayDisplay.dimensions(width: source.width, height: source.height)
            let display = ReplayDisplay(id: CFUUIDCreateString(nil, uuid) as String, displayID: source.displayID,
                                        name: screen?.localizedName ?? "Tela \(source.displayID)", width: size.width, height: size.height)
            let folder = try await store.prepare(display.id)
            guard !halted else { throw CancellationError() }
            let pipeline = ReplayDisplayPipeline(display: display, folder: folder, store: store, generation: generation,
                                                 segmentDuration: segmentDuration, failed: failed)
            pipeline.updateTargetFrameRate(targetFPS)
            let filter = SCContentFilter(display: source, including: included, exceptingWindows: [])
            let config = Self.makeStreamConfiguration(display: display, fps: targetFPS)
            let stream = SCStream(filter: filter, configuration: config, delegate: pipeline)
            try stream.addStreamOutput(pipeline, type: .screen, sampleHandlerQueue: pipeline.queue)
            streams.append((stream, source, pipeline))
            pipelines.append(pipeline)
            try await stream.startCapture()
            guard !halted else { throw CancellationError() }
        }
        guard !streams.isEmpty else { throw ReplayError.displays }
        let screens = pipelines.map(\.display)
        // AppKit coordinates are in points with a bottom-left origin. The coordinator
        // recreates this mapping when display parameters change.
        let bounds = screens.compactMap { display -> (UInt32, CGRect)? in
            guard let screen = NSScreen.screens.first(where: {
                ($0.deviceDescription[.init("NSScreenNumber")] as? UInt32) == display.displayID
            }) else { return nil }
            return (display.displayID, screen.frame)
        }
        cursorTask = Task { [cursor = store.cursor] in
            while !Task.isCancelled {
                let mouse = NSEvent.mouseLocation
                if let (id, rect) = bounds.first(where: { $0.1.contains(mouse) }) {
                    let location = CGPoint(x: (mouse.x - rect.minX) / rect.width, y: (rect.maxY - mouse.y) / rect.height)
                    cursor.record(.init(displayID: id, location: location), at: Date())
                }
                try? await Task.sleep(for: .milliseconds(100), tolerance: .milliseconds(10))
            }
        }
    }

    func updateTargetFrameRate(_ fps: Int) async {
        let clamped = max(1, fps)
        guard !halted, clamped != targetFPS else { return }
        targetFPS = clamped
        for entry in streams {
            guard !halted else { return }
            let config = Self.makeStreamConfiguration(display: entry.pipeline.display, fps: clamped)
            try? await entry.stream.updateConfiguration(config)
            entry.pipeline.updateTargetFrameRate(clamped)
        }
    }

    /// Updates each active SCStream's include-only filter in place without tearing down streams or encoders.
    func refreshContentFilters(blocked: Set<String>) async throws {
        guard !halted, !streams.isEmpty else { return }
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: false)
        guard !halted else { return }
        let included = content.applications.filter {
            ReplayPrivacyGuard.canRecord($0.bundleIdentifier, pid: $0.processID, blocked: blocked)
        }
        let displayByID = Dictionary(uniqueKeysWithValues: content.displays.map { ($0.displayID, $0) })
        for entry in streams {
            guard !halted else { return }
            let scDisplay = displayByID[entry.display.displayID] ?? entry.display
            let filter = SCContentFilter(display: scDisplay, including: included, exceptingWindows: [])
            try await entry.stream.updateContentFilter(filter)
        }
    }

    func halt() {
        halted = true
        cursorTask?.cancel()
        for pipeline in pipelines { pipeline.halt() }
    }

    func stop() async {
        halt()
        // Stop all streams before waiting for any one display to flush its movie.
        let stops = streams.map { entry in
            Task { @MainActor in
                try? await entry.stream.stopCapture()
                try? entry.stream.removeStreamOutput(entry.pipeline, type: .screen)
            }
        }
        for stop in stops { await stop.value }
        for pipeline in pipelines { try? await pipeline.seal(releaseEncoder: true) }
        streams.removeAll()
        pipelines.removeAll()
    }

    func sealCurrentSegments() async throws {
        for entry in streams {
            guard !halted else { return }
            try await entry.pipeline.seal()
        }
    }
}
