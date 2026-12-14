import AppKit
import Observation

@MainActor @Observable
public final class ReplayCoordinator {
    public static let shared = ReplayCoordinator()
    public private(set) var state: ReplayState = .off
    public private(set) var displays: [ReplayDisplay] = []
    public private(set) var settings = ReplaySettings.load(from: .standard)
    public private(set) var bytesOnDisk: Int64 = 0

    private let privacy = ReplayPrivacyGuard()
    private let store = ReplayRingBufferStore()
    private var recorder: ScreenReplayRecorder?
    private var startup: Task<Void, Error>?
    private var transition: Task<Void, Never>?
    private var revision = 0
    private var paused: String?

    private init() {}

    public func bootstrap() {
        guard startup == nil, !ReplayPrivacyGuard.suppressed else { return }
        privacy.blockedBundleIDs = settings.blockedBundleIDs
        privacy.changed = { [weak self] name in self?.handle(name) }
        privacy.observe()
        startup = Task {
            try await store.evict(retentionMinutes: settings.minutes)
            try await store.restore()
            bytesOnDisk = await store.bytesOnDisk
        }
        restart()
        Task {
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(5))
                if settings.enabled || bytesOnDisk > 0 { await trim() }
            }
        }
    }

    public func apply(_ settings: ReplaySettings) {
        guard !ReplayPrivacyGuard.suppressed else { return }
        let old = self.settings
        self.settings = settings
        settings.save(to: .standard)
        privacy.blockedBundleIDs = settings.blockedBundleIDs
        if startup == nil { bootstrap(); return }
        if old.minutes != settings.minutes { Task { await trim() } }
        if case .failed = state { restart() }
        else if old.enabled != settings.enabled || old.blockedBundleIDs != settings.blockedBundleIDs { restart() }
    }

    private func trim() async {
        do {
            try await store.evict(retentionMinutes: settings.minutes)
            bytesOnDisk = await store.bytesOnDisk
        } catch { restart(failure: error.localizedDescription) }
    }

    private func handle(_ name: Notification.Name) {
        if name == NSApplication.willTerminateNotification {
            recorder?.halt()
            // Termination does not wait for a main-actor Task.
            if settings.wipeOnQuit {
                let done = DispatchSemaphore(value: 0)
                Task.detached { [store] in
                    defer { done.signal() }
                    try? await store.clear()
                }
                done.wait()
            }
            return
        }
        let sleep = name == NSWorkspace.willSleepNotification || name == NSWorkspace.screensDidSleepNotification
        if sleep && settings.wipeOnSleep {
            recorder?.halt()
            Task { try? await clear() }
        } else if settings.enabled && (privacy.pauseReason != paused || name == NSApplication.didChangeScreenParametersNotification
                                      || name == NSWorkspace.didLaunchApplicationNotification) {
            restart()
        }
    }

    // Stop accepting frames immediately. Serialize asynchronous stop/start across rapid privacy changes.
    private func restart(failure: String? = nil) {
        revision += 1
        let token = revision
        recorder?.halt()
        paused = privacy.pauseReason
        state = settings.enabled ? .starting : .off
        transition = Task { [self, transition] in
            await transition?.value
            guard token == revision else { return }
            await recorder?.stop()
            recorder = nil
            bytesOnDisk = await store.bytesOnDisk
            displays = []
            do {
                try await startup?.value
                guard token == revision else { return }
                if let failure { state = .failed(failure); return }
                guard settings.enabled else { state = .off; return }
                paused = privacy.pauseReason
                if let paused { state = .paused(paused); return }
                let engine = ScreenReplayRecorder()
                recorder = engine
                let screens = try await engine.start(store: store, blocked: settings.blockedBundleIDs) { [weak self] error in
                    Task { @MainActor in
                        guard let self, self.revision == token else { return }
                        self.restart(failure: error.localizedDescription)
                    }
                }
                guard token == revision else { return }
                displays = screens
                state = .recording
            } catch {
                guard token == revision else { return }
                await recorder?.stop()
                recorder = nil
                if token == revision { state = .failed(error.localizedDescription) }
            }
        }
    }

    public func clear() async throws {
        guard !ReplayPrivacyGuard.suppressed else { return }
        recorder?.halt()
        do { try await store.clear() }
        catch {
            restart(failure: error.localizedDescription)
            throw error
        }
        bytesOnDisk = 0
        restart()
    }

    public func segments(for displayID: String) async -> [ReplaySegment] {
        await allSegments().filter { $0.displayID == displayID }
    }

    public func allSegments() async -> [ReplaySegment] {
        try? await startup?.value
        return await store.segments()
    }

    public func sealCurrentSegments() async throws {
        try await recorder?.sealCurrentSegments()
        bytesOnDisk = await store.bytesOnDisk
    }
}
