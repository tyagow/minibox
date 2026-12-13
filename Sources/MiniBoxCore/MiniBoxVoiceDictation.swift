import AppKit
import AVFoundation
import Foundation
import Observation
import os
import Speech

// MARK: - Shared Voice Dictation Language & State (Rule R06)

public enum MiniBoxVoiceLanguage: String, CaseIterable, Identifiable, Codable, Sendable {
    case ptBR = "pt-BR"
    case enUS = "en-US"

    public var id: String { rawValue }

    public var shortLabel: String {
        switch self {
        case .ptBR: return "PT"
        case .enUS: return "EN"
        }
    }

    public var displayName: String {
        switch self {
        case .ptBR: return "Português (BR)"
        case .enUS: return "English (US)"
        }
    }

    public var next: MiniBoxVoiceLanguage {
        switch self {
        case .ptBR: return .enUS
        case .enUS: return .ptBR
        }
    }
}

public enum MiniBoxVoiceDictationState: Equatable, Sendable {
    case idle
    case requestingPermission
    case listening
    case error(String)

    public var isListening: Bool {
        if case .listening = self { return true }
        return false
    }

    public var errorMessage: String? {
        if case .error(let msg) = self { return msg }
        return nil
    }
}

private final class MiniBoxSpeechAudioForwarder: @unchecked Sendable {
    private let request: SFSpeechAudioBufferRecognitionRequest
    private let latestRMS = OSAllocatedUnfairLock<Float>(initialState: 0)

    init(request: SFSpeechAudioBufferRecognitionRequest) {
        self.request = request
    }

    func append(_ buffer: AVAudioPCMBuffer) {
        request.append(buffer)
        let frameLength = Int(buffer.frameLength)
        let channelCount = Int(buffer.format.channelCount)
        guard frameLength > 0, channelCount > 0, let channels = buffer.floatChannelData else { return }

        let stride = max(1, buffer.stride)
        var sumSquares: Double = 0
        for ch in 0..<channelCount {
            let ptr = channels[ch]
            var i = 0
            while i < frameLength {
                let sample = Double(ptr[i * stride])
                sumSquares += sample * sample
                i += 1
            }
        }
        let rms = Float(sqrt(sumSquares / Double(frameLength * channelCount)))
        latestRMS.withLock { $0 = rms }
    }

    func normalizedLevel() -> Double {
        let rms = Double(latestRMS.withLock { $0 })
        let clamped = max(rms, 1e-5)
        let db = 20.0 * log10(clamped)
        return min(max((db + 60.0) / 60.0, 0.0), 1.0)
    }
}

// MARK: - Shared Native macOS Speech + AVAudioEngine Dictation Controller

@MainActor
@Observable
public final class MiniBoxVoiceDictationController {
    public static let languageDefaultsKey = "minibox.voice.language"

    public var language: MiniBoxVoiceLanguage {
        didSet {
            defaults.set(language.rawValue, forKey: Self.languageDefaultsKey)
        }
    }

    public private(set) var state: MiniBoxVoiceDictationState = .idle
    public private(set) var liveTranscript: String = ""
    public private(set) var audioLevel: Double = 0

    /// Called on MainActor with `(transcript, isFinal)` whenever speech updates arrive.
    @ObservationIgnored
    public var onTranscript: (@MainActor (String, Bool) -> Void)?

    @ObservationIgnored
    private let defaults: UserDefaults
    @ObservationIgnored
    private var audioEngine: AVAudioEngine?
    @ObservationIgnored
    private var recognitionRequest: SFSpeechAudioBufferRecognitionRequest?
    @ObservationIgnored
    private var recognitionTask: SFSpeechRecognitionTask?
    @ObservationIgnored
    private var levelSamplingTask: Task<Void, Never>?
    @ObservationIgnored
    private var activeSessionID = UUID()

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        self.language = defaults.string(forKey: Self.languageDefaultsKey)
            .flatMap(MiniBoxVoiceLanguage.init(rawValue:)) ?? .ptBR
    }

    private nonisolated static var isRunningUnderTests: Bool {
        let env = ProcessInfo.processInfo.environment
        if env["XCTestConfigurationFilePath"] != nil || env["SWIFT_TESTING_ENABLED"] != nil {
            return true
        }
        return NSClassFromString("XCTestCase") != nil
    }

    public func toggleLanguage() {
        let wasListening = state.isListening
        if wasListening {
            stopListening(commitFinal: false)
        }
        language = language.next
        if wasListening {
            startListening()
        }
    }

    public func toggleListening() {
        if state.isListening || state == .requestingPermission {
            stopListening(commitFinal: true)
        } else {
            startListening()
        }
    }

    public func startListening() {
        guard !state.isListening else { return }

        if Self.isRunningUnderTests || NSApp == nil {
            state = .error("Ditado por voz indisponível em modo de teste headless.")
            return
        }

        liveTranscript = ""
        state = .requestingPermission
        let sessionID = UUID()
        activeSessionID = sessionID

        Task { @MainActor [weak self] in
            guard let self, self.activeSessionID == sessionID else { return }

            let micGranted = await Self.requestMicrophoneAccess()
            guard self.activeSessionID == sessionID else { return }
            guard micGranted else {
                self.state = .error("Permissão de Microfone negada. Ative em Ajustes do Sistema → Privacidade → Microfone.")
                return
            }

            let speechStatus = await Self.requestSpeechAuthorization()
            guard self.activeSessionID == sessionID else { return }
            guard speechStatus == .authorized else {
                self.state = .error("Reconhecimento de Fala não autorizado. Ative em Ajustes do Sistema → Privacidade → Reconhecimento de Fala.")
                return
            }

            self.beginRecognitionPipeline(sessionID: sessionID)
        }
    }

    public func stopListening(commitFinal: Bool = true) {
        let finalText = liveTranscript.trimmingCharacters(in: .whitespacesAndNewlines)
        teardownAudioAndRecognition(resetSessionID: true)
        state = .idle

        if commitFinal && !finalText.isEmpty {
            onTranscript?(finalText, true)
        }
    }

    public func clearError() {
        if case .error = state {
            state = .idle
        }
    }

    private func beginRecognitionPipeline(sessionID: UUID) {
        guard self.activeSessionID == sessionID else { return }
        teardownAudioAndRecognition(resetSessionID: false)

        let locale = Locale(identifier: language.rawValue)
        guard let recognizer = SFSpeechRecognizer(locale: locale), recognizer.isAvailable else {
            state = .error("Reconhecimento de voz para \(language.displayName) indisponível neste Mac agora.")
            return
        }

        let request = SFSpeechAudioBufferRecognitionRequest()
        request.shouldReportPartialResults = true
        if recognizer.supportsOnDeviceRecognition {
            request.requiresOnDeviceRecognition = false
        }

        let engine = AVAudioEngine()
        let inputNode = engine.inputNode
        let format = inputNode.outputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0 else {
            state = .error("Nenhum microfone ativo encontrado.")
            return
        }

        let forwarder = MiniBoxSpeechAudioForwarder(request: request)
        inputNode.removeTap(onBus: 0)
        Self.installForwardingTap(on: inputNode, format: format, forwarder: forwarder)

        do {
            engine.prepare()
            try engine.start()
        } catch {
            inputNode.removeTap(onBus: 0)
            state = .error("Falha ao iniciar microfone: \(error.localizedDescription)")
            return
        }

        self.audioEngine = engine
        self.recognitionRequest = request
        self.state = .listening

        levelSamplingTask?.cancel()
        levelSamplingTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(50))
                guard !Task.isCancelled, let self, self.activeSessionID == sessionID, self.state.isListening else {
                    break
                }
                let target = forwarder.normalizedLevel()
                // Smooth rise/fall for organic waveform feel
                self.audioLevel = (self.audioLevel * 0.35) + (target * 0.65)
            }
        }

        self.recognitionTask = recognizer.recognitionTask(with: request) { [weak self] result, error in
            let text = result?.bestTranscription.formattedString
            let isFinal = result?.isFinal ?? false
            let errorMessage = error?.localizedDescription

            Task { @MainActor [weak self] in
                guard let self, self.activeSessionID == sessionID else { return }

                if let text, !text.isEmpty {
                    self.liveTranscript = text
                    self.onTranscript?(text, isFinal)
                }

                if isFinal {
                    self.teardownAudioAndRecognition(resetSessionID: true)
                    self.state = .idle
                    return
                }

                if let errorMessage, self.state.isListening {
                    let existing = self.liveTranscript.trimmingCharacters(in: .whitespacesAndNewlines)
                    self.teardownAudioAndRecognition(resetSessionID: true)
                    if !existing.isEmpty {
                        self.state = .idle
                        self.onTranscript?(existing, true)
                    } else {
                        self.state = .error("Não consegui ouvir claramente (\(errorMessage)). Tente novamente.")
                    }
                }
            }
        }
    }

    private func teardownAudioAndRecognition(resetSessionID: Bool = true) {
        if resetSessionID {
            activeSessionID = UUID()
        }
        levelSamplingTask?.cancel()
        levelSamplingTask = nil
        audioLevel = 0
        if let engine = audioEngine {
            engine.stop()
            engine.inputNode.removeTap(onBus: 0)
        }
        audioEngine = nil
        recognitionRequest?.endAudio()
        recognitionRequest = nil
        recognitionTask?.cancel()
        recognitionTask = nil
    }

    /// CoreAudio calls the tap on its realtime thread. The closure is built outside the main actor
    /// so Swift does not insert a main-actor check there, which would stop the app.
    private nonisolated static func installForwardingTap(
        on inputNode: AVAudioInputNode,
        format: AVAudioFormat,
        forwarder: MiniBoxSpeechAudioForwarder
    ) {
        inputNode.installTap(onBus: 0, bufferSize: 1024, format: format) { @Sendable buffer, _ in
            forwarder.append(buffer)
        }
    }

    private nonisolated static func requestMicrophoneAccess() async -> Bool {
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized:
            return true
        case .denied, .restricted:
            return false
        case .notDetermined:
            return await withCheckedContinuation { continuation in
                AVCaptureDevice.requestAccess(for: .audio) { granted in
                    continuation.resume(returning: granted)
                }
            }
        @unknown default:
            return false
        }
    }

    private nonisolated static func requestSpeechAuthorization() async -> SFSpeechRecognizerAuthorizationStatus {
        let current = SFSpeechRecognizer.authorizationStatus()
        if current != .notDetermined {
            return current
        }
        return await withCheckedContinuation { continuation in
            SFSpeechRecognizer.requestAuthorization { status in
                continuation.resume(returning: status)
            }
        }
    }
}
