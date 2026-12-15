import AppKit
import Foundation
import MiniBoxCore
import Observation

// MARK: - Speech Engine Abstraction

/// Main-actor speech backend for "Ouvir resumo" (`⌘⇧A`).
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

/// "Ouvir resumo" (`⌘⇧A`): a 20 to 40 second spoken brief of a Radar card, read with the voice of Ajustes › Voz.
/// It says what happened, the numbers that matter, the risk and what Tiago must do, grounded on the private AI.
/// Never speaks automatically on arrival — only on explicit `toggleWhisper(for:)`, and cancels instantly on toggle,
/// Esc, keydown, click, or window hide.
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
    /// The part being read now: the whole brief, its opening, or the rest after the opening.
    public private(set) var lastScript: WhisperBriefScript?
    /// Everything read aloud for the current card so far.
    public private(set) var spokenText: String = ""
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

    /// Where readings and private-AI briefs come from. `nil` means `TickerReader.shared`.
    @ObservationIgnored var briefSource: (any TickerSpokenBriefSource)?
    /// Reports up to this size are read into the brief before speaking; longer ones after the opening starts.
    static let parseBeforeSpeakingLimit = 4_000
    /// How long the voice waits, after the opening, for the private AI before it reads the grounded rest.
    @ObservationIgnored var continuationWait: Duration = .seconds(4)

    @ObservationIgnored private var stateMachine = WhisperBriefStateMachine()
    @ObservationIgnored let engine: any WhisperSpeechEngine
    @ObservationIgnored private var session: Session?
    @ObservationIgnored private var generation: UInt64 = 0
    @ObservationIgnored private var waitTask: Task<Void, Never>?

    /// A card read in two parts: the opening at once, then the private AI's rest (or the grounded rest).
    private struct Session {
        enum Stage { case opening, waiting, rest }
        let itemID: UUID
        let generation: UInt64
        let opening: String
        /// The grounded rest, built only when it is needed: parsing a long report must not delay the first word.
        let fallback: @MainActor () -> String
        var aiBrief: TickerSpokenBrief?
        var aiDone = false
        var stage = Stage.opening
    }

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
    /// - If currently preparing or speaking: cancels immediately and returns `nil`.
    /// - With the private AI's brief already written for this content: reads it whole at once.
    /// - With the private AI available: reads the opening (source, headline, the reading's sentence) at once, asks
    ///   the AI for the rest from the whole card, and reads it when the opening ends.
    /// - Without the AI: reads the brief built from the reading, the report, the numbers and the choices.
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
        generation &+= 1
        session = nil
        waitTask?.cancel()

        stateMachine.toggle(itemID: itemKey)
        phase = stateMachine.phase
        activeItemID = item.id

        let source = briefSource ?? TickerReader.shared
        let resolvedNeedsYou = needsYou ?? item.hasPendingInteraction
        let reading = source.reading(for: item)
        let ready = source.cachedDigest(for: item)
        let delta = deltaOverride?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let grounded: @MainActor () -> TickerSpokenBrief = { [weak source] in
            var brief = TickerSpokenBriefComposer.grounded(item: item, reading: reading, digest: ready ?? source?.digest(for: item),
                                                           needsYou: resolvedNeedsYou)
            if !delta.isEmpty { brief.happened = TickerSpokenBriefComposer.sentence(delta) + " " + brief.happened }
            return brief
        }
        // A long report whose extract is not built yet is parsed after the first words, never before them.
        let reportSize = (item.details?.utf8.count ?? 0) + (item.fullContent?.utf8.count ?? 0)
        let parsesLater = ready == nil && reportSize > Self.parseBeforeSpeakingLimit

        let text: String
        if let cached = source.spokenBrief(for: item) {
            text = TickerSpokenBriefComposer.fullScript(cached, item: item, needsYou: resolvedNeedsYou)
        } else if source.canComposeSpokenBrief || parsesLater {
            let opening = TickerSpokenBriefComposer.opening(item: item, reading: reading, digest: ready, needsYou: resolvedNeedsYou)
            text = opening
            let current = generation
            session = Session(itemID: item.id, generation: current, opening: opening,
                              fallback: { TickerSpokenBriefComposer.continuation(grounded(), after: opening) },
                              aiDone: !source.canComposeSpokenBrief)
            if source.canComposeSpokenBrief {
                Task { [weak self, weak source] in
                    let brief = await source?.composeSpokenBrief(item, needsYou: resolvedNeedsYou)
                    self?.aiFinished(brief, generation: current)
                }
            }
        } else {
            text = TickerSpokenBriefComposer.fullScript(grounded(), item: item, needsYou: resolvedNeedsYou)
        }

        let script = WhisperBriefScript(speaking: text)
        guard script.wordCount > 0 else {
            stateMachine.cancel()
            phase = stateMachine.phase
            activeItemID = nil
            session = nil
            return nil
        }

        stateMachine.speak(itemID: itemKey, script: script)
        phase = stateMachine.phase
        lastScript = script
        spokenText = script.text
        lastFailure = nil

        engine.speak(text: script.text, itemID: item.id, language: language)
        lastStartLatencyMs = (CFAbsoluteTimeGetCurrent() - startedAt) * 1000.0
        return script
    }

    /// Instant cancellation hook for Esc, keydown, click, or window hide.
    /// The private AI keeps writing in the background, so the next "Ouvir resumo" of this card reads it at once.
    public func cancelImmediately() {
        let startedAt = CFAbsoluteTimeGetCurrent()
        let wasActive = isActive
        generation &+= 1
        session = nil
        waitTask?.cancel()
        waitTask = nil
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

    // MARK: Two-part reading

    private func aiFinished(_ brief: TickerSpokenBrief?, generation finished: UInt64) {
        guard var current = session, current.generation == finished, generation == finished else { return }
        current.aiBrief = brief
        current.aiDone = true
        session = current
        if current.stage == .waiting { speakRest() }
    }

    private func openingFinished() {
        guard var current = session, current.stage == .opening else { return }
        if current.aiDone {
            speakRest()
            return
        }
        current.stage = .waiting
        session = current
        let waiting = current.generation
        waitTask = Task { [weak self, continuationWait] in
            try? await Task.sleep(for: continuationWait)
            guard !Task.isCancelled, let self, self.session?.generation == waiting, self.session?.stage == .waiting else { return }
            self.speakRest()
        }
    }

    private func speakRest() {
        guard var current = session, current.stage != .rest else { return }
        waitTask?.cancel()
        waitTask = nil
        let text = current.aiBrief.map { TickerSpokenBriefComposer.continuation($0, after: current.opening) } ?? current.fallback()
        current.stage = .rest
        session = current
        guard !text.isEmpty else {
            finish(itemID: current.itemID)
            return
        }
        let script = WhisperBriefScript(speaking: text)
        phase = .speaking(itemID: current.itemID.uuidString, script: script)
        lastScript = script
        spokenText += " " + script.text
        engine.speak(text: script.text, itemID: current.itemID, language: language)
    }

    private func finish(itemID: UUID) {
        session = nil
        stateMachine.complete(itemID: itemID.uuidString)
        phase = stateMachine.phase
        if activeItemID == itemID {
            activeItemID = nil
        }
    }

    // MARK: Engine callbacks

    private func handleEngineFinished(itemID: UUID) {
        if let current = session, current.itemID == itemID, activeItemID == itemID, current.stage == .opening {
            openingFinished()
            return
        }
        finish(itemID: itemID)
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
        generation &+= 1
        session = nil
        waitTask?.cancel()
        waitTask = nil
        stateMachine.cancel()
        phase = stateMachine.phase
        if activeItemID == itemID {
            activeItemID = nil
        }
    }
}
