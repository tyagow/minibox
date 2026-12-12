import AppKit
import MiniBoxCore
import SwiftUI
import UniformTypeIdentifiers

/// One conversation and the list beside it. The main window and the floating window use this same view.
/// The tools live in the dock above the field.
struct ChatView: View {
    enum Panel: String, Identifiable {
        case shortcuts, instructions, memory, context, folder
        var id: String { rawValue }
    }

    @Environment(\.miniboxScale) var metrics
    @Environment(\.accessibilityReduceMotion) var reduceMotion
    let chat: ChatCoordinator
    @Bindable var window: ChatWindowState
    /// Takes the conversation to the other window. Nil when there is no other window.
    var onMove: (() -> Void)?
    var onShowArtifact: (CGFloat) -> Void = { _ in }
    var onPin: (Bool) -> Void = { _ in }
    var onHide: () -> Void = {}

    @AppStorage(PrismReadingMode.defaultsKey) var readingModeRaw: String = PrismReadingMode.relief.rawValue
    @State var isDropTargeted = false
    @FocusState var isSearchFocused: Bool
    @FocusState var isCommandFocused: Bool
    @State var panel: Panel?
    @State var slashIndex = 0
    @State var slashDismissed = false
    @State var hoveredTurnID: UUID?
    @State var voiceController = MiniBoxVoiceDictationController()
    @State var voiceBaseCommandText: String = ""
    @State private var width: CGFloat = 900
    let splash = MiniBoxSplashTierState.shared

    var isMain: Bool { window.place == .main }
    var readingMode: PrismReadingMode { PrismReadingMode(rawValue: readingModeRaw) ?? .relief }
    var session: PrismCardSession { window.session }
    var sessionStore: PrismSessionStore { PrismSessionStore.shared }
    var isEmptyQuickChat: Bool { session.turns.isEmpty && !session.hasSource }
    /// Long lines are hard to follow, so the text column stops growing.
    var readingWidth: CGFloat { 690 * metrics.text }

    var listWidth: CGFloat { (150 + 96 * metrics.text).rounded() }
    private var needsArtifactSpace: Bool { session.studioID != nil }
    private var fitsList: Bool { width - listWidth >= (needsArtifactSpace ? 760 : 300 + 120 * metrics.text) }
    private var showsInlineList: Bool { window.showsList && fitsList }

    // MARK: - Header of the floating window

    private var header: some View {
        HStack(spacing: metrics.space(6)) {
            ChatIconButton("sidebar.left", "Conversas (⌃⌘S)", isOn: showsInlineList || window.isDrawerOpen, action: toggleList)
            title
            Spacer(minLength: metrics.space(8))
            if let onMove { ChatIconButton("arrow.up.forward.app", "Levar para a janela principal", action: onMove) }
            ChatIconButton(window.isPinned ? "pin.fill" : "pin", "Manter acima", color: MiniBoxTheme.signalAmber, isOn: window.isPinned) {
                window.isPinned.toggle()
                onPin(window.isPinned)
            }
            ChatIconButton("theatermasks", "Conversa anônima (⌘⇧N)", color: PrismChatMode.web.color, isOn: chat.anonymous != nil, action: openAnonymous)
            ChatIconButton("plus", "Nova conversa (⌘N)", title: "Nova", action: newChat)
            menu
        }
        .buttonStyle(.plain)
        .padding(.leading, 84).padding(.trailing, metrics.space(10))
        .frame(height: max(44, ceil(metrics.controlHeight(38))))
        .miniBoxWindowDragHandle(zoomOnDoubleClick: true)
        .zIndex(2)
    }

    @ViewBuilder private var title: some View {
        let text = Text(session.displayTitle).font(metrics.font(.callout).weight(.semibold))
        if session.hasSource { sourceButton { text } } else {
            text.foregroundStyle(.white.opacity(0.84)).lineLimit(1)
        }
    }

    func sourceButton(@ViewBuilder _ label: () -> some View) -> some View {
        Button { session.showSourcePreview.toggle() } label: {
            HStack(spacing: metrics.space(5)) {
                label().lineLimit(1)
                Image(systemName: session.showSourcePreview ? "chevron.up" : "chevron.down").imageScale(.small)
            }.foregroundStyle(.white.opacity(0.84)).contentShape(Rectangle())
        }.buttonStyle(.plain).help("Ver o original: " + sourceLabel)
    }

    private var menu: some View {
        Menu {
            Toggle("Fundo transparente", isOn: $window.isTranslucent)
            let scale = MiniBoxDisplayScale.shared
            Button("Texto maior (⌘+)") { scale.set(readingScale: scale.metrics.text + 0.1) }
            Button("Texto menor (⌘−)") { scale.set(readingScale: scale.metrics.text - 0.1) }
            Button("Atalhos…") { panel = .shortcuts }
            Button("Esconder (⌥⌘E)", action: onHide)
        } label: {
            Image(systemName: "ellipsis").font(.system(size: metrics.icon(13), weight: .semibold))
                .frame(width: metrics.controlHeight(28), height: metrics.controlHeight(28)).contentShape(Rectangle())
        }
        .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().help("Janela").accessibilityLabel("Janela")
        .popover(isPresented: .init(get: { panel == .shortcuts }, set: { if !$0 { panel = nil } }), arrowEdge: .bottom) {
            panelContent(.shortcuts)
        }
    }

    // MARK: - Dock

    var dockGroups: [[MiniBoxDockItem]] {
        let suggested = session.chatMode == .fast ? PrismChatMode.suggestion(for: session.commandText) : nil
        let modes = PrismChatMode.allCases.map { mode in
            MiniBoxDockItem(id: "mode." + mode.rawValue, symbol: mode.symbolName, title: mode.title, hint: mode.shortcutHint,
                          color: mode.color, isOn: session.chatMode == mode, isExclusive: true, isSuggested: suggested == mode) {
                if mode != .visual || !drawNow() { switchChatMode(mode) }
            }
        }
        let folder = session.workspaceDisplayName
        let canEdit = session.isFullPowerWorkspaceActive
        let notes = session.memory.isEmpty ? "" : "\(session.memory.noteCount)"
        let knowledge = [
            MiniBoxDockItem(id: "folder", symbol: folder == nil ? "folder" : "folder.fill", title: folder ?? "Pasta",
                          hint: folder == nil ? "⌘O" : canEdit ? "pode editar" : "só leitura",
                          color: canEdit ? MiniBoxTheme.signalAmber : PrismChatMode.web.color, isOn: folder != nil) { panel = .folder },
            MiniBoxDockItem(id: "skills", symbol: "square.stack.3d.up", title: "Skills e contexto", hint: "@",
                          color: PrismChatMode.visual.color, isOn: !MiniBoxContextVault.shared.injection.entries.isEmpty) { panel = .context },
            MiniBoxDockItem(id: "memory", symbol: "bookmark", title: "Memória", hint: notes,
                          color: PrismChatMode.deep.color, isOn: !session.memory.isEmpty) { panel = .memory },
            MiniBoxDockItem(id: "instructions", symbol: "text.badge.star", title: session.systemContext?.shortLabel ?? "Instruções",
                          color: PrismChatMode.fast.color, isOn: session.systemContext != nil) { panel = .instructions }
        ]
        var sources = [
            MiniBoxDockItem(id: "clipboard", symbol: "doc.on.clipboard", title: "Usar o texto copiado", action: useClipboard),
            MiniBoxDockItem(id: "file", symbol: "paperclip", title: "Abrir arquivo", action: openDocumentFromCard)
        ]
        // A capture is saved in the gallery.
        if MiniBoxHandoff.shared.canCaptureScreen, !session.isEphemeral {
            sources.append(.init(id: "capture", symbol: "camera.viewfinder", title: "Capturar a tela") {
                MiniBoxHandoff.shared.requestScreenCapture()
            })
        }
        // Memory is kept on disk, so an anonymous conversation has none.
        return [modes, session.isEphemeral ? knowledge.filter { $0.id != "memory" } : knowledge, sources]
    }

    var dock: some View {
        ViewThatFits(in: .horizontal) {
            MiniBoxToolDock(groups: dockGroups, hovered: $window.hoveredTool)
            MiniBoxToolDock(groups: dockGroups, hovered: $window.hoveredTool, size: 30, showsActiveTitle: false)
            MiniBoxToolDock(groups: dockGroups, hovered: $window.hoveredTool, size: 24, showsActiveTitle: false)
        }
        .popover(isPresented: .init(get: { panel != nil && panel != .shortcuts }, set: { if !$0 { panel = nil } }), arrowEdge: .top) {
            if let panel { panelContent(panel) }
        }
    }

    @ViewBuilder func panelContent(_ panel: Panel) -> some View {
        switch panel {
        case .shortcuts: PrismShortcutsHelperPopover()
        case .memory: PrismItemMemoryPopover(session: session)
        case .context: MiniBoxContextPanel(inPopover: true)
        case .instructions:
            PrismSystemContextPopover(
                activeContext: session.systemContext,
                recentContexts: sessionStore.recentSystemContexts,
                onSelect: { context in
                    session.applySystemContext(context)
                    self.panel = nil
                },
                onRemoveRecent: { sessionStore.removeRecentSystemContext(id: $0) },
                onOpenFilePicker: {
                    let target = session
                    self.panel = nil
                    presentSystemFilePicker(for: target)
                }
            )
        case .folder:
            PrismWorkspacePopover(
                session: session,
                onInsertFileMention: { path in
                    session.insertFileMention(path)
                    self.panel = nil
                    scheduleCommandFocus()
                },
                onNewQuickChatInWorkspace: { path in
                    self.panel = nil
                    chat.newChat(in: window, workspace: path)
                }
            )
        }
    }

    func useClipboard() {
        guard let clip = SelectedTextIngestor.captureClipboardText() else {
            ToastHUD.shared.show(title: "Nada copiado", subtitle: "Copie um texto ou um link do YouTube antes",
                                 symbolName: "doc.on.clipboard", accent: MiniBoxTheme.signalAmber)
            return
        }
        if PrismYouTubeTranscriptFetcher.extractVideoID(from: clip.text) != nil {
            loadDroppedTextOrYouTube(clip.text)
        } else {
            load(clip, into: session)
        }
    }

    /// New content opens its own conversation. An anonymous one keeps it inside, so nothing is saved.
    func open(_ ingested: IngestedText, from origin: PrismCardSession) {
        if origin.isEphemeral { load(ingested, into: origin) } else { chat.show(chat.conversation(about: ingested), in: window) }
    }

    func load(_ ingested: IngestedText, into target: PrismCardSession) {
        target.updateIngestedSource(ingested)
        target.showSourcePreview = true
        scheduleCommandFocus()
    }

    // MARK: - Layout

    // MARK: - Layout

    var body: some View {
        GeometryReader { proxy in
            ZStack {
                content
                    .disabled(window.showModelSwitcherPopover)
                    .allowsHitTesting(!window.showModelSwitcherPopover)
                    .accessibilityHidden(window.showModelSwitcherPopover)
                if window.showModelSwitcherPopover { modelSwitcher(in: proxy.size) }
            }
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        .animation(.easeOut(duration: 0.16), value: window.showModelSwitcherPopover)
        .environment(\.prismAsk) { question in
            session.run(tier: .quickSummary, instruction: question, includeVault: true,
                        executionProfile: session.resolvedExecutionProfile(for: session.chatMode.routingTier))
        }
        .background { keys }
        .background { ChatKeyMonitor(onWindow: { window.host = $0 }, onKey: handleKey) }
        .preferredColorScheme(.dark)
    }

    private func modelSwitcher(in size: CGSize) -> some View {
        ZStack {
            Button { window.showModelSwitcherPopover = false } label: { Color.black.opacity(0.42).contentShape(Rectangle()) }
                .buttonStyle(.plain).focusable(false).accessibilityHidden(true).ignoresSafeArea()
                .transition(.opacity)
            PrismModelCommandOverlay(window: window)
                .frame(width: max(0, min(metrics.space(540), size.width - 32)), height: max(0, min(metrics.space(560), size.height - 40)))
                .transition(reduceMotion ? .opacity : .opacity.combined(with: .scale(scale: 0.97)))
        }
    }

    /// Buttons that exist only for their keyboard shortcut.
    private var keys: some View {
        ZStack {
            Group {
                Button("") { window.showModelSwitcherPopover.toggle() }.keyboardShortcut("m", modifiers: .command)
                Button("", action: newChat).keyboardShortcut("n", modifiers: .command)
                Button("", action: openAnonymous).keyboardShortcut("n", modifiers: [.command, .shift])
                Button("", action: focusSearch).keyboardShortcut("f", modifiers: .command)
                Button("", action: toggleList).keyboardShortcut("s", modifiers: [.command, .control])
                Button("") { panel = panel == .folder ? nil : .folder }.keyboardShortcut("o", modifiers: .command)
            }
            Group {
                Button("") { switchChatMode(.fast) }.keyboardShortcut("1", modifiers: .command)
                Button("") { switchChatMode(.web) }.keyboardShortcut("2", modifiers: .command)
                Button("") { if !drawNow() { switchChatMode(.visual) } }.keyboardShortcut("3", modifiers: .command)
                Button("") { switchChatMode(.deep) }.keyboardShortcut("4", modifiers: .command)
                Button("") { step(-1) }.keyboardShortcut(.upArrow, modifiers: [.command, .option])
                Button("") { step(1) }.keyboardShortcut(.downArrow, modifiers: [.command, .option])
                if chat.removed != nil, !session.hasDraft {
                    Button("", action: chat.undoDelete).keyboardShortcut("z", modifiers: .command)
                }
            }
        }
        .frame(width: 0, height: 0).opacity(0.001).accessibilityHidden(true)
        .disabled(window.showModelSwitcherPopover)
    }

    // Small parts, because Swift 6.1 (the release compiler) gives up on one long expression.
    private var content: some View {
        contentWithEvents
            .overlay {
                if isDropTargeted {
                    ZStack {
                        Color.black.opacity(0.8)
                        Text("Solte o arquivo, o texto ou o link do YouTube").font(metrics.font(.headline)).foregroundStyle(.white)
                    }
                    .ignoresSafeArea()
                    .allowsHitTesting(false)
                }
            }
            .ignoresSafeArea(.container, edges: isMain ? [] : .top)
            .onDrop(of: [.fileURL, .url, .plainText], isTargeted: $isDropTargeted) { providers in
                !window.showModelSwitcherPopover && handleDroppedProviders(providers)
            }
    }

    private var layout: some View {
        VStack(spacing: 0) {
            if !isMain {
                header
                Rectangle().fill(.white.opacity(0.10)).frame(height: 1)
            }
            splashBanner
            HStack(spacing: 0) {
                if showsInlineList {
                    list.transition(.move(edge: .leading).combined(with: .opacity))
                } else if isMain {
                    ChatRail(chat: chat, window: window, onToggleList: toggleList, onMove: onMove, onNew: newChat, onAnonymous: openAnonymous)
                }
                if showsInlineList || isMain { Rectangle().fill(.white.opacity(0.08)).frame(width: 1) }
                workspace
            }
            .overlay(alignment: .leading) { drawer }
            .animation(reduceMotion ? nil : .spring(response: 0.3, dampingFraction: 0.86), value: showsInlineList)
            .animation(reduceMotion ? nil : .spring(response: 0.3, dampingFraction: 0.86), value: window.isDrawerOpen)
        }
        .background { background.ignoresSafeArea() }
        .task(id: session.workspacePath) {
            let projects = PrismWorkspaceStore.shared.savedProjects.map(\.path)
            MiniBoxContextVault.shared.refresh(workspaces: projects + [session.workspacePath].compactMap { $0 })
        }
    }

    private var background: some View {
        let isGlass = !isMain && window.isTranslucent
        return ZStack {
            if isGlass { VisualEffectBlur(material: .hudWindow, blendingMode: .behindWindow) }
            ChatStyle.canvas.opacity(isGlass ? 0.86 : 1)
            if session.isEphemeral { PrismChatMode.web.color.opacity(0.035) }
        }
    }

    private var list: some View {
        ChatList(chat: chat, window: window, isSearchFocused: $isSearchFocused, showsTools: isMain,
                 onToggleList: toggleList, onMove: onMove, onNew: newChat, onAnonymous: openAnonymous)
            .frame(width: listWidth)
    }

    @ViewBuilder private var drawer: some View {
        if window.isDrawerOpen, !showsInlineList {
            ZStack(alignment: .leading) {
                Button { window.isDrawerOpen = false } label: { Color.black.opacity(0.45).contentShape(Rectangle()) }
                    .buttonStyle(.plain).focusable(false).accessibilityLabel("Fechar a lista")
                list.background(ChatStyle.panel).shadow(color: .black.opacity(0.5), radius: 18, x: 6)
            }
            .transition(.move(edge: .leading).combined(with: .opacity))
        }
    }

    private var workspace: some View {
        GeometryReader { proxy in
            let width = proxy.size.width
            let items = session.studioID == nil ? [] : PrismChatArtifact.extract(session.turns)
            let index = items.firstIndex { $0.id == session.studioID }
            let split = index != nil && width >= 760
            let pane = split ? min(width - 380, max(360, width * (window.isArtifactWide ? 0.62 : 0.44))) : width
            HStack(spacing: 0) {
                if index == nil || split {
                    conversation.frame(width: split ? width - pane : width).clipped()
                }
                if let index {
                    ChatArtifactPane(session: session, artifacts: items, index: index,
                                     isWide: split ? $window.isArtifactWide : nil) { id in
                        session.studioID = id
                        if id == nil { scheduleCommandFocus() }
                    }
                    .frame(width: pane)
                    .overlay(alignment: .leading) { if split { Rectangle().fill(.white.opacity(0.1)).frame(width: 1) } }
                    .transition(.opacity)
                }
            }
            .animation(reduceMotion ? nil : .spring(response: 0.32, dampingFraction: 0.88), value: session.studioID)
            .animation(reduceMotion ? nil : .spring(response: 0.32, dampingFraction: 0.88), value: window.isArtifactWide)
            .onChange(of: session.studioID) { old, new in
                if old == nil, new != nil, width < 960 { onShowArtifact(960 - width) }
            }
        }
    }

    private var conversation: some View {
        VStack(spacing: 0) {
            if isMain, session.hasSource { mainSourceLine }
            if session.showSourcePreview, session.hasSource {
                sourceDrawer
                Divider()
            }
            contentArea
                .miniBoxPinch()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .overlay(alignment: .bottom) { if !slashMatches.isEmpty { slashMenu } }
            if chat.isInUse(by: window) {
                VStack(spacing: 0) {
                    if session.isEphemeral { ephemeralNote }
                    commandBar
                }
                .frame(maxWidth: readingWidth + 28)
            } else { elsewhereBar }
            // An empty conversation is only the field, in the middle of the window.
            if isEmptyQuickChat { Color.clear.frame(maxWidth: .infinity, maxHeight: .infinity) }
        }
    }

    private var mainSourceLine: some View {
        sourceButton {
            Label(sourceLabel, systemImage: session.ingested.hasImage ? "photo" : "doc.text").font(metrics.font(.callout))
        }
        .padding(.horizontal, metrics.space(12)).frame(height: metrics.controlHeight(30))
        .background(.white.opacity(0.06), in: Capsule())
        .padding(.vertical, metrics.space(8))
    }

    private var elsewhereBar: some View {
        HStack(spacing: metrics.space(10)) {
            Image(systemName: "macwindow.on.rectangle").foregroundStyle(prismAccent)
            Text(isMain ? "Aberta na janela flutuante" : "Aberta na janela principal").foregroundStyle(.white.opacity(0.86))
            Button("Trazer para cá", action: bringHere)
                .buttonStyle(ChatPrimaryButton()).keyboardShortcut(.defaultAction)
        }
        .font(metrics.font(.body).weight(.medium))
        .padding(.horizontal, metrics.space(16)).padding(.vertical, metrics.space(10))
        .background(ChatStyle.control, in: RoundedRectangle(cornerRadius: metrics.corner(14)))
        .overlay(RoundedRectangle(cornerRadius: metrics.corner(14)).strokeBorder(prismAccent.opacity(0.35)))
        .padding(metrics.space(16))
    }

    private var ephemeralNote: some View {
        let profile = session.resolvedExecutionProfile(for: session.chatMode.routingTier)
        return HStack(spacing: metrics.space(8)) {
            Image(systemName: "theatermasks.fill").foregroundStyle(PrismChatMode.web.color)
            Text(MiniBoxPrivateEndpoint.isPrivate(profile)
                 ? "Some ao fechar a janela. Nada sai da sua rede."
                 : "Some ao fechar a janela. O texto vai para \(profile.badgeLabel).")
                .foregroundStyle(.white.opacity(0.78)).lineLimit(2)
            Spacer(minLength: 4)
            if !session.turns.isEmpty {
                Button(action: chat.endAnonymous) { Label("Encerrar e apagar", systemImage: "trash") }
                    .buttonStyle(ChatActionButton(role: .destructive))
            }
        }
        .font(metrics.font(.callout)).padding(.horizontal, metrics.space(18)).padding(.bottom, metrics.space(6))
    }

    private var contentWithEvents: some View {
        layout
            .onAppear {
                window.sendDictation = {
                    guard voiceController.state.isListening else { return false }
                    submitCommand()
                    return true
                }
                bindVoiceTranscriptHandler()
                // The request came before this view was on screen.
                if window.voiceStartTrigger > 0, !isMain { startVoiceDictation() }
                if isEmptyQuickChat { scheduleCommandFocus() }
            }
            .onDisappear {
                window.sendDictation = nil
                if voiceController.state.isListening || voiceController.state == .requestingPermission {
                    voiceController.stopListening(commitFinal: false)
                }
            }
            .onChange(of: session.commandText) { slashIndex = 0; slashDismissed = false }
            .onChange(of: window.commandFocusTrigger) { scheduleCommandFocus() }
            .onChange(of: window.voiceStartTrigger) { startVoiceDictation() }
            .onChange(of: session.sessionID) {
                window.showModelSwitcherPopover = false
                slashDismissed = false
                slashIndex = 0
                if isEmptyQuickChat { scheduleCommandFocus() }
            }
            .onChange(of: window.query) { window.highlighted = nil }
            .onChange(of: window.showModelSwitcherPopover) { _, open in if !open { scheduleCommandFocus() } }
    }

    // MARK: - Actions

    func newChat() { chat.newChat(in: window) }
    func openAnonymous() { chat.openAnonymous(in: window) }

    private func bringHere() {
        // The floating window has nothing more to show, so it leaves.
        if isMain, let onMove = chat.moveToMain { onMove() } else { chat.take(window) }
    }

    private func toggleList() {
        if fitsList { window.showsList.toggle() } else { window.isDrawerOpen.toggle() }
    }

    private func focusSearch() {
        if fitsList { window.showsList = true } else { window.isDrawerOpen = true }
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(40))
            isSearchFocused = true
        }
    }

    /// The next or the previous conversation of the list.
    private func step(_ offset: Int) {
        let ids = ChatGroup.make(from: chat, window: window).flatMap(\.rows).map(\.id)
        guard !ids.isEmpty else { return }
        let index = ids.firstIndex(of: session.sessionID).map { $0 + offset } ?? 0
        chat.open(ids[min(max(index, 0), ids.count - 1)], in: window)
    }

    func scheduleCommandFocus() {
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(35))
            guard !window.showModelSwitcherPopover else { return }
            isCommandFocused = true
        }
    }

    /// Draws what is already here: the text in the field, the last answer, or the attached text.
    /// Returns false when there is nothing yet, and then the mode waits for a question.
    func drawNow() -> Bool {
        let draft = session.commandText.trimmingCharacters(in: .whitespacesAndNewlines)
        let answer = session.turns.last { !$0.isRunning && $0.error == nil && !$0.markdown.isEmpty }
        guard !session.isRunning, !draft.isEmpty || answer != nil || session.hasSource else { return false }
        session.commandText = ""
        if draft.isEmpty {
            let text = answer.map { $0.deSlopReport?.formattedMarkdown ?? $0.markdown }
            transform(.diagrama, text: text ?? "Use o texto fornecido.")
        } else {
            transform(.diagrama, text: draft, prompt: "Diagrama: " + draft)
        }
        return true
    }

    func switchChatMode(_ mode: PrismChatMode) {
        session.setChatMode(mode)
        scheduleCommandFocus()
    }
}
