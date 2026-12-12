import Foundation
import Testing
@testable import MiniBoxCore

@Suite("Splash · exclusive local tiers", .timeLimit(.minutes(1)))
struct MiniBoxSplashTierManagerTests {
    typealias Tier = MiniBoxSplashTier

    private actor Servers {
        var resident: Tier?
        var calls: [String] = []
        var draining: Tier?
        var warming = false
        var polls = 0
        let stopFails: Bool
        let neverReady: Bool
        let polling = AsyncStream<Void>.makeStream()

        init(_ resident: Tier, stopFails: Bool = false, neverReady: Bool = false) {
            self.resident = resident
            self.stopFails = stopFails
            self.neverReady = neverReady
        }

        nonisolated func manager() -> MiniBoxSplashTierManager {
            MiniBoxSplashTierManager(
                processRunner: { await self.run($0, $1) },
                readinessProber: { await self.ready($0) },
                isInstalled: { _ in true }, pollInterval: .milliseconds(1)
            )
        }

        func run(_ url: URL, _ arguments: [String]) -> Int32 {
            calls.append(([url.lastPathComponent] + arguments).joined(separator: " "))
            if arguments == ["stop"] {
                if stopFails { return 1 }
                draining = resident
                resident = nil
            } else {
                #expect(resident == nil && draining == nil)
                resident = url.lastPathComponent == Tier.fast.controlBinaryName ? .fast : .deep
                warming = true
            }
            return 0
        }

        func ready(_ url: URL) -> Bool {
            if url == draining?.readyURL {
                draining = nil
                return true
            }
            guard url == resident?.readyURL else { return false }
            polls += 1
            if warming {
                polling.continuation.yield()
                warming = neverReady
                return false
            }
            return true
        }
    }

    private let roundTrip = [
        "qwen4-uncensored stop", "qwen38-uncensored start",
        "qwen38-uncensored stop", "qwen4-uncensored start"
    ]

    @Test func switchesBothWaysAndWaitsForReadiness() async throws {
        let servers = Servers(.fast)
        let manager = servers.manager()
        #expect(try await manager.ensureTier(.deep) == Tier.deep.endpointURL)
        #expect(try await manager.ensureTier(.fast) == Tier.fast.endpointURL)
        #expect(await servers.calls == roundTrip)
        #expect(await servers.polls == 4)
    }

    @Test func readyAndAutomaticRequestsLeaveDeepResident() async throws {
        let servers = Servers(.deep)
        let manager = servers.manager()
        let profile = MiniBoxAIProfile(backend: .splashLocal)
        #expect(Tier.from(profile: profile) == nil)
        try await manager.beginInference(for: Tier.from(profile: profile))
        #expect(await manager.preferredResidentEndpoint() == Tier.deep.endpointURL)
        #expect(try await manager.ensureTier(.deep) == Tier.deep.endpointURL)
        await manager.endInference()
        #expect(await servers.calls.isEmpty)
    }

    @Test func concurrentRequestsCoalesceAndSerialize() async throws {
        let servers = Servers(.fast)
        let manager = servers.manager()
        try await manager.beginInference(for: nil)
        let waiting = AsyncStream<String>.makeStream()
        let first = Task { try await manager.ensureTier(.deep) { waiting.continuation.yield($0) } }
        var messages = waiting.stream.makeAsyncIterator()
        let status = await messages.next()
        #expect(status?.contains("Aguardando") == true)
        #expect(await servers.calls.isEmpty)
        let joined = Task { try await manager.ensureTier(.deep) { waiting.continuation.yield($0) } }
        _ = await messages.next()
        let reverse = Task { try await manager.ensureTier(.fast) { waiting.continuation.yield($0) } }
        _ = await messages.next()
        #expect(await servers.calls.isEmpty)
        await manager.endInference()
        #expect(try await first.value == Tier.deep.endpointURL)
        #expect(try await joined.value == Tier.deep.endpointURL)
        #expect(try await reverse.value == Tier.fast.endpointURL)
        #expect(await servers.calls == roundTrip)
    }

    @Test func cancelledPollReleasesTheQueue() async throws {
        let servers = Servers(.fast, neverReady: true)
        let manager = servers.manager()
        let pending = Task { try await manager.ensureTier(.deep) }
        var polls = servers.polling.stream.makeAsyncIterator()
        _ = await polls.next()
        pending.cancel()
        await #expect(throws: CancellationError.self) { try await pending.value }
        try await manager.beginInference(for: nil)
        await manager.endInference()
        #expect(await servers.calls == Array(roundTrip.prefix(2)))
    }

    @MainActor @Test func cancelledWarmupClearsInlineProgress() async {
        let servers = Servers(.fast, neverReady: true)
        let state = MiniBoxSplashTierState(manager: servers.manager())
        let pending = Task { await state.switchTo(.deep) }
        var polls = servers.polling.stream.makeAsyncIterator()
        _ = await polls.next()
        #expect(state.switchingTo == .deep)
        #expect(state.switchStartedAt != nil)
        #expect(state.statusMessage != nil)
        pending.cancel()
        #expect(await pending.value == false)
        #expect(state.switchingTo == nil)
        #expect(state.switchStartedAt == nil)
        #expect(await servers.calls == Array(roundTrip.prefix(2)))
    }

    @Test func failedStopNeverStartsPeer() async {
        let servers = Servers(.fast, stopFails: true)
        do {
            try await servers.manager().ensureTier(.deep)
            Issue.record("A failed stop must abort the switch")
        } catch MiniBoxAIRunnerError.serverUnreachable(let url) {
            #expect(url == Tier.deep.endpointURL)
        } catch { Issue.record(error) }
        #expect(await servers.calls == ["qwen4-uncensored stop"])
    }

    @Test func pinnedModelsAndEffort() {
        var profile = MiniBoxAIProfile(backend: .splashLocal, model: Tier.fast.defaultModelID, effort: .medium)
        var payload: [String: Any] = [:]
        #expect(Tier.from(profile: profile) == .fast)
        Tier.applyEffort(profile, to: &payload)
        #expect(payload["reasoning_effort"] as? String == "high")
        profile.endpointURL = Tier.deep.endpointURL
        profile.model = Tier.deep.defaultModelID
        profile.effort = .high
        #expect(Tier.from(profile: profile) == .deep)
        Tier.applyEffort(profile, to: &payload)
        #expect(payload["reasoning_effort"] as? String == "medium")
        profile.effort = .off
        payload = [:]
        Tier.applyEffort(profile, to: &payload)
        #expect(payload["reasoning_effort"] == nil)
        #expect(payload["chat_template_kwargs"] as? [String: Bool] == ["enable_thinking": false])
        profile.endpointURL = "https://custom.invalid/v1"
        #expect(Tier.from(profile: profile) == nil)
    }

    @Test func warmingPeerWithMissingHelperRefusesToStartTarget() async {
        let manager = MiniBoxSplashTierManager(
            processRunner: { _, _ in
                Issue.record("Must never invoke start while warming peer cannot be stopped")
                return 0
            },
            readinessProber: { _ in false },
            peerAliveProber: { $0 == Tier.fast.readyURL },
            isInstalled: { $0.lastPathComponent == Tier.deep.controlBinaryName },
            pollInterval: .milliseconds(5)
        )
        do {
            try await manager.ensureTier(.deep)
            Issue.record("Must refuse to launch deep while fast peer is warming with missing stop helper")
        } catch MiniBoxAIRunnerError.serverUnreachable(let url) {
            #expect(url == Tier.deep.endpointURL)
        } catch {
            Issue.record(error)
        }
    }

    @Test func hungSubprocessTimesOutAndUnblocksQueue() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("splash-hang-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let sleeper = dir.appendingPathComponent("sleep-helper")
        try Data("#!/bin/sh\nsleep 30\n".utf8).write(to: sleeper)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: sleeper.path)

        let fastReady = ManagedAtomicBool(false)
        let manager = MiniBoxSplashTierManager(
            processRunner: { url, args in
                if url.lastPathComponent == Tier.deep.controlBinaryName && args == ["start"] {
                    return try await MiniBoxSplashTierManager.runControlForTesting(sleeper, args, timeout: .milliseconds(150))
                }
                if url.lastPathComponent == Tier.fast.controlBinaryName && args == ["start"] {
                    fastReady.set(true)
                }
                return 0
            },
            readinessProber: { url in url == Tier.fast.readyURL && fastReady.get() },
            peerAliveProber: { _ in false },
            isInstalled: { _ in true },
            pollInterval: .milliseconds(5),
            controlTimeout: .milliseconds(150)
        )
        do {
            _ = try await manager.ensureTier(.deep)
            Issue.record("Hung subprocess must fail on timeout")
        } catch MiniBoxAIRunnerError.serverUnreachable(let url) {
            #expect(url == Tier.deep.endpointURL)
        }
        // Queue must recover cleanly immediately after the timed-out helper!
        #expect(try await manager.ensureTier(.fast) == Tier.fast.endpointURL)
    }
}

private final class ManagedAtomicBool: @unchecked Sendable {
    private let lock = NSLock()
    private var value: Bool
    init(_ value: Bool) { self.value = value }
    func get() -> Bool { lock.lock(); defer { lock.unlock() }; return value }
    func set(_ newValue: Bool) { lock.lock(); defer { lock.unlock() }; value = newValue }
}
