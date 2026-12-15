import MiniBoxCore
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

    private var autoLabel: String { portuguese ? "Auto (Best PT-BR)" : "Auto (Best English)" }

    private var catalog: [NeuralVoicePreset] {
        let edge = portuguese ? AudioBriefVoiceCatalog.edgePTBR : AudioBriefVoiceCatalog.edgeENUS
        return config.voiceProvider == .openAI ? AudioBriefVoiceCatalog.openAIVoices : edge
    }

    /// The words the closed menu shows: the same text as the selected row of the list.
    private var selectedLabel: String {
        let id = voice.wrappedValue
        if config.voiceProvider == .macOSNative {
            return id.isEmpty ? autoLabel : (macVoices.first { $0.id == id }?.displayName ?? id)
        }
        return catalog.first { $0.id == id }?.displayLabel ?? id
    }

    var body: some View {
        // A menu with a drawn label, not a pop-up button: the pop-up keeps the system size whatever text size
        // Tiago picks, so it stayed small at 1.44× while the rest of the player grew.
        Menu {
            Picker(portuguese ? "Voz PT-BR" : "Voz EN-US", selection: voice) {
                if config.voiceProvider == .macOSNative {
                    Text(autoLabel).tag("")
                    ForEach(macVoices) { Text($0.displayName).tag($0.id) }
                } else {
                    ForEach(catalog) { Text($0.displayLabel).tag($0.id) }
                }
            }
            .pickerStyle(.inline)
            .labelsHidden()
        } label: {
            AudioBriefMenuLabel(title: selectedLabel)
        }
        .audioBriefMenuStyle()
        .accessibilityLabel(portuguese ? "Voz PT-BR" : "Voz EN-US")
        .task(id: portuguese) {
            macVoices = SpeechEngine.availableVoices(matchingLanguagePrefix: portuguese ? "pt" : "en")
        }
    }
}

/// The closed state of an Audio Brief menu, drawn like the small system pop-up (fill, padding, ↕ glyph) but with
/// text that follows the text size, so the engine and voice menus grow with the rest of the player.
struct AudioBriefMenuLabel: View {
    @Environment(\.miniboxScale) private var metrics
    @Environment(\.isEnabled) private var isEnabled
    let title: String

    var body: some View {
        HStack(spacing: 4) {
            Text(title)
                .font(metrics.font(11))
                .lineLimit(1)
                .truncationMode(.tail)
            Spacer(minLength: 0)
            Image(systemName: "chevron.up.chevron.down")
                .font(metrics.font(9, weight: .semibold))
        }
        .foregroundStyle(.white.opacity(isEnabled ? 0.9 : 0.4))
        .padding(.leading, 9)
        .padding(.trailing, 7)
        .frame(height: 20 * metrics.text)
        .background(
            RoundedRectangle(cornerRadius: MiniBoxTheme.Radius.small * metrics.text, style: .continuous)
                .fill(Color.white.opacity(0.075))
        )
        .contentShape(Rectangle())
    }
}

extension View {
    /// A menu that shows its SwiftUI label as drawn, with no system bezel or extra arrow.
    func audioBriefMenuStyle() -> some View {
        menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden)
    }
}
