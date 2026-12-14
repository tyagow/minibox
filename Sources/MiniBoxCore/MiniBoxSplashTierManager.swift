import Darwin
import Foundation
import Observation

public enum MiniBoxSplashTier: String, CaseIterable, Codable, Sendable, Identifiable {
    case fast, deep

    public var id: String { rawValue }
    public var port: Int { self == .fast ? 8000 : 8001 }
    public var endpointURL: String { "http://127.0.0.1:\(port)/v1" }
    public var readyURL: URL { URL(string: "http://127.0.0.1:\(port)/ready")! }
    public var displayName: String { self == .fast ? "Qwen4-35B-A3B" : "Qwen3.8-27B" }
    /// User-facing tier name in PT-BR. The wire value stays `rawValue` ("fast" / "deep").
    public var tierName: String { self == .fast ? "Rápida" : "Profunda" }
    public var shortBadge: String { self == .fast ? "⚡ Rápida · 35B-A3B" : "🧠 Profunda · 27B" }
    public var defaultModelID: String {
        self == .fast
            ? "OpenUncensored/Qwen4-35B-A3B-Uncensored-GGUF:Q4_K_M"
            : "HauhauCS/Qwen3.8-27B-Uncensored-HauhauCS-Aggressive-MTP-GGUF:Q4_K_P"
    }
    public var controlBinaryName: String { self == .fast ? "qwen4-uncensored" : "qwen38-uncensored" }
    public var summary: String { self == .fast ? "MoE · 1M · visão" : "Denso · 256K · visão" }
    public var supportedEfforts: [MiniBoxAIEffort] {
        self == .fast ? [.low, .high, .xhigh] : [.low, .medium, .xhigh]
    }
    var peer: Self { self == .fast ? .deep : .fast }

    public static func from(profile: MiniBoxAIProfile) -> Self? {
        guard profile.backend == .splashLocal,
              allCases.contains(where: { $0.endpointURL == profile.resolvedEndpointURL }) else { return nil }
        let model = profile.model.trimmingCharacters(in: .whitespacesAndNewlines)
        // The default URL alone is never a pin. A saved model can also come from the global catalog.
        return allCases.first {
            $0.defaultModelID == model || $0.displayName == model || ($0 == .fast ? "Qwen4" : "Qwen3.8") == model
        }
    }

    public static func applyEffort(_ profile: MiniBoxAIProfile, to payload: inout [String: Any]) {
        let tier = allCases.first { $0.endpointURL == profile.resolvedEndpointURL }
        switch profile.effort {
        case .off: payload["chat_template_kwargs"] = ["enable_thinking": false]
        case .medium: payload["reasoning_effort"] = tier == .fast ? "high" : tier == .deep ? "medium" : "low"
        case .high: payload["reasoning_effort"] = tier == .deep ? "medium" : "high"
        case .low, .xhigh: payload["reasoning_effort"] = profile.effort.rawValue
        }
    }
}

public actor MiniBoxSplashTierManager {
    public static let shared = MiniBoxSplashTierManager()
    public typealias Status = @Sendable (String) -> Void
    typealias Runner = @Sendable (URL, [String]) async throws -> Int32
    typealias Prober = @Sendable (URL) async -> Bool

    private let run: Runner
    private let ready: Prober
    private let peerAlive: Prober
    private let installed: @Sendable (URL) -> Bool
    private let pollInterval: Duration
    private let controlTimeout: Duration

    init(processRunner: Runner? = nil, readinessProber: Prober? = nil,
         peerAliveProber: Prober? = nil,
         isInstalled: @escaping @Sendable (URL) -> Bool = isExecutable,
         pollInterval: Duration = .milliseconds(500),
         controlTimeout: Duration = .seconds(15)) {
        self.controlTimeout = controlTimeout
        let timeout = controlTimeout
        run = processRunner ?? { url, arguments in
            try await Self.runControl(url, arguments, timeout: timeout)
        }
        let effectiveReady = readinessProber ?? Self.probe
        ready = effectiveReady
        if let peerAliveProber {
            peerAlive = peerAliveProber
        } else if readinessProber != nil {
            peerAlive = effectiveReady
        } else {
            peerAlive = Self.probePeerAlive
        }
        installed = isInstalled
        self.pollInterval = pollInterval
    }

    private static func isExecutable(_ url: URL) -> Bool {
        guard let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey]),
              values.isRegularFile == true, values.isSymbolicLink == false else { return false }
        return FileManager.default.isExecutableFile(atPath: url.path)
    }

    private func control(_ tier: MiniBoxSplashTier) -> URL? {
        let url = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".local/bin").appendingPathComponent(tier.controlBinaryName)
        return installed(url) ? url : nil
    }

    private final class SubprocessGate: @unchecked Sendable {
        private let lock = NSLock()
        private var resumed = false
        let process: Process
        private var continuation: CheckedContinuation<Int32, Error>?
        private var timeoutTask: Task<Void, Never>?

        init(process: Process, continuation: CheckedContinuation<Int32, Error>) {
            self.process = process
            self.continuation = continuation
        }

        func launch(timeout: Duration, timeoutTarget: String) {
            lock.lock()
            guard !resumed else {
                lock.unlock()
                return
            }
            process.terminationHandler = { [weak self] proc in
                self?.finish(.success(proc.terminationStatus), terminateProcess: false)
            }
            do {
                try process.run()
            } catch {
                lock.unlock()
                finish(.failure(error), terminateProcess: false)
                return
            }
            let task = Task.detached { [weak self] in
                try? await Task.sleep(for: timeout)
                self?.finish(.failure(MiniBoxAIRunnerError.serverUnreachable(timeoutTarget)), terminateProcess: true)
            }
            timeoutTask = task
            lock.unlock()
        }

        func finish(_ result: Result<Int32, Error>, terminateProcess: Bool) {
            lock.lock()
            guard !resumed else {
                lock.unlock()
                return
            }
            resumed = true
            let cont = continuation
            continuation = nil
            let timer = timeoutTask
            timeoutTask = nil
            lock.unlock()

            timer?.cancel()
            if terminateProcess && process.isRunning {
                let proc = process
                let pid = proc.processIdentifier
                proc.terminate()
                if pid > 0 {
                    DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 0.5) {
                        if proc.isRunning { kill(pid, SIGKILL) }
                    }
                }
            }
            cont?.resume(with: result)
        }
    }

    static func runControlForTesting(_ url: URL, _ arguments: [String], timeout: Duration = .seconds(15)) async throws -> Int32 {
        try await runControl(url, arguments, timeout: timeout)
    }

    private static func runControl(_ url: URL, _ arguments: [String], timeout: Duration = .seconds(15)) async throws -> Int32 {
        let process = Process()
        process.executableURL = url
        process.arguments = arguments
        // GUI launches lack Homebrew on PATH. Keep script port/model overrides out of the environment.
        process.environment = ["HOME": FileManager.default.homeDirectoryForCurrentUser.path,
                               "PATH": "/usr/bin:/bin:/usr/sbin:/sbin:/opt/homebrew/bin:/usr/local/bin"]
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice

        let gateBox = NSLock()
        nonisolated(unsafe) var activeGate: SubprocessGate?
        nonisolated(unsafe) var cancelledBeforeGate = false

        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                let gate = SubprocessGate(process: process, continuation: continuation)
                gateBox.lock()
                let alreadyCancelled = cancelledBeforeGate || Task.isCancelled
                activeGate = gate
                gateBox.unlock()

                if alreadyCancelled {
                    gate.finish(.failure(CancellationError()), terminateProcess: false)
                    return
                }
                gate.launch(timeout: timeout, timeoutTarget: url.lastPathComponent)
            }
        } onCancel: {
            gateBox.lock()
            cancelledBeforeGate = true
            let gate = activeGate
            gateBox.unlock()
            gate?.finish(.failure(CancellationError()), terminateProcess: true)
        }
    }

    private static func probe(_ url: URL) async -> Bool {
        let request = URLRequest(url: url, timeoutInterval: 1.5)
        let response = try? await MiniBoxAIRunner.localNoRedirectSession.data(for: request).1
        return (response as? HTTPURLResponse)?.statusCode == 200
    }

    /// Detects a peer server that is either ready, warming up (any HTTP response including 503),
    /// or still holds a live Splash runtime PID lock on its port so two 48 GB models never race.
    private static func probePeerAlive(_ readyURL: URL) async -> Bool {
        if let port = readyURL.port {
            let endpoint = "http://127.0.0.1:\(port)/v1"
            if MiniBoxAIBackend.discoveredSplashEndpoints().contains(endpoint) {
                return true
            }
        }
        let request = URLRequest(url: readyURL, timeoutInterval: 1.5)
        if let response = try? await MiniBoxAIRunner.localNoRedirectSession.data(for: request).1,
           response is HTTPURLResponse {
            return true
        }
        return false
    }

    public func installedTiers() -> Set<MiniBoxSplashTier> {
        Set(MiniBoxSplashTier.allCases.filter { control($0) != nil })
    }

    public func preferredResidentEndpoint() async -> String? {
        for tier in MiniBoxSplashTier.allCases where await ready(tier.readyURL) {
            return tier.endpointURL
        }
        return nil
    }

    // Reserve inference before resuming a waiter. Otherwise a queued switch could stop the
    // just-selected server between ensureTier returning and the stream registering itself.
    private struct Waiter {
        let id: UUID
        let target: MiniBoxSplashTier?
        let inference: Bool
        let status: Status?
        let continuation: CheckedContinuation<Void, Error>
    }
    private var queue: [Waiter] = []
    private var worker: Task<Void, Never>?
    private var switching: MiniBoxSplashTier?
    private var activeInferences = 0

    @discardableResult
    public func ensureTier(_ target: MiniBoxSplashTier, onStatus: Status? = nil) async throws -> String {
        try await acquire(target, inference: false, onStatus: onStatus)
        return target.endpointURL
    }

    public func beginInference(for target: MiniBoxSplashTier?, onStatus: Status? = nil) async throws {
        try await acquire(target, inference: true, onStatus: onStatus)
    }

    public func endInference() {
        activeInferences -= 1
    }

    private func acquire(_ target: MiniBoxSplashTier?, inference: Bool, onStatus: Status?) async throws {
        try Task.checkCancellation()
        if target == nil && worker == nil {
            activeInferences += 1
            return
        }
        let id = UUID()
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                if let switching {
                    onStatus?("Aguardando Splash → \(switching.displayName)…")
                }
                queue.append(Waiter(id: id, target: target, inference: inference, status: onStatus, continuation: continuation))
                schedule()
            }
        } onCancel: {
            Task { await self.cancel(id) }
        }
    }

    private func cancel(_ id: UUID) {
        guard let index = queue.firstIndex(where: { $0.id == id }) else { return }
        let waiter = queue.remove(at: index)
        waiter.continuation.resume(throwing: CancellationError())
        if !queue.contains(where: { $0.target == switching }) { worker?.cancel() }
    }

    private func schedule() {
        guard worker == nil else { return }
        while let first = queue.first, first.target == nil {
            queue.removeFirst()
            activeInferences += 1
            first.continuation.resume()
        }
        guard let target = queue.first?.target else { return }
        switching = target
        worker = Task {
            do {
                try await switchExclusively(to: target)
                if self === Self.shared { await MiniBoxSplashTierState.shared.finished(target, ready: true) }
                finish(target, error: nil)
            } catch {
                if self === Self.shared { await MiniBoxSplashTierState.shared.finished(target, ready: false) }
                finish(target, error: MiniBoxAIRunnerError.serverUnreachable(target.endpointURL))
            }
        }
    }

    private func finish(_ target: MiniBoxSplashTier, error: Error?) {
        // A new caller may arrive while a cancelled control process is still exiting.
        if !Task.isCancelled {
            let group = queue.filter { $0.target == target }
            queue.removeAll { $0.target == target }
            for waiter in group {
                if let error { waiter.continuation.resume(throwing: error) }
                else {
                    if waiter.inference { activeInferences += 1 }
                    waiter.continuation.resume()
                }
            }
        }
        switching = nil
        worker = nil
        schedule()
    }

    private func switchExclusively(to target: MiniBoxSplashTier) async throws {
        try Task.checkCancellation()
        if await ready(target.readyURL) { return }
        let failure = MiniBoxAIRunnerError.serverUnreachable(target.endpointURL)
        guard let executable = control(target) else { throw failure }
        // Publish phases from the exclusive worker, including swaps triggered by inference.
        func report(_ phase: String) async {
            let message = "\(phase) · Splash \(target.tierName) (~15s)"
            for waiter in queue where waiter.target == target { waiter.status?(message) }
            if self === Self.shared { await MiniBoxSplashTierState.shared.progress(target, phase: phase) }
        }
        if activeInferences > 0 {
            await report("Aguardando a resposta local")
            while activeInferences > 0 { try await Task.sleep(for: .milliseconds(50)) }
        }
        try Task.checkCancellation()
        await report("Liberando memória")
        try Task.checkCancellation()
        func isPeerUp() async -> Bool {
            if await ready(target.peer.readyURL) { return true }
            return await peerAlive(target.peer.readyURL)
        }
        if let peer = control(target.peer) {
            guard try await run(peer, ["stop"]) == 0 else { throw failure }
            try Task.checkCancellation()
            let stopDeadline = ContinuousClock.now + .seconds(10)
            while await isPeerUp() {
                guard ContinuousClock.now < stopDeadline else { throw failure }
                try await Task.sleep(for: pollInterval)
            }
        } else if await isPeerUp() {
            // Peer is alive or warming up, but its control helper is missing — refuse to start target and OOM 48 GB RAM.
            throw failure
        }
        try Task.checkCancellation()
        await report("Iniciando o servidor")
        try Task.checkCancellation()
        guard try await run(executable, ["start"]) == 0 else { throw failure }
        await report("Aquecendo o modelo")
        let deadline = ContinuousClock.now + .seconds(45)
        while ContinuousClock.now < deadline {
            try Task.checkCancellation()
            if await ready(target.readyURL) { return }
            try await Task.sleep(for: pollInterval)
        }
        throw failure
    }
}

@MainActor @Observable
public final class MiniBoxSplashTierState {
    public static let shared = MiniBoxSplashTierState()
    public private(set) var activeTier: MiniBoxSplashTier?
    public private(set) var switchingTo: MiniBoxSplashTier?
    public private(set) var statusMessage: String?
    public private(set) var switchStartedAt: Date?
    public private(set) var installedTiers: Set<MiniBoxSplashTier> = []
    private let manager: MiniBoxSplashTierManager

    public init(manager: MiniBoxSplashTierManager = .shared) {
        self.manager = manager
    }

    public func refresh() async {
        installedTiers = await manager.installedTiers()
        guard switchingTo == nil else { return }
        guard !installedTiers.isEmpty else {
            activeTier = nil
            return
        }
        let endpoint = await manager.preferredResidentEndpoint()
        guard !Task.isCancelled, switchingTo == nil else { return }
        activeTier = MiniBoxSplashTier.allCases.first { $0.endpointURL == endpoint }
    }

    fileprivate func progress(_ tier: MiniBoxSplashTier, phase: String) {
        if switchingTo != tier { switchStartedAt = Date() }
        switchingTo = tier
        statusMessage = phase
    }

    fileprivate func finished(_ tier: MiniBoxSplashTier, ready: Bool) {
        if ready { activeTier = tier }
        guard switchingTo == tier else { return }
        switchingTo = nil
        switchStartedAt = nil
        statusMessage = ready ? nil : "Não foi possível ativar \(tier.displayName)."
    }

    @discardableResult
    public func switchTo(_ tier: MiniBoxSplashTier) async -> Bool {
        guard switchingTo == nil else { return false }
        progress(tier, phase: "Verificando o servidor")
        do {
            try await manager.ensureTier(tier)
            if self !== Self.shared { finished(tier, ready: true) }
            return true
        } catch {
            finished(tier, ready: false)
            await refresh()
            return false
        }
    }
}
