import AppKit
@preconcurrency import ScreenCaptureKit

@MainActor
final class ScreenReplayRecorder {
    private var streams: [(SCStream, ReplayDisplayPipeline)] = []
    private var halted = false

    func start(store: ReplayRingBufferStore, blocked: Set<String>,
               failed: @escaping @Sendable (Error) -> Void) async throws -> [ReplayDisplay] {
        guard CGPreflightScreenCaptureAccess() else { throw ReplayError.permission }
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
            let pipeline = ReplayDisplayPipeline(display: display, folder: folder, store: store, generation: generation, failed: failed)
            let filter = SCContentFilter(display: source, including: included, exceptingWindows: [])
            let config = SCStreamConfiguration()
            config.width = size.width
            config.height = size.height
            config.pixelFormat = kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange
            config.minimumFrameInterval = CMTime(value: 1, timescale: 2)
            config.queueDepth = 3
            config.showsCursor = false
            config.capturesAudio = false
            config.scalesToFit = true
            let stream = SCStream(filter: filter, configuration: config, delegate: pipeline)
            try stream.addStreamOutput(pipeline, type: .screen, sampleHandlerQueue: pipeline.queue)
            streams.append((stream, pipeline))
            try await stream.startCapture()
            guard !halted else { throw CancellationError() }
        }
        guard !streams.isEmpty else { throw ReplayError.displays }
        return streams.map { $0.1.display }
    }

    func halt() {
        halted = true
        for (_, pipeline) in streams { pipeline.halt() }
    }

    func stop() async {
        halt()
        for (stream, pipeline) in streams {
            try? await stream.stopCapture()
            try? stream.removeStreamOutput(pipeline, type: .screen)
            try? await pipeline.seal(releaseEncoder: true)
        }
        streams.removeAll()
    }

    func sealCurrentSegments() async throws {
        for (_, pipeline) in streams {
            guard !halted else { return }
            try await pipeline.seal()
        }
    }
}
