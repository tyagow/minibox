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
    /// Shortcuts and other surfaces open the chat in the main window when it exists. The floating window opens only
    /// when the user asks for it ("Destacar") or is already using it.
    private var opensInMain: Bool { onOpenMainWindow != nil && panel?.isVisible != true }
    /// The window that a shortcut just opened.
    private var target: ChatWindowState? { opensInMain ? chat.main : state }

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
        applyPinLevel(to: panel, pinned: state.isPinned)
        // No fade: animations do not run while the screen is locked, and the window would stay invisible.
        panel.alphaValue = 1
        MiniBoxWindowPolicy.shared.show(panel, on: MiniBoxWindowPolicy.currentScreen)
    }

    /// Returns false when there is no window to show or hide.
    func toggleVisibility() -> Bool {
        if opensInMain, let onOpenMainWindow {
            onOpenMainWindow()
            chat.main.commandFocusTrigger += 1
            return true
        }
        guard let panel, let state else { return false }
        if panel.isVisible { hide() } else {
            chat.show(state.session, in: state)
            reveal()
        }
        return true
    }

    func close() {
        guard let panel else { return }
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

    func windowWillClose(_ notification: Notification) {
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
        if opensInMain, let onOpenMainWindow {
            chat.show(session, in: chat.main)
            onOpenMainWindow()
            return
        }
        presentFloating(session)
    }

    private func presentFloating(_ session: PrismCardSession) {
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
        target?.voiceStartTrigger += 1
    }

    func sendDictation() -> Bool {
        if opensInMain { return chat.main.isVisible && chat.main.sendDictation?() == true }
        return isVisible && state?.sendDictation?() == true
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
        if opensInMain, let onOpenMainWindow {
            _ = chat.newChat(in: chat.main)
            onOpenMainWindow()
            chat.main.commandFocusTrigger += 1
            return
        }
        if let state { _ = chat.newChat(in: state); reveal() } else {
            present(ChatCoordinator.blank())
            state?.commandFocusTrigger += 1
        }
    }

    func openAnonymous() {
        present(chat.anonymous ?? ChatCoordinator.blank(isEphemeral: true))
        target?.commandFocusTrigger += 1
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
        presentFloating(chat.main.session)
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
        let current = prompt.isEmpty ? target?.session : nil
        let isWaiting = current.map { $0.turns.isEmpty && !$0.isEphemeral && !$0.hasSource } ?? false
        let session = isWaiting ? current ?? ChatCoordinator.blank() : ChatCoordinator.blank()
        if !session.hasDraft {
            configure(session, mode: mode, title: title, folder: workspacePath, usesPi: preferPiFullPower, keepsFolder: isWaiting)
        }
        present(session)
        target?.commandFocusTrigger += 1
        if startVoiceListening { target?.voiceStartTrigger += 1 }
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

    /// `keepsFolder` is true for the user's own waiting chat: the folder (and its Pi agent) attached there stays unless
    /// this entry brings its own folder. The voice shortcut and "Chat vazio" took it away before (Tiago, 2026-12-14).
    private func configure(_ session: PrismCardSession, mode: PrismChatMode, title: String?, folder: String?, usesPi: Bool,
                           keepsFolder: Bool) {
        session.setChatMode(mode)
        if let title = title?.replacingOccurrences(of: "\n", with: " ").trimmingCharacters(in: .whitespacesAndNewlines), !title.isEmpty {
            session.setExplicitTitle(title.count > 76 ? title.prefix(74).trimmingCharacters(in: .whitespaces) + "…" : title)
        }
        // Another program without a folder must not inherit the folder or the Pi agent of the last one.
        if folder != nil || (!keepsFolder && session.workspacePath != nil) { session.setWorkspacePath(folder, autoEnableFullPower: !usesPi) }
        if folder == nil, !usesPi, !keepsFolder, session.profileOverride?.backend == .piCLI { session.setProfileOverride(nil) }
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

    private func applyPinLevel(to window: NSWindow?, pinned: Bool) {
        guard let window else { return }
        // Keep pinned Prism smoothly above regular windows without covering system status menus,
        // and unpinned Prism at normal layer so it behaves like a standard macOS window (never vanishing!).
        window.level = pinned ? .floating : .normal
        window.collectionBehavior = pinned
            ? [.canJoinAllSpaces, .fullScreenAuxiliary, .fullScreenAllowsTiling]
            : [.moveToActiveSpace, .fullScreenPrimary, .fullScreenAllowsTiling, .participatesInCycle]
    }

    private func makePanel(_ state: ChatWindowState) {
        let screen = MiniBoxWindowPolicy.currentScreen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let frame = MiniBoxWindowLayout.centered(CGSize(width: 904, height: 648), in: screen)
        let window = ChatPanel(contentRect: frame, styleMask: MiniBoxWindowPolicy.style, backing: .buffered, defer: false)
        window.title = "Veto Chat"
        let toolbar = NSToolbar(identifier: "PrismUnifiedHeaderToolbar")
        toolbar.showsBaselineSeparator = false
        window.toolbar = toolbar
        window.toolbarStyle = .unifiedCompact
        // Clear, so the window glass of `ChatView` is the only surface.
        MiniBoxWindowShellHost.prepare(window)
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
        MiniBoxWindowPolicy.shared.install(window, key: PrismCardSession.windowFrameDefaultsKey, minimum: CGSize(width: 560, height: 440))
        panel = window
    }
}

private final class ChatPanel: NSWindow {
    var onEscape: (() -> Void)?

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }

    /// AppKit pulls a new window toward the main screen's title bar area. With a monitor stacked above another,
    /// that left the chat split across both. A frame already inside one monitor stays where MiniBox put it.
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect {
        if NSScreen.screens.contains(where: { $0.visibleFrame.contains(frameRect) }) { return frameRect }
        return super.constrainFrameRect(frameRect, to: screen)
    }

    /// The first Escape leaves the field. The next one closes the window.
    override func cancelOperation(_ sender: Any?) {
        if firstResponder is NSTextView { makeFirstResponder(nil) } else { onEscape?() }
    }
}
