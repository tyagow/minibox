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
        return !session.hasSource ? PrismChatMode.fast.promise : (session.ingested.hasImage ? "Pergunte sobre a imagem…" : "Pergunte sobre o texto…")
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
            // Drawn push buttons that grow with the text (the AppKit bordered button keeps 13 pt).
            .buttonStyle(.miniBoxSecondary)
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
        return ComposerModelPillButton(badge: badge, isChanging: changing, isReady: ready) {
            window.showModelSwitcherPopover.toggle()
        }
        .task(id: local && !session.isRunning) { if local && !session.isRunning { await splash.refresh() } }
    }

    /// A chip exists only while something other than the default is on.
    func chip(_ title: String, _ help: String, color: Color = .white, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title).lineLimit(1).truncationMode(.middle).font(metrics.font(.caption).weight(.semibold)).foregroundStyle(color)
                .padding(.horizontal, metrics.space(8)).frame(minHeight: metrics.controlHeight(26))
                .background(color.opacity(0.14), in: Capsule()).contentShape(Capsule())
        }.buttonStyle(.plain).help(help)
    }

    func roundButton(_ symbol: String, _ help: String, shortcut: String? = nil, foreground: Color, fill: Color, border: Color = .clear, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(metrics.iconFont(12, weight: .bold)).foregroundStyle(foreground)
                .frame(width: metrics.controlHeight(28), height: metrics.controlHeight(28))
                .background(fill, in: Circle())
                .overlay(Circle().strokeBorder(border, lineWidth: 1))
                .miniBoxFocusRing(cornerRadius: metrics.controlHeight(28) / 2)
                .contentShape(Circle())
        }
        // The colors passed in are the final look, disabled included: the plain style would dim them again by half.
        .buttonStyle(ChatPressStyle()).miniBoxIconLabel(name: help, shortcut: shortcut)
    }

    /// A clean gap between groups: no vertical rule, just space.
    private func composerGap(_ width: CGFloat = 8) -> some View {
        Color.clear.frame(width: metrics.space(width), height: 1).accessibilityHidden(true)
    }

    @ViewBuilder
    private func composerTrailingControls(listening: Bool, hasText: Bool) -> some View {
        HStack(spacing: metrics.space(6)) {
            if listening {
                PrismVoiceWaveform(level: voiceController.audioLevel, isListening: true)
                chip(voiceController.language.shortLabel, "Trocar o idioma do ditado") { voiceController.toggleLanguage() }
            }
            if session.isRunning {
                roundButton("stop.fill", "Parar", foreground: ChatStyle.ink, fill: MiniBoxTheme.Obsidian.ink) { session.cancel() }
            } else {
                ComposerMicButton(isListening: listening, action: toggleVoiceDictation)
                roundButton(
                    "arrow.up",
                    "Enviar", shortcut: "Enter",
                    foreground: hasText || isGlassShell ? ChatStyle.ink : MiniBoxTheme.Obsidian.faint,
                    fill: hasText ? session.chatMode.color : isGlassShell ? MiniBoxTheme.GlassShell.sendIdle : ChatStyle.raised,
                    border: hasText ? .clear : ChatStyle.hairline,
                    action: submitCommand
                )
                .disabled(!hasText)
            }
        }
        .fixedSize()
    }

    /// Workspace, memory and instructions belong beside the conversation list.
    var conversationTools: some View {
        ChatGhostActionBar(groups: [composerActionGroups[1]], hovered: $window.hoveredTool, iconSize: 32)
            .padding(metrics.space(4)).background(MiniBoxTheme.GlassShell.card, in: Capsule())
            .overlay(Capsule().strokeBorder(MiniBoxTheme.GlassShell.cardRim, lineWidth: 0.75))
            .popover(isPresented: .init(get: { panel != nil && panel != .shortcuts }, set: { if !$0 { panel = nil } })) {
                if let panel { panelContent(panel) }
            }
    }

    private var commandField: some View {
        TextField(commandPlaceholder, text: commandTextBinding, axis: .vertical)
            .textFieldStyle(.plain)
            .font(isGlassShell ? metrics.font(MiniBoxTheme.GlassShell.body) : metrics.font(.body))
            .foregroundStyle(MiniBoxTheme.Obsidian.ink)
            .lineLimit(1...6)
            // The ideal width stays fixed, so a long draft grows the field down instead of flipping the whole
            // composer into its two-row layout in the middle of a word. No minimum: in a narrow column at 1.44× the
            // composer's last layout gives the field its own line, and a minimum wider than that line pushed the whole
            // Chat past the window's right edge (W16K).
            .frame(minWidth: 0, idealWidth: metrics.space(180), maxWidth: .infinity, alignment: .leading)
            .focused($isCommandFocused)
            .onSubmit { submitCommand() }
    }

    /// The field and the send button side by side, or the button on its own line under the field when both do not fit.
    private func fieldAndSend(listening: Bool, hasText: Bool) -> some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: metrics.space(8)) {
                commandField
                composerTrailingControls(listening: listening, hasText: hasText)
            }
            VStack(alignment: .trailing, spacing: metrics.space(6)) {
                commandField
                composerTrailingControls(listening: listening, hasText: hasText)
            }
        }
    }

    var commandBar: some View {
        let listening = voiceController.state.isListening
        let hasText = !session.commandText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let shape = RoundedRectangle(cornerRadius: isGlassShell ? metrics.controlHeight(MiniBoxTheme.GlassShell.composerRadius)
                                                                : metrics.corner(MiniBoxTheme.Radius.panel), style: .continuous)
        let groups = composerActionGroups

        let context = MiniBoxContextVault.shared.injection
        let showsContext = MiniBoxContextBar.showsRow(showsPicker: false, hasEntries: !context.entries.isEmpty, hasText: !context.text.isEmpty)

        // Spacing 0: a row above the capsule brings its own gap, so an empty context bar leaves no dead band above it.
        return VStack(alignment: .leading, spacing: 0) {
            MiniBoxContextBar(draft: commandTextBinding, showsPicker: false)
                .padding(.bottom, showsContext ? metrics.space(8) : 0)
            if let voiceError = voiceController.state.errorMessage {
                HStack {
                    Text(voiceError).foregroundStyle(MiniBoxTheme.signalAmber).lineLimit(2)
                    Spacer(minLength: 4)
                    Button("Fechar") { voiceController.clearError() }.buttonStyle(.plain)
                }.font(metrics.font(.caption)).padding(.bottom, metrics.space(8))
            }

            VStack(alignment: .leading, spacing: metrics.space(isGlassShell ? 4 : 10)) {
                if isGlassShell {
                    let actions = showsInlineList ? [groups[2]] : [groups[1], groups[2]]
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: metrics.space(10)) {
                            ChatGhostActionBar(groups: actions, hovered: $window.hoveredTool, iconSize: 30)
                            commandField
                            ChatGhostActionBar(groups: [groups[0]], hovered: $window.hoveredTool, iconSize: 30)
                            modelPill
                            composerTrailingControls(listening: listening, hasText: hasText)
                        }
                        VStack(alignment: .leading, spacing: metrics.space(8)) {
                            fieldAndSend(listening: listening, hasText: hasText)
                            // Every tool stays a visible icon: the groups wrap to a new line instead of scrolling out of sight.
                            FlowWrapRow(spacing: metrics.space(8), alignment: .leading) {
                                ForEach(Array((actions + [groups[0]]).enumerated()), id: \.offset) { _, group in
                                    ChatGhostActionBar(groups: [group], hovered: $window.hoveredTool, iconSize: 28)
                                }
                                modelPill
                            }
                        }
                    }
                    .popover(isPresented: .init(get: { panel == .shortcuts || (!showsInlineList && panel != nil) },
                                                set: { if !$0 { panel = nil } }), arrowEdge: .top) {
                        if let panel { panelContent(panel) }
                    }
                } else {
                    commandField
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: metrics.space(4)) {
                            modelPill
                            composerGap(8)
                            ChatGhostActionBar(groups: groups, hovered: $window.hoveredTool, iconSize: 28, dividerHeight: 0, dividerPadding: 5)
                            Spacer(minLength: metrics.space(4))
                            composerTrailingControls(listening: listening, hasText: hasText)
                        }
                        HStack(spacing: metrics.space(3)) {
                            modelPill
                            composerGap(5)
                            ChatGhostActionBar(groups: groups, hovered: $window.hoveredTool, iconSize: 24, dividerHeight: 0, dividerPadding: 4)
                            Spacer(minLength: metrics.space(2))
                            composerTrailingControls(listening: listening, hasText: hasText)
                        }
                        VStack(alignment: .leading, spacing: metrics.space(6)) {
                            // Every tool stays a visible icon: in a narrow column the groups wrap to a new line, never
                            // one rigid row wider than the window (W16K).
                            FlowWrapRow(spacing: metrics.space(6), alignment: .leading) {
                                ForEach(Array(groups.enumerated()), id: \.offset) { _, group in
                                    ChatGhostActionBar(groups: [group], hovered: $window.hoveredTool, iconSize: 24)
                                }
                            }
                            // The model's name on its own line when it cannot sit beside the send button whole.
                            ViewThatFits(in: .horizontal) {
                                HStack(spacing: metrics.space(6)) {
                                    modelPill
                                    Spacer(minLength: metrics.space(4))
                                    composerTrailingControls(listening: listening, hasText: hasText)
                                }
                                VStack(alignment: .trailing, spacing: metrics.space(6)) {
                                    modelPill.frame(maxWidth: .infinity, alignment: .leading)
                                    composerTrailingControls(listening: listening, hasText: hasText)
                                }
                            }
                        }
                    }
                    .popover(isPresented: .init(get: { panel != nil }, set: { if !$0 { panel = nil } }), arrowEdge: .top) {
                        if let panel { panelContent(panel) }
                    }
                }
            }
            .padding(.horizontal, metrics.space(isGlassShell ? 16 : 12))
            .padding(.vertical, metrics.space(isGlassShell ? 8 : 12))
            .background(ChatStyle.elevated, in: shape)
            .overlay {
                if listening {
                    shape.strokeBorder(MiniBoxTheme.vermilion.opacity(0.62), lineWidth: 1)
                } else if isCommandFocused {
                    shape.strokeBorder(
                        session.chatMode == .fast ? Color.white.opacity(0.16) : session.chatMode.color.opacity(0.42),
                        lineWidth: 1
                    )
                } else if isGlassShell {
                    // Mock A: a light rim on the top edge of the glass capsule, fading toward the bottom.
                    shape.strokeBorder(MiniBoxTheme.GlassShell.composerRim, lineWidth: 0.75)
                } else {
                    shape.strokeBorder(
                        LinearGradient(
                            colors: [ChatStyle.specularTop, ChatStyle.specularBottom],
                            startPoint: .top,
                            endPoint: .bottom
                        ),
                        lineWidth: 1
                    )
                }
            }
            .animation(reduceMotion ? nil : MiniBoxTheme.Motion.fade, value: session.chatMode)
            .animation(reduceMotion ? nil : MiniBoxTheme.Motion.hover, value: isCommandFocused)
        }
        .padding(.horizontal, metrics.space(ChatStyle.Thread.pageMargin))
        .padding(.top, metrics.space(ChatStyle.Thread.pageGap))
        .padding(.bottom, metrics.space(16))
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
            .padding(metrics.space(12))
            Rectangle().fill(MiniBoxTheme.Obsidian.line).frame(height: 1)
            ScrollViewReader { reader in
                ScrollView {
                    VStack(spacing: metrics.space(2)) {
                        ForEach(matches.indices, id: \.self) { index in
                            let command = matches[index]
                            let selected = index == slashIndex
                            Button { selectSlash(command) } label: {
                                HStack(spacing: metrics.space(10)) {
                                    Image(systemName: command.info.icon).frame(width: metrics.space(20))
                                        .foregroundStyle(selected ? MiniBoxTheme.Obsidian.ink : MiniBoxTheme.Obsidian.muted)
                                    Text(command.id).font(metrics.font(12, weight: .semibold, design: .monospaced))
                                        .frame(width: metrics.text * 74, alignment: .leading)
                                    Text(command.info.detail).font(metrics.font(12)).foregroundStyle(MiniBoxTheme.Obsidian.muted)
                                        .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                                    Spacer(minLength: 0)
                                    if selected { Image(systemName: "return").imageScale(.small) }
                                }
                                .padding(.horizontal, metrics.space(12)).padding(.vertical, metrics.space(8))
                                .background(selected ? prismAccent.opacity(ChatStyle.Sidebar.selectedOpacity) : .clear,
                                            in: RoundedRectangle(cornerRadius: metrics.corner(MiniBoxTheme.Radius.control), style: .continuous))
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain).id(index)
                            .onHover { if $0 { slashIndex = index } }
                        }
                    }.padding(metrics.space(4))
                }
                .frame(maxHeight: CGFloat(matches.count) * (metrics.space(18) + metrics.text * 15 + 2) + 12)
                .onChange(of: slashIndex) { reader.scrollTo(slashIndex) }
            }
        }
        .frame(maxWidth: readingWidth)
        .background {
            MiniBoxGlassBackdrop(.popover, blurs: false)
                .clipShape(RoundedRectangle(cornerRadius: metrics.corner(MiniBoxTheme.Radius.panel), style: .continuous))
        }
        .overlay(RoundedRectangle(cornerRadius: metrics.corner(MiniBoxTheme.Radius.panel), style: .continuous)
            .strokeBorder(MiniBoxTheme.GlassShell.cardRim, lineWidth: 0.75))
        .shadow(color: .black.opacity(0.42), radius: 16, y: 6)
        .padding(.horizontal, metrics.space(16)).padding(.vertical, metrics.space(8))
    }

    /// The arrows, Return and Escape go to what is open now: the models, the search, the commands or the artifact.
    func handleKey(_ event: NSEvent) -> Bool {
        let code = event.keyCode
        let modifiers = event.modifierFlags.intersection([.command, .option, .control, .shift])
        // The large viewer of a visual uses Esc first (W16J, the Radar's order of W16I).
        if modifiers.isEmpty, ChatEscapeOrder.closeViewer(keyCode: code) {
            scheduleCommandFocus()
            return true
        }
        if window.showModelSwitcherPopover {
            if code == 53 { window.showModelSwitcherPopover = false; return true }
            return modifiers.isEmpty && window.handleModelKey?(code) == true
        }
        if window.isSearchOpen { return handleSearchKey(code, modifiers) }
        if isSearchFocused, handleListKey(code, modifiers) { return true }
        return modifiers.isEmpty && handleChatKey(code)
    }

    /// While the search is open the arrows choose a result, Return opens it and Escape closes the panel.
    private func handleSearchKey(_ code: UInt16, _ modifiers: NSEvent.ModifierFlags) -> Bool {
        guard modifiers.isEmpty else { return false }
        let search = window.search
        switch code {
        case 125: search.move(1)
        case 126: search.move(-1)
        case 36, 76: if let target = search.selected { openSearchResult(target) }
        case 53: closeSearch()
        default: return false
        }
        return true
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

struct ComposerMicButton: View {
    @Environment(\.miniboxScale) private var metrics
    let isListening: Bool
    let action: () -> Void
    @State private var isHovering = false

    var body: some View {
        let help = isListening ? "Parar o ditado" : "Ditar"
        let primaryToken = MiniBoxTheme.actionToken(for: .primary)
        Button(action: action) {
            Image(systemName: isListening ? "stop.fill" : "mic.fill")
                .font(metrics.iconFont(12, weight: .semibold))
                .foregroundStyle(isListening ? primaryToken.foregroundColor : isHovering ? MiniBoxTheme.Obsidian.ink : MiniBoxTheme.Obsidian.faint)
                .frame(width: metrics.controlHeight(28), height: metrics.controlHeight(28))
                .background(isListening ? primaryToken.backgroundColor : isHovering ? ChatStyle.hover : .clear, in: Circle())
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .miniBoxIconLabel(name: help, shortcut: "⌥⇧V")
        .onHover { isHovering = $0 }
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
