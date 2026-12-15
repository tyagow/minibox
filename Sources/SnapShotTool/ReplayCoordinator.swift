import AVFoundation
import AppKit
import Observation

@MainActor @Observable
public final class ReplayCoordinator {
    public static let shared = ReplayCoordinator()
    public private(set) var state: ReplayState = .off
    public private(set) var displays: [ReplayDisplay] = []
    public private(set) var settings = ReplaySettings.load(from: .standard)
    public private(set) var bytesOnDisk: Int64 = 0

    private static let pauseKey = "minibox.snapshot.replay.userPaused"
    private let defaults: UserDefaults?
    private(set) var userPaused: Bool
    private let syntheticPipelines: (() -> [ReplayDisplayPipeline])?

    var reviewingPausedRecording: Bool {
        if case .paused = state { return userPaused && paused == nil }
        return false
    }

    @discardableResult
    func toggleRecordingPause() -> Task<Void, Error>? {
        guard settings.enabled else { return nil }
        userPaused.toggle()
        defaults?.set(userPaused, forKey: Self.pauseKey)
        return restart()
    }

    private let privacy = ReplayPrivacyGuard()
    private let store: ReplayRingBufferStore
    /// Replay search: reads the text of saved movies; drops it when a movie is evicted or wiped.
    let search: ReplaySearchService
    var cursor: ReplayCursorTimeline { store.cursor }
    var cacheRoot: URL { store.baseURL }
    private(set) var liveFrames: [UInt32: ReplayLiveFrames] = [:]

    private func connect(_ pipelines: [ReplayDisplayPipeline]) {
        displays = pipelines.map(\.display)
        liveFrames = Dictionary(uniqueKeysWithValues: pipelines.map { ($0.display.displayID, $0.liveFrames) })
    }

    func snapshot(after revision: Int) async -> (revision: Int, segments: [ReplaySegment])? {
        guard let update = await store.snapshot(after: revision) else { return nil }
        indexRevision = update.revision
        bytesOnDisk = update.bytes
        return (update.revision, update.segments)
    }

    private let isIsolatedForTesting: Bool
    private var recorder: ScreenReplayRecorder?
    private var startup: Task<Void, Error>?
    private var transition: Task<Void, Error>?
    private var maintenance: Task<Void, Never>?
    private var idleMonitor: Task<Void, Never>?
    private var bootstrapped = false
    private(set) var revision = 0
    private(set) var indexRevision = 0
    private var paused: String?
    private var activeFPS = 2

    private init() {
        defaults = .standard
        userPaused = UserDefaults.standard.bool(forKey: Self.pauseKey)
        syntheticPipelines = nil
        // A test process must never index, evict or wipe the owner's real recording.
        self.store = ReplayPrivacyGuard.suppressed
            ? ReplayRingBufferStore(baseURL: URL.temporaryDirectory.appending(path: "minibox.test.replay.\(UUID().uuidString)"))
            : ReplayRingBufferStore()
        self.search = ReplaySearchService(root: store.baseURL, defaults: .standard, runsInBackground: !ReplayPrivacyGuard.suppressed)
        self.isIsolatedForTesting = false
    }

    /// Isolated coordinator bound to a temporary store for deterministic lifecycle & privacy tests.
    /// Only the supplied test defaults and synthetic display pipelines are used.
    init(isolatedStore: ReplayRingBufferStore, initialSettings: ReplaySettings = ReplaySettings(enabled: true),
         defaults: UserDefaults? = nil, pipelines: @escaping () -> [ReplayDisplayPipeline] = { [] }) {
        self.defaults = defaults
        userPaused = defaults?.bool(forKey: Self.pauseKey) ?? false
        syntheticPipelines = pipelines
        self.store = isolatedStore
        self.search = ReplaySearchService(root: isolatedStore.baseURL, defaults: defaults, runsInBackground: false)
        self.settings = initialSettings
        self.isIsolatedForTesting = true
        self.bootstrapped = true
        // A Mac in use, on power, with an ordinary app in front: the real idle time or front app never decides a test.
        self.privacy.frontmostApp = { "com.apple.finder" }
        self.privacy.systemContext = { ReplayPowerPolicy.Context() }
        if initialSettings.enabled {
            if userPaused { state = .paused("Gravação pausada") }
            else { startSynthetic(pipelines()) }
        }
        self.privacy.blockedBundleIDs = initialSettings.blockedBundleIDs
        self.privacy.changed = { [weak self] name in self?.handle(name) }
    }

    private func startSynthetic(_ pipelines: [ReplayDisplayPipeline]) {
        recorder = ScreenReplayRecorder(pipelines: pipelines)
        connect(pipelines)
        state = .recording
    }

    private func purgeInMemoryScrubCaches() {
        cursor.clear()
        for frames in liveFrames.values { frames.halt() }
        ReplayKeyframeIndex.shared.removeAll(under: store.baseURL)
        ReplayHardwareKeyframeDecoder.shared.purge()
    }

    func receiveNotificationForTesting(_ notification: Notification) async {
        precondition(isIsolatedForTesting)
        privacy.receive(notification)
        _ = try? await transition?.value
    }

    func applySettingsForTesting(_ newSettings: ReplaySettings) async {
        precondition(isIsolatedForTesting)
        let old = self.settings
        self.settings = newSettings
        privacy.blockedBundleIDs = newSettings.blockedBundleIDs
        if !newSettings.enabled {
            purgeInMemoryScrubCaches()
        }
        if case .failed = state {
            _ = try? await restart().value
        } else if old.enabled != newSettings.enabled || old.blockedBundleIDs != newSettings.blockedBundleIDs {
            _ = try? await restart().value
        }
    }

    public func bootstrap() {
        guard !bootstrapped, !ReplayPrivacyGuard.suppressed else { return }
        bootstrapped = true
        privacy.blockedBundleIDs = settings.blockedBundleIDs
        privacy.changed = { [weak self] name in self?.handle(name) }
        privacy.observe()
        search.start(self)
        // A failed launch scan must not fail every later restart: recording works without old movies.
        startup = Task {
            try? await store.evict(retentionMinutes: settings.minutes)
            try? await store.restore()
            bytesOnDisk = await store.bytesOnDisk
            scheduleMaintenanceIfNeeded()
        }
        restart()
    }

    /// Demand-driven coalesced eviction timer: 0 wakeups when off & empty; sleeps until the oldest segment expires.
    private func scheduleMaintenanceIfNeeded() {
        maintenance?.cancel()
        maintenance = nil
        guard settings.enabled || bytesOnDisk > 0 else { return }
        maintenance = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                let delay: TimeInterval
                if let nextExpire = await self.store.nextExpirationDelay(retentionMinutes: self.settings.minutes) {
                    delay = max(15.0, nextExpire + 1.0)
                } else if self.settings.enabled {
                    delay = max(30.0, Double(self.settings.minutes * 60))
                } else {
                    return
                }
                do {
                    try await Task.sleep(for: .seconds(delay), tolerance: .seconds(5))
                } catch {
                    return
                }
                guard !Task.isCancelled else { return }
                if self.settings.enabled || self.bytesOnDisk > 0 {
                    await self.trim()
                } else {
                    return
                }
            }
        }
    }

    public func apply(_ settings: ReplaySettings) {
        guard !ReplayPrivacyGuard.suppressed else { return }
        let old = self.settings
        self.settings = settings
        settings.save(to: .standard)
        privacy.blockedBundleIDs = settings.blockedBundleIDs
        if !settings.enabled {
            purgeInMemoryScrubCaches()
        }
        if !bootstrapped { bootstrap(); return }
        if old.minutes != settings.minutes { Task { await trim() } }
        if case .failed = state { restart() }
        else if old.enabled != settings.enabled || old.blockedBundleIDs != settings.blockedBundleIDs { restart() }
        scheduleMaintenanceIfNeeded()
    }

    private func trim() async {
        let token = revision
        do {
            // Reconcile with the disk: drop movies removed behind our back, discard orphan partials.
            try? await store.restore()
            try await store.evict(retentionMinutes: settings.minutes)
            await search.sync(store.segments())
            cursor.trim(before: Date().addingTimeInterval(-Double(settings.minutes * 60)))
            bytesOnDisk = await store.bytesOnDisk
            indexRevision = await store.indexRevision
        } catch {
            if token == revision { restart(failure: Self.message(for: error)) }
        }
    }

    private func handle(_ name: Notification.Name) {
        if name == NSApplication.willTerminateNotification {
            revision += 1
            maintenance?.cancel()
            idleMonitor?.cancel()
            recorder?.halt()
            purgeInMemoryScrubCaches()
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
        let sleep = name == NSWorkspace.willSleepNotification
            || name == NSWorkspace.screensDidSleepNotification
        let privacyPauseEvent = sleep
            || name == ReplayPrivacyGuard.screenLockedNotification
            || name == ReplayPrivacyGuard.screenSaverDidStartNotification
            || name == NSWorkspace.sessionDidResignActiveNotification
        if privacyPauseEvent {
            purgeInMemoryScrubCaches()
        }
        if sleep && settings.wipeOnSleep {
            restart(wipe: true)
        } else if name == ProcessInfo.thermalStateDidChangeNotification
                    || name == Notification.Name.NSProcessInfoPowerStateDidChange
                    || name == ReplayPrivacyGuard.powerSourceDidChangeNotification {
            reconcilePowerAndIdle()
        } else if name == NSWorkspace.didLaunchApplicationNotification {
            if settings.enabled && privacy.pauseReason != paused {
                restart()
                return
            }
            // Update include-only SCContentFilter in place instead of tearing down streams & HEVC encoders.
            guard settings.enabled, state == .recording else { return }
            let token = revision
            Task { @MainActor [weak self] in
                guard let self, self.revision == token, let recorder = self.recorder else { return }
                do {
                    try await recorder.refreshContentFilters(blocked: self.settings.blockedBundleIDs)
                } catch {
                    if self.revision == token { self.restart() }
                }
            }
        } else if settings.enabled && (privacy.pauseReason != paused || name == NSApplication.didChangeScreenParametersNotification) {
            restart()
        }
    }

    /// Updates frame rate (2 fps <-> 1 fps) in place on thermal/battery/idle changes,
    /// or pauses/resumes when crossing a power/idle/lock pause boundary.
    private func reconcilePowerAndIdle() {
        guard settings.enabled else { return }
        let newPause = privacy.pauseReason
        if newPause != paused {
            restart()
            return
        }
        guard state == .recording else { return }
        let desiredFPS = privacy.targetFPS
        if desiredFPS != activeFPS {
            activeFPS = desiredFPS
            let token = revision
            Task { @MainActor [weak self] in
                guard let self, self.revision == token else { return }
                await self.recorder?.updateTargetFrameRate(desiredFPS)
            }
        }
    }

    /// Low-frequency (30s coalesced, 10s leeway) HID idle check, active only when Replay is enabled.
    private func scheduleIdleMonitorIfNeeded() {
        idleMonitor?.cancel()
        idleMonitor = nil
        guard settings.enabled else { return }
        idleMonitor = Task { [weak self] in
            while !Task.isCancelled {
                do {
                    try await Task.sleep(for: .seconds(30), tolerance: .seconds(10))
                } catch {
                    return
                }
                guard !Task.isCancelled, let self, self.settings.enabled else { return }
                self.reconcilePowerAndIdle()
            }
        }
    }

    // Stop accepting frames immediately. Serialize asynchronous stop/start across rapid privacy changes.
    @discardableResult
    private func restart(failure: String? = nil, wipe: Bool = false) -> Task<Void, Error> {
        revision += 1
        let token = revision
        recorder?.halt()
        paused = privacy.pauseReason
        state = settings.enabled ? .starting : .off
        if !userPaused { displays = [] }
        liveFrames = [:]
        cursor.clear()
        let next = Task<Void, Error> { [self, transition] in
            _ = try? await transition?.value
            // A later wake, settings edit or display change must not skip an outstanding wipe.
            guard wipe || token == revision else { return }
            await recorder?.stop()
            recorder = nil
            if wipe {
                _ = try? await startup?.value
                do {
                    try await store.clear()
                    await search.wipe()
                    startup = nil
                } catch {
                    if token == revision { state = .failed(Self.message(for: error)) }
                    throw error
                }
            }
            bytesOnDisk = await store.bytesOnDisk
            do {
                try await startup?.value
                guard token == revision else { return }
                if let failure { state = .failed(failure); return }
                guard settings.enabled else {
                    purgeInMemoryScrubCaches()
                    state = .off
                    scheduleIdleMonitorIfNeeded()
                    scheduleMaintenanceIfNeeded()
                    return
                }
                paused = privacy.pauseReason
                if paused != nil || userPaused {
                    purgeInMemoryScrubCaches()
                    if userPaused && displays.isEmpty && !isIsolatedForTesting {
                        // On launch while paused, match retained movies without opening a capture stream.
                        displays = NSScreen.screens.compactMap { screen in
                            guard let id = screen.deviceDescription[.init("NSScreenNumber")] as? UInt32,
                                  let uuid = CGDisplayCreateUUIDFromDisplayID(id)?.takeRetainedValue() else { return nil }
                            let size = ReplayDisplay.dimensions(width: Int(screen.frame.width), height: Int(screen.frame.height))
                            return ReplayDisplay(id: CFUUIDCreateString(nil, uuid) as String, displayID: id,
                                name: screen.localizedName, width: size.width, height: size.height)
                        }
                    }
                    state = .paused(paused ?? "Gravação pausada")
                    if !isIsolatedForTesting {
                        scheduleIdleMonitorIfNeeded()
                    }
                    return
                }
                if let syntheticPipelines {
                    startSynthetic(syntheticPipelines())
                    return
                }
                let initialFPS = privacy.targetFPS
                activeFPS = initialFPS
                let engine = ScreenReplayRecorder()
                recorder = engine
                try await engine.start(store: store, blocked: settings.blockedBundleIDs,
                                                     retentionMinutes: settings.minutes, fps: initialFPS) { [weak self] error in
                    Task { @MainActor in
                        guard let self, self.revision == token else { return }
                        self.restart(failure: Self.message(for: error))
                    }
                }
                guard token == revision else { return }
                connect(engine.pipelines)
                state = .recording
                scheduleMaintenanceIfNeeded()
                scheduleIdleMonitorIfNeeded()
            } catch {
                guard token == revision else { return }
                await recorder?.stop()
                recorder = nil
                if token == revision { state = .failed(Self.message(for: error)) }
            }
        }
        transition = next
        return next
    }

    /// Text for the Replay screen. File-system and movie-writer errors name private cache paths in
    /// system wording ("o arquivo … não existe"); the owner sees one plain sentence instead.
    static func message(for error: Error) -> String {
        if let replay = error as? ReplayError, let text = replay.errorDescription { return text }
        let domain = (error as NSError).domain
        if domain == NSCocoaErrorDomain || domain == NSPOSIXErrorDomain || domain == AVFoundationErrorDomain {
            return ReplayError.writing.errorDescription ?? ""
        }
        return error.localizedDescription
    }

    public func clear() async throws {
        guard !ReplayPrivacyGuard.suppressed else { return }
        try await restart(wipe: true).value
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
        indexRevision = await store.indexRevision
    }
}
