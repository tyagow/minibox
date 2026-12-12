import MiniBoxCore
import SwiftUI

private enum PrismSettingsSection: String, CaseIterable, Identifiable {
    case general = "General & Harnesses"
    case voiceAudio = "Voice & Audio"

    var id: String { rawValue }
}

@MainActor
public struct PrismSettingsView: View {
    @Bindable private var config = PrismConfigStore.shared
    private let audioConfig: AudioBriefConfigStore
    private let speechEngine: SpeechEngine

    @State private var activeSection: PrismSettingsSection = .general
    @State private var hasAccessibility = Permissions.hasAccessibilityPermission
    @State private var splashModel: String?

    public init(
        audioConfig: AudioBriefConfigStore = .shared,
        speechEngine: SpeechEngine = SpeechEngine()
    ) {
        self.audioConfig = audioConfig
        self.speechEngine = speechEngine
    }

    public var body: some View {
        VStack(spacing: 0) {
            HStack {
                Picker("", selection: $activeSection) {
                    ForEach(PrismSettingsSection.allCases) { section in
                        Text(section.rawValue).tag(section)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(width: 300)
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 12)
            .frame(maxWidth: .infinity)
            .background(MiniBoxTheme.canvasBackground)

            Rectangle()
                .fill(MiniBoxTheme.hairline)
                .frame(height: 1)

            Group {
                switch activeSection {
                case .general:
                    generalAndHarnessesForm
                case .voiceAudio:
                    AudioBriefSettingsView(
                        config: audioConfig,
                        speechEngine: speechEngine
                    )
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .task {
            hasAccessibility = Permissions.hasAccessibilityPermission
            splashModel = await PrismHarnessRunner.shared.probeSplashModel()
        }
    }

    private var generalAndHarnessesForm: some View {
        Form {
            Section("Local Splash Engine") {
                HStack {
                    Image(systemName: splashModel != nil ? "bolt.circle.fill" : "exclamationmark.triangle.fill")
                        .foregroundStyle(splashModel != nil ? MiniBoxTheme.signalGreen : MiniBoxTheme.signalAmber)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(splashModel != nil ? "Splash reachable at 127.0.0.1:8000" : "Splash server not running on port 8000")
                            .font(.system(size: 12.5, weight: .semibold))
                        Text(splashModel ?? "Run `qwen4-uncensored start` or configure any Cloud / CLI provider in Prism → Routing")
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button("Probe") {
                        Task {
                            splashModel = await PrismHarnessRunner.shared.probeSplashModel()
                        }
                    }
                }
            }

            Section("Text Selection Ingestion") {
                HStack {
                    Image(systemName: hasAccessibility ? "checkmark.seal.fill" : "hand.raised.circle.fill")
                        .foregroundStyle(hasAccessibility ? MiniBoxTheme.signalGreen : MiniBoxTheme.signalAmber)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(hasAccessibility ? "Accessibility granted (instant selection read)" : "Accessibility needed to read selected text from any app")
                        if !hasAccessibility {
                            Text("Enable MiniBox in Privacy & Security → Accessibility so ⌘⇧E and ⌘⇧L read your selection.")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                    }
                    Spacer()
                    Button("Open Settings") {
                        _ = Permissions.requestAccessibilityPermission()
                        Permissions.openAccessibilitySettings()
                    }
                }
            }

            Section("Active Provider Routing") {
                LabeledContent("L1 · Prism Card & Chat", value: config.routing.summary.badgeLabel)
                LabeledContent("L2 · Visual & Diagram", value: config.routing.visual.badgeLabel)
                LabeledContent("L3 · Agent & MCP", value: config.routing.agent.badgeLabel)
                LabeledContent("Audio Brief Script", value: config.routing.audioBrief.badgeLabel)
                Button("Reset Routing to Defaults") {
                    config.resetDefaults()
                }
            }

            Section("Chat Display & Calm Reading") {
                Picker(
                    "Default Reading Mode",
                    selection: Binding(
                        get: { PrismReadingMode.current() },
                        set: { PrismReadingMode.save($0) }
                    )
                ) {
                    ForEach(PrismReadingMode.allCases) { mode in
                        Text(mode.label).tag(mode)
                    }
                }
                .pickerStyle(.segmented)

                Toggle(
                    "Auto-scroll to bottom when response finishes",
                    isOn: Binding(
                        get: {
                            UserDefaults.standard.object(forKey: PrismCardSession.autoScrollDefaultsKey) as? Bool ?? true
                        },
                        set: { newValue in
                            UserDefaults.standard.set(newValue, forKey: PrismCardSession.autoScrollDefaultsKey)
                        }
                    )
                )

                Picker(
                    "Ticker Stream Duration (⌃⇧T)",
                    selection: Binding(
                        get: { PrismMiniApp.configuredTickerTTLMinutes() },
                        set: { UserDefaults.standard.set($0, forKey: PrismMiniApp.tickerTTLDefaultsKey) }
                    )
                ) {
                    Text("15 min").tag(15)
                    Text("30 min").tag(30)
                    Text("45 min").tag(45)
                    Text("1 hour").tag(60)
                    Text("2 hours").tag(120)
                }
            }

            Section("Audio Brief Quick Summary") {
                LabeledContent("Voice Engine", value: audioConfig.voiceProvider.displayName)
                LabeledContent("Language Mode", value: audioConfig.languageMode.displayName)
                LabeledContent("Playback Speed", value: audioConfig.speedPreset.label)
                HStack {
                    Button("Configure Voices & Audio…") {
                        activeSection = .voiceAudio
                    }
                    Spacer()
                    Button("Open Audio Folder") {
                        AudioBriefStorage.openAudioFolder()
                    }
                }
            }
        }
        .formStyle(.grouped)
    }
}
