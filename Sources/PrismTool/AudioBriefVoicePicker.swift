import SwiftUI

/// Both surfaces edit the same provider- and language-specific preference.
struct AudioBriefVoicePicker: View {
    @Bindable var config: AudioBriefConfigStore
    let languageCode: String
    var onSelection: () -> Void = {}
    @State private var macVoices: [VoiceOption] = []

    private var portuguese: Bool { languageCode.lowercased().hasPrefix("pt") }

    private var voice: Binding<String> {
        let selection: Binding<String>
        switch config.voiceProvider {
        case .edgeNeural: selection = portuguese ? $config.edgeVoicePTBR : $config.edgeVoiceENUS
        case .openAI: selection = portuguese ? $config.openAIVoicePTBR : $config.openAIVoiceENUS
        case .macOSNative: selection = portuguese ? $config.macVoicePTBR : $config.macVoiceENUS
        }
        return Binding(get: { selection.wrappedValue }, set: { id in
            guard id != selection.wrappedValue else { return }
            selection.wrappedValue = id
            onSelection()
        })
    }

    var body: some View {
        Picker(portuguese ? "Voz PT-BR" : "Voz EN-US", selection: voice) {
            if config.voiceProvider == .macOSNative {
                Text(portuguese ? "Auto (Best PT-BR)" : "Auto (Best English)").tag("")
                ForEach(macVoices) { Text($0.displayName).tag($0.id) }
            } else {
                let edge = portuguese ? AudioBriefVoiceCatalog.edgePTBR : AudioBriefVoiceCatalog.edgeENUS
                ForEach(config.voiceProvider == .openAI ? AudioBriefVoiceCatalog.openAIVoices : edge) {
                    Text($0.displayLabel).tag($0.id)
                }
            }
        }
        .labelsHidden()
        .task(id: portuguese) {
            macVoices = SpeechEngine.availableVoices(matchingLanguagePrefix: portuguese ? "pt" : "en")
        }
    }
}
