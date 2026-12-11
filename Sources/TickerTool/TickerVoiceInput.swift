import AppKit
import AVFoundation
import Foundation
import Observation
import Speech

// MARK: - Voice Language Choice (Rule R06)

public enum TickerVoiceLanguage: String, CaseIterable, Identifiable, Codable, Sendable {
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

    public var next: TickerVoiceLanguage {
        switch self {
        case .ptBR: return .enUS
        case .enUS: return .ptBR
        }
    }
}

public enum TickerVoiceState: Equatable, Sendable {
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

/// Thread-safe audio buffer forwarder so AVAudioEngine's realtime tap stays Swift 6 concurrency-clean.
private final class TickerSpeechAudioForwarder: @unchecked Sendable {
    private let request: SFSpeechAudioBufferRecognitionRequest

    init(request: SFSpeechAudioBufferRecognitionRequest) {
        self.request = request
    }

    func append(_ buffer: AVAudioPCMBuffer) {
        request.append(buffer)
    }

    func endAudio() {
        request.endAudio()
    }
}

// MARK: - Native macOS Speech + AVAudioEngine Dictation Controller

@MainActor
@Observable
public final class TickerVoiceInputController {
    public var language: TickerVoiceLanguage {
        didSet {
            defaults.set(language.rawValue, forKey: TickerDefaultsKey.voiceLanguage)
        }
    }

    public private(set) var state: TickerVoiceState = .idle
    public private(set) var liveTranscript: String = ""
    public private(set) var audioLevel: Double = 0

    /// Called on MainActor with `(transcript, isFinal)` whenever speech updates arrive.
    @ObservationIgnored
    public var onTranscript: (@MainActor (String, Bool) -> Void)?

    private let defaults: UserDefaults
    private var audioEngine: AVAudioEngine?
    private var recognitionRequest: SFSpeechAudioBufferRecognitionRequest?
    private var recognitionTask: SFSpeechRecognitionTask?
    private var activeSessionID = UUID()

    private let onDeviceOnly: Bool

    public init(defaults: UserDefaults = .standard, onDeviceOnly: Bool = false) {
        self.onDeviceOnly = onDeviceOnly
        self.defaults = defaults
        self.language = defaults.string(forKey: TickerDefaultsKey.voiceLanguage)
            .flatMap(TickerVoiceLanguage.init(rawValue:)) ?? .ptBR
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

        // Guard headless unit tests & non-UI environments so we never touch audio hardware or TCC dialogs.
        if TickerInteractionRuntime.isRunningTests || NSApp == nil {
            state = .error("Ditado por voz indisponível em modo de teste headless.")
            return
        }

        liveTranscript = ""
        audioLevel = 0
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
        audioLevel = 0

        if commitFinal && !finalText.isEmpty {
            onTranscript?(finalText, true)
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
        guard !onDeviceOnly || recognizer.supportsOnDeviceRecognition else {
            state = .error("Ditado local indisponível neste idioma. Digite sua pergunta.")
            return
        }
        request.requiresOnDeviceRecognition = onDeviceOnly

        let engine = AVAudioEngine()
        let inputNode = engine.inputNode
        let format = inputNode.outputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0 else {
            state = .error("Nenhum microfone ativo encontrado.")
            return
        }

        let forwarder = TickerSpeechAudioForwarder(request: request)
        inputNode.removeTap(onBus: 0)
        inputNode.installTap(onBus: 0, bufferSize: 1024, format: format) { buffer, _ in
            forwarder.append(buffer)
        }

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
