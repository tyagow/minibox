import AppKit
import MiniBoxCore
import SwiftUI

/// The small window that comes from a shortcut. It shows conversations that `ChatCoordinator` owns.
@MainActor
final class ChatFloatingWindow: NSObject, NSWindowDelegate {
    let chat: ChatCoordinator
    /// Brings the main window to the Chat page. Without it the floating window does not offer the move.
    var onOpenMainWindow: (() -> Void)?

    private var panel: ChatPanel?
    private var visibilityGeneration: UInt64 = 0
    private var state: ChatWindowState? { chat.floating }

    init(chat: ChatCoordinator) {
        self.chat = chat
        super.init()
        chat.moveToMain = { [weak self] in self?.moveToMain() }
        chat.onAnswerOutOfSight = { [weak self] session, place in self?.announce(session, in: place) }
    }

    var isVisible: Bool { panel?.isVisible == true }

    // MARK: - Show, hide, close

    /// Hides the window. Its conversation goes on.
    func hide() {
        guard let panel, panel.isVisible else { return }
        MiniBoxUnifiedSurfaceBus.shared.notifySurfaceHidden(window: panel)
        savePanelFrame(panel)
        state?.isOnScreen = false
        visibilityGeneration &+= 1
        let generation = visibilityGeneration
        NSAnimationContext.runAnimationGroup({ context in
            context.duration = 0.12
            context.timingFunction = CAMediaTimingFunction(name: .easeOut)
            panel.animator().alphaValue = 0
        }, completionHandler: { [weak self, weak panel] in
            Task { @MainActor in
                guard let self, let panel, self.visibilityGeneration == generation else { return }
                panel.orderOut(nil)
            }
        })
    }

    private func reveal() {
        guard let panel, let state else { return }
        visibilityGeneration &+= 1
        state.isOnScreen = true
        movePanelToActiveScreenIfNeeded(panel)
        applyPinLevel(to: panel, pinned: state.isPinned)
        // No fade: animations do not run while the screen is locked, and the window would stay invisible.
        panel.alphaValue = 1
        panel.showHere()
    }

    /// Returns false when there is no window to show or hide.
    func toggleVisibility() -> Bool {
        guard let panel, let state else { return false }
        if panel.isVisible { hide() } else {
            chat.show(state.session, in: state)
            reveal()
        }
        return true
    }

    func close() {
        guard let panel else { return }
        savePanelFrame(panel)
        // Detach before the delayed close, so it can never touch a window that opened meanwhile.
        panel.delegate = nil
        self.panel = nil
        chat.closeFloating()
        NSAnimationContext.runAnimationGroup({ context in
            context.duration = 0.12
            context.timingFunction = CAMediaTimingFunction(name: .easeOut)
            panel.animator().alphaValue = 0
        }, completionHandler: {
            Task { @MainActor in
                panel.orderOut(nil)
                panel.close()
            }
        })
    }

    func windowDidMove(_ notification: Notification) {
        if let window = notification.object as? NSWindow { savePanelFrame(window) }
    }

    func windowDidResize(_ notification: Notification) {
        if let window = notification.object as? NSWindow { savePanelFrame(window) }
    }

    func windowWillClose(_ notification: Notification) {
        if let window = notification.object as? NSWindow { savePanelFrame(window) }
        panel = nil
        chat.closeFloating()
    }

    private func announce(_ session: PrismCardSession, in place: ChatPlace) {
        if MiniBoxPresentationModeStore.shared.isFluid,
           let lastTurn = session.turns.last,
           !lastTurn.markdown.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            PrismFluidAnswerPresenter.shared.present(
                title: session.title,
                answerText: lastTurn.markdown,
                modelLabel: lastTurn.speedLabel
            ) { [weak self, weak session] in
                guard let self, let session else { return }
                if place == .main, let onOpenMainWindow { onOpenMainWindow() } else { present(session) }
            }
            return
        }
        ToastHUD.shared.show(title: "Resposta pronta", subtitle: String(session.title.prefix(56)), symbolName: "bubble.left.fill",
                             accent: prismAccent, actionTitle: "Abrir") { [weak self, weak session] in
            guard let self, let session else { return }
            if place == .main, let onOpenMainWindow { onOpenMainWindow() } else { present(session) }
        }
    }

    // MARK: - What opens here

    func present(_ session: PrismCardSession) {
        let window = chat.openFloating(with: session)
        if panel == nil { makePanel(window) }
        reveal()
    }

    func present(ingested: IngestedText, instruction: String? = nil) {
        present(chat.conversation(about: ingested, instruction: instruction))
    }

    /// Opens the text and draws it, or makes a table of it, without one more click.
    func present(ingested: IngestedText, command: PrismSlashCommand) {
        let session = PrismCardSession(ingested: ingested)
        if command == .diagrama { session.setChatMode(.visual) }
        present(session)
        session.transform(command, text: "Use o texto fornecido.")
    }

    func present(ingested: IngestedText, request: String, draws: Bool, profile: PrismProfile) {
        let session = PrismCardSession(ingested: ingested)
        session.setProfileOverride(profile)
        if draws { session.setChatMode(.visual) }
        present(session)
        let sourceHint = ingested.hasImage
            ? "Use a imagem da tela e o texto lido dela."
            : "Use o texto fornecido, que veio da minha tela."
        if draws {
            session.transform(.diagrama, text: "\(request). \(sourceHint)")
        } else {
            session.run(tier: .quickSummary, instruction: "\(request). \(sourceHint)")
        }
    }

    /// Opens the text as the subject and starts to listen.
    func presentVoice(about ingested: IngestedText) {
        let session = PrismCardSession(ingested: ingested)
        session.showSourcePreview = true
        present(session)
        state?.voiceStartTrigger += 1
    }

    func sendDictation() -> Bool {
        isVisible && state?.sendDictation?() == true
    }

    func presentSaved(_ id: UUID) -> Bool {
        guard let session = chat.session(id: id) else { return false }
        present(session)
        return true
    }

    func reopenLast() -> Bool {
        PrismSessionStore.shared.index.max { $0.updatedAt < $1.updatedAt }.map { presentSaved($0.id) } ?? false
    }

    func newChat() {
        if let state { chat.newChat(in: state); reveal() } else {
            present(ChatCoordinator.blank())
            state?.commandFocusTrigger += 1
        }
    }

    func openAnonymous() {
        present(chat.anonymous ?? ChatCoordinator.blank(isEphemeral: true))
        state?.commandFocusTrigger += 1
    }

    /// The floating window goes away and its conversation goes on in the main window, also in the middle of an answer.
    func moveToMain() {
        guard let state else { return }
        chat.show(state.session, in: chat.main)
        close()
        onOpenMainWindow?()
        chat.main.commandFocusTrigger += 1
    }

    /// Both windows know the conversation, and the floating one has it in use.
    func moveToFloating() {
        present(chat.main.session)
        state?.commandFocusTrigger += 1
    }

    /// `MiniBox` surfaces open the chat here with a question, a folder or a mode.
    func presentQuickChat(
        prompt: String? = nil,
        mode: PrismChatMode = .fast,
        displayPrompt: String? = nil,
        workspacePath: String? = nil,
        title: String? = nil,
        preferPiFullPower: Bool = false,
        autoRun: Bool = true,
        startVoiceListening: Bool = false
    ) {
        let prompt = prompt?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        // An unsent draft keeps its window, its folder and its model. Nothing replaces it without a question.
        let current = prompt.isEmpty ? state?.session : nil
        let isWaiting = current.map { $0.turns.isEmpty && !$0.isEphemeral && !$0.hasSource } ?? false
        let session = isWaiting ? current ?? ChatCoordinator.blank() : ChatCoordinator.blank()
        if !session.hasDraft { configure(session, mode: mode, title: title, folder: workspacePath, usesPi: preferPiFullPower) }
        present(session)
        state?.commandFocusTrigger += 1
        if startVoiceListening { state?.voiceStartTrigger += 1 }
        guard !prompt.isEmpty else { return }
        guard autoRun else {
            // The text came from another surface. The user reads it and presses Return before any tool runs.
            session.isTickerDraft = true
            session.commandText = prompt
            return
        }
        let parsed = PrismParsedCommand.parse(prompt)
        let mode = parsed.overrideChatMode ?? mode
        session.setChatMode(mode)
        session.run(tier: mode.routingTier, instruction: parsed.prompt.isEmpty ? prompt : parsed.prompt,
                    displayPrompt: displayPrompt ?? parsed.displayPrompt, useWebSearch: mode.usesLiveWebSearch)
    }

    private func configure(_ session: PrismCardSession, mode: PrismChatMode, title: String?, folder: String?, usesPi: Bool) {
        session.setChatMode(mode)
        if let title = title?.replacingOccurrences(of: "\n", with: " ").trimmingCharacters(in: .whitespacesAndNewlines), !title.isEmpty {
            session.setExplicitTitle(title.count > 76 ? title.prefix(74).trimmingCharacters(in: .whitespaces) + "…" : title)
        }
        // Another program without a folder must not inherit the folder or the Pi agent of the last one.
        if folder != nil || session.workspacePath != nil { session.setWorkspacePath(folder, autoEnableFullPower: !usesPi) }
        if folder == nil, !usesPi, session.profileOverride?.backend == .piCLI { session.setProfileOverride(nil) }
        guard usesPi else { return }
        if PrismWorkspaceStore.isPiCLIInstalled() { session.activatePiFullPower() } else {
            // Without Pi the evidence stays on this Mac. Return never sends it to a cloud.
            let summary = PrismConfigStore.shared.routing.summary
            let isLocal = summary.backend == .splashLocal && !summary.model.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            session.setProfileOverride(PrismProfile(backend: .splashLocal,
                                                    model: isLocal ? summary.model : MiniBoxAIBackend.splashLocal.defaultModel, effort: .off))
        }
    }

    // MARK: - Frame

    private func savePanelFrame(_ window: NSWindow) {
        let frame = window.frame
        guard frame.width >= 700, frame.height >= 440 else { return }
        UserDefaults.standard.set(NSStringFromRect(frame), forKey: PrismCardSession.windowFrameDefaultsKey)
    }

    private func activeCursorScreenVisibleFrame() -> NSRect {
        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first(where: { $0.frame.contains(mouse) }) ?? NSScreen.main
        return screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
    }

    private func resolvedInitialFrame() -> NSRect {
        let activeVisible = activeCursorScreenVisibleFrame()

        if let savedRaw = UserDefaults.standard.string(forKey: PrismCardSession.windowFrameDefaultsKey) {
            let saved = NSRectFromString(savedRaw)
            if saved.width >= 740, saved.height >= 480 {
                let w = min(saved.width, max(740, activeVisible.width - 32))
                let h = min(saved.height, max(480, activeVisible.height - 32))
                // If the saved frame is already on the active monitor, keep its exact position;
                // otherwise center cleanly on the active monitor where the cursor currently is!
                if activeVisible.intersects(saved) {
                    let x = max(activeVisible.minX + 16, min(activeVisible.maxX - w - 16, saved.origin.x))
                    let y = max(activeVisible.minY + 16, min(activeVisible.maxY - h - 16, saved.origin.y))
                    return NSRect(x: x, y: y, width: w, height: h)
                }
                let x = activeVisible.midX - w / 2
                let y = activeVisible.midY - h / 2
                return NSRect(x: x, y: y, width: w, height: h)
            }
        }

        let width: CGFloat = min(900, max(740, activeVisible.width - 48))
        let height: CGFloat = min(650, max(500, activeVisible.height - 64))
        let x = activeVisible.midX - width / 2
        let y = activeVisible.midY - height / 2
        return NSRect(x: x, y: y, width: width, height: height)
    }

    /// Moves an existing Prism panel onto the monitor containing the mouse cursor when triggered
    /// from a different screen, and clamps any partially off-screen frame cleanly inside `activeVisible`.
    private func movePanelToActiveScreenIfNeeded(_ window: NSWindow) {
        let activeVisible = activeCursorScreenVisibleFrame()
        let current = window.frame
        if activeVisible.contains(current) {
            return
        }
        let inset = activeVisible.insetBy(dx: 16, dy: 16)
        let w = min(current.width, max(560, inset.width))
        let h = min(current.height, max(440, inset.height))
        let x: CGFloat
        let y: CGFloat
        if activeVisible.intersects(current) {
            x = max(inset.minX, min(inset.maxX - w, current.origin.x))
            y = max(inset.minY, min(inset.maxY - h, current.origin.y))
        } else {
            x = inset.midX - w / 2
            y = inset.midY - h / 2
        }
        window.setFrame(NSRect(x: x.rounded(), y: y.rounded(), width: w.rounded(), height: h.rounded()), display: true, animate: false)
    }

    private func applyPinLevel(to window: NSWindow?, pinned: Bool) {
        guard let window else { return }
        // Keep pinned Prism smoothly above regular windows without covering system status menus,
        // and unpinned Prism at normal layer so it behaves like a standard macOS window (never vanishing!).
        window.level = pinned ? .floating : .normal
        window.collectionBehavior = pinned
            ? [.canJoinAllSpaces, .fullScreenAuxiliary]
            : [.moveToActiveSpace, .fullScreenAuxiliary, .participatesInCycle]
    }

    private func makePanel(_ state: ChatWindowState) {
        let window = ChatPanel(contentRect: resolvedInitialFrame(),
                               styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                               backing: .buffered, defer: false)
        window.title = "Veto Chat"
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.titlebarSeparatorStyle = .none
        let toolbar = NSToolbar(identifier: "PrismUnifiedHeaderToolbar")
        toolbar.showsBaselineSeparator = false
        window.toolbar = toolbar
        window.toolbarStyle = .unifiedCompact
        window.appearance = NSAppearance(named: .darkAqua)
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = true
        window.isReleasedWhenClosed = false
        window.minSize = NSSize(width: 560, height: 440)
        window.delegate = self
        window.onEscape = { [weak self] in
            guard let self, let state = self.state else { return }
            // Closing ends an anonymous conversation, which has no copy. One stray key must not do that.
            guard !state.isPinned, chat.anonymous?.turns.isEmpty ?? true else { return }
            close()
        }

        let view = ChatView(
            chat: chat, window: state,
            onMove: onOpenMainWindow == nil ? nil : { [weak self] in self?.moveToMain() },
            onShowArtifact: { [weak window] extra in
                guard let window, let visible = window.screen?.visibleFrame, !window.styleMask.contains(.fullScreen) else { return }
                var frame = window.frame
                let target = min(visible.width, frame.width + extra)
                guard target > frame.width else { return }
                frame.size.width = target
                frame.origin.x = max(visible.minX, min(frame.minX, visible.maxX - target))
                window.setFrame(frame, display: true, animate: true)
            },
            onPin: { [weak self, weak window] in self?.applyPinLevel(to: window, pinned: $0) },
            onHide: { [weak self] in self?.hide() }
        )
        let hosting = NSHostingView(rootView: view.miniBoxDisplay())
        hosting.sizingOptions = []
        window.contentView = hosting
        MiniBoxWindowDragInstaller.install(on: window)
        panel = window
    }
}

private final class ChatPanel: NSWindow {
    var onEscape: (() -> Void)?

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }

    /// The first Escape leaves the field. The next one closes the window.
    override func cancelOperation(_ sender: Any?) {
        if firstResponder is NSTextView { makeFirstResponder(nil) } else { onEscape?() }
    }
}
