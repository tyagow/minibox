import Foundation
import Observation

/// How one spoken request ended.
public enum MiniBoxVoiceOutcome: Equatable, Sendable {
    case finished
    case cancelled
    /// Nothing was read. The text says why, in words the user can act on.
    case failed(String)
}

/// The one engine that reads text aloud for the whole suite. The Chat registers it at start.
/// It speaks with the voice chosen in Ajustes › Voz and never swaps in another voice by itself.
@MainActor
public protocol MiniBoxVoiceSpeaker: AnyObject {
    /// The voice that will read `language`, for example "Thalita (natural, Edge)".
    func voiceName(for language: String) -> String
    /// Reads `text`. `completion` runs once: finished, cancelled (stopped or replaced) or failed.
    func speak(text: String, language: String, completion: @escaping @MainActor (MiniBoxVoiceOutcome) -> Void)
    func stop()
    /// True when reading `language` sends the text to an online service (Edge, OpenAI).
    func sendsTextOnline(for language: String) -> Bool
    /// Reads `text` with the Mac's own voice, whatever voice is chosen, so the text never leaves the computer.
    func speakOnDevice(text: String, language: String, completion: @escaping @MainActor (MiniBoxVoiceOutcome) -> Void)
}

public extension MiniBoxVoiceSpeaker {
    /// An engine that does not say is treated as online, so private text stays on the Mac.
    func sendsTextOnline(for language: String) -> Bool { true }

    func speakOnDevice(text: String, language: String, completion: @escaping @MainActor (MiniBoxVoiceOutcome) -> Void) {
        completion(.failed(MiniBoxVoice.noOfflineVoiceMessage))
    }
}

/// Shared registry so every mini-app (Radar, Chat, Resumo em áudio) speaks with the same configured voice
/// without importing the module that owns the engine (Rule R01).
@MainActor
@Observable
public final class MiniBoxVoice {
    public static let shared = MiniBoxVoice()

    public static let notReadyMessage = "A voz ainda não está pronta. Abra o Chat uma vez ou reinicie o MiniBox."
    public static let noOfflineVoiceMessage = "Esta voz não lê offline. Nada foi lido."

    /// The last request that read nothing, and why. Cleared by the next request that finishes.
    public private(set) var lastFailure: String?
    public private(set) var isSpeaking = false

    @ObservationIgnored private var speaker: (any MiniBoxVoiceSpeaker)?
    @ObservationIgnored private var request: UInt64 = 0

    public init() {}

    public var isReady: Bool { speaker != nil }

    public func register(_ speaker: any MiniBoxVoiceSpeaker) {
        self.speaker = speaker
    }

    public func voiceName(for language: String) -> String? {
        speaker?.voiceName(for: language)
    }

    /// True when the chosen voice would send text out of the Mac. With no voice registered yet, true.
    public func sendsTextOnline(for language: String) -> Bool {
        speaker?.sendsTextOnline(for: language) ?? true
    }

    public func speak(text: String, language: String, completion: @escaping @MainActor (MiniBoxVoiceOutcome) -> Void) {
        speak(text: text, language: language, onDeviceOnly: false, completion: completion)
    }

    /// `onDeviceOnly` reads with the Mac's own voice even when the chosen voice is an online one.
    public func speak(text: String, language: String, onDeviceOnly: Bool,
                      completion: @escaping @MainActor (MiniBoxVoiceOutcome) -> Void) {
        request &+= 1
        let current = request
        guard let speaker else {
            lastFailure = Self.notReadyMessage
            completion(.failed(Self.notReadyMessage))
            return
        }
        isSpeaking = true
        let finish: @MainActor (MiniBoxVoiceOutcome) -> Void = { [weak self] outcome in
            if let self, self.request == current {
                self.isSpeaking = false
                switch outcome {
                case .finished: self.lastFailure = nil
                case .failed(let reason): self.lastFailure = reason
                case .cancelled: break
                }
            }
            completion(outcome)
        }
        if onDeviceOnly {
            speaker.speakOnDevice(text: text, language: language, completion: finish)
        } else {
            speaker.speak(text: text, language: language, completion: finish)
        }
    }

    public func speak(text: String, language: String, onDeviceOnly: Bool = false) async -> MiniBoxVoiceOutcome {
        await withCheckedContinuation { continuation in
            speak(text: text, language: language, onDeviceOnly: onDeviceOnly) { continuation.resume(returning: $0) }
        }
    }

    public func stop() {
        request &+= 1
        isSpeaking = false
        speaker?.stop()
    }
}
