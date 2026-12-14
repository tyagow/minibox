import Foundation
import MiniBoxCore

/// Registers the Chat's neural `SpeechEngine` as the one voice of the suite (`MiniBoxVoice.shared`),
/// so the Radar, the Chat and the Resumo em áudio all read with the voice chosen in Ajustes › Voz.
@MainActor
public final class PrismSharedVoice: MiniBoxVoiceSpeaker {
    public static let ownerID = "minibox.voice"

    private let engine: SpeechEngine
    private let config: AudioBriefConfigStore

    public init(engine: SpeechEngine, config: AudioBriefConfigStore) {
        self.engine = engine
        self.config = config
    }

    public func voiceName(for language: String) -> String {
        config.spokenVoiceName(for: language)
    }

    public func sendsTextOnline(for language: String) -> Bool {
        config.voiceProvider != .macOSNative
    }

    public func speakOnDevice(text: String, language: String, completion: @escaping @MainActor (MiniBoxVoiceOutcome) -> Void) {
        engine.speak(text: text, language: language, provider: .macOSNative,
                     voiceID: config.resolvedVoiceID(for: language, provider: .macOSNative),
                     rate: config.rate, ownerID: Self.ownerID, completion: completion)
    }

    public func speak(text: String, language: String, completion: @escaping @MainActor (MiniBoxVoiceOutcome) -> Void) {
        engine.speak(text: text, language: language, config: config, ownerID: Self.ownerID, completion: completion)
    }

    public func stop() {
        guard engine.activeOwnerID == Self.ownerID else { return }
        engine.stop()
    }
}

public extension AudioBriefConfigStore {
    /// The voice that reads `language`, in words: "Thalita (natural, Edge)", "Marin (OpenAI)" or "voz do Mac (robótica)".
    func spokenVoiceName(for language: String) -> String {
        let id = resolvedVoiceID(for: language)
        switch voiceProvider {
        case .edgeNeural:
            let preset = (AudioBriefVoiceCatalog.edgePTBR + AudioBriefVoiceCatalog.edgeENUS).first { $0.id == id }
            let name = preset.map { String($0.name.prefix { $0 != " " }) } ?? id
            return "\(name) (natural, Edge)"
        case .openAI:
            return "\(AudioBriefVoiceCatalog.displayName(forVoiceID: id, provider: .openAI)) (OpenAI)"
        case .macOSNative:
            return "voz do Mac (robótica)"
        }
    }
}
