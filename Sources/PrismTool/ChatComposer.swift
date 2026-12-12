import AppKit
import MiniBoxCore
import SwiftUI

enum PrismSlashCommand: String, CaseIterable, Identifiable {
    case diagrama, tabela, deep, fast, web, ticker, audio
    var id: String { "/" + rawValue }
    var info: (icon: String, detail: String) {
        switch self {
        case .diagrama: ("point.3.connected.trianglepath.dotted", "Desenhar um diagrama")
        case .tabela: ("tablecells", "Comparar opções em uma tabela")
        case .deep: ("brain", "Analisar com calma")
        case .fast: ("bolt", "Responder rápido neste Mac")
        case .web: ("globe", "Pesquisar na web ao vivo")
        case .ticker: ("dot.radiowaves.left.and.right", "Mandar o resumo ao Radar")
        case .audio: ("waveform", "Ouvir a resposta em português")
        }
    }

    static func matches(_ draft: String) -> [Self] {
        guard draft.first == "/" else { return [] }
        let prefix = draft.lowercased()
        return allCases.filter { $0.id.hasPrefix(prefix) }
    }
}

extension ChatView {
    // MARK: - Composer: field, model, microphone, send

    var commandTextBinding: Binding<String> {
        Binding(
            get: { window.session.commandText },
            set: { window.session.commandText = $0 }
        )
    }

    var commandPlaceholder: String {
        if voiceController.state.isListening { return "Pode falar…" }
        if let mode = PrismChatMode.allCases.first(where: { "mode." + $0.rawValue == window.hoveredTool }) { return mode.promise }
        if session.isEphemeral, session.turns.isEmpty { return "Pergunte. Nada desta conversa fica salvo neste Mac." }
        guard session.chatMode == .fast else { return session.chatMode.promise }
        if let folder = session.workspaceDisplayName { return "Pergunte sobre \(folder)…" }
        return !session.hasSource ? PrismChatMode.fast.promise : "Pergunte sobre o texto…"
    }

    @ViewBuilder
    var splashBanner: some View {
        if let tier = splash.switchingTo, let start = splash.switchStartedAt,
           session.effectiveProfile.backend == .splashLocal {
            HStack(spacing: metrics.space(9)) {
                ProgressView().controlSize(.small)
                TimelineView(.periodic(from: start, by: 1)) { clock in
                    Text("Carregando \(tier.tierName) · \(max(0, Int(clock.date.timeIntervalSince(start)))) de ~15 s")
                        .monospacedDigit()
                }
            }
            .font(metrics.font(.callout)).padding(metrics.space(9)).frame(maxWidth: .infinity)
            .background(prismAccent.opacity(0.12))
        } else if let message = session.splashRecovery {
            VStack(spacing: metrics.space(6)) {
                Text(message).foregroundStyle(MiniBoxTheme.signalAmber)
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: metrics.space(8)) { splashActions }.fixedSize()
                    VStack(spacing: metrics.space(5)) { splashActions }
                }
            }
            .font(metrics.font(.callout))
            .buttonStyle(.bordered)
            .padding(metrics.space(8))
            .frame(maxWidth: .infinity)
            .background(MiniBoxTheme.signalAmber.opacity(0.08))
            .task { await splash.refresh() }
        }
    }

    @ViewBuilder
    var splashActions: some View {
        ForEach(MiniBoxSplashTier.allCases) { tier in
            Button("Ligar \(tier.tierName)") { session.switchSplash(to: tier) }
                .disabled(!splash.installedTiers.contains(tier) || splash.switchingTo != nil)
                .help(splash.installedTiers.contains(tier) ? tier.summary : "Não instalado")
        }
        Button("Trocar modelo (⌘M)") { window.showModelSwitcherPopover = true }
    }

    var modelPill: some View {
        let profile = session.effectiveProfile
        let local = profile.backend == .splashLocal
        let managed = local && MiniBoxSplashTier.allCases.contains { $0.endpointURL == profile.resolvedEndpointURL }
        let pinned = MiniBoxSplashTier.from(profile: profile)
        let changing = local && splash.switchingTo != nil
        let resident = managed && profile.model == "auto" ? splash.activeTier : nil
        // Gray means that the private model on this Mac is not loaded yet.
        let ready = !managed || splash.activeTier != nil && (pinned ?? resident) == splash.activeTier
        let label = resident.map { "\($0.shortBadge) · \(profile.effort.label)" } ?? profile.badgeLabel
        let badge = String(label.drop { !$0.isLetter && !$0.isNumber })
        return Button { window.showModelSwitcherPopover.toggle() } label: {
            HStack(spacing: metrics.space(6)) {
                if changing { ProgressView().controlSize(.mini) }
                else { Circle().fill(ready ? MiniBoxTheme.signalGreen : .white.opacity(0.42)).frame(width: 6, height: 6) }
                Text(changing ? "Carregando…" : badge).lineLimit(1).truncationMode(.middle)
                Image(systemName: "chevron.down").imageScale(.small).opacity(0.6)
            }
            .font(metrics.font(.caption).weight(.medium)).foregroundStyle(.white.opacity(0.8))
            .padding(.horizontal, metrics.space(10)).frame(minHeight: metrics.controlHeight(26))
            .background(.white.opacity(0.07), in: Capsule()).contentShape(Capsule())
        }
        .buttonStyle(.plain).help("Modelo: \(badge) (⌘M)")
        .task(id: local && !session.isRunning) { if local && !session.isRunning { await splash.refresh() } }
    }

    /// A chip exists only while something other than the default is on.
    func chip(_ title: String, _ help: String, color: Color = .white, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title).lineLimit(1).truncationMode(.middle).font(metrics.font(.caption).weight(.semibold)).foregroundStyle(color)
                .padding(.horizontal, metrics.space(9)).frame(minHeight: metrics.controlHeight(26))
                .background(color.opacity(0.14), in: Capsule()).contentShape(Capsule())
        }.buttonStyle(.plain).help(help)
    }

    func roundButton(_ symbol: String, _ help: String, foreground: Color, fill: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: metrics.icon(12), weight: .bold)).foregroundStyle(foreground)
                .frame(width: metrics.controlHeight(30), height: metrics.controlHeight(30))
                .background(fill, in: Circle()).contentShape(Circle())
        }.buttonStyle(.plain).help(help).accessibilityLabel(help)
    }

    var commandBar: some View {
        let listening = voiceController.state.isListening
        let hasText = !session.commandText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let shape = RoundedRectangle(cornerRadius: metrics.corner(16), style: .continuous)

        return VStack(alignment: .leading, spacing: metrics.space(8)) {
            MiniBoxContextBar(draft: commandTextBinding, showsPicker: false)
            if let voiceError = voiceController.state.errorMessage {
                HStack {
                    Text(voiceError).foregroundStyle(MiniBoxTheme.signalAmber).lineLimit(2)
                    Spacer(minLength: 4)
                    Button("Fechar") { voiceController.clearError() }.buttonStyle(.plain)
                }.font(metrics.font(.caption))
            }

            dock.frame(maxWidth: .infinity).zIndex(1)

            VStack(alignment: .leading, spacing: metrics.space(10)) {
                // Return sends. Shift+Return adds a line.
                TextField(commandPlaceholder, text: commandTextBinding, axis: .vertical)
                    .textFieldStyle(.plain)
                    .font(metrics.font(.body))
                    .foregroundStyle(.white.opacity(0.95))
                    .lineLimit(1...6)
                    .focused($isCommandFocused)
                    .onSubmit { submitCommand() }

                HStack(spacing: metrics.space(6)) {
                    modelPill
                    Spacer(minLength: 0)
                    if listening {
                        PrismVoiceWaveform(level: voiceController.audioLevel, isListening: true)
                        chip(voiceController.language.shortLabel, "Trocar o idioma do ditado") { voiceController.toggleLanguage() }
                    }
                    if session.isRunning {
                        roundButton("stop.fill", "Parar", foreground: .black, fill: .white.opacity(0.94)) { session.cancel() }
                    } else {
                        roundButton(listening ? "stop.fill" : "mic.fill", listening ? "Parar o ditado" : "Ditar (⌥⇧V)",
                                    foreground: .white.opacity(0.85), fill: listening ? MiniBoxTheme.vermilion : .white.opacity(0.07),
                                    action: toggleVoiceDictation)
                        roundButton("arrow.up", "Enviar (Return)", foreground: hasText ? .black : .white.opacity(0.4),
                                    fill: hasText ? session.chatMode.color : .white.opacity(0.07), action: submitCommand).disabled(!hasText)
                    }
                }
            }
            .padding(.horizontal, metrics.space(14)).padding(.top, metrics.space(13)).padding(.bottom, metrics.space(10))
            .background(Color(red: 0.095, green: 0.102, blue: 0.128), in: shape)
            .overlay(shape.strokeBorder(listening ? MiniBoxTheme.vermilion.opacity(0.62) : session.chatMode.color.opacity(isCommandFocused ? 0.5 : 0.26)))
            .animation(reduceMotion ? nil : .easeOut(duration: 0.25), value: session.chatMode)
        }
        .padding(.horizontal, 14)
        .padding(.top, 6)
        .padding(.bottom, 14)
    }

    func bindVoiceTranscriptHandler() {
        voiceController.onTranscript = { transcript, _ in
            let trimmed = transcript.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { return }
            if voiceBaseCommandText.isEmpty {
                session.commandText = trimmed
            } else {
                session.commandText = "\(voiceBaseCommandText) \(trimmed)"
            }
        }
    }

    func startVoiceDictation() {
        bindVoiceTranscriptHandler()
        if !voiceController.state.isListening && voiceController.state != .requestingPermission {
            voiceBaseCommandText = session.commandText.trimmingCharacters(in: .whitespacesAndNewlines)
            voiceController.startListening()
            isCommandFocused = true
        }
    }

    func toggleVoiceDictation() {
        bindVoiceTranscriptHandler()
        if voiceController.state.isListening || voiceController.state == .requestingPermission {
            voiceController.stopListening(commitFinal: true)
        } else {
            voiceBaseCommandText = session.commandText.trimmingCharacters(in: .whitespacesAndNewlines)
            voiceController.startListening()
            isCommandFocused = true
        }
    }

    var slashMatches: [PrismSlashCommand] {
        guard !slashDismissed, !session.isRunning else { return [] }
        return PrismSlashCommand.matches(session.commandText)
    }

    var slashMenu: some View {
        let matches = slashMatches
        return VStack(spacing: 0) {
            HStack {
                Text("Comandos")
                Spacer()
                Text("↑ ↓ ↵")
            }
            .font(metrics.font(10, weight: .medium, design: .monospaced)).foregroundStyle(.secondary)
            .padding(metrics.space(11))
            Divider()
            ScrollViewReader { reader in
                ScrollView {
                    VStack(spacing: 2) {
                        ForEach(matches.indices, id: \.self) { index in
                            let command = matches[index]
                            let selected = index == slashIndex
                            Button { selectSlash(command) } label: {
                                HStack(spacing: metrics.space(10)) {
                                    Image(systemName: command.info.icon).frame(width: metrics.space(20))
                                        .foregroundStyle(selected ? Color.white : Color.secondary)
                                    Text(command.id).font(metrics.font(12, weight: .semibold, design: .monospaced))
                                        .frame(width: metrics.text * 74, alignment: .leading)
                                    Text(command.info.detail).font(metrics.font(12)).foregroundStyle(.white.opacity(0.72))
                                        .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                                    Spacer(minLength: 0)
                                    if selected { Image(systemName: "return").imageScale(.small) }
                                }
                                .padding(.horizontal, metrics.space(10)).padding(.vertical, metrics.space(9))
                                .background(selected ? prismAccent.opacity(0.28) : .clear, in: RoundedRectangle(cornerRadius: 8))
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain).id(index)
                            .onHover { if $0 { slashIndex = index } }
                        }
                    }.padding(6)
                }
                .frame(maxHeight: CGFloat(matches.count) * (metrics.space(18) + metrics.text * 15 + 2) + 12)
                .onChange(of: slashIndex) { reader.scrollTo(slashIndex) }
            }
        }
        .frame(maxWidth: readingWidth)
        .background(Color(red: 0.105, green: 0.114, blue: 0.148), in: RoundedRectangle(cornerRadius: 16))
        .overlay(RoundedRectangle(cornerRadius: 16).strokeBorder(.white.opacity(0.16)))
        .shadow(color: .black.opacity(0.42), radius: 16, y: 6)
        .padding(.horizontal, 14).padding(.vertical, 6)
    }

    /// The arrows, Return and Escape go to what is open now: the models, the search, the commands or the artifact.
    func handleKey(_ event: NSEvent) -> Bool {
        let code = event.keyCode
        let modifiers = event.modifierFlags.intersection([.command, .option, .control, .shift])
        if window.showModelSwitcherPopover {
            if code == 53 { window.showModelSwitcherPopover = false; return true }
            return modifiers.isEmpty && window.handleModelKey?(code) == true
        }
        if isSearchFocused, handleListKey(code, modifiers) { return true }
        return modifiers.isEmpty && handleChatKey(code)
    }

    private func handleListKey(_ code: UInt16, _ modifiers: NSEvent.ModifierFlags) -> Bool {
        let ids = ChatGroup.make(from: chat, window: window).flatMap(\.rows).map(\.id)
        let index = ids.firstIndex { $0 == window.highlighted }
        switch code {
        case 125 where modifiers.isEmpty && !ids.isEmpty: window.highlighted = ids[min((index ?? -1) + 1, ids.count - 1)]
        case 126 where modifiers.isEmpty && !ids.isEmpty: window.highlighted = ids[max((index ?? 1) - 1, 0)]
        case 36 where modifiers.isEmpty, 76 where modifiers.isEmpty:
            guard let id = window.highlighted ?? ids.first else { return true }
            chat.open(id, in: window)
            scheduleCommandFocus()
        case 51 where modifiers == .command && index != nil:
            let id = ids[index ?? 0]
            window.highlighted = ids.count > 1 ? ids[(index ?? 0) + 1 < ids.count ? (index ?? 0) + 1 : (index ?? 1) - 1] : nil
            chat.delete(id)
        case 53 where modifiers.isEmpty:
            if window.query.isEmpty, window.filter == .all {
                window.isDrawerOpen = false
                scheduleCommandFocus()
            } else {
                window.query = ""
                window.filter = .all
            }
        default: return false
        }
        return true
    }

    private func handleChatKey(_ code: UInt16) -> Bool {
        let matches = slashMatches
        if !matches.isEmpty && (isCommandFocused || code == 53) {
            switch code {
            case 125: slashIndex = (slashIndex + 1) % matches.count
            case 126: slashIndex = (slashIndex + matches.count - 1) % matches.count
            case 36, 48, 76: selectSlash(matches[min(slashIndex, matches.count - 1)])
            case 53: slashDismissed = true
            default: return false
            }
            return true
        }
        if code == 53, window.isDrawerOpen {
            window.isDrawerOpen = false
            return true
        }
        if code == 53, session.studioID != nil {
            session.studioID = nil
            scheduleCommandFocus()
            return true
        }
        return false
    }

    func selectSlash(_ command: PrismSlashCommand) {
        session.commandText = command.id
        submitCommand()
        scheduleCommandFocus()
    }

    func listen(_ text: String) {
        // AudioBrief snapshots the language synchronously before starting generation.
        let audio = AudioBriefConfigStore.shared
        let previous = audio.languageMode
        audio.languageMode = .portugueseBR
        defer { audio.languageMode = previous }
        triggerAudioBrief(text: text)
    }

    func sendTakeaway(_ turn: PrismConversationTurn) {
        broadcastToTicker(turn.extractMemorySnippet() ?? String(turn.markdown.prefix(180)))
    }

    func transform(_ command: PrismSlashCommand, text: String, prompt: String? = nil) {
        session.transform(command, text: text, prompt: prompt)
    }

    func performSlash(_ command: PrismSlashCommand, argument: String) {
        let answer = session.turns.last { !$0.isRunning && $0.error == nil && !$0.markdown.isEmpty }
        session.commandText = ""
        switch command {
        case .diagrama, .tabela:
            if argument.isEmpty && answer == nil && !session.hasOriginalSourceText && !session.ingested.hasImage {
                session.commandText = command.id + " "
            } else {
                transform(command, text: argument.isEmpty ? "Use o contexto da conversa e o texto fornecido." : argument,
                          prompt: argument.isEmpty ? nil : command.id + " " + argument)
            }
        case .deep, .fast:
            let tier: MiniBoxSplashTier = command == .deep ? .deep : .fast
            let mode: PrismChatMode = command == .deep ? .deep : .fast
            let active = session.resolvedExecutionProfile(for: mode.routingTier)
            let remote = (active.backend == .splashLocal || active.backend == .openAICompatible)
                && !MiniBoxSplashTier.allCases.contains { $0.endpointURL == active.resolvedEndpointURL }
                && (active.backend == .splashLocal || active.model.localizedCaseInsensitiveContains("qwen"))
            if tier == .deep && remote {
                if argument.isEmpty { switchChatMode(mode) }
                else { session.run(tier: mode.routingTier, instruction: argument, includeVault: true, executionProfile: active) }
            } else if argument.isEmpty {
                if splash.installedTiers.contains(tier) {
                    switchChatMode(mode)
                    session.switchSplash(to: tier)
                } else {
                    session.commandText = command.id + " "
                    ToastHUD.shared.show(title: "Controle local indisponível", symbolName: "externaldrive", accent: prismAccent)
                }
            } else {
                let profile = PrismProfile(backend: .splashLocal, model: tier.defaultModelID, effort: active.effort,
                                           endpointURL: tier.endpointURL, timeoutSeconds: active.timeoutSeconds)
                session.run(tier: mode.routingTier, instruction: argument, includeVault: true, executionProfile: profile)
            }
        case .web:
            if argument.isEmpty { switchChatMode(.web) }
            else { session.run(tier: .quickSummary, instruction: argument, useWebSearch: true, includeVault: true) }
        case .ticker, .audio:
            guard let answer else {
                ToastHUD.shared.show(title: "Ainda não há uma resposta", symbolName: "text.bubble", accent: prismAccent)
                return
            }
            if command == .ticker { sendTakeaway(answer) }
            else { listen(answer.deSlopReport?.formattedMarkdown ?? answer.markdown) }
        }
    }

    func submitCommand() {
        if voiceController.state.isListening || voiceController.state == .requestingPermission {
            voiceController.stopListening(commitFinal: true)
        }
        let rawPrompt = session.commandText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !rawPrompt.isEmpty else { return }
        if PrismYouTubeTranscriptFetcher.extractVideoID(from: rawPrompt) != nil, !rawPrompt.contains(" ") {
            session.commandText = ""
            loadDroppedTextOrYouTube(rawPrompt)
            return
        }

        let parts = rawPrompt.split(maxSplits: 1, whereSeparator: \.isWhitespace)
        if let name = parts.first, let command = PrismSlashCommand.allCases.first(where: { $0.id == name.lowercased() }),
           parts.count == 1 || ![.ticker, .audio].contains(command) {
            performSlash(command, argument: parts.count > 1 ? String(parts[1]) : "")
            return
        }

        let parsed = PrismParsedCommand.parse(rawPrompt)

        if parsed.attachClipboard {
            if let clip = SelectedTextIngestor.captureClipboardText() {
                session.updateIngestedSource(clip)
            } else {
                ToastHUD.shared.show(
                    title: "Nada copiado",
                    subtitle: "Copie um texto antes de usar /clip",
                    symbolName: "doc.on.clipboard",
                    accent: MiniBoxTheme.signalAmber
                )
                return
            }
        }

        // If the user typed only `/web`, `/visual`, `/deep`, or `/fast` without a question, switch mode cleanly and keep focus.
        if parsed.prefix != .none && !parsed.attachClipboard && parsed.prompt.isEmpty {
            if let overrideMode = parsed.overrideChatMode {
                switchChatMode(overrideMode)
            }
            session.commandText = ""
            return
        }

        session.commandText = ""

        if parsed.attachClipboard && parsed.prompt.isEmpty {
            session.run(tier: .quickSummary, instruction: nil, displayPrompt: parsed.displayPrompt, includeVault: true)
            return
        }

        let prompt = parsed.prompt
        let lower = prompt.lowercased()
        let wantsVisual = lower.contains("diagram")
            || lower.contains("mermaid")
            || lower.contains("fluxo")
            || lower.contains("fluxograma")
            || lower.contains("desenha")
            || lower.contains("chart")
            || lower.contains("tabela visual")
            || lower.contains("visual")

        let effectiveMode: PrismChatMode
        if let overrideMode = parsed.overrideChatMode {
            effectiveMode = overrideMode
        } else if !session.isTickerDraft && wantsVisual && session.chatMode == .fast {
            effectiveMode = .visual
        } else {
            effectiveMode = session.chatMode
        }

        let resolvedDisplay: String? = parsed.displayPrompt
            ?? (effectiveMode == .web ? "Na web: \(prompt)" : nil)

        session.run(
            tier: effectiveMode.routingTier,
            instruction: prompt,
            displayPrompt: resolvedDisplay,
            useWebSearch: effectiveMode.usesLiveWebSearch,
            includeVault: true
        )
    }

    func copyText(_ text: String, title: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        ToastHUD.shared.show(title: title, symbolName: "doc.on.clipboard.fill", accent: MiniBoxTheme.signalGreen)
    }

}

struct PrismVoiceWaveform: View {
    let level: Double
    let isListening: Bool

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: !isListening)) { timeline in
            let t = timeline.date.timeIntervalSinceReferenceDate
            Canvas { ctx, size in
                let barCount = 7
                let barWidth: CGFloat = 2.4
                let spacing: CGFloat = 2.6
                let totalWidth = CGFloat(barCount) * barWidth + CGFloat(barCount - 1) * spacing
                let startX = (size.width - totalWidth) / 2
                let midY = size.height / 2

                for i in 0..<barCount {
                    let normIdx = Double(i) / Double(barCount - 1)
                    let envelope = sin(normIdx * .pi)
                    let wave = 0.5 + 0.5 * sin(t * 7.2 + Double(i) * 0.95)
                    let energy = max(0.18, min(1.0, level * 1.15 + 0.14))
                    let barHeight = max(3.5, CGFloat(envelope * (0.30 + 0.70 * wave) * energy) * size.height)

                    let x = startX + CGFloat(i) * (barWidth + spacing)
                    let rect = CGRect(x: x, y: midY - barHeight / 2, width: barWidth, height: barHeight)
                    let path = Path(roundedRect: rect, cornerRadius: barWidth / 2)
                    let color = Color(
                        red: 0.98,
                        green: 0.42 + 0.25 * envelope,
                        blue: 0.38 + 0.35 * (1 - envelope)
                    )
                    ctx.fill(path, with: .color(color.opacity(0.92)))
                }
            }
        }
        .frame(width: 38, height: 18)
    }
}
