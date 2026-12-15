import AppKit
import MiniBoxCore
import Observation
import SwiftUI

@MainActor
@Observable
public final class AudioBriefHUDState {
    public enum Phase: Equatable {
        case idle
        case condensing(status: String)
        case ready
        case offlineFallbackOffer(message: String)
        case error(message: String)
    }

    public var phase: Phase = .idle
    public var input: AudioBriefInput?
    public var record: AudioBriefRecord?
    public var showTranscript: Bool = false
    public var detectedLanguageCode: String = "en-US"
    public var latencyMs: Int?
}

@MainActor
public final class AudioBriefPlayerHUDController: NSObject, NSWindowDelegate {
    public let speechEngine: SpeechEngine
    public let hudState = AudioBriefHUDState()
    public var onBriefRecorded: (@MainActor (AudioBriefRecord) -> Void)?
    public var onBriefAudioSaved: (@MainActor (AudioBriefRecord, URL) -> Void)?

    private let config: AudioBriefConfigStore
    private var panel: AudioBriefHUDPanel?
    private var generationTask: Task<Void, Never>?

    static let playbackOwner = "audiobrief"
    private static let baseCardWidth: CGFloat = 384
    /// The card grows with Tiago's text size, so its words keep the room they have at 1.0×.
    private static var cardWidth: CGFloat { ceil(baseCardWidth * MiniBoxDisplayScale.shared.metrics.text) }

    public init(
        speechEngine: SpeechEngine,
        config: AudioBriefConfigStore = .shared
    ) {
        self.speechEngine = speechEngine
        self.config = config
        super.init()
    }

    private func speakRecord(_ record: AudioBriefRecord) {
        speechEngine.speak(text: record.script, language: record.languageCode,
                           config: config, ownerID: Self.playbackOwner) { [weak self] url in
            guard let self, var current = self.hudState.record, current.id == record.id else { return }
            current.audioFilePath = url.path
            self.hudState.record = current
            self.config.attachAudioFile(url, toRecordID: current.id)
            self.onBriefAudioSaved?(current, url)
        }
    }

    public var isVisible: Bool {
        panel?.isVisible ?? false
    }

    /// Opens the floating HUD, condenses `input` via local Splash, and starts speaking immediately.
    public func startBriefing(input: AudioBriefInput, directRead: Bool = false) {
        generationTask?.cancel()
        speechEngine.stop()

        hudState.input = input
        hudState.record = nil
        hudState.latencyMs = nil
        hudState.detectedLanguageCode = config.languageMode.resolveLanguageCode(for: input.text)

        presentPanelIfNeeded()

        if directRead {
            speakOfflineFallback()
            return
        }

        hudState.phase = .condensing(status: "Connecting to local Splash…")
        updatePanelHeight()

        let endpoint = config.endpointURL
        let targetSeconds = config.targetSeconds
        let rate = config.rate
        let languageMode = config.languageMode

        generationTask = Task { @MainActor [weak self] in
            guard let self else { return }
            do {
                let result = try await AudioBriefGenerator.shared.generateBriefing(
                    from: input.text,
                    endpointURL: endpoint,
                    targetSeconds: targetSeconds,
                    rate: rate,
                    languageMode: languageMode,
                    onStatus: { [weak self] status in
                        Task { @MainActor [weak self] in
                            guard let self else { return }
                            if case .condensing = self.hudState.phase {
                                self.hudState.phase = .condensing(status: status)
                            }
                        }
                    }
                )
                guard !Task.isCancelled else { return }

                let record = AudioBriefRecord(
                    sourceAppName: input.sourceAppName,
                    originalText: input.text,
                    script: result.script,
                    languageCode: result.languageCode,
                    estimatedSeconds: result.estimatedSeconds,
                    usedFallback: false,
                    modelLabel: result.modelID
                )
                self.config.recordBriefing(record)
                self.onBriefRecorded?(record)
                self.hudState.record = record
                self.hudState.detectedLanguageCode = result.languageCode
                self.hudState.latencyMs = result.latencyMs
                self.hudState.phase = .ready
                self.updatePanelHeight()

                self.restartPlayback()
            } catch let error as AudioBriefGeneratorError {
                guard !Task.isCancelled else { return }
                switch error {
                case .cancelled:
                    return
                case .serverUnreachable:
                    self.hudState.phase = .offlineFallbackOffer(
                        message: "Local Splash offline at \(endpoint). Read a clean excerpt directly?"
                    )
                default:
                    self.hudState.phase = .error(message: error.localizedDescription)
                }
                self.updatePanelHeight()
            } catch {
                guard !Task.isCancelled else { return }
                self.hudState.phase = .error(message: error.localizedDescription)
                self.updatePanelHeight()
            }
        }
    }

    /// Instant fallback when Splash is offline or the user prefers direct reading.
    public func speakOfflineFallback() {
        generationTask?.cancel()
        guard let input = hudState.input else { return }

        let fallback = AudioBriefGenerator.shared.makeFallbackBriefing(
            from: input.text,
            targetSeconds: config.targetSeconds,
            rate: config.rate,
            languageMode: config.languageMode
        )
        guard !fallback.script.isEmpty else {
            hudState.phase = .error(message: "Selected text could not be formatted for speech.")
            updatePanelHeight()
            return
        }

        let record = AudioBriefRecord(
            sourceAppName: input.sourceAppName,
            originalText: input.text,
            script: fallback.script,
            languageCode: fallback.languageCode,
            estimatedSeconds: fallback.estimatedSeconds,
            usedFallback: true,
            modelLabel: fallback.modelID
        )
        config.recordBriefing(record)
        hudState.record = record
        hudState.detectedLanguageCode = record.languageCode
        hudState.latencyMs = nil
        hudState.phase = .ready
        updatePanelHeight()

        speakRecord(record)
    }

    /// Switches output language (`Auto / PT-BR / EN`) and re-briefs the current input immediately.
    public func selectLanguageMode(_ mode: AudioBriefLanguageMode) {
        config.languageMode = mode
        if let input = hudState.input {
            let direct = hudState.record?.usedFallback ?? false
            startBriefing(input: input, directRead: direct)
        }
    }

    /// Retries condensing the active input against Splash.
    public func retryGeneration() {
        guard let input = hudState.input else { return }
        startBriefing(input: input, directRead: false)
    }

    /// Opens the HUD for an existing history briefing and plays it immediately.
    public func playRecord(_ record: AudioBriefRecord) {
        generationTask?.cancel()
        hudState.input = AudioBriefInput(
            text: record.originalText,
            sourceAppName: record.sourceAppName,
            captureMethod: "History"
        )
        hudState.record = record
        hudState.detectedLanguageCode = record.languageCode
        hudState.latencyMs = nil
        hudState.phase = .ready

        presentPanelIfNeeded()
        updatePanelHeight()

        speakRecord(record)
    }

    private var isAudioBriefOwnedPlayback: Bool {
        speechEngine.activeOwnerID == Self.playbackOwner
    }

    public func togglePlayPause() {
        if speechEngine.state == .speaking || speechEngine.state == .paused || speechEngine.state == .synthesizing {
            // Only pause/resume AudioBrief-owned playback — never interrupt another narration.
            if isAudioBriefOwnedPlayback {
                speechEngine.togglePlayPause()
            }
            return
        }
        if let record = hudState.record ?? config.history.first {
            playRecord(record)
        } else {
            ToastHUD.shared.show(
                title: "No Active Briefing",
                subtitle: "Select text and press ⌘⇧L to listen",
                symbolName: "waveform.circle",
                accent: AudioBriefTheme.accent
            )
        }
    }

    public func restartPlayback() {
        guard speechEngine.state == .idle || isAudioBriefOwnedPlayback,
              let record = hudState.record else { return }
        speakRecord(record)
    }

    public func stopPlayback() {
        generationTask?.cancel()
        if isAudioBriefOwnedPlayback {
            speechEngine.stop()
        }
    }

    public func cycleSpeed() {
        guard speechEngine.state == .idle || isAudioBriefOwnedPlayback else { return }
        config.speedPreset = config.speedPreset.next
        restartPlayback()
    }

    public func toggleTranscript() {
        withAnimation(.easeInOut(duration: 0.16)) {
            hudState.showTranscript.toggle()
        }
        updatePanelHeight()
    }

    public func copyScript() {
        guard let script = hudState.record?.script, !script.isEmpty else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(script, forType: .string)
        ToastHUD.shared.show(
            title: "Briefing Script Copied",
            symbolName: "doc.on.clipboard.fill",
            accent: MiniBoxTheme.signalGreen
        )
    }

    public func copyAudioFile(for record: AudioBriefRecord? = nil) {
        guard let target = record ?? hudState.record else { return }
        if let existing = target.audioFileURL {
            if AudioBriefStorage.copyAudioFileToClipboard(existing) {
                ToastHUD.shared.show(
                    title: "Audio MP3 Copied",
                    subtitle: "Paste with ⌘V in Slack, WhatsApp, or Finder",
                    symbolName: "waveform.badge.plus",
                    accent: MiniBoxTheme.signalGreen
                )
            }
            return
        }

        ToastHUD.shared.show(
            title: "Exporting Audio MP3…",
            subtitle: "Generating shareable audio file",
            symbolName: "waveform",
            accent: AudioBriefTheme.accent
        )

        Task { @MainActor [weak self] in
            guard let self else { return }
            if let exported = await self.speechEngine.exportMP3File(
                for: target.script,
                language: target.languageCode,
                existingURL: target.audioFileURL,
                config: self.config
            ) {
                self.config.attachAudioFile(exported, toRecordID: target.id)
                if var active = self.hudState.record, active.id == target.id {
                    active.audioFilePath = exported.path
                    self.hudState.record = active
                }
                if AudioBriefStorage.copyAudioFileToClipboard(exported) {
                    ToastHUD.shared.show(
                        title: "Audio MP3 Copied",
                        subtitle: "Paste with ⌘V in Slack, WhatsApp, or Finder",
                        symbolName: "waveform.badge.plus",
                        accent: MiniBoxTheme.signalGreen
                    )
                }
            } else {
                ToastHUD.shared.show(
                    title: "Could Not Export MP3",
                    subtitle: "Check Edge Neural (uv) or OpenAI TTS in Settings",
                    symbolName: "exclamationmark.triangle.fill",
                    accent: MiniBoxTheme.signalAmber
                )
            }
        }
    }

    public func dismiss() {
        generationTask?.cancel()
        generationTask = nil
        if isAudioBriefOwnedPlayback {
            speechEngine.stop()
        }
        panel?.orderOut(nil)
        panel?.close()
        panel = nil
    }

    public func windowWillClose(_ notification: Notification) {
        generationTask?.cancel()
        generationTask = nil
        if isAudioBriefOwnedPlayback {
            speechEngine.stop()
        }
        panel = nil
    }

    // MARK: - Panel Lifecycle & Dynamic Sizing

    private func presentPanelIfNeeded() {
        if let existing = panel {
            existing.orderFrontRegardless()
            return
        }

        let totalWidth = Self.cardWidth
        let initialHeight = desiredPanelHeight()
        let screen = activeScreen()
        let visible = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)

        let origin = NSPoint(
            x: visible.maxX - totalWidth - 16,
            y: visible.maxY - initialHeight - 16
        )

        let hudPanel = AudioBriefHUDPanel(
            contentRect: NSRect(origin: origin, size: NSSize(width: totalWidth, height: initialHeight)),
            styleMask: MiniBoxWindowPolicy.panelStyle,
            backing: .buffered,
            defer: false
        )
        hudPanel.title = "Narração"
        MiniBoxWindowShellHost.prepare(hudPanel)
        hudPanel.level = .floating
        hudPanel.hidesOnDeactivate = false
        hudPanel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        hudPanel.delegate = self
        hudPanel.onEscape = { [weak self] in
            self?.dismiss()
        }

        let rootView = AudioBriefPlayerHUDView(
            state: hudState,
            speechEngine: speechEngine,
            config: config,
            onTogglePlayPause: { [weak self] in self?.togglePlayPause() },
            onRestart: { [weak self] in self?.restartPlayback() },
            onStop: { [weak self] in self?.stopPlayback() },
            onCycleSpeed: { [weak self] in self?.cycleSpeed() },
            onSelectLanguageMode: { [weak self] mode in self?.selectLanguageMode(mode) },
            onToggleTranscript: { [weak self] in self?.toggleTranscript() },
            onCopyScript: { [weak self] in self?.copyScript() },
            onCopyAudio: { [weak self] in self?.copyAudioFile() },
            onSpeakFallback: { [weak self] in self?.speakOfflineFallback() },
            onRetry: { [weak self] in self?.retryGeneration() },
            onDismiss: { [weak self] in self?.dismiss() }
        )

        let host = NSHostingView(rootView: MiniBoxScaledRoot(rootView))
        host.sizingOptions = []
        hudPanel.contentView = host
        MiniBoxWindowPolicy.shared.install(hudPanel, key: "minibox.prism.audio", minimum: hudPanel.frame.size)
        MiniBoxWindowDragInstaller.install(on: hudPanel)
        hudPanel.alphaValue = 0
        hudPanel.orderFrontRegardless()

        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.16
            hudPanel.animator().alphaValue = 1
        }

        self.panel = hudPanel
    }

    private func desiredPanelHeight() -> CGFloat {
        let baseCardHeight: CGFloat
        switch hudState.phase {
        case .idle, .condensing:
            baseCardHeight = 148
        case .offlineFallbackOffer, .error:
            baseCardHeight = 196
        case .ready:
            baseCardHeight = hudState.showTranscript ? 362 : 212
        }
        return ceil(baseCardHeight * MiniBoxDisplayScale.shared.metrics.text / 8) * 8
    }

    private func updatePanelHeight() {
        guard let panel else { return }
        let targetHeight = panel.frameRect(forContentRect: NSRect(x: 0, y: 0, width: Self.cardWidth, height: desiredPanelHeight())).height
        let oldMinimum = panel.minSize.height
        MiniBoxWindowPolicy.shared.updateMinimum(CGSize(width: Self.cardWidth, height: targetHeight), for: panel)
        if panel.frame.height > oldMinimum && panel.frame.height >= targetHeight { return }
        var frame = panel.frame
        let delta = targetHeight - frame.height
        guard abs(delta) > 1 else { return }

        // Keep top edge anchored when expanding/collapsing downward
        frame.origin.y -= delta
        frame.size.height = targetHeight
        let fitted = MiniBoxWindowPlacement.fitOnScreens(frame, minimum: panel.minSize)
        panel.setFrame(fitted, display: true, animate: true)
    }

    private func activeScreen() -> NSScreen? {
        let mouse = NSEvent.mouseLocation
        return NSScreen.screens.first(where: { $0.frame.contains(mouse) }) ?? NSScreen.main
    }
}

// MARK: - Non-Intrusive Floating NSPanel Subclass

private final class AudioBriefHUDPanel: NSPanel {
    var onEscape: (() -> Void)?

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    /// AppKit may not split this titled panel across monitors stacked one above the other (MiniBoxWindowPlacement).
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect {
        MiniBoxWindowPlacement.constrain(frameRect, in: self) { super.constrainFrameRect(frameRect, to: screen) }
    }

    override func cancelOperation(_ sender: Any?) {
        onEscape?()
    }
}

// MARK: - Floating HUD SwiftUI View

struct AudioBriefPlayerHUDView: View {
    @Environment(\.miniboxScale) private var metrics
    let state: AudioBriefHUDState
    let speechEngine: SpeechEngine
    let config: AudioBriefConfigStore

    let onTogglePlayPause: () -> Void
    let onRestart: () -> Void
    let onStop: () -> Void
    let onCycleSpeed: () -> Void
    let onSelectLanguageMode: (AudioBriefLanguageMode) -> Void
    let onToggleTranscript: () -> Void
    let onCopyScript: () -> Void
    let onCopyAudio: () -> Void
    let onSpeakFallback: () -> Void
    let onRetry: () -> Void
    let onDismiss: () -> Void

    private var isSpeaking: Bool {
        canPlay && speechEngine.state == .speaking
    }

    private var sourceLabel: String {
        if let input = state.input {
            return "\(input.sourceAppName) · \(input.wordCount)w"
        }
        return state.record?.sourceAppName ?? "Veto"
    }

    private var languageBadge: String {
        AudioBriefLanguageDetector.displayBadge(for: state.detectedLanguageCode)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            headerRow.miniBoxWindowDragHandle()

            switch state.phase {
            case .idle:
                EmptyView()

            case .condensing(let status):
                condensingRow(status: status)

            case .offlineFallbackOffer(let message):
                fallbackBanner(message: message, isOffline: true)

            case .error(let message):
                fallbackBanner(message: message, isOffline: false)

            case .ready:
                if canPlay {
                    playbackProgressSection
                } else {
                    Label("Outra narração em andamento", systemImage: "waveform")
                        .font(metrics.font(10)).foregroundStyle(.secondary)
                }
                voiceRow
                transportRow

                if state.showTranscript, let script = state.record?.script {
                    transcriptDrawer(script: script)
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 6)
        .padding(.bottom, 14)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .miniAppFloatingCard(
            cornerRadius: MiniBoxWindowLayout.cornerRadius,
            showsDragHandle: true,
            darkChrome: true
        )
        .miniBoxWindowDragHandle()
        .preferredColorScheme(.dark)
    }

    // MARK: - Header Row

    private var headerRow: some View {
        HStack(spacing: 9) {
            ZStack {
                Circle()
                    .fill(AudioBriefTheme.accent.opacity(isSpeaking ? 0.24 : 0.14))
                    .frame(width: 30, height: 30)

                Image(systemName: "waveform.circle.fill")
                    .font(.system(size: 16, weight: .semibold))  // fixed: glyph fills a 30 pt badge
                    .foregroundStyle(AudioBriefTheme.accent)
                    .symbolEffect(.pulse, options: .repeating, isActive: isSpeaking)
            }

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text("AudioBrief")
                        .font(metrics.font(13, weight: .bold))
                        .foregroundStyle(.white)

                    Menu {
                        ForEach(AudioBriefLanguageMode.allCases) { mode in
                            Button {
                                onSelectLanguageMode(mode)
                            } label: {
                                if config.languageMode == mode {
                                    Label(mode.displayName, systemImage: "checkmark")
                                } else {
                                    Text(mode.displayName)
                                }
                            }
                        }
                    } label: {
                        HStack(spacing: 3) {
                            Text(config.languageMode == .auto ? "AUTO · \(languageBadge)" : languageBadge)
                                .font(metrics.font(9.5, weight: .bold, design: .monospaced))
                            Image(systemName: "chevron.down")
                                .font(metrics.font(7, weight: .bold))
                        }
                        .foregroundStyle(AudioBriefTheme.accent)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(
                            Capsule(style: .continuous)
                                .fill(AudioBriefTheme.accent.opacity(0.18))
                        )
                        .overlay(
                            Capsule(style: .continuous)
                                .strokeBorder(AudioBriefTheme.accent.opacity(0.35), lineWidth: 0.6)
                        )
                    }
                    .menuStyle(.borderlessButton)
                    .fixedSize()
                    .disabled(!canPlay)
                    .help("Switch briefing language (Auto / PT-BR / English)")

                    if state.record?.usedFallback == true {
                        Text("DIRECT")
                            .font(metrics.font(9, weight: .semibold, design: .monospaced))
                            .foregroundStyle(.white.opacity(0.72))
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1.5)
                            .background(Capsule().fill(Color.white.opacity(0.10)))
                    }
                }

                Text(sourceLabel)
                    .font(metrics.font(10.5, weight: .medium, design: .monospaced))
                    .foregroundStyle(.white.opacity(0.62))
                    .lineLimit(1)
            }

            Spacer(minLength: 8)

            Button(action: onDismiss) {
                Image(systemName: "xmark")
                    .font(.system(size: 10.5, weight: .bold))  // fixed: glyph fills a 24 pt close button
                    .foregroundStyle(.white.opacity(0.68))
                    .frame(width: 24, height: 24)
                    .background(Circle().fill(Color.white.opacity(0.08)))
            }
            .buttonStyle(.plain)
            .miniBoxIconLabel(name: "Parar e fechar", shortcut: "Esc", side: .bottom)
        }
    }

    // MARK: - Condensing State

    private func condensingRow(status: String) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                ProgressView()
                    .controlSize(.small)
                    .tint(AudioBriefTheme.accent)

                Text(status)
                    .font(metrics.font(12, weight: .medium))
                    .foregroundStyle(.white.opacity(0.86))
                    .lineLimit(1)

                Spacer()
            }

            HStack {
                Text("Pode descansar os olhos. O áudio começa sozinho.")
                    .font(metrics.font(10.5))
                    .foregroundStyle(.white.opacity(0.5))

                Spacer()

                Button("Ler agora") {
                    onSpeakFallback()
                }
                .buttonStyle(.plain)
                .font(metrics.font(10.5, weight: .semibold))
                .foregroundStyle(AudioBriefTheme.accent)
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(Capsule().fill(AudioBriefTheme.accent.opacity(0.14)))
            }
        }
        .padding(11)
        .background(
            RoundedRectangle(cornerRadius: MiniBoxTheme.radiusSM, style: .continuous)
                .fill(Color.white.opacity(0.06))
        )
        .overlay(
            RoundedRectangle(cornerRadius: MiniBoxTheme.radiusSM, style: .continuous)
                .strokeBorder(Color.white.opacity(0.10), lineWidth: 0.7)
        )
    }

    // MARK: - Offline / Error Banner

    private func fallbackBanner(message: String, isOffline: Bool) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 8) {
                Image(systemName: isOffline ? "bolt.slash.fill" : "exclamationmark.triangle.fill")
                    .font(metrics.font(12.5, weight: .semibold))
                    .foregroundStyle(AudioBriefTheme.accent)
                    .padding(.top, 1)

                Text(message)
                    .font(metrics.font(11.5))
                    .foregroundStyle(.white.opacity(0.86))
                    .fixedSize(horizontal: false, vertical: true)
            }

            HStack(spacing: 8) {
                Button(action: onSpeakFallback) {
                    HStack(spacing: 5) {
                        Image(systemName: "speaker.wave.2.fill")
                            .font(metrics.font(10.5, weight: .semibold))
                        Text("Read Trimmed Excerpt")
                            .font(metrics.font(11.5, weight: .semibold))
                    }
                    .foregroundStyle(.black.opacity(0.9))
                    .padding(.horizontal, 11)
                    .padding(.vertical, 6)
                    .background(
                        RoundedRectangle(cornerRadius: MiniBoxTheme.radiusSM, style: .continuous)
                            .fill(AudioBriefTheme.accent)
                    )
                }
                .buttonStyle(.plain)

                Button(action: onRetry) {
                    Text("Retry Splash")
                        .font(metrics.font(11.5, weight: .medium))
                        .foregroundStyle(.white.opacity(0.82))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(
                            RoundedRectangle(cornerRadius: MiniBoxTheme.radiusSM, style: .continuous)
                                .fill(Color.white.opacity(0.10))
                        )
                }
                .buttonStyle(.plain)

                Spacer()
            }
        }
        .padding(11)
        .background(
            RoundedRectangle(cornerRadius: MiniBoxTheme.radiusSM, style: .continuous)
                .fill(AudioBriefTheme.accent.opacity(0.10))
        )
        .overlay(
            RoundedRectangle(cornerRadius: MiniBoxTheme.radiusSM, style: .continuous)
                .strokeBorder(AudioBriefTheme.accent.opacity(0.28), lineWidth: 0.8)
        )
    }

    private var canPlay: Bool {
        speechEngine.state == .idle || speechEngine.activeOwnerID == AudioBriefPlayerHUDController.playbackOwner
    }

    private var voiceRow: some View {
        let language = state.record?.languageCode ?? state.detectedLanguageCode
        return HStack(spacing: 6) {
            Menu {
                Picker("Provedor", selection: Binding(get: { config.voiceProvider }, set: { provider in
                    guard config.voiceProvider != provider else { return }
                    config.voiceProvider = provider
                    onRestart()
                })) {
                    ForEach(AudioBriefVoiceProvider.allCases) { Text($0.shortBadge).tag($0) }
                }
                .pickerStyle(.inline)
                .labelsHidden()
            } label: {
                AudioBriefMenuLabel(title: config.voiceProvider.shortBadge)
            }
            .audioBriefMenuStyle()
            .accessibilityLabel("Provedor")
            .frame(width: 102 * metrics.text)
            Text(language.lowercased().hasPrefix("pt") ? "PT-BR" : "EN-US")
                .font(metrics.font(10, weight: .medium, design: .monospaced))
                .foregroundStyle(AudioBriefTheme.accent)
            AudioBriefVoicePicker(config: config, languageCode: language, onSelection: onRestart)
                .frame(minWidth: 0, maxWidth: .infinity)
        }
        .controlSize(.small)
        .disabled(!canPlay)
    }

    // MARK: - Live Progress Bar & Voice Meta

    private var playbackProgressSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule(style: .continuous)
                        .fill(Color.white.opacity(0.12))
                        .frame(height: 4.5)

                    Capsule(style: .continuous)
                        .fill(
                            LinearGradient(
                                colors: [AudioBriefTheme.accent, AudioBriefTheme.accent.opacity(0.75)],
                                startPoint: .leading,
                                endPoint: .trailing
                            )
                        )
                        .frame(width: max(4, geo.size.width * CGFloat(speechEngine.progress)), height: 4.5)
                        .animation(.linear(duration: 0.12), value: speechEngine.progress)
                }
            }
            .frame(height: 5)

            HStack(spacing: 6) {
                if speechEngine.state == .synthesizing {
                    ProgressView()
                        .controlSize(.mini)
                        .tint(AudioBriefTheme.accent)
                } else {
                    Circle()
                        .fill(statusDotColor)
                        .frame(width: 5.5, height: 5.5)
                }

                Text(statusLabel)
                    .font(metrics.font(10.5, weight: .medium))
                    .foregroundStyle(.white.opacity(0.78))

                if !speechEngine.activeVoiceName.isEmpty {
                    Text("· \(speechEngine.activeVoiceName) (\(speechEngine.activeVoiceQuality))")
                        .font(metrics.font(10, design: .monospaced))
                        .foregroundStyle(.white.opacity(0.50))
                        .lineLimit(1)
                }

                Spacer()

                if let record = state.record {
                    Text("~\(record.estimatedSeconds)s · \(record.wordCount)w")
                        .font(metrics.font(10, weight: .medium, design: .monospaced))
                        .foregroundStyle(.white.opacity(0.56))
                }
            }

            if let failure = speechEngine.lastError {
                Text(failure)
                    .font(metrics.font(9.5))
                    .foregroundStyle(MiniBoxTheme.actionToken(for: .warning).foregroundColor)
                    .lineLimit(2)
                    .help(failure)
            }
        }
    }

    private var statusDotColor: Color {
        switch speechEngine.state {
        case .synthesizing: return AudioBriefTheme.accent
        case .speaking: return AudioBriefTheme.accent
        case .paused: return .white.opacity(0.55)
        case .idle: return MiniBoxTheme.signalGreen
        }
    }

    private var statusLabel: String {
        switch speechEngine.state {
        case .synthesizing: return "Generating voice…"
        case .speaking: return "Speaking"
        case .paused: return "Paused"
        case .idle: return speechEngine.progress >= 0.99 ? "Finished" : "Ready"
        }
    }

    // MARK: - Transport Controls Row

    private var transportRow: some View {
        HStack(spacing: 8) {
            // Primary Play / Pause button
            Button(action: onTogglePlayPause) {
                HStack(spacing: 6) {
                    Image(systemName: speechEngine.state == .synthesizing ? "stop.fill" : (isSpeaking ? "pause.fill" : "play.fill"))
                        .font(metrics.font(11.5, weight: .bold))
                    Text(speechEngine.state == .synthesizing ? "Cancel" : (isSpeaking ? "Pause" : (speechEngine.state == .paused ? "Resume" : "Play")))
                        .font(metrics.font(12, weight: .semibold))
                }
                .foregroundStyle(.black.opacity(0.92))
                .padding(.horizontal, 13)
                .padding(.vertical, 6.5)
                .background(
                    Capsule(style: .continuous)
                        .fill(AudioBriefTheme.accent)
                )
            }
            .buttonStyle(.plain)
            .disabled(!canPlay)
            .help("Play or Pause briefing")

            hudControlButton(symbol: "gobackward", help: "Ouvir desde o início", action: onRestart)
                .disabled(!canPlay)
            hudControlButton(symbol: "stop.fill", help: "Parar", action: onStop)
                .disabled(!canPlay)

            Spacer(minLength: 6)

            // Speed Pill (1.0× / 1.2× / 1.4×)
            Button(action: onCycleSpeed) {
                Text(config.speedPreset.label)
                    .font(metrics.font(10.5, weight: .semibold, design: .monospaced))
                    .foregroundStyle(.white.opacity(0.88))
                    .padding(.horizontal, 8.5)
                    .padding(.vertical, 5)
                    // Circular ends: the default continuous capsule flattens its ends and the hairline drew there as
                    // two 1-px vertical lines beside the pill.
                    .background(Capsule(style: .circular).fill(Color.white.opacity(0.10)))
                    .overlay(Capsule(style: .circular).strokeBorder(Color.white.opacity(0.14), lineWidth: 0.7))
            }
            .buttonStyle(.plain)
            .disabled(!canPlay)
            .help("Cycle playback speed (1.0× / 1.2× / 1.4×)")

            // Copy Audio MP3 file (for ⌘V into Slack/WhatsApp/Finder)
            hudControlButton(
                symbol: "square.and.arrow.up",
                tint: state.record?.audioFileURL != nil ? AudioBriefTheme.accent : .white.opacity(0.82),
                help: "Copiar áudio em MP3",
                action: onCopyAudio
            )

            // Copy Script
            hudControlButton(
                symbol: "doc.on.doc",
                help: "Copiar texto",
                action: onCopyScript
            )

            // Collapsible Transcript Toggle
            hudControlButton(
                symbol: state.showTranscript ? "chevron.up" : "text.alignleft",
                tint: state.showTranscript ? AudioBriefTheme.accent : .white.opacity(0.80),
                help: state.showTranscript ? "Ocultar transcrição" : "Mostrar transcrição",
                action: onToggleTranscript
            )
        }
    }

    private func hudControlButton(
        symbol: String,
        tint: Color = .white.opacity(0.82),
        help: String,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 11.5, weight: .semibold))  // fixed: glyph fills a 28 pt button
                .foregroundStyle(tint)
                .frame(width: 28, height: 28)
                .background(Circle().fill(Color.white.opacity(0.08)))
                .overlay(Circle().strokeBorder(Color.white.opacity(0.10), lineWidth: 0.6))
        }
        .buttonStyle(.plain)
        .miniBoxIconLabel(name: help)
    }

    // MARK: - Collapsible Transcript Drawer

    private func transcriptDrawer(script: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Rectangle()
                .fill(Color.white.opacity(0.10))
                .frame(height: 1)

            HStack {
                Text("SPOKEN SCRIPT")
                    .font(metrics.font(9.5, weight: .semibold))
                    .tracking(0.8)
                    .foregroundStyle(.white.opacity(0.52))
                Spacer()
                if let latencyMs = state.latencyMs {
                    Text("\(latencyMs)ms")
                        .font(metrics.font(9.5, design: .monospaced))
                        .foregroundStyle(.white.opacity(0.42))
                }
            }

            ScrollView {
                Text(script)
                    .font(metrics.font(12, weight: .regular))
                    .lineSpacing(3.5)
                    .foregroundStyle(.white.opacity(0.88))
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(height: 110)
            .padding(9)
            .background(
                RoundedRectangle(cornerRadius: MiniBoxTheme.radiusSM, style: .continuous)
                    .fill(Color.black.opacity(0.28))
            )
            .overlay(
                RoundedRectangle(cornerRadius: MiniBoxTheme.radiusSM, style: .continuous)
                    .strokeBorder(Color.white.opacity(0.08), lineWidth: 0.7)
            )
        }
    }
}
