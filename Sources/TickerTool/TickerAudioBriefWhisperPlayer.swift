import AppKit
import Foundation
import MiniBoxCore
import Observation

// MARK: - Speech Engine Abstraction

/// Main-actor speech backend for the opt-in 6-second AudioBrief Whisper (`⌘⇧A`).
/// Production reads through `MiniBoxVoice.shared`, the one voice chosen in Ajustes › Voz;
/// tests inject `SilentWhisperSpeechEngine`.
@MainActor
public protocol WhisperSpeechEngine: AnyObject {
    var onFinished: (@MainActor (UUID) -> Void)? { get set }
    var onCancelled: (@MainActor (UUID) -> Void)? { get set }
    /// Nothing was read. The text says why.
    var onFailed: (@MainActor (UUID, String) -> Void)? { get set }

    func speak(text: String, itemID: UUID, language: String)
    func stopImmediately()
}

/// Deterministic silent mock engine for unit/integration tests — never touches audio hardware.
@MainActor
public final class SilentWhisperSpeechEngine: WhisperSpeechEngine {
    public struct SpokenCall: Equatable, Sendable {
        public let itemID: UUID
        public let text: String
        public let language: String
    }

    public var onFinished: (@MainActor (UUID) -> Void)?
    public var onCancelled: (@MainActor (UUID) -> Void)?
    public var onFailed: (@MainActor (UUID, String) -> Void)?

    public private(set) var spokenCalls: [SpokenCall] = []
    public private(set) var stopCount: Int = 0
    public private(set) var isSpeaking: Bool = false
    public private(set) var activeItemID: UUID?

    public init() {}

    public func speak(text: String, itemID: UUID, language: String) {
        spokenCalls.append(SpokenCall(itemID: itemID, text: text, language: language))
        activeItemID = itemID
        isSpeaking = true
    }

    public func stopImmediately() {
        stopCount += 1
        let cancelledID = activeItemID
        let wasSpeaking = isSpeaking
        isSpeaking = false
        activeItemID = nil
        if wasSpeaking, let cancelledID {
            onCancelled?(cancelledID)
        }
    }

    /// Simulates natural end-of-utterance completion for deterministic tests.
    public func simulateFinish(itemID: UUID? = nil) {
        guard let target = itemID ?? activeItemID else { return }
        if activeItemID == target {
            isSpeaking = false
            activeItemID = nil
        }
        onFinished?(target)
    }

    /// Simulates a voice that read nothing.
    public func simulateFailure(_ reason: String, itemID: UUID? = nil) {
        guard let target = itemID ?? activeItemID else { return }
        if activeItemID == target {
            isSpeaking = false
            activeItemID = nil
        }
        onFailed?(target, reason)
    }
}

// MARK: - Production Backend: the one configured voice (Silent-Test Guarded)

/// Reads Radar cards with `MiniBoxVoice.shared`: the voice chosen in Ajustes › Voz (Edge neural by default).
/// It never falls back to the macOS voice by itself; a failure reaches `onFailed` with the reason.
/// All real audio is suppressed under tests or headless processes.
@MainActor
public final class SharedVoiceWhisperSpeechEngine: WhisperSpeechEngine {
    public var onFinished: (@MainActor (UUID) -> Void)?
    public var onCancelled: (@MainActor (UUID) -> Void)?
    public var onFailed: (@MainActor (UUID, String) -> Void)?

    public private(set) var suppressedSpeakCount: Int = 0
    public private(set) var lastSuppressedText: String?
    /// True once a request reached the shared voice (tests prove it stays false under test runs).
    public private(set) var didReachSharedVoice: Bool = false

    private let voice: MiniBoxVoice
    private var generation: UInt64 = 0
    private let suppressRealAudioProvider: @MainActor () -> Bool

    public init(voice: MiniBoxVoice? = nil, suppressRealAudioProvider: (@MainActor () -> Bool)? = nil) {
        self.voice = voice ?? .shared
        self.suppressRealAudioProvider = suppressRealAudioProvider ?? {
            TickerAudioBriefWhisperPlayer.shouldSuppressRealAudio
        }
    }

    public func speak(text: String, itemID: UUID, language: String) {
        generation &+= 1
        let current = generation

        // CRITICAL SILENT-TEST GUARD: never reach the speakers in tests or headless runs.
        if suppressRealAudioProvider() {
            suppressedSpeakCount += 1
            lastSuppressedText = text
            return
        }

        didReachSharedVoice = true
        voice.speak(text: text, language: language) { [weak self] outcome in
            guard let self, self.generation == current else { return }
            switch outcome {
            case .finished: self.onFinished?(itemID)
            case .cancelled: self.onCancelled?(itemID)
            case .failed(let reason): self.onFailed?(itemID, reason)
            }
        }
    }

    public func stopImmediately() {
        generation &+= 1
        voice.stop()
    }
}

// MARK: - Ticker AudioBrief Whisper Player (`⌘⇧A`)

/// Opt-in, 6-second AudioBrief Whisper player for Radar cards (`⌘⇧A`), read with the voice of Ajustes › Voz.
/// Never speaks automatically on arrival — only on explicit `toggleWhisper(for:)`, and cancels instantly on toggle, Esc, keydown, click, or window hide.
@MainActor
@Observable
public final class TickerAudioBriefWhisperPlayer {
    /// Strict silent-test guard: suppresses real audio whenever running under XCTest/Swift Testing,
    /// `MINIBOX_QUIET_TESTS=1`, or headless processes without `NSApp`.
    public static var shouldSuppressRealAudio: Bool {
        let env = ProcessInfo.processInfo.environment
        return env["XCTestConfigurationFilePath"] != nil
            || env["MINIBOX_QUIET_TESTS"] == "1"
            || NSApp == nil
            || TickerInteractionRuntime.isRunningTests
    }

    public private(set) var phase: WhisperPlaybackPhase = .idle
    public private(set) var activeItemID: UUID?
    public private(set) var lastScript: WhisperBriefScript?
    public private(set) var lastStartLatencyMs: Double?
    public private(set) var lastCancelLatencyMs: Double?
    /// Why the last card was not read. Shown to the user; never hidden behind another voice.
    public private(set) var lastFailure: String?

    public var isSpeaking: Bool {
        if case .speaking = phase { return true }
        return false
    }

    public var isActive: Bool {
        switch phase {
        case .preparing, .speaking:
            return true
        case .idle, .cancelled, .completed:
            return false
        }
    }

    public let language: String

    @ObservationIgnored private var stateMachine = WhisperBriefStateMachine()
    @ObservationIgnored let engine: any WhisperSpeechEngine

    public init(
        engine: (any WhisperSpeechEngine)? = nil,
        language: String = "pt-BR"
    ) {
        self.language = language
        self.engine = engine ?? SharedVoiceWhisperSpeechEngine()

        self.engine.onFinished = { [weak self] itemID in
            self?.handleEngineFinished(itemID: itemID)
        }
        self.engine.onCancelled = { [weak self] itemID in
            self?.handleEngineCancelled(itemID: itemID)
        }
        self.engine.onFailed = { [weak self] itemID, reason in
            self?.handleEngineFailed(itemID: itemID, reason: reason)
        }
    }

    /// `⌘⇧A` entry point.
    /// - If currently preparing or speaking: cancels immediately (`< 5ms`) and returns `nil`.
    /// - Otherwise composes a grounded `<= 22`-word / `<= 6.0s` PT-BR brief and speaks it immediately (`< 120ms`).
    @discardableResult
    public func toggleWhisper(
        for item: TickerItem,
        needsYou: Bool? = nil,
        deltaOverride: String? = nil
    ) -> WhisperBriefScript? {
        if isActive {
            cancelImmediately()
            return nil
        }

        let startedAt = CFAbsoluteTimeGetCurrent()
        let itemKey = item.id.uuidString

        stateMachine.toggle(itemID: itemKey)
        phase = stateMachine.phase
        activeItemID = item.id

        let input = Self.makeBriefInput(for: item, needsYou: needsYou, deltaOverride: deltaOverride)
        guard let script = Self.composeGroundedScript(for: input, fallbackHeadline: item.text) else {
            stateMachine.cancel()
            phase = stateMachine.phase
            activeItemID = nil
            return nil
        }

        stateMachine.speak(itemID: itemKey, script: script)
        phase = stateMachine.phase
        lastScript = script
        lastFailure = nil

        engine.speak(text: script.text, itemID: item.id, language: language)
        lastStartLatencyMs = (CFAbsoluteTimeGetCurrent() - startedAt) * 1000.0
        return script
    }

    /// Instant cancellation hook for Esc, keydown, click, or window hide.
    public func cancelImmediately() {
        let startedAt = CFAbsoluteTimeGetCurrent()
        let wasActive = isActive
        if wasActive {
            stateMachine.cancel()
            phase = stateMachine.phase
        }
        activeItemID = nil
        engine.stopImmediately()
        if wasActive {
            lastCancelLatencyMs = (CFAbsoluteTimeGetCurrent() - startedAt) * 1000.0
        }
    }

    /// Builds a grounded `WhisperBriefInput` from a `TickerItem` using only verbatim source fields.
    public static func makeBriefInput(
        for item: TickerItem,
        needsYou: Bool? = nil,
        deltaOverride: String? = nil
    ) -> WhisperBriefInput {
        let resolvedSource = (item.authenticatedSource ?? item.source)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let source = resolvedSource.isEmpty ? "Radar" : resolvedSource
        let resolvedNeedsYou = needsYou ?? item.hasPendingInteraction

        let choices: [String]
        if resolvedNeedsYou, let actions = item.interaction?.actions, !actions.isEmpty {
            choices = actions
                .map { $0.label.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
                .prefix(2)
                .map { $0 }
        } else {
            choices = []
        }

        let delta = extractGroundedDelta(for: item, override: deltaOverride)
        return WhisperBriefInput(
            source: source,
            needsYou: resolvedNeedsYou,
            headline: item.text,
            delta: delta,
            choices: choices
        )
    }

    private static func composeGroundedScript(
        for input: WhisperBriefInput,
        fallbackHeadline: String
    ) -> WhisperBriefScript? {
        if let composed = AudioBriefWhisperComposer.compose(input) {
            return composed
        }
        guard input.delta != nil else { return nil }
        let fallbackInput = WhisperBriefInput(
            source: input.source,
            needsYou: input.needsYou,
            headline: fallbackHeadline,
            delta: nil,
            choices: input.choices
        )
        return AudioBriefWhisperComposer.compose(fallbackInput)
    }

    private static func extractGroundedDelta(for item: TickerItem, override: String?) -> String? {
        if let override {
            let trimmed = override.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty { return trimmed }
        }

        if let metrics = item.visual?.metrics, !metrics.isEmpty {
            let leadMetric = metrics.first(where: { !($0.delta?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true) }) ?? metrics[0]
            let metricSummary: String
            if let metricDelta = leadMetric.delta?.trimmingCharacters(in: .whitespacesAndNewlines), !metricDelta.isEmpty {
                metricSummary = "\(leadMetric.label) \(leadMetric.value) (\(metricDelta))"
            } else {
                metricSummary = "\(leadMetric.label) \(leadMetric.value)"
            }
            let headlineWords = item.text.split(whereSeparator: \.isWhitespace).count
            if headlineWords > 0 && headlineWords <= 5 {
                return "\(item.text): \(metricSummary)"
            }
            return metricSummary
        }

        if let details = item.details?.trimmingCharacters(in: .whitespacesAndNewlines), !details.isEmpty {
            let firstLine = details
                .split(whereSeparator: \.isNewline)
                .first
                .map { String($0).trimmingCharacters(in: .whitespacesAndNewlines) } ?? ""
            if !firstLine.isEmpty && containsMetricOrDeltaSignal(firstLine) && !containsMetricOrDeltaSignal(item.text) {
                let headlineWords = item.text.split(whereSeparator: \.isWhitespace).count
                if headlineWords > 0 && headlineWords <= 4 {
                    return "\(item.text) — \(firstLine)"
                }
                return firstLine
            }
        }

        return nil
    }

    private static func containsMetricOrDeltaSignal(_ text: String) -> Bool {
        text.contains(where: { $0.isNumber || $0 == "%" })
    }

    private func handleEngineFinished(itemID: UUID) {
        stateMachine.complete(itemID: itemID.uuidString)
        phase = stateMachine.phase
        if activeItemID == itemID {
            activeItemID = nil
        }
    }

    private func handleEngineFailed(itemID: UUID, reason: String) {
        lastFailure = reason
        handleEngineCancelled(itemID: itemID)
        guard !Self.shouldSuppressRealAudio else { return }
        ToastHUD.shared.show(
            title: "O Radar não conseguiu ler em voz alta",
            subtitle: reason,
            symbolName: "speaker.slash.fill",
            accent: MiniBoxTheme.actionToken(for: .warning).foregroundColor,
            duration: 6
        )
    }

    private func handleEngineCancelled(itemID: UUID) {
        guard activeItemID == itemID || isActive else { return }
        stateMachine.cancel()
        phase = stateMachine.phase
        if activeItemID == itemID {
            activeItemID = nil
        }
    }
}
