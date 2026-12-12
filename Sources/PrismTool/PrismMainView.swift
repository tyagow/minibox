import AppKit
import MiniBoxCore
import SwiftUI

private enum PrismHubTab: String, CaseIterable, Identifiable {
    case sessions = "Sessions"
    case workspace = "Studio & Audio"
    case routing = "Routing"
    case benchmark = "Bench"

    var id: String { rawValue }
}

public struct PrismMainView: View {
    @Bindable private var config = PrismConfigStore.shared
    @Bindable private var sessionStore = PrismSessionStore.shared
    @Bindable private var audioConfig: AudioBriefConfigStore
    private let speechEngine: SpeechEngine

    let onLaunchWithText: (String) -> Void
    let onLaunchFromClipboard: () -> Void
    let onOpenSession: (UUID) -> Void
    let onAudioBriefText: (_ text: String, _ source: String, _ sessionID: UUID?) -> Void
    let onPlayAudioRecord: (AudioBriefRecord) -> Void
    let onCopyAudioRecord: (AudioBriefRecord) -> Void
    let onToggleAudioPlayback: () -> Void
    let onStopAudioPlayback: () -> Void
    let onLaunchSpatialStage: () -> Void

    @State private var activeTab: PrismHubTab = .sessions
    @State private var sessionQuery: String = ""
    @State private var sessionFilter: PrismSessionFilter = .all
    @State private var scratchInput: String = PrismBenchmarkCase.builtInCases[0].sampleText
    @State private var splashModelDetected: String?
    @State private var ptMacVoices: [VoiceOption] = []
    @State private var enMacVoices: [VoiceOption] = []

    // Benchmark state
    @State private var benchProfiles: [PrismProfile] = [
        PrismProfile(backend: .splashLocal, model: "auto", effort: .off),
        PrismProfile(backend: .splashLocal, model: "auto", effort: .low),
        PrismProfile(backend: .codexCLI, model: "gpt-6-luna", effort: .low)
    ]
    @State private var benchRows: [PrismBenchmarkRow] = []
    @State private var isBenchmarking = false
    @State private var selectedRow: PrismBenchmarkRow?

    private static let prismAccent = Color(red: 0.36, green: 0.44, blue: 0.96)

    private static let samplePTBRText = """
    A migração do banco de dados de produção foi concluída hoje às 06h30 com queda de 42% na latência p99 e zero tempo de inatividade para os clientes. O único ponto de atenção é o consumo de memória nos workers de fila, que subiu 18% durante o pico da manhã; o time de infraestrutura vai ajustar o pool de conexões até sexta-feira e manter o alerta de canary ativo.
    """

    public init(
        audioConfig: AudioBriefConfigStore = .shared,
        speechEngine: SpeechEngine = SpeechEngine(),
        onLaunchWithText: @escaping (String) -> Void,
        onLaunchFromClipboard: @escaping () -> Void,
        onOpenSession: @escaping (UUID) -> Void = { _ in },
        onAudioBriefText: @escaping (_ text: String, _ source: String, _ sessionID: UUID?) -> Void = { _, _, _ in },
        onPlayAudioRecord: @escaping (AudioBriefRecord) -> Void = { _ in },
        onCopyAudioRecord: @escaping (AudioBriefRecord) -> Void = { _ in },
        onToggleAudioPlayback: @escaping () -> Void = {},
        onStopAudioPlayback: @escaping () -> Void = {},
        onLaunchSpatialStage: @escaping () -> Void = {}
    ) {
        self.audioConfig = audioConfig
        self.speechEngine = speechEngine
        self.onLaunchWithText = onLaunchWithText
        self.onLaunchFromClipboard = onLaunchFromClipboard
        self.onOpenSession = onOpenSession
        self.onAudioBriefText = onAudioBriefText
        self.onPlayAudioRecord = onPlayAudioRecord
        self.onCopyAudioRecord = onCopyAudioRecord
        self.onToggleAudioPlayback = onToggleAudioPlayback
        self.onStopAudioPlayback = onStopAudioPlayback
        self.onLaunchSpatialStage = onLaunchSpatialStage
    }

    public var body: some View {
        MiniAppStageContainer(
            title: "Prism",
            subtitle: "Sessões, áudio e agentes",
            symbolName: "diamond.fill",
            statusColor: splashModelDetected != nil ? MiniBoxTheme.signalGreen : MiniBoxTheme.signalAmber,
            statusHelp: splashModelDetected != nil ? "Splash local engine reachable at 127.0.0.1:8000" : "Splash local engine offline",
            accent: Self.prismAccent,
            scrollable: false,
            showsHeaderDivider: true
        ) {
            HStack(spacing: 8) {
                MiniBoxContextButton()
                MiniAppActionButton(
                    "Clipboard",
                    symbolName: "doc.on.clipboard",
                    variant: .secondary,
                    size: .compact
                ) {
                    onLaunchFromClipboard()
                }

                MiniAppActionButton(
                    "3D Stage",
                    symbolName: "cube.transparent",
                    variant: .secondary,
                    size: .compact
                ) {
                    onLaunchSpatialStage()
                }
                .help("Prism Spatial Stage — explode clipboard text, a YouTube link, or your latest session into floating 3D glass cards")

                MiniAppActionButton(
                    "Open Card",
                    symbolName: "diamond.fill",
                    variant: .primary,
                    size: .compact
                ) {
                    onLaunchWithText("")
                }
            }
        } content: {
            VStack(spacing: 0) {
                MiniAppTabBar(
                    selection: $activeTab,
                    items: [
                        MiniAppTabItem(
                            .sessions,
                            title: "Sessions",
                            symbolName: "clock.arrow.circlepath",
                            badge: sessionStore.index.isEmpty ? nil : "\(sessionStore.index.count)"
                        ),
                        MiniAppTabItem(.workspace, title: "Studio & Audio", symbolName: "waveform"),
                        MiniAppTabItem(.routing, title: "Routing", symbolName: "slider.horizontal.3"),
                        MiniAppTabItem(.benchmark, title: "Benchmark", symbolName: "gauge.with.dots.needle.67percent")
                    ],
                    accent: Self.prismAccent,
                    horizontalPadding: 24
                )

                Group {
                    switch activeTab {
                    case .sessions:
                        sessionsTab
                    case .workspace:
                        workspaceTab
                    case .routing:
                        routingTab
                    case .benchmark:
                        benchmarkTab
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .modifier(PrismTickerDrawer(historyWidth: 0))
            .safeAreaInset(edge: .top, spacing: 0) {
                let bus = MiniBoxUnifiedSurfaceBus.shared
                if bus.bridge != nil {
                    HStack {
                        PrismTickerControls()
                        Spacer()
                        if bus.paneMode == .tickerOnly { MiniBoxScaleButton(.ticker) }
                        if bus.expanded {
                            Button { bus.detach() } label: { Label("Flutuar", systemImage: "arrow.up.right") }
                        }
                    }
                    .padding(.horizontal, 20).padding(.vertical, 6)
                }
            }
        }
        .task {
            ptMacVoices = SpeechEngine.availableVoices(matchingLanguagePrefix: "pt")
            enMacVoices = SpeechEngine.availableVoices(matchingLanguagePrefix: "en")
            splashModelDetected = await PrismHarnessRunner.shared.probeSplashModel()
        }
    }

    // MARK: - Tab 1: Sessions (Scalable History & Per-Item Memory)

    private var sessionsTab: some View {
        let filtered = sessionStore.filteredIndex(query: sessionQuery, filter: sessionFilter)
        let hasUnpinned = sessionStore.index.contains(where: { !$0.isPinned })

        return VStack(spacing: 0) {
            // Search & toolbar strip + 1-click quick filter pills
            VStack(alignment: .leading, spacing: 9) {
                HStack(spacing: 10) {
                    HStack(spacing: 7) {
                        Image(systemName: "magnifyingglass")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(.secondary)

                        TextField("Search sessions, memory, or apps…", text: $sessionQuery)
                            .textFieldStyle(.plain)
                            .font(.system(size: 12.5))

                        if !sessionQuery.isEmpty {
                            Button {
                                sessionQuery = ""
                            } label: {
                                Image(systemName: "xmark.circle.fill")
                                    .font(.system(size: 12))
                                    .foregroundStyle(.secondary)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6.5)
                    .background(
                        RoundedRectangle(cornerRadius: MiniBoxTheme.radiusSM, style: .continuous)
                            .fill(MiniBoxTheme.subtleFill)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: MiniBoxTheme.radiusSM, style: .continuous)
                            .strokeBorder(MiniBoxTheme.hairline, lineWidth: 0.8)
                    )

                    MiniAppActionButton(
                        "Audio Folder",
                        symbolName: "folder",
                        variant: .secondary,
                        size: .compact
                    ) {
                        AudioBriefStorage.openAudioFolder()
                    }

                    MiniAppActionButton(
                        "Clear Unpinned",
                        symbolName: "trash",
                        variant: .ghost,
                        size: .compact,
                        isDisabled: !hasUnpinned
                    ) {
                        sessionStore.clearUnpinned()
                    }
                }

                // 1-Click Compact Category Filter Bar (All · YouTube · Transcript · Screenshot)
                HStack(spacing: 6) {
                    ForEach(PrismSessionFilter.allCases) { option in
                        let isSelected = sessionFilter == option
                        let count = sessionStore.count(for: option)
                        Button {
                            withAnimation(.easeInOut(duration: 0.12)) {
                                sessionFilter = (isSelected && option != .all) ? .all : option
                            }
                        } label: {
                            HStack(spacing: 5) {
                                Image(systemName: option.symbolName)
                                    .font(.system(size: 10, weight: .semibold))
                                Text(option.title)
                                    .font(.system(size: 11, weight: isSelected ? .semibold : .medium))
                                if count > 0 || option == .all {
                                    Text("\(count)")
                                        .font(.system(size: 9.5, weight: .semibold, design: .monospaced))
                                        .opacity(isSelected ? 0.92 : 0.60)
                                }
                            }
                            .foregroundStyle(isSelected ? option.tintColor : .secondary)
                            .padding(.horizontal, 9.5)
                            .padding(.vertical, 4.5)
                            .background(
                                Capsule().fill(isSelected ? option.tintColor.opacity(0.16) : MiniBoxTheme.subtleFill)
                            )
                            .overlay(
                                Capsule().strokeBorder(
                                    isSelected ? option.tintColor.opacity(0.48) : MiniBoxTheme.hairline,
                                    lineWidth: 0.75
                                )
                            )
                        }
                        .buttonStyle(.plain)
                        .help(option == .all ? "Show all sessions" : "Filter \(option.title) (click again to clear)")
                    }
                    Spacer()
                }
            }
            .padding(.horizontal, 24)
            .padding(.vertical, 11)

            Rectangle().fill(MiniBoxTheme.hairline).frame(height: 1)

            if sessionStore.index.isEmpty {
                sessionsEmptyState(isFiltered: false)
            } else if filtered.isEmpty {
                sessionsEmptyState(isFiltered: true)
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 10) {
                        HStack {
                            Text("\(filtered.count) \(filtered.count == 1 ? "SESSION" : "SESSIONS")")
                                .miniBoxSectionLabelStyle()
                            Spacer()
                            if sessionStore.index.contains(where: \.isPinned) {
                                Text("Pinned stay at top")
                                    .font(MiniBoxTheme.fontMonoCaption)
                                    .foregroundStyle(.tertiary)
                            }
                        }

                        ForEach(filtered) { item in
                            sessionRowCard(item)
                        }
                    }
                    .padding(24)
                }
            }
        }
    }

    private func sessionsEmptyState(isFiltered: Bool) -> some View {
        VStack(spacing: 12) {
            Spacer()
            Image(systemName: isFiltered ? "magnifyingglass" : "diamond")
                .font(.system(size: 28, weight: .light))
                .foregroundStyle(.secondary)

            Text(isFiltered ? "No matching Prism sessions" : "No saved Prism sessions yet")
                .font(.system(size: 14, weight: .semibold))

            Text(
                isFiltered
                    ? "Try searching by app name, memory note, or system context."
                    : "Select text anywhere and press ⌘⇧E for Prism Card or ⌘⇧L for a 30s Audio Brief — every item is saved with memory."
            )
            .font(.system(size: 12))
            .foregroundStyle(.secondary)
            .multilineTextAlignment(.center)
            .frame(maxWidth: 420)

            HStack(spacing: 8) {
                if isFiltered {
                    MiniAppActionButton("Show All Sessions", variant: .secondary, size: .compact) {
                        sessionQuery = ""
                        sessionFilter = .all
                    }
                } else {
                    MiniAppActionButton(
                        "Open Workspace & Audio",
                        symbolName: "square.and.pencil",
                        variant: .primary,
                        size: .compact
                    ) {
                        activeTab = .workspace
                    }
                    MiniAppActionButton(
                        "Analyze Clipboard",
                        symbolName: "doc.on.clipboard",
                        keycap: "⌃⇧E",
                        variant: .secondary,
                        size: .compact
                    ) {
                        onLaunchFromClipboard()
                    }
                }
            }
            .padding(.top, 4)

            Spacer()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(24)
    }

    private func sessionRowCard(_ item: PrismSessionSummary) -> some View {
        MiniAppSurface(
            cornerRadius: MiniBoxTheme.radiusMD,
            padding: 13,
            elevated: true,
            highlighted: item.isPinned,
            accent: Self.prismAccent
        ) {
            VStack(alignment: .leading, spacing: 8) {
                // Header row: title + source app + age + turns + feature badges
                HStack(alignment: .center, spacing: 7) {
                    if item.isPinned {
                        Image(systemName: "pin.fill")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(Self.prismAccent)
                    }

                    if item.isYouTube {
                        Image(systemName: "play.rectangle.fill")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(PrismSessionFilter.youtube.tintColor)
                    } else if item.isScreenshot {
                        Image(systemName: "photo.fill")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(PrismSessionFilter.screenshot.tintColor)
                    } else if item.isTranscript {
                        Image(systemName: "doc.text.fill")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(PrismSessionFilter.transcript.tintColor)
                    } else if item.isChat {
                        Image(systemName: "bubble.left.and.text.bubble.right.fill")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(PrismSessionFilter.chat.tintColor)
                    }

                    Text(item.title)
                        .font(.system(size: 13, weight: .semibold))
                        .lineLimit(1)

                    sessionBadge(item.sourceAppName, color: .secondary)

                    Text("\(item.shortAgeLabel) · \(item.turnCount)t")
                        .font(MiniBoxTheme.fontMonoCaption)
                        .foregroundStyle(.tertiary)

                    Spacer(minLength: 6)

                    HStack(spacing: 5) {
                        if item.hasImage {
                            sessionIconBadge("photo", label: nil, color: Self.prismAccent, help: "Vision image attached")
                        }
                        if item.hasVisual {
                            sessionIconBadge("wand.and.stars", label: nil, color: .purple, help: "Interactive visual artifact")
                        }
                        if item.audioFileURL != nil {
                            sessionIconBadge("waveform", label: "MP3", color: AudioBriefTheme.accent, help: "Audio Brief MP3 attached")
                        }
                        if item.memoryNoteCount > 0 {
                            sessionIconBadge(
                                "bookmark.fill",
                                label: "\(item.memoryNoteCount)",
                                color: MiniBoxTheme.signalGreen,
                                help: "\(item.memoryNoteCount) memory item(s)"
                            )
                        }
                        if let systemName = item.systemContextName, !systemName.isEmpty {
                            sessionIconBadge("cpu", label: systemName, color: Self.prismAccent, help: "Loaded system: \(systemName)")
                        }
                    }
                }

                // Memory summary or preview snippet
                if !item.memorySummary.isEmpty {
                    HStack(alignment: .top, spacing: 6) {
                        Image(systemName: "bookmark")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(MiniBoxTheme.signalGreen)
                            .padding(.top, 2)
                        Text(item.memorySummary)
                            .font(.system(size: 11.5))
                            .foregroundStyle(.secondary)
                            .lineLimit(2)
                    }
                } else if !item.preview.isEmpty {
                    Text(item.preview)
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }

                // 1-click actions
                HStack(spacing: 7) {
                    MiniAppActionButton(
                        "Open Card",
                        symbolName: "diamond.fill",
                        variant: .primary,
                        size: .compact
                    ) {
                        onOpenSession(item.id)
                    }

                    if let audioURL = item.audioFileURL {
                        MiniAppActionButton(
                            "Copy MP3",
                            symbolName: "waveform.badge.plus",
                            variant: .secondary,
                            size: .compact,
                            accent: AudioBriefTheme.accent
                        ) {
                            if AudioBriefStorage.copyAudioFileToClipboard(audioURL) {
                                ToastHUD.shared.show(
                                    title: "Audio MP3 Copied",
                                    subtitle: "Paste with ⌘V in Slack, WhatsApp, or Finder",
                                    symbolName: "waveform.badge.plus",
                                    accent: MiniBoxTheme.signalGreen
                                )
                            }
                        }
                    } else {
                        MiniAppActionButton(
                            "Audio Brief",
                            symbolName: "waveform",
                            variant: .secondary,
                            size: .compact,
                            accent: AudioBriefTheme.accent
                        ) {
                            triggerAudioBriefForSession(item)
                        }
                        .help("Generate 30s Audio Brief from full source text")
                    }

                    Spacer()

                    MiniAppIconButton(
                        symbolName: item.isPinned ? "pin.slash.fill" : "pin",
                        help: item.isPinned ? "Unpin session" : "Pin session",
                        size: 26,
                        tint: item.isPinned ? Self.prismAccent : .secondary
                    ) {
                        sessionStore.togglePin(id: item.id)
                    }

                    MiniAppIconButton(
                        symbolName: "trash",
                        help: "Delete session",
                        size: 26,
                        tint: MiniBoxTheme.signalRed
                    ) {
                        sessionStore.deleteSession(id: item.id)
                    }
                }
            }
        }
    }

    private func sessionBadge(_ text: String, color: Color) -> some View {
        Text(text)
            .font(.system(size: 10, weight: .medium, design: .monospaced))
            .foregroundStyle(color)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(Capsule().fill(MiniBoxTheme.subtleFill))
            .overlay(Capsule().strokeBorder(MiniBoxTheme.hairline, lineWidth: 0.6))
            .lineLimit(1)
    }

    private func sessionIconBadge(_ symbol: String, label: String?, color: Color, help: String) -> some View {
        HStack(spacing: 3) {
            Image(systemName: symbol)
                .font(.system(size: 9.5, weight: .semibold))
            if let label, !label.isEmpty {
                Text(label)
                    .font(.system(size: 9.5, weight: .semibold, design: .monospaced))
                    .lineLimit(1)
            }
        }
        .foregroundStyle(color)
        .padding(.horizontal, 6)
        .padding(.vertical, 2)
        .background(Capsule().fill(color.opacity(0.12)))
        .overlay(Capsule().strokeBorder(color.opacity(0.24), lineWidth: 0.6))
        .help(help)
    }

    private func triggerAudioBriefForSession(_ summary: PrismSessionSummary) {
        if let loaded = sessionStore.loadSession(id: summary.id) {
            let preferredText: String
            let rawSource = loaded.record.sourceText.trimmingCharacters(in: .whitespacesAndNewlines)
            if !rawSource.isEmpty {
                preferredText = rawSource
            } else if let firstAnswer = loaded.record.turns.first(where: { !$0.markdown.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty })?.markdown {
                preferredText = firstAnswer
            } else {
                preferredText = summary.memorySummary.isEmpty ? summary.preview : summary.memorySummary
            }
            onAudioBriefText(preferredText, summary.sourceAppName, summary.id)
        } else {
            let fallbackText = summary.memorySummary.isEmpty ? summary.preview : summary.memorySummary
            onAudioBriefText(fallbackText, summary.sourceAppName, summary.id)
        }
    }

    // MARK: - Tab 2: Workspace & Audio

    private var workspaceTab: some View {
        let isScratchEmpty = scratchInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty

        return ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                // Active Tier Overview Strip (L1 / L2 / L3)
                HStack(spacing: 10) {
                    tierSummaryBadge(.quickSummary, profile: config.routing.summary)
                    tierSummaryBadge(.visualCanvas, profile: config.routing.visual)
                    tierSummaryBadge(.agentAction, profile: config.routing.agent)
                }

                // Live Audio Now Playing bar when speechEngine is active
                if speechEngine.state != .idle {
                    liveAudioNowPlayingBar
                }

                // Unified Scratchpad Composer
                MiniAppSurface(cornerRadius: MiniBoxTheme.radiusMD, padding: 14, elevated: true) {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack(spacing: 8) {
                            Text("UNIFIED COMPOSER")
                                .miniBoxSectionLabelStyle()

                            Spacer()

                            sampleChip("EN Sample") {
                                scratchInput = PrismBenchmarkCase.builtInCases[0].sampleText
                            }

                            sampleChip("PT-BR Sample") {
                                scratchInput = Self.samplePTBRText
                            }

                            sampleChip("Use Clipboard", symbolName: "doc.on.clipboard") {
                                if let clip = SelectedTextIngestor.captureClipboardText() {
                                    scratchInput = clip.text
                                } else {
                                    onLaunchFromClipboard()
                                }
                            }
                        }

                        TextEditor(text: $scratchInput)
                            .font(.system(size: 12.5, design: .monospaced))
                            .scrollContentBackground(.hidden)
                            .padding(10)
                            .frame(minHeight: 120, maxHeight: 175)
                            .background(
                                RoundedRectangle(cornerRadius: 9, style: .continuous)
                                    .fill(MiniBoxTheme.subtleFill)
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: 9, style: .continuous)
                                    .strokeBorder(MiniBoxTheme.hairline, lineWidth: 0.8)
                            )

                        HStack(spacing: 8) {
                            Text("⌘⇧E Card · ⌘⇧L Audio Brief")
                                .font(.system(size: 11))
                                .foregroundStyle(.secondary)
                                .lineLimit(1)

                            Spacer()

                            if !isScratchEmpty {
                                MiniAppEntityShareMenu(
                                    kind: .text,
                                    excludingAppID: "prism",
                                    label: "Send To…"
                                ) {
                                    MiniBoxEntity.text(
                                        scratchInput,
                                        sourceAppID: "prism",
                                        sourceName: "Prism Studio"
                                    )
                                }
                            }

                            MiniAppActionButton(
                                "Audio Brief",
                                symbolName: "waveform",
                                keycap: "⌘⇧L",
                                variant: .primary,
                                accent: AudioBriefTheme.accent,
                                isDisabled: isScratchEmpty
                            ) {
                                onAudioBriefText(scratchInput, "MiniBox", nil)
                            }

                            MiniAppActionButton(
                                "Prism Card",
                                symbolName: "diamond.fill",
                                keycap: "⌘⇧E",
                                variant: .primary,
                                accent: Self.prismAccent,
                                isDisabled: isScratchEmpty
                            ) {
                                onLaunchWithText(scratchInput)
                            }
                        }
                    }
                }

                // Compact Voice & Language Studio Card
                voiceAndLanguageStudioCard

                // Compact Recent Audio Briefs List
                recentAudioBriefsSection
            }
            .padding(24)
        }
    }

    private var liveAudioNowPlayingBar: some View {
        MiniAppSurface(
            cornerRadius: MiniBoxTheme.radiusMD,
            padding: 12,
            elevated: true,
            highlighted: true,
            accent: AudioBriefTheme.accent
        ) {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 10) {
                    ZStack {
                        Circle()
                            .fill(AudioBriefTheme.accent.opacity(0.18))
                            .frame(width: 28, height: 28)
                        if speechEngine.state == .synthesizing {
                            ProgressView()
                                .controlSize(.small)
                                .tint(AudioBriefTheme.accent)
                        } else {
                            Image(systemName: "waveform")
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(AudioBriefTheme.accent)
                        }
                    }

                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 6) {
                            Text(nowPlayingTitle)
                                .font(.system(size: 12, weight: .semibold))
                            if !speechEngine.activeVoiceName.isEmpty {
                                Text("· \(speechEngine.activeVoiceName) (\(speechEngine.activeVoiceQuality))")
                                    .font(MiniBoxTheme.fontMonoCaption)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }
                        }
                        if !speechEngine.currentText.isEmpty {
                            Text(speechEngine.currentText)
                                .font(.system(size: 11))
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                    }

                    Spacer(minLength: 8)

                    // Speed pill
                    Button {
                        let next = audioConfig.speedPreset.next
                        audioConfig.speedPreset = next
                        speechEngine.updateRate(next.speechRate, restartIfSpeaking: true)
                    } label: {
                        Text(audioConfig.speedPreset.label)
                            .font(.system(size: 11, weight: .semibold, design: .monospaced))
                            .foregroundStyle(AudioBriefTheme.accent)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(Capsule().fill(AudioBriefTheme.accent.opacity(0.14)))
                    }
                    .buttonStyle(.plain)
                    .help("Cycle playback speed")

                    MiniAppActionButton(
                        speechEngine.state == .speaking ? "Pause" : "Play",
                        symbolName: speechEngine.state == .speaking ? "pause.fill" : "play.fill",
                        variant: .secondary,
                        size: .compact
                    ) {
                        onToggleAudioPlayback()
                    }

                    MiniAppIconButton(
                        symbolName: "stop.fill",
                        help: "Stop playback",
                        size: 26,
                        tint: .secondary
                    ) {
                        onStopAudioPlayback()
                    }

                    if let latestRecord = audioConfig.history.first {
                        MiniAppActionButton(
                            "Copy MP3",
                            symbolName: "waveform.badge.plus",
                            variant: .secondary,
                            size: .compact,
                            accent: AudioBriefTheme.accent
                        ) {
                            onCopyAudioRecord(latestRecord)
                        }
                    } else if let fileURL = speechEngine.lastAudioFileURL {
                        MiniAppActionButton(
                            "Copy MP3",
                            symbolName: "waveform.badge.plus",
                            variant: .secondary,
                            size: .compact,
                            accent: AudioBriefTheme.accent
                        ) {
                            if AudioBriefStorage.copyAudioFileToClipboard(fileURL) {
                                ToastHUD.shared.show(
                                    title: "Audio MP3 Copied",
                                    subtitle: "Paste with ⌘V in Slack, WhatsApp, or Finder",
                                    symbolName: "waveform.badge.plus",
                                    accent: MiniBoxTheme.signalGreen
                                )
                            }
                        }
                    }
                }

                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        Capsule()
                            .fill(MiniBoxTheme.subtleFill)
                            .frame(height: 4)
                        Capsule()
                            .fill(AudioBriefTheme.accent)
                            .frame(width: max(4, geo.size.width * CGFloat(speechEngine.progress)), height: 4)
                            .animation(.linear(duration: 0.12), value: speechEngine.progress)
                    }
                }
                .frame(height: 4)
            }
        }
    }

    private var nowPlayingTitle: String {
        switch speechEngine.state {
        case .synthesizing: return "Synthesizing Neural Voice…"
        case .speaking: return "Playing Audio Brief"
        case .paused: return "Audio Brief Paused"
        case .idle: return "Idle"
        }
    }

    private var voiceAndLanguageStudioCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            MiniAppSectionHeader("Voice & Language Studio") {
                if speechEngine.state == .speaking || speechEngine.state == .synthesizing {
                    MiniAppActionButton(
                        "Stop Preview",
                        symbolName: "stop.fill",
                        variant: .ghost,
                        size: .compact
                    ) {
                        onStopAudioPlayback()
                    }
                }
            }

            MiniAppSurface(cornerRadius: MiniBoxTheme.radiusMD, padding: 14, elevated: true) {
                VStack(alignment: .leading, spacing: 12) {
                    // Row 1: Language + Voice Engine
                    HStack(spacing: 14) {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("LANGUAGE")
                                .font(.system(size: 9.5, weight: .semibold))
                                .tracking(0.6)
                                .foregroundStyle(.secondary)
                            Picker("", selection: $audioConfig.languageMode) {
                                ForEach(AudioBriefLanguageMode.allCases) { mode in
                                    Text(mode.shortLabel).tag(mode)
                                }
                            }
                            .pickerStyle(.segmented)
                            .labelsHidden()
                        }
                        .frame(maxWidth: .infinity)

                        VStack(alignment: .leading, spacing: 4) {
                            Text("VOICE ENGINE")
                                .font(.system(size: 9.5, weight: .semibold))
                                .tracking(0.6)
                                .foregroundStyle(.secondary)
                            Picker("", selection: $audioConfig.voiceProvider) {
                                ForEach(AudioBriefVoiceProvider.allCases) { provider in
                                    Text(provider.shortBadge).tag(provider)
                                }
                            }
                            .pickerStyle(.segmented)
                            .labelsHidden()
                        }
                        .frame(maxWidth: .infinity)
                    }

                    // Row 2: Length + Speed
                    HStack(spacing: 14) {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("BRIEFING LENGTH")
                                .font(.system(size: 9.5, weight: .semibold))
                                .tracking(0.6)
                                .foregroundStyle(.secondary)
                            Picker("", selection: $audioConfig.lengthPreset) {
                                ForEach(AudioBriefLengthPreset.allCases) { preset in
                                    Text(preset.label).tag(preset)
                                }
                            }
                            .pickerStyle(.segmented)
                            .labelsHidden()
                        }
                        .frame(maxWidth: .infinity)

                        VStack(alignment: .leading, spacing: 4) {
                            Text("PLAYBACK SPEED")
                                .font(.system(size: 9.5, weight: .semibold))
                                .tracking(0.6)
                                .foregroundStyle(.secondary)
                            HStack(spacing: 5) {
                                ForEach(AudioBriefSpeedPreset.allCases) { preset in
                                    MiniAppActionButton(
                                        preset.label,
                                        variant: audioConfig.speedPreset == preset ? .primary : .secondary,
                                        size: .compact,
                                        accent: AudioBriefTheme.accent,
                                        fullWidth: true
                                    ) {
                                        audioConfig.speedPreset = preset
                                        speechEngine.updateRate(preset.speechRate, restartIfSpeaking: true)
                                    }
                                }
                            }
                        }
                        .frame(maxWidth: .infinity)
                    }

                    Rectangle().fill(MiniBoxTheme.hairline).frame(height: 1)

                    // Row 3: Independent PT-BR and English Voice Pickers + Preview Buttons
                    HStack(spacing: 14) {
                        VStack(alignment: .leading, spacing: 4) {
                            HStack(spacing: 5) {
                                Text("PT-BR VOICE")
                                    .font(.system(size: 9.5, weight: .semibold))
                                    .tracking(0.6)
                                    .foregroundStyle(.secondary)
                                languagePill("PT-BR")
                            }
                            HStack(spacing: 6) {
                                ptBRVoicePicker
                                MiniAppIconButton(
                                    symbolName: "play.fill",
                                    help: "Preview PT-BR voice",
                                    size: 26,
                                    tint: AudioBriefTheme.accent
                                ) {
                                    previewVoice(languageCode: "pt-BR")
                                }
                            }
                        }
                        .frame(maxWidth: .infinity)

                        VStack(alignment: .leading, spacing: 4) {
                            HStack(spacing: 5) {
                                Text("ENGLISH VOICE")
                                    .font(.system(size: 9.5, weight: .semibold))
                                    .tracking(0.6)
                                    .foregroundStyle(.secondary)
                                languagePill("EN")
                            }
                            HStack(spacing: 6) {
                                enUSVoicePicker
                                MiniAppIconButton(
                                    symbolName: "play.fill",
                                    help: "Preview English voice",
                                    size: 26,
                                    tint: AudioBriefTheme.accent
                                ) {
                                    previewVoice(languageCode: "en-US")
                                }
                            }
                        }
                        .frame(maxWidth: .infinity)
                    }
                }
            }
        }
    }

    @ViewBuilder
    private var ptBRVoicePicker: some View {
        switch audioConfig.voiceProvider {
        case .edgeNeural:
            Picker("", selection: $audioConfig.edgeVoicePTBR) {
                ForEach(AudioBriefVoiceCatalog.edgePTBR) { voice in
                    Text(voice.displayLabel).tag(voice.id)
                }
            }
            .labelsHidden()
        case .openAI:
            Picker("", selection: $audioConfig.openAIVoicePTBR) {
                ForEach(AudioBriefVoiceCatalog.openAIVoices) { voice in
                    Text(voice.displayLabel).tag(voice.id)
                }
            }
            .labelsHidden()
        case .macOSNative:
            Picker("", selection: $audioConfig.macVoicePTBR) {
                Text("Auto (Best PT-BR)").tag("")
                ForEach(ptMacVoices) { voice in
                    Text(voice.displayName).tag(voice.id)
                }
            }
            .labelsHidden()
        }
    }

    @ViewBuilder
    private var enUSVoicePicker: some View {
        switch audioConfig.voiceProvider {
        case .edgeNeural:
            Picker("", selection: $audioConfig.edgeVoiceENUS) {
                ForEach(AudioBriefVoiceCatalog.edgeENUS) { voice in
                    Text(voice.displayLabel).tag(voice.id)
                }
            }
            .labelsHidden()
        case .openAI:
            Picker("", selection: $audioConfig.openAIVoiceENUS) {
                ForEach(AudioBriefVoiceCatalog.openAIVoices) { voice in
                    Text(voice.displayLabel).tag(voice.id)
                }
            }
            .labelsHidden()
        case .macOSNative:
            Picker("", selection: $audioConfig.macVoiceENUS) {
                Text("Auto (Best English)").tag("")
                ForEach(enMacVoices) { voice in
                    Text(voice.displayName).tag(voice.id)
                }
            }
            .labelsHidden()
        }
    }

    private var recentAudioBriefsSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            MiniAppSectionHeader("Recent Audio Briefs", count: audioConfig.history.count) {
                HStack(spacing: 6) {
                    MiniAppActionButton(
                        "Audio Folder",
                        symbolName: "folder",
                        variant: .ghost,
                        size: .compact
                    ) {
                        AudioBriefStorage.openAudioFolder()
                    }
                    if !audioConfig.history.isEmpty {
                        MiniAppActionButton(
                            "Clear",
                            variant: .ghost,
                            size: .compact
                        ) {
                            audioConfig.clearHistory()
                        }
                    }
                }
            }

            if audioConfig.history.isEmpty {
                MiniAppSurface(cornerRadius: MiniBoxTheme.radiusMD, padding: 14) {
                    HStack(spacing: 10) {
                        Image(systemName: "waveform.circle")
                            .font(.system(size: 18, weight: .light))
                            .foregroundStyle(.secondary)
                        Text("No Audio Briefs yet — click Audio Brief above or press ⌘⇧L on any selected text.")
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                        Spacer()
                    }
                }
            } else {
                VStack(spacing: 8) {
                    ForEach(audioConfig.history) { record in
                        MiniAppSurface(cornerRadius: MiniBoxTheme.radiusMD, padding: 11, elevated: true) {
                            HStack(alignment: .center, spacing: 10) {
                                MiniAppIconButton(
                                    symbolName: "play.fill",
                                    help: "Play Audio Brief",
                                    size: 28,
                                    tint: AudioBriefTheme.accent
                                ) {
                                    onPlayAudioRecord(record)
                                }

                                VStack(alignment: .leading, spacing: 3) {
                                    HStack(spacing: 6) {
                                        languagePill(record.languageBadge)
                                        Text(record.sourceAppName)
                                            .font(.system(size: 11.5, weight: .semibold))
                                        Text("~\(record.estimatedSeconds)s · \(record.wordCount)w")
                                            .font(MiniBoxTheme.fontMonoCaption)
                                            .foregroundStyle(.secondary)
                                        if record.audioFileURL != nil {
                                            Text("MP3")
                                                .font(.system(size: 9, weight: .bold, design: .monospaced))
                                                .foregroundStyle(MiniBoxTheme.signalGreen)
                                                .padding(.horizontal, 5)
                                                .padding(.vertical, 1)
                                                .background(Capsule().fill(MiniBoxTheme.signalGreen.opacity(0.14)))
                                        }
                                    }

                                    Text(record.script)
                                        .font(.system(size: 11.5))
                                        .foregroundStyle(.secondary)
                                        .lineLimit(2)
                                }

                                Spacer(minLength: 6)

                                HStack(spacing: 5) {
                                    MiniAppIconButton(
                                        symbolName: "waveform.badge.plus",
                                        help: "Copy MP3 file (paste with ⌘V in Slack/WhatsApp)",
                                        size: 26,
                                        tint: AudioBriefTheme.accent
                                    ) {
                                        onCopyAudioRecord(record)
                                    }

                                    MiniAppIconButton(
                                        symbolName: "folder",
                                        help: "Reveal MP3 in Finder",
                                        size: 26,
                                        tint: .secondary,
                                        isDisabled: record.audioFileURL == nil
                                    ) {
                                        if let url = record.audioFileURL {
                                            AudioBriefStorage.revealInFinder(url)
                                        }
                                    }

                                    MiniAppIconButton(
                                        symbolName: "doc.on.clipboard",
                                        help: "Copy script text",
                                        size: 26,
                                        tint: .secondary
                                    ) {
                                        NSPasteboard.general.clearContents()
                                        NSPasteboard.general.setString(record.script, forType: .string)
                                        ToastHUD.shared.show(
                                            title: "Briefing Script Copied",
                                            symbolName: "doc.on.clipboard.fill",
                                            accent: MiniBoxTheme.signalGreen
                                        )
                                    }

                                    MiniAppIconButton(
                                        symbolName: "trash",
                                        help: "Delete from Audio Brief history",
                                        size: 26,
                                        tint: MiniBoxTheme.signalRed
                                    ) {
                                        audioConfig.removeBriefing(id: record.id)
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    private func sampleChip(_ title: String, symbolName: String? = nil, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 4) {
                if let symbolName {
                    Image(systemName: symbolName)
                        .font(.system(size: 10, weight: .medium))
                }
                Text(title)
                    .font(.system(size: 11, weight: .medium))
            }
            .foregroundStyle(.secondary)
            .padding(.horizontal, 8)
            .padding(.vertical, 3.5)
            .background(Capsule().fill(MiniBoxTheme.subtleFill))
            .overlay(Capsule().strokeBorder(MiniBoxTheme.hairline, lineWidth: 0.7))
        }
        .buttonStyle(.plain)
    }

    private func languagePill(_ label: String) -> some View {
        Text(label)
            .font(.system(size: 9.5, weight: .bold, design: .monospaced))
            .foregroundStyle(AudioBriefTheme.accent)
            .padding(.horizontal, 5.5)
            .padding(.vertical, 1.5)
            .background(Capsule().fill(AudioBriefTheme.accent.opacity(0.14)))
    }

    private func previewVoice(languageCode: String) {
        let sample = languageCode.lowercased().hasPrefix("pt")
            ? "Olá! Aqui é o Prism AudioBrief no MiniBox. Descanse os olhos por trinta segundos enquanto eu te passo o essencial."
            : "Hey, this is Prism AudioBrief in MiniBox. Rest your eyes for thirty seconds while I walk you through the key takeaways."
        speechEngine.speak(text: sample, language: languageCode, config: audioConfig)
    }

    private func tierSummaryBadge(_ tier: PrismTier, profile: PrismProfile) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(tier.label)
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundStyle(.secondary)
            Text(profile.badgeLabel)
                .font(.system(size: 11.5, weight: .semibold, design: .monospaced))
                .lineLimit(1)
                .truncationMode(.middle)
        }
        .padding(11)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .fill(MiniBoxTheme.subtleFill)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .strokeBorder(MiniBoxTheme.hairline, lineWidth: 0.8)
        )
        .onTapGesture {
            activeTab = .routing
        }
    }

    // MARK: - Tab 3: Routing (Per-Workflow Provider + Model + Effort)

    private var routingTab: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                HStack(alignment: .center) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Configure any cloud API, local server, or CLI harness independently for every workflow.")
                            .font(.system(size: 12.5))
                            .foregroundStyle(.secondary)
                        Text("Shared cloud API keys (OpenAI, Anthropic, Gemini, OpenRouter) can be saved once in MiniBox Settings → AI Providers or set via env vars.")
                            .font(.system(size: 11))
                            .foregroundStyle(.tertiary)
                    }
                    Spacer()
                    MiniAppActionButton("Reset Defaults", symbolName: "arrow.counterclockwise", variant: .secondary, size: .compact) {
                        config.resetDefaults()
                    }
                }

                // 1-Click Apply Provider Across All Apps & Workflows
                MiniAppSurface(cornerRadius: MiniBoxTheme.radiusMD, padding: 14, elevated: true) {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            Text("QUICK SWITCH ALL WORKFLOWS")
                                .miniBoxSectionLabelStyle()
                            Spacer()
                            Text("Applies provider & default model to L1, L2, L3 & Audio Brief")
                                .font(.system(size: 10.5))
                                .foregroundStyle(.tertiary)
                        }

                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 8) {
                                quickSwitchChip(.openAI)
                                quickSwitchChip(.anthropic)
                                quickSwitchChip(.gemini)
                                quickSwitchChip(.openRouter)
                                quickSwitchChip(.splashLocal)
                                quickSwitchChip(.ollama)
                                quickSwitchChip(.lmStudio)
                                quickSwitchChip(.codexCLI)
                                quickSwitchChip(.claudeCLI)
                            }
                        }
                    }
                }

                profileEditorCard(
                    title: PrismTier.quickSummary.label,
                    subtitle: PrismTier.quickSummary.description,
                    symbol: "bolt.fill",
                    accent: Self.prismAccent,
                    profile: $config.routing.summary
                )
                profileEditorCard(
                    title: PrismTier.visualCanvas.label,
                    subtitle: PrismTier.visualCanvas.description,
                    symbol: "wand.and.stars",
                    accent: Color.purple,
                    profile: $config.routing.visual
                )
                profileEditorCard(
                    title: PrismTier.agentAction.label,
                    subtitle: PrismTier.agentAction.description,
                    symbol: "terminal.fill",
                    accent: MiniBoxTheme.vermilion,
                    profile: $config.routing.agent
                )
                profileEditorCard(
                    title: "Audio Brief · Spoken Condensation",
                    subtitle: "Provider used by ⌘⇧L and Prism Audio Brief to condense long text into a crisp 30s spoken script.",
                    symbol: "waveform",
                    accent: AudioBriefTheme.accent,
                    profile: $config.routing.audioBrief
                )
            }
            .padding(24)
        }
    }

    private func quickSwitchChip(_ backend: PrismBackend) -> some View {
        Button {
            let profile = PrismProfile(backend: backend, model: backend.defaultModel, effort: .low)
            config.routing.applyToAll(profile)
            ToastHUD.shared.show(
                title: "All Workflows → \(backend.shortName)",
                subtitle: backend.defaultModel,
                symbolName: "checkmark.circle.fill",
                accent: Self.prismAccent
            )
        } label: {
            HStack(spacing: 5) {
                Circle()
                    .fill(backend.isLocal ? MiniBoxTheme.signalGreen : (backend.usesHTTP ? Self.prismAccent : MiniBoxTheme.vermilion))
                    .frame(width: 5.5, height: 5.5)
                Text(backend.shortName)
                    .font(.system(size: 11.5, weight: .semibold))
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 5.5)
            .background(Capsule().fill(MiniBoxTheme.subtleFill))
            .overlay(Capsule().strokeBorder(MiniBoxTheme.hairline, lineWidth: 0.75))
        }
        .buttonStyle(.plain)
    }

    private func profileEditorCard(
        title: String,
        subtitle: String,
        symbol: String,
        accent: Color,
        profile: Binding<PrismProfile>
    ) -> some View {
        let currentBackend = profile.wrappedValue.backend
        let keyStatus: MiniBoxAIKeySource? = currentBackend.vaultProvider.map {
            MiniBoxAIKeyVault.shared.keySource(for: $0, customEnvVar: profile.wrappedValue.apiKeyEnvVar)
        }
        let hasInlineKey = !profile.wrappedValue.apiKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty

        return VStack(alignment: .leading, spacing: 11) {
            HStack(alignment: .top, spacing: 10) {
                ZStack {
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(accent.opacity(0.14))
                        .frame(width: 28, height: 28)
                    Image(systemName: symbol)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(accent)
                }

                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.system(size: 13.5, weight: .bold))
                    Text(subtitle)
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                }

                Spacer()

                if currentBackend.requiresAPIKey {
                    let configured = hasInlineKey || (keyStatus?.isConfigured == true)
                    let badgeLabel = hasInlineKey ? "Inline Key" : (keyStatus?.badgeText ?? "Key Required")
                    HStack(spacing: 4) {
                        Circle()
                            .fill(configured ? MiniBoxTheme.signalGreen : MiniBoxTheme.signalAmber)
                            .frame(width: 5.5, height: 5.5)
                        Text(badgeLabel)
                            .font(.system(size: 10, weight: .semibold, design: .monospaced))
                            .foregroundStyle(configured ? MiniBoxTheme.signalGreen : MiniBoxTheme.signalAmber)
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(
                        Capsule().fill((configured ? MiniBoxTheme.signalGreen : MiniBoxTheme.signalAmber).opacity(0.12))
                    )
                }
            }

            HStack(alignment: .top, spacing: 10) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("PROVIDER / HARNESS")
                        .font(.system(size: 9.5, weight: .semibold))
                        .foregroundStyle(.secondary)
                    Picker("", selection: profile.backend) {
                        ForEach(PrismBackend.allCases) { backend in
                            Text(backend.displayName).tag(backend)
                        }
                    }
                    .labelsHidden()
                    .onChange(of: profile.wrappedValue.backend) { _, newBackend in
                        profile.wrappedValue.endpointURL = newBackend.defaultEndpointURL
                        profile.wrappedValue.apiKeyEnvVar = newBackend.defaultAPIKeyEnvVar
                        profile.wrappedValue.model = MiniBoxModelCatalog.shared.preferredDefaultModel(
                            for: newBackend,
                            endpointURL: profile.wrappedValue.endpointURL,
                            apiKey: profile.wrappedValue.apiKey,
                            apiKeyEnvVar: profile.wrappedValue.apiKeyEnvVar
                        )
                    }
                }
                .frame(maxWidth: .infinity)

                VStack(alignment: .leading, spacing: 4) {
                    Text("MODEL")
                        .font(.system(size: 9.5, weight: .semibold))
                        .foregroundStyle(.secondary)
                    MiniBoxModelPicker(
                        backend: profile.wrappedValue.backend,
                        model: profile.model,
                        endpointURL: profile.wrappedValue.endpointURL,
                        apiKey: profile.wrappedValue.apiKey,
                        apiKeyEnvVar: profile.wrappedValue.apiKeyEnvVar
                    )
                }
                .frame(maxWidth: .infinity)

                VStack(alignment: .leading, spacing: 4) {
                    Text("EFFORT")
                        .font(.system(size: 9.5, weight: .semibold))
                        .foregroundStyle(.secondary)
                    Picker("", selection: profile.effort) {
                        ForEach(PrismEffort.allCases) { eff in
                            Text(eff.label).tag(eff)
                        }
                    }
                    .labelsHidden()
                }
                .frame(width: 105)
            }

            if currentBackend.usesHTTP {
                HStack(spacing: 10) {
                    TextField(currentBackend.defaultEndpointURL.isEmpty ? "Endpoint URL" : currentBackend.defaultEndpointURL, text: profile.endpointURL)
                        .textFieldStyle(.roundedBorder)
                        .font(.system(size: 11.5, design: .monospaced))

                    if !currentBackend.isLocal {
                        SecureField(
                            currentBackend.vaultProvider.map { "Key override (or Settings → AI Providers / \($0.defaultEnvVar))" } ?? "API Key (optional)",
                            text: profile.apiKey
                        )
                        .textFieldStyle(.roundedBorder)
                        .font(.system(size: 11.5, design: .monospaced))
                        .frame(width: 250)
                    }
                }
            }

            if currentBackend == .customCLI {
                TextField("Shell command (reads stdin; env: PRISM_PROMPT_FILE, PRISM_MODEL, PRISM_EFFORT)", text: profile.customCommand)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: 11.5, design: .monospaced))
            }
        }
        .padding(14)
        .background(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .fill(MiniBoxTheme.subtleFill.opacity(0.65))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .strokeBorder(MiniBoxTheme.hairline, lineWidth: 0.8)
        )
    }

    // MARK: - Tab 4: Benchmark Lab

    private var benchmarkTab: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Compare TTFT, total latency & syntax validity across your local models and harnesses.")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                    Text("Profiles: \(benchProfiles.map(\.badgeLabel).joined(separator: "  vs  "))")
                        .font(.system(size: 10.5, design: .monospaced))
                        .foregroundStyle(.tertiary)
                }
                Spacer()
                Button {
                    runBenchmark()
                } label: {
                    HStack(spacing: 6) {
                        if isBenchmarking {
                            ProgressView().controlSize(.small)
                        } else {
                            Image(systemName: "stopwatch")
                        }
                        Text(isBenchmarking ? "Running…" : "Run Benchmark")
                            .font(.system(size: 12, weight: .semibold))
                    }
                    .foregroundStyle(.white)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(RoundedRectangle(cornerRadius: 7).fill(MiniBoxTheme.accentGradient))
                }
                .buttonStyle(.plain)
                .disabled(isBenchmarking)
            }
            .padding(.horizontal, 24)
            .padding(.vertical, 12)

            Rectangle().fill(MiniBoxTheme.hairline).frame(height: 1)

            if benchRows.isEmpty {
                VStack(spacing: 8) {
                    Spacer()
                    Image(systemName: "gauge.with.dots.needle.67percent")
                        .font(.system(size: 28, weight: .light))
                        .foregroundStyle(.secondary)
                    Text("Click Run Benchmark to test Splash Qwen4 (Off/Low) vs Codex gpt-6-luna")
                        .font(.system(size: 12.5))
                        .foregroundStyle(.secondary)
                    Spacer()
                }
            } else {
                List(benchRows) { row in
                    HStack(spacing: 10) {
                        Image(systemName: row.error != nil ? "xmark.circle.fill" : (row.validStructure ? "checkmark.circle.fill" : "exclamationmark.circle.fill"))
                            .foregroundStyle(row.error != nil ? .red : (row.validStructure ? MiniBoxTheme.signalGreen : MiniBoxTheme.signalAmber))

                        VStack(alignment: .leading, spacing: 2) {
                            Text(row.caseTitle)
                                .font(.system(size: 12, weight: .semibold))
                            Text(row.profile.badgeLabel)
                                .font(.system(size: 10.5, design: .monospaced))
                                .foregroundStyle(.secondary)
                            if let err = row.error {
                                Text(err)
                                    .font(.system(size: 10.5))
                                    .foregroundStyle(.red)
                                    .lineLimit(1)
                            } else {
                                Text(row.outputPreview)
                                    .font(.system(size: 11))
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }
                        }

                        Spacer()

                        if let ttft = row.ttftMs, let total = row.totalMs {
                            VStack(alignment: .trailing, spacing: 1) {
                                Text("TTFT \(ttft)ms")
                                    .font(.system(size: 11, weight: .semibold, design: .monospaced))
                                Text("Total \(total)ms")
                                    .font(.system(size: 10.5, design: .monospaced))
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                    .padding(.vertical, 3)
                    .contentShape(Rectangle())
                    .onTapGesture {
                        selectedRow = row
                    }
                }
            }
        }
        .sheet(item: $selectedRow) { row in
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text("\(row.caseTitle) — \(row.profile.badgeLabel)")
                        .font(.headline)
                    Spacer()
                    Button("Close") { selectedRow = nil }
                }
                ScrollView {
                    Text(row.fullOutput.isEmpty ? (row.error ?? "") : row.fullOutput)
                        .font(.system(size: 12, design: .monospaced))
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .padding(20)
            .frame(width: 560, height: 420)
        }
    }

    private func runBenchmark() {
        isBenchmarking = true
        benchRows = []
        let profiles = benchProfiles
        Task { @MainActor in
            _ = await PrismBenchmarkRunner.runSuite(profiles: profiles) { row in
                Task { @MainActor in
                    benchRows.append(row)
                }
            }
            isBenchmarking = false
        }
    }
}
