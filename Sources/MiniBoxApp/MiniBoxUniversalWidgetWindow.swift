import AppKit
import MiniBoxCore
import Observation
import PrismTool
import SwiftUI
import TickerTool

// MARK: - Non-Activating Living Capsule Panel (Zero Space Switching, APPKIT-001 Compliant)

@MainActor
final class MiniBoxUniversalWidgetPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    init(contentRect: NSRect) {
        super.init(
            contentRect: contentRect,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        isFloatingPanel = true
        level = .floating
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        hidesOnDeactivate = false
        isMovable = false
        isMovableByWindowBackground = false
        acceptsMouseMovedEvents = true
        animationBehavior = .none
        appearance = NSAppearance(named: .darkAqua)
    }
}

// MARK: - Non-Blocking Native AppKit Drag Handle (120Hz Smooth, Multi-Monitor, Zero Modal Loop)

private final class MiniBoxUniversalDragNSView: NSView {
    var onDragStarted: (() -> Void)?
    var onDragFinished: ((NSPoint) -> Void)?
    var onClick: (() -> Void)?

    private var dragStartMouse: NSPoint = .zero
    private var dragStartOrigin: NSPoint = .zero
    private var didMoveBeyondThreshold = false
    private var isDraggingWindow = false

    override var mouseDownCanMoveWindow: Bool { false }

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: isDraggingWindow ? .closedHand : .openHand)
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool {
        true
    }

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        super.viewWillMove(toWindow: newWindow)
        if newWindow == nil && isDraggingWindow {
            endDragCleanup(notifyFinish: false)
        }
    }

    private func endDragCleanup(notifyFinish: Bool) {
        let moved = didMoveBeyondThreshold
        let finalOrigin = window?.frame.origin
        isDraggingWindow = false
        didMoveBeyondThreshold = false
        NSCursor.pop()
        window?.invalidateCursorRects(for: self)
        if notifyFinish {
            if moved, let finalOrigin {
                onDragFinished?(finalOrigin)
            } else {
                onDragFinished?(window?.frame.origin ?? dragStartOrigin)
                onClick?()
            }
        }
    }

    override func mouseDown(with event: NSEvent) {
        guard let window else { return }
        dragStartMouse = NSEvent.mouseLocation
        dragStartOrigin = window.frame.origin
        didMoveBeyondThreshold = false
        isDraggingWindow = true
        onDragStarted?()
        NSCursor.closedHand.push()
        window.invalidateCursorRects(for: self)
    }

    override func mouseDragged(with event: NSEvent) {
        guard isDraggingWindow, let window else { return }
        let current = NSEvent.mouseLocation
        let dx = current.x - dragStartMouse.x
        let dy = current.y - dragStartMouse.y
        if !didMoveBeyondThreshold, hypot(dx, dy) > 3.0 {
            didMoveBeyondThreshold = true
        }
        guard didMoveBeyondThreshold else { return }
        let proposed = NSPoint(x: dragStartOrigin.x + dx, y: dragStartOrigin.y + dy)
        let clamped = MiniBoxUniversalWidgetController.clampOriginToScreens(proposed, size: window.frame.size)
        window.setFrameOrigin(clamped)
    }

    override func mouseUp(with event: NSEvent) {
        guard isDraggingWindow else { return }
        let moved = didMoveBeyondThreshold
        let finalOrigin = window?.frame.origin
        isDraggingWindow = false
        didMoveBeyondThreshold = false
        NSCursor.pop()
        window?.invalidateCursorRects(for: self)
        if moved, let finalOrigin {
            onDragFinished?(finalOrigin)
        } else {
            onDragFinished?(finalOrigin ?? dragStartOrigin)
            onClick?()
        }
    }
}

private struct MiniBoxUniversalDragHandle: NSViewRepresentable {
    let onDragStarted: () -> Void
    let onDragFinished: (NSPoint) -> Void
    let onClick: () -> Void

    func makeNSView(context: Context) -> MiniBoxUniversalDragNSView {
        let view = MiniBoxUniversalDragNSView()
        view.onDragStarted = onDragStarted
        view.onDragFinished = onDragFinished
        view.onClick = onClick
        return view
    }

    func updateNSView(_ nsView: MiniBoxUniversalDragNSView, context: Context) {
        nsView.onDragStarted = onDragStarted
        nsView.onDragFinished = onDragFinished
        nsView.onClick = onClick
    }
}

// MARK: - Living Capsule State & Models

struct MiniBoxCapsulePendingConfirmation: Equatable {
    let itemID: UUID
    let interactionID: String
    let sourceName: String
    let headline: String
    let actionID: String
    let actionLabel: String
    let requiresInput: Bool
    var note: String
}

struct MiniBoxCapsuleUndoBanner: Equatable {
    let summary: String
    let snapshot: TickerHUDLayoutSnapshot
}

@MainActor
@Observable
final class MiniBoxUniversalWidgetState {
    var isExpanded = false
    var isDragging = false
    var expandsUpward = false
    var expandsLeftward = false

    var inputText = ""
    var inputFocusTrigger = 0
    var selectedPendingIndex = 0

    /// Active inline confirmation when voice/text matched a 2-way card reply (Route A).
    var pendingConfirmation: MiniBoxCapsulePendingConfirmation?
    /// Inline input prompt when user clicked a `requiresInput: true` button directly on the card.
    var inlineInputAction: (itemID: UUID, interactionID: String, actionID: String, actionLabel: String)?
    var inlineNoteText = ""

    /// Brief status feedback / Undo banner after HUD control or 2-way commit.
    var undoBanner: MiniBoxCapsuleUndoBanner?
    var receiptMessage: String?

    /// Shared voice dictation controller with real 20Hz RMS audioLevel.
    let voiceController = MiniBoxVoiceDictationController()
    var voiceBaseInputText = ""

    /// Captured context when typing/listening started so mid-utterance app switches never drift targets.
    var capturedSnapshot: MiniBoxAppContextSnapshot?
    var capturedPendingItemID: UUID?

    var hasActiveWork: Bool {
        isDragging
            || voiceController.state.isListening
            || voiceController.state == .requestingPermission
            || !inputText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            || pendingConfirmation != nil
            || inlineInputAction != nil
    }
}

// MARK: - Living Capsule Window Controller

@MainActor
final class MiniBoxUniversalWidgetController {
    private let registry: MiniAppRegistry
    private let contextStore: MiniBoxAppContextStore
    private let tickerStore: TickerStore
    private let state = MiniBoxUniversalWidgetState()

    private let onOpenHub: () -> Void
    private let onOpenPalette: () -> Void
    private let onConfigureCurrentApp: () -> Void

    private var panel: MiniBoxUniversalWidgetPanel?
    private var hoverExpandTask: Task<Void, Never>?
    private var hoverCollapseTask: Task<Void, Never>?
    private var transientToastTask: Task<Void, Never>?
    private var isPointerInside = false

    // Exact craft geometry (generous transparent padding so dual shadows dissolve completely with zero edge clipping)
    private static let calmCollapsedSize = NSSize(width: 280, height: 86)
    private static let decisionCollapsedSize = NSSize(width: 420, height: 90)
    private static let expandedCompactSize = NSSize(width: 508, height: 186)
    private static let expandedRichSize = NSSize(width: 508, height: 306)

    init(
        registry: MiniAppRegistry,
        contextStore: MiniBoxAppContextStore = .shared,
        tickerStore: TickerStore = .shared,
        onOpenHub: @escaping () -> Void,
        onOpenPalette: @escaping () -> Void,
        onConfigureCurrentApp: @escaping () -> Void
    ) {
        self.registry = registry
        self.contextStore = contextStore
        self.tickerStore = tickerStore
        self.onOpenHub = onOpenHub
        self.onOpenPalette = onOpenPalette
        self.onConfigureCurrentApp = onConfigureCurrentApp

        state.voiceController.onTranscript = { [weak self] transcript, _ in
            guard let self else { return }
            let trimmed = transcript.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { return }
            if self.state.voiceBaseInputText.isEmpty {
                self.state.inputText = trimmed
            } else {
                self.state.inputText = "\(self.state.voiceBaseInputText) \(trimmed)"
            }
        }

        contextStore.addObserver(id: "minibox.universal-widget", deliverInitial: false) { [weak self] _ in
            self?.syncVisibilityForContext()
        }
    }

    var isVisible: Bool {
        panel?.isVisible ?? false
    }

    private var hasPendingDecisions: Bool {
        !tickerStore.pendingActionItems.isEmpty
    }

    private var currentTargetSize: NSSize {
        if state.isExpanded {
            let needsRichHeight = hasPendingDecisions
                || state.pendingConfirmation != nil
                || state.inlineInputAction != nil
                || state.undoBanner != nil
                || state.receiptMessage != nil
                || state.voiceController.state.errorMessage != nil
            return needsRichHeight ? Self.expandedRichSize : Self.expandedCompactSize
        }
        return hasPendingDecisions ? Self.decisionCollapsedSize : Self.calmCollapsedSize
    }

    func syncVisibilityForContext() {
        guard NSApp != nil else { return }
        let globallyEnabled = contextStore.universalWidgetEnabled
        let allowedForActiveApp = contextStore.activeProfile?.showUniversalWidget ?? true
        if globallyEnabled && allowedForActiveApp {
            show()
        } else {
            hide()
        }
    }

    /// Opens the Living Capsule directly in Voice Listening mode (called by `⌥⇧V` or mic click).
    func startVoiceInCapsule() {
        guard NSApp != nil else { return }
        if !isVisible {
            show()
        }
        captureCurrentContextIfNeeded()
        setExpanded(true, animated: true)
        panel?.makeKeyAndOrderFront(nil)
        state.inputFocusTrigger &+= 1
        if !state.voiceController.state.isListening && state.voiceController.state != .requestingPermission {
            state.voiceBaseInputText = state.inputText.trimmingCharacters(in: .whitespacesAndNewlines)
            state.voiceController.startListening()
        }
    }

    func show() {
        guard NSApp != nil else { return }
        let shouldStartExpanded = !contextStore.universalWidgetAutoHide || contextStore.universalWidgetPinned
        state.isExpanded = shouldStartExpanded

        if let panel {
            if !panel.isVisible {
                panel.orderFrontRegardless()
            }
            resizeForCurrentState()
            return
        }

        let collapsedAnchor = contextStore.savedWidgetOrigin() ?? defaultOrigin(for: Self.calmCollapsedSize)
        if shouldStartExpanded {
            updateExpansionDirection(forCollapsedOrigin: collapsedAnchor)
        } else {
            state.expandsUpward = false
            state.expandsLeftward = false
        }

        let initialSize = currentTargetSize
        let origin = resolvedInitialOrigin(for: initialSize)
        let newPanel = MiniBoxUniversalWidgetPanel(
            contentRect: NSRect(origin: origin, size: initialSize)
        )
        let rootView = MiniBoxLivingCapsuleView(
            registry: registry,
            contextStore: contextStore,
            tickerStore: tickerStore,
            state: state,
            onHoverChanged: { [weak self] hovering in
                self?.handleHoverChanged(hovering)
            },
            onDragStarted: { [weak self] in
                self?.handleDragStarted()
            },
            onDragFinished: { [weak self] origin in
                self?.handleDragFinished(origin)
            },
            onPillClicked: { [weak self] in
                self?.toggleExpandedManually()
            },
            onRequestFocus: { [weak self] in
                self?.focusCapsuleForTyping()
            },
            onToggleVoice: { [weak self] in
                self?.toggleVoiceListening()
            },
            onSubmitInput: { [weak self] in
                self?.submitUnifiedInput()
            },
            onCommitCardAction: { [weak self] item, action in
                self?.handleCardActionClick(item: item, action: action)
            },
            onSubmitInlineNote: { [weak self] in
                self?.commitInlineNoteAction()
            },
            onConfirmRoutedReply: { [weak self] in
                self?.confirmPendingReply()
            },
            onCancelRoutedReply: { [weak self] in
                self?.state.pendingConfirmation = nil
                self?.resizeForCurrentState()
            },
            onUndoHUDControl: { [weak self] in
                self?.performUndoHUDControl()
            },
            onTogglePin: { [weak self] in
                self?.togglePin()
            },
            onConfigureCurrentApp: { [weak self] in
                self?.onConfigureCurrentApp()
            },
            onOpenPrism: { [weak self] in
                self?.openContextualPrism(prompt: nil, mode: .fast, workspacePath: self?.contextStore.activeDefaultWorkspacePath, preferPi: nil)
            },
            onLaunchMiniApp: { [weak self] appID in
                self?.registry.launch(appID)
            },
            onOpenHub: { [weak self] in
                self?.onOpenHub()
            },
            onContentStateChanged: { [weak self] in
                self?.resizeForCurrentState()
            }
        )
        let hosting = NSHostingView(rootView: rootView)
        hosting.wantsLayer = true
        hosting.layer?.backgroundColor = NSColor.clear.cgColor
        newPanel.contentView = hosting
        newPanel.orderFrontRegardless()
        self.panel = newPanel
    }

    func hide() {
        hoverExpandTask?.cancel()
        hoverExpandTask = nil
        hoverCollapseTask?.cancel()
        hoverCollapseTask = nil
        state.isDragging = false
        if state.voiceController.state.isListening || state.voiceController.state == .requestingPermission {
            state.voiceController.stopListening(commitFinal: false)
        }
        isPointerInside = false
        panel?.orderOut(nil)
    }

    func toggle() {
        contextStore.universalWidgetEnabled.toggle()
        syncVisibilityForContext()
    }

    func resetPosition() {
        contextStore.clearSavedWidgetOrigin()
        guard let panel else { return }
        let targetOrigin = defaultOrigin(for: panel.frame.size)
        panel.setFrameOrigin(targetOrigin)
        persistAnchoredOrigin(from: targetOrigin)
    }

    // MARK: - Unified Brain Actions

    private func captureCurrentContextIfNeeded() {
        if state.capturedSnapshot == nil {
            state.capturedSnapshot = contextStore.currentSnapshot
        }
        if state.capturedPendingItemID == nil {
            state.capturedPendingItemID = currentDisplayedPendingItem()?.id
        }
    }

    private func clearCapturedContext() {
        state.capturedSnapshot = nil
        state.capturedPendingItemID = nil
    }

    private func currentDisplayedPendingItem() -> TickerItem? {
        let pending = tickerStore.pendingActionItems
        guard !pending.isEmpty else { return nil }
        let idx = min(max(state.selectedPendingIndex, 0), pending.count - 1)
        return pending[idx]
    }

    private func focusCapsuleForTyping() {
        captureCurrentContextIfNeeded()
        if !state.isExpanded {
            setExpanded(true, animated: true)
        }
        panel?.makeKeyAndOrderFront(nil)
        state.inputFocusTrigger &+= 1
    }

    private func toggleVoiceListening() {
        if state.voiceController.state.isListening || state.voiceController.state == .requestingPermission {
            state.voiceController.stopListening(commitFinal: true)
            let spoken = state.inputText.trimmingCharacters(in: .whitespacesAndNewlines)
            if !spoken.isEmpty {
                submitUnifiedInput()
            }
        } else {
            startVoiceInCapsule()
        }
    }

    private func submitUnifiedInput() {
        if state.voiceController.state.isListening || state.voiceController.state == .requestingPermission {
            state.voiceController.stopListening(commitFinal: true)
        }

        // If a confirmation preview is already waiting and the user hits Return, confirm it!
        if state.pendingConfirmation != nil && state.inputText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            confirmPendingReply()
            return
        }

        let raw = state.inputText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !raw.isEmpty else { return }

        let snapshot = state.capturedSnapshot ?? contextStore.currentSnapshot
        let pendingItem: TickerItem? = {
            if let capturedID = state.capturedPendingItemID,
               let stillOpen = tickerStore.pendingActionItems.first(where: { $0.id == capturedID }) {
                return stillOpen
            }
            return currentDisplayedPendingItem()
        }()

        state.inputText = ""
        clearCapturedContext()

        Task { @MainActor [weak self] in
            guard let self else { return }
            let route = await MiniBoxCapsuleIntentRouter.route(
                utterance: raw,
                activePendingItem: pendingItem,
                appContext: snapshot
            )
            switch route {
            case .confirmCardReply(let itemID, let interactionID, let sourceName, let headline, let actionID, let actionLabel, let requiresInput, let note):
                self.state.pendingConfirmation = MiniBoxCapsulePendingConfirmation(
                    itemID: itemID,
                    interactionID: interactionID,
                    sourceName: sourceName,
                    headline: headline,
                    actionID: actionID,
                    actionLabel: actionLabel,
                    requiresInput: requiresInput,
                    note: note
                )
                self.resizeForCurrentState()

            case .applyHUDControl(let plan, let summary):
                let prior = TickerHUDAssistantEngine.apply(
                    plan: plan,
                    config: .shared,
                    modeStore: .shared,
                    urgencyStore: .shared,
                    deckStore: .shared,
                    recordUndo: true
                )
                if let tickerApp = self.registry.app(withID: "ticker") as? TickerMiniApp {
                    tickerApp.hudController.refreshLayout()
                }
                self.state.undoBanner = MiniBoxCapsuleUndoBanner(summary: summary, snapshot: prior)
                self.scheduleClearTransientBanners(afterSeconds: 8)
                self.resizeForCurrentState()

            case .askPrism(let prompt, let mode, let workspacePath, let preferPi):
                self.openContextualPrism(
                    prompt: prompt,
                    mode: mode,
                    workspacePath: workspacePath,
                    preferPi: preferPi
                )
                if self.contextStore.universalWidgetAutoHide && !self.contextStore.universalWidgetPinned {
                    self.setExpanded(false, animated: true)
                }
            }
        }
    }

    private func handleCardActionClick(item: TickerItem, action: TickerCardAction) {
        guard let interaction = item.interaction, interaction.isPendingAction else { return }
        if action.requiresInput {
            state.inlineInputAction = (
                itemID: item.id,
                interactionID: interaction.interactionID,
                actionID: action.id,
                actionLabel: action.label
            )
            state.inlineNoteText = ""
            setExpanded(true, animated: true)
            panel?.makeKeyAndOrderFront(nil)
            resizeForCurrentState()
            return
        }
        commitBrokerResponse(
            interactionID: interaction.interactionID,
            actionID: action.id,
            textValue: nil,
            sourceName: interaction.provenance.isEmpty ? item.source : interaction.provenance
        )
    }

    private func commitInlineNoteAction() {
        guard let inline = state.inlineInputAction else { return }
        let note = state.inlineNoteText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !note.isEmpty else { return }
        let source = tickerStore.item(interactionID: inline.interactionID)?.source ?? "Agente"
        state.inlineInputAction = nil
        state.inlineNoteText = ""
        commitBrokerResponse(
            interactionID: inline.interactionID,
            actionID: inline.actionID,
            textValue: note,
            sourceName: source
        )
    }

    private func confirmPendingReply() {
        guard let confirm = state.pendingConfirmation else { return }
        let note = confirm.note.trimmingCharacters(in: .whitespacesAndNewlines)
        if confirm.requiresInput && note.isEmpty {
            showReceipt("Adicione uma nota antes de confirmar \(confirm.actionLabel).")
            return
        }
        // Revalidate card is still open before committing
        guard let currentItem = tickerStore.item(interactionID: confirm.interactionID),
              let interaction = currentItem.interaction,
              interaction.isPendingAction,
              interaction.actions.contains(where: { $0.id == confirm.actionID }) else {
            state.pendingConfirmation = nil
            showReceipt("Card expirado ou já respondido.")
            return
        }
        state.pendingConfirmation = nil
        commitBrokerResponse(
            interactionID: confirm.interactionID,
            actionID: confirm.actionID,
            textValue: note.isEmpty ? nil : note,
            sourceName: confirm.sourceName
        )
    }

    private func commitBrokerResponse(
        interactionID: String,
        actionID: String,
        textValue: String?,
        sourceName: String
    ) {
        let isLive: Bool = {
            guard let ix = tickerStore.item(interactionID: interactionID)?.interaction else { return false }
            return TickerResponseBroker.shared.hasLiveListener(for: ix)
        }()
        let outcome = TickerResponseBroker.shared.commitResponse(
            interactionID: interactionID,
            actionID: actionID,
            inputText: textValue,
            store: tickerStore
        )
        switch outcome {
        case .committed:
            showReceipt(isLive ? "Salvo · enviando para \(sourceName)…" : "Salvo · aguardando \(sourceName)")
        case .alreadyResponded, .conflict:
            showReceipt("Já respondido")
        case .closed(let status):
            showReceipt(status == .expired ? "Card expirado" : "Card encerrado")
        case .notFound, .invalidAction:
            showReceipt("Não foi possível enviar")
        case .persistenceFailed:
            showReceipt("Erro ao salvar resposta")
        }
    }

    private func performUndoHUDControl() {
        guard let banner = state.undoBanner else { return }
        TickerHUDAssistantEngine.restore(
            snapshot: banner.snapshot,
            config: .shared,
            modeStore: .shared,
            urgencyStore: .shared,
            deckStore: .shared
        )
        if let tickerApp = registry.app(withID: "ticker") as? TickerMiniApp {
            tickerApp.hudController.refreshLayout()
        }
        state.undoBanner = nil
        showReceipt("Alteração desfeita")
    }

    private func showReceipt(_ text: String) {
        state.receiptMessage = text
        resizeForCurrentState()
        scheduleClearTransientBanners(afterSeconds: 2.2)
    }

    private func scheduleClearTransientBanners(afterSeconds seconds: Double) {
        transientToastTask?.cancel()
        transientToastTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(Int(seconds * 1000)))
            guard !Task.isCancelled, let self else { return }
            self.state.receiptMessage = nil
            self.state.undoBanner = nil
            self.resizeForCurrentState()
        }
    }

    private func openContextualPrism(
        prompt: String?,
        mode: PrismChatMode,
        workspacePath: String?,
        preferPi: Bool?
    ) {
        if let prismApp = registry.app(withID: "prism") as? PrismMiniApp {
            let trimmed = prompt?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let shouldAutoRun = !trimmed.isEmpty && workspacePath == nil
            prismApp.openQuickChat(
                initialPrompt: trimmed.isEmpty ? nil : trimmed,
                mode: mode,
                displayPrompt: (mode == .web && !trimmed.isEmpty) ? "🌐 Web · \(trimmed)" : nil,
                workspacePath: workspacePath,
                preferPiFullPower: preferPi ?? (workspacePath != nil && PrismWorkspaceStore.shared.autoActivatePiOnFolderAttach),
                autoRun: shouldAutoRun
            )
        } else {
            registry.launch("prism")
        }
    }

    // MARK: - Drag & Hover Morphing Lifecycle

    private func handleDragStarted() {
        hoverExpandTask?.cancel()
        hoverExpandTask = nil
        hoverCollapseTask?.cancel()
        hoverCollapseTask = nil
        state.isDragging = true
    }

    private func handleDragFinished(_ origin: NSPoint) {
        state.isDragging = false
        if !state.isExpanded {
            updateExpansionDirection(forCollapsedOrigin: origin)
        }
        persistAnchoredOrigin(from: origin)
    }

    private func handleHoverChanged(_ hovering: Bool) {
        isPointerInside = hovering
        hoverExpandTask?.cancel()
        hoverExpandTask = nil
        hoverCollapseTask?.cancel()
        hoverCollapseTask = nil

        guard !state.isDragging else { return }

        if hovering {
            if !state.isExpanded {
                // Smooth 170ms hover-intent delay so grabbing the collapsed pill to drag never morphs under your cursor.
                hoverExpandTask = Task { @MainActor [weak self] in
                    try? await Task.sleep(for: .milliseconds(170))
                    guard !Task.isCancelled, let self, self.isPointerInside, !self.state.isDragging else { return }
                    self.setExpanded(true, animated: true)
                }
            }
            return
        }

        guard contextStore.universalWidgetAutoHide
            && !contextStore.universalWidgetPinned
            && !state.hasActiveWork else {
            return
        }

        hoverCollapseTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(360))
            guard !Task.isCancelled, let self, !self.isPointerInside, !self.state.isDragging else { return }
            guard self.contextStore.universalWidgetAutoHide
                && !self.contextStore.universalWidgetPinned
                && !self.state.hasActiveWork else { return }
            self.setExpanded(false, animated: true)
        }
    }

    private func toggleExpandedManually() {
        setExpanded(!state.isExpanded, animated: true)
        if state.isExpanded {
            panel?.makeKeyAndOrderFront(nil)
        }
    }

    private func togglePin() {
        contextStore.universalWidgetPinned.toggle()
        if contextStore.universalWidgetPinned {
            setExpanded(true, animated: true)
        } else if contextStore.universalWidgetAutoHide && !isPointerInside && !state.hasActiveWork {
            setExpanded(false, animated: true)
        }
    }

    private func setExpanded(_ expanded: Bool, animated: Bool) {
        guard state.isExpanded != expanded else { return }
        if expanded {
            updateExpansionDirection()
        }
        withAnimation(.spring(response: 0.28, dampingFraction: 0.86)) {
            state.isExpanded = expanded
        }
        resizeForCurrentState()
    }

    private func updateExpansionDirection() {
        guard let panel else { return }
        updateExpansionDirection(forCollapsedOrigin: panel.frame.origin)
    }

    private func updateExpansionDirection(forCollapsedOrigin collapsedOrigin: NSPoint) {
        let screen = panel?.screen
            ?? NSScreen.screens.first(where: { $0.frame.contains(collapsedOrigin) })
            ?? NSScreen.main
            ?? NSScreen.screens.first
        guard let visible = screen?.visibleFrame else {
            state.expandsUpward = false
            state.expandsLeftward = false
            return
        }
        let spaceBelow = collapsedOrigin.y - visible.minY
        let neededHeightGrowth = Self.expandedRichSize.height - Self.calmCollapsedSize.height
        state.expandsUpward = spaceBelow < (neededHeightGrowth + 24)

        let spaceRight = visible.maxX - collapsedOrigin.x
        state.expandsLeftward = spaceRight < (Self.expandedRichSize.width + 16)
    }

    private func resizeForCurrentState() {
        guard let panel else { return }
        let currentFrame = panel.frame
        let targetSize = currentTargetSize
        guard abs(currentFrame.width - targetSize.width) > 0.5
            || abs(currentFrame.height - targetSize.height) > 0.5 else {
            return
        }

        // Center horizontally around current pill center unless near screen edge (Dynamic Island morph!)
        let newX: CGFloat
        if state.expandsLeftward {
            newX = currentFrame.maxX - targetSize.width
        } else {
            newX = currentFrame.midX - (targetSize.width / 2)
        }
        let newY = state.expandsUpward
            ? currentFrame.minY
            : (currentFrame.maxY - targetSize.height)

        let clampedOrigin = Self.clampOriginToScreens(NSPoint(x: newX, y: newY), size: targetSize)
        panel.setFrame(NSRect(origin: clampedOrigin, size: targetSize), display: true, animate: false)
    }

    // MARK: - Multi-Monitor Geometry Helpers (Default Top-Center Dynamic Island Anchor)

    private func resolvedInitialOrigin(for size: NSSize) -> NSPoint {
        if let savedAnchor = contextStore.savedWidgetOrigin() {
            let x = state.expandsLeftward
                ? (savedAnchor.x - (size.width - Self.calmCollapsedSize.width))
                : (savedAnchor.x + (Self.calmCollapsedSize.width - size.width) / 2)
            let y = state.expandsUpward
                ? savedAnchor.y
                : (savedAnchor.y - (size.height - Self.calmCollapsedSize.height))
            return Self.clampOriginToScreens(NSPoint(x: x, y: y), size: size)
        }
        return defaultOrigin(for: size)
    }

    private func defaultOrigin(for size: NSSize) -> NSPoint {
        let screen = NSScreen.main ?? NSScreen.screens.first
        let visible = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        // Top-center floating Dynamic Island position
        let x = visible.midX - (size.width / 2)
        let y = visible.maxY - size.height - 6
        return NSPoint(x: x, y: y)
    }

    private func persistAnchoredOrigin(from origin: NSPoint) {
        guard let panel else {
            contextStore.saveWidgetOrigin(origin)
            return
        }
        let anchorX: CGFloat
        if state.expandsLeftward {
            anchorX = origin.x + panel.frame.width - Self.calmCollapsedSize.width
        } else {
            anchorX = origin.x + (panel.frame.width - Self.calmCollapsedSize.width) / 2
        }
        let anchorY = state.expandsUpward
            ? origin.y
            : (origin.y + panel.frame.height - Self.calmCollapsedSize.height)
        contextStore.saveWidgetOrigin(NSPoint(x: anchorX, y: anchorY))
    }

    static func clampOriginToScreens(_ origin: NSPoint, size: NSSize) -> NSPoint {
        let screens = NSScreen.screens
        guard !screens.isEmpty else { return origin }
        let center = NSPoint(x: origin.x + size.width / 2, y: origin.y + size.height / 2)
        let targetScreen = screens.first(where: { $0.frame.contains(center) })
            ?? screens.min(by: { lhs, rhs in
                hypot(center.x - lhs.frame.midX, center.y - lhs.frame.midY)
                    < hypot(center.x - rhs.frame.midX, center.y - rhs.frame.midY)
            })
            ?? screens[0]

        let visible = targetScreen.visibleFrame
        let minX = visible.minX + 4
        let maxX = max(minX, visible.maxX - size.width - 4)
        let minY = visible.minY + 4
        let maxY = max(minY, visible.maxY - size.height - 4)
        return NSPoint(x: min(max(origin.x, minX), maxX), y: min(max(origin.y, minY), maxY))
    }
}

// MARK: - Real-Time Organic Audio Waveform (Pure SwiftUI Canvas, 20Hz RMS)

private struct MiniBoxLivingWaveform: View {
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
                    let envelope = sin(normIdx * .pi) // taller in center, tapered at edges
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

// MARK: - Living Capsule SwiftUI View (Prism Orbit Obsidian Glass Craft)

private struct MiniBoxLivingCapsuleView: View {
    let registry: MiniAppRegistry
    @Bindable var contextStore: MiniBoxAppContextStore
    @Bindable var tickerStore: TickerStore
    @Bindable var state: MiniBoxUniversalWidgetState

    let onHoverChanged: (Bool) -> Void
    let onDragStarted: () -> Void
    let onDragFinished: (NSPoint) -> Void
    let onPillClicked: () -> Void
    let onRequestFocus: () -> Void
    let onToggleVoice: () -> Void
    let onSubmitInput: () -> Void
    let onCommitCardAction: (TickerItem, TickerCardAction) -> Void
    let onSubmitInlineNote: () -> Void
    let onConfirmRoutedReply: () -> Void
    let onCancelRoutedReply: () -> Void
    let onUndoHUDControl: () -> Void
    let onTogglePin: () -> Void
    let onConfigureCurrentApp: () -> Void
    let onOpenPrism: () -> Void
    let onLaunchMiniApp: (String) -> Void
    let onOpenHub: () -> Void
    let onContentStateChanged: () -> Void

    @FocusState private var isBrainFieldFocused: Bool
    @FocusState private var isInlineNoteFocused: Bool
    @State private var hoveredToolID: String?
    @State private var hoveredTooltip: String?

    private static let obsidian = Color(red: 0.045, green: 0.05, blue: 0.075)
    private static let warmAmber = Color(red: 0.98, green: 0.72, blue: 0.26)
    private static let electricIndigo = Color(red: 0.44, green: 0.56, blue: 0.98)

    private var pendingItems: [TickerItem] {
        tickerStore.pendingActionItems
    }

    private var focusedPendingItem: TickerItem? {
        guard !pendingItems.isEmpty else { return nil }
        let idx = min(max(state.selectedPendingIndex, 0), pendingItems.count - 1)
        return pendingItems[idx]
    }

    private var activeAppLabel: String {
        if let profile = contextStore.activeProfile {
            return profile.appName
        }
        if !contextStore.lastExternalAppName.isEmpty {
            return contextStore.lastExternalAppName
        }
        return "Pronto"
    }

    private var activeAppIcon: NSImage? {
        guard !contextStore.lastExternalBundleID.isEmpty || contextStore.activeProfile != nil else {
            return nil
        }
        let path = contextStore.activeProfile?.appPath ?? contextStore.lastExternalAppPath
        let bundle = contextStore.activeProfile?.bundleIdentifier ?? contextStore.lastExternalBundleID
        return MiniBoxAppContextStore.appIcon(forPath: path, bundleIdentifier: bundle)
    }

    private var isListening: Bool {
        state.voiceController.state.isListening || state.voiceController.state == .requestingPermission
    }

    private var contentAlignment: Alignment {
        if state.expandsLeftward {
            return state.expandsUpward ? .bottomTrailing : .topTrailing
        }
        return state.expandsUpward ? .bottom : .top
    }

    var body: some View {
        Group {
            if state.isExpanded {
                expandedRibbon
                    .transition(.opacity.combined(with: .scale(scale: 0.96, anchor: state.expandsUpward ? .bottom : .top)))
            } else if let item = focusedPendingItem {
                liveDecisionPill(item: item)
                    .transition(.opacity)
            } else {
                calmWhisperPill
                    .transition(.opacity)
            }
        }
        .padding(.top, state.isExpanded ? 18 : 16)
        .padding(.bottom, state.isExpanded ? 26 : 28)
        .padding(.horizontal, 24)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: contentAlignment)
        .background(Color.clear)
        .onExitCommand {
            if isListening {
                onToggleVoice()
            } else if state.pendingConfirmation != nil {
                onCancelRoutedReply()
            } else if state.isExpanded {
                onPillClicked()
            }
        }
        .onHover { hovering in
            onHoverChanged(hovering)
        }
        .onChange(of: state.inputFocusTrigger) { _, _ in
            isBrainFieldFocused = true
        }
        .onChange(of: pendingItems.count) { _, newCount in
            if newCount == 0 {
                state.selectedPendingIndex = 0
            } else if state.selectedPendingIndex >= newCount {
                state.selectedPendingIndex = newCount - 1
            }
            onContentStateChanged()
        }
        .onChange(of: state.inlineInputAction != nil) { _, active in
            if active {
                isInlineNoteFocused = true
            }
        }
    }

    // MARK: - State 1: Calm Whisper Pill (34pt, Effortlessly Draggable Per-App Pill)

    private var calmWhisperPill: some View {
        HStack(spacing: 7) {
            // Subtle 6-dot drag grip affordance
            gripDots(opacity: state.isDragging ? 0.72 : 0.30)
                .allowsHitTesting(false)

            if let icon = activeAppIcon {
                Image(nsImage: icon)
                    .resizable()
                    .interpolation(.high)
                    .frame(width: 14, height: 14)
                    .clipShape(RoundedRectangle(cornerRadius: 3.5, style: .continuous))
                    .allowsHitTesting(false)
            } else {
                Circle()
                    .fill(contextStore.activeProfile?.enableDND == true
                          ? Color(red: 0.68, green: 0.56, blue: 0.98)
                          : Self.electricIndigo.opacity(0.88))
                    .frame(width: 6, height: 6)
                    .shadow(color: Self.electricIndigo.opacity(0.5), radius: 3)
                    .allowsHitTesting(false)
            }

            Text(activeAppLabel)
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundStyle(.white.opacity(0.90))
                .lineLimit(1)
                .allowsHitTesting(false)

            if contextStore.activeProfile?.enableDND == true {
                Text("DND")
                    .font(.system(size: 8.5, weight: .bold, design: .monospaced))
                    .foregroundStyle(Color(red: 0.76, green: 0.66, blue: 1.0))
                    .padding(.horizontal, 5)
                    .padding(.vertical, 1.5)
                    .background(Capsule().fill(Color(red: 0.68, green: 0.56, blue: 0.98).opacity(0.18)))
                    .allowsHitTesting(false)
            } else if contextStore.activeDefaultWorkspacePath != nil {
                Circle()
                    .fill(Color(red: 0.34, green: 0.85, blue: 0.56))
                    .frame(width: 5, height: 5)
                    .allowsHitTesting(false)
            }

            Spacer(minLength: 4)

            Button(action: onToggleVoice) {
                Image(systemName: "mic")
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(.white.opacity(hoveredToolID == "pill.mic" ? 0.96 : 0.52))
                    .frame(width: 22, height: 22)
                    .background(
                        Circle().fill(hoveredToolID == "pill.mic" ? Color.white.opacity(0.12) : Color.clear)
                    )
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .onHover { hoveredToolID = $0 ? "pill.mic" : nil }
            .help("Falar agora (⌥⇧V)")
        }
        .padding(.leading, 10)
        .padding(.trailing, 6)
        .frame(height: 34)
        .frame(minWidth: 186, maxWidth: 232)
        .background {
            ZStack {
                orbitGlass(cornerRadius: 17, accentState: .calm)
                    .allowsHitTesting(false)
                MiniBoxUniversalDragHandle(
                    onDragStarted: onDragStarted,
                    onDragFinished: onDragFinished,
                    onClick: onPillClicked
                )
            }
        }
        .contentShape(Capsule())
    }

    // MARK: - State 2: Live Decision Pill (38pt, Inline 1-Click Action + Drag Anywhere)

    private func liveDecisionPill(item: TickerItem) -> some View {
        let primaryAction = item.interaction?.actions.first
        return HStack(spacing: 8) {
            gripDots(opacity: state.isDragging ? 0.72 : 0.30)
                .allowsHitTesting(false)

            Circle()
                .fill(Self.warmAmber)
                .frame(width: 6, height: 6)
                .shadow(color: Self.warmAmber.opacity(0.65), radius: 4)
                .allowsHitTesting(false)

            Text(item.text)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(.white.opacity(0.95))
                .lineLimit(1)
                .truncationMode(.tail)
                .allowsHitTesting(false)

            if pendingItems.count > 1 {
                Text("+\(pendingItems.count - 1)")
                    .font(.system(size: 10, weight: .semibold, design: .monospaced))
                    .foregroundStyle(.white.opacity(0.48))
                    .allowsHitTesting(false)
            }

            Spacer(minLength: 4)

            if let primaryAction {
                Button {
                    onCommitCardAction(item, primaryAction)
                } label: {
                    Text(primaryAction.label)
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(Color(red: 0.05, green: 0.06, blue: 0.09))
                        .lineLimit(1)
                        .padding(.horizontal, 10)
                        .frame(height: 24)
                        .background(Capsule().fill(Color.white.opacity(0.94)))
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.leading, 11)
        .padding(.trailing, 7)
        .frame(height: 38)
        .frame(maxWidth: 368)
        .background {
            ZStack {
                orbitGlass(cornerRadius: 19, accentState: .decision)
                    .allowsHitTesting(false)
                MiniBoxUniversalDragHandle(
                    onDragStarted: onDragStarted,
                    onDragFinished: onDragFinished,
                    onClick: onPillClicked
                )
            }
        }
        .contentShape(Capsule())
    }

    // MARK: - State 3 & 4: Unified Command & Decision Ribbon (Prism Orbit Glass + Full Drag Header)

    private var expandedRibbon: some View {
        let accentMode: CapsuleGlassAccent = isListening
            ? .voice
            : ((focusedPendingItem != nil || state.pendingConfirmation != nil) ? .decision : .calm)

        return VStack(alignment: .leading, spacing: 0) {
            // ROW 0: Dedicated 30pt Draggable Per-App Header Bar (grab anywhere on bar to move at 120Hz!)
            ZStack {
                MiniBoxUniversalDragHandle(
                    onDragStarted: onDragStarted,
                    onDragFinished: onDragFinished,
                    onClick: {}
                )

                // Centered tactile Obsidian grabber pill
                Capsule()
                    .fill(Color.white.opacity(state.isDragging ? 0.55 : 0.20))
                    .frame(width: 28, height: 3)
                    .allowsHitTesting(false)

                HStack(spacing: 7) {
                    gripDots(opacity: state.isDragging ? 0.80 : 0.36)
                        .allowsHitTesting(false)

                    // Per-app identity badge (click to configure this app's profile)
                    Button(action: onConfigureCurrentApp) {
                        HStack(spacing: 5) {
                            if let icon = activeAppIcon {
                                Image(nsImage: icon)
                                    .resizable()
                                    .interpolation(.high)
                                    .frame(width: 13, height: 13)
                                    .clipShape(RoundedRectangle(cornerRadius: 3, style: .continuous))
                            } else {
                                Image(systemName: "app.dashed")
                                    .font(.system(size: 10, weight: .semibold))
                                    .foregroundStyle(.white.opacity(0.55))
                            }
                            Text(activeAppLabel)
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(.white.opacity(0.84))
                                .lineLimit(1)

                            if let folder = contextStore.activeDefaultWorkspacePath {
                                Text("· \(URL(fileURLWithPath: folder).lastPathComponent)")
                                    .font(.system(size: 10, weight: .medium, design: .monospaced))
                                    .foregroundStyle(Color(red: 0.48, green: 0.88, blue: 0.66).opacity(0.88))
                                    .lineLimit(1)
                            }
                            if contextStore.activeProfile?.enableDND == true {
                                Text("DND")
                                    .font(.system(size: 8.5, weight: .bold, design: .monospaced))
                                    .foregroundStyle(Color(red: 0.76, green: 0.66, blue: 1.0))
                                    .padding(.horizontal, 4.5)
                                    .padding(.vertical, 1)
                                    .background(Capsule().fill(Color(red: 0.68, green: 0.56, blue: 0.98).opacity(0.20)))
                            }
                        }
                        .padding(.horizontal, 6)
                        .padding(.vertical, 3)
                        .background(
                            Capsule().fill(hoveredToolID == "head.app" ? Color.white.opacity(0.10) : Color.clear)
                        )
                        .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .onHover { hovering in
                        withAnimation(.easeOut(duration: 0.1)) {
                            hoveredToolID = hovering ? "head.app" : nil
                            hoveredTooltip = hovering ? "Configurar regras de \(activeAppLabel) (pasta, DND, HUD)" : nil
                        }
                    }
                    .help("Configurar perfil de \(activeAppLabel)")

                    Spacer(minLength: 42)

                    HStack(spacing: 2) {
                        whisperIcon(
                            contextStore.universalWidgetPinned ? "pin.fill" : "pin",
                            id: "head.pin",
                            isActive: contextStore.universalWidgetPinned,
                            help: contextStore.universalWidgetPinned ? "Desafixar cápsula (voltar auto-hide)" : "Fixar cápsula sempre aberta",
                            action: onTogglePin
                        )
                        whisperIcon(
                            "chevron.up",
                            id: "head.collapse",
                            help: "Recolher cápsula (Esc)",
                            action: onPillClicked
                        )
                    }
                }
                .padding(.horizontal, 10)
            }
            .frame(height: 30)

            hairlineDivider

            // ROW 1: Single Living Brain Bar (Unified Voice + Text)
            HStack(spacing: 10) {
                if isListening {
                    MiniBoxLivingWaveform(
                        level: state.voiceController.audioLevel,
                        isListening: state.voiceController.state.isListening
                    )
                } else {
                    Circle()
                        .fill(focusedPendingItem != nil ? Self.warmAmber : Self.electricIndigo)
                        .frame(width: 7, height: 7)
                        .shadow(color: (focusedPendingItem != nil ? Self.warmAmber : Self.electricIndigo).opacity(0.55), radius: 4)
                }

                ZStack(alignment: .leading) {
                    if state.inputText.isEmpty {
                        Text(brainPlaceholder)
                            .font(.system(size: 13.5, weight: .regular))
                            .foregroundStyle(Color.white.opacity(0.46))
                            .lineLimit(1)
                            .allowsHitTesting(false)
                    }
                    TextField("", text: $state.inputText)
                        .textFieldStyle(.plain)
                        .font(.system(size: 13.5, weight: .regular))
                        .foregroundStyle(.white.opacity(0.96))
                        .focused($isBrainFieldFocused)
                        .onTapGesture {
                            onRequestFocus()
                        }
                        .onSubmit {
                            onSubmitInput()
                        }
                }

                if isListening {
                    Button {
                        state.voiceController.toggleLanguage()
                    } label: {
                        Text(state.voiceController.language.shortLabel)
                            .font(.system(size: 9.5, weight: .semibold, design: .monospaced))
                            .foregroundStyle(.white.opacity(0.76))
                            .padding(.horizontal, 6)
                            .padding(.vertical, 3)
                            .background(Capsule().fill(Color.white.opacity(0.10)))
                    }
                    .buttonStyle(.plain)
                    .onHover { hovering in
                        withAnimation(.easeOut(duration: 0.1)) {
                            hoveredTooltip = hovering ? "Alternar idioma de voz (PT / EN)" : nil
                        }
                    }
                    .help("Alternar idioma PT / EN")
                }

                Button(action: onToggleVoice) {
                    Image(systemName: isListening ? "stop.fill" : "mic")
                        .font(.system(size: isListening ? 10 : 12.5, weight: .semibold))
                        .foregroundStyle(isListening ? .white : .white.opacity(hoveredToolID == "bar.mic" ? 0.95 : 0.56))
                        .frame(width: 26, height: 26)
                        .background(
                            Circle().fill(
                                isListening
                                    ? Color(red: 0.95, green: 0.34, blue: 0.30).opacity(0.88)
                                    : Color.white.opacity(hoveredToolID == "bar.mic" ? 0.12 : 0.05)
                            )
                        )
                }
                .buttonStyle(.plain)
                .onHover { hovering in
                    withAnimation(.easeOut(duration: 0.1)) {
                        hoveredToolID = hovering ? "bar.mic" : nil
                        hoveredTooltip = hovering ? (isListening ? "Parar e enviar voz" : "Falar por voz (PT/EN) · ⌥⇧V") : nil
                    }
                }
                .help(isListening ? "Parar e enviar" : "Falar (⌥⇧V)")

                if !state.inputText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    Button(action: onSubmitInput) {
                        Image(systemName: "arrow.up")
                            .font(.system(size: 11, weight: .bold))
                            .foregroundStyle(Color(red: 0.05, green: 0.06, blue: 0.09))
                            .frame(width: 24, height: 24)
                            .background(Circle().fill(Color.white.opacity(0.94)))
                    }
                    .buttonStyle(.plain)
                    .onHover { hovering in
                        withAnimation(.easeOut(duration: 0.1)) {
                            hoveredTooltip = hovering ? "Enviar comando · Return" : nil
                        }
                    }
                    .help("Enviar (Return)")
                }
            }
            .padding(.horizontal, 14)
            .padding(.top, 4)
            .padding(.bottom, 12)

            // ROW 2: Contextual Live Slot (ONLY shown when genuinely active!)
            if let voiceErr = state.voiceController.state.errorMessage {
                hairlineDivider
                HStack(spacing: 8) {
                    Image(systemName: "mic.slash")
                        .font(.system(size: 11))
                        .foregroundStyle(Self.warmAmber)
                    Text(voiceErr)
                        .font(.system(size: 11))
                        .foregroundStyle(.white.opacity(0.80))
                        .lineLimit(2)
                    Spacer()
                    Button {
                        state.voiceController.clearError()
                        onContentStateChanged()
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 9.5, weight: .semibold))
                            .foregroundStyle(.white.opacity(0.45))
                    }
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 9)
            } else if let confirm = state.pendingConfirmation {
                hairlineDivider
                confirmationPreviewSlot(confirm)
            } else if let inline = state.inlineInputAction {
                hairlineDivider
                inlineNoteInputSlot(inline)
            } else if let undo = state.undoBanner {
                hairlineDivider
                HStack(spacing: 8) {
                    Circle().fill(Self.electricIndigo).frame(width: 5.5, height: 5.5)
                    Text(undo.summary)
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(.white.opacity(0.88))
                        .lineLimit(1)
                    Spacer()
                    Button("Desfazer", action: onUndoHUDControl)
                        .buttonStyle(.plain)
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.92))
                        .padding(.horizontal, 9)
                        .padding(.vertical, 4)
                        .background(Capsule().fill(Color.white.opacity(0.12)))
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 9)
            } else if let receipt = state.receiptMessage {
                hairlineDivider
                HStack(spacing: 7) {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 11.5))
                        .foregroundStyle(Color(red: 0.34, green: 0.85, blue: 0.56))
                    Text(receipt)
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(.white.opacity(0.88))
                    Spacer()
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 9)
            } else if let item = focusedPendingItem {
                hairlineDivider
                pendingDecisionSlot(item)
            }

            // ROW 3: Quiet Whisper Footer (Left slot shows hover tooltip or drag/context cue; entire empty area is draggable)
            hairlineDivider
            HStack(spacing: 8) {
                if let tip = hoveredTooltip {
                    Text(tip)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.white.opacity(0.88))
                        .lineLimit(1)
                        .transition(.opacity)
                        .allowsHitTesting(false)
                } else {
                    HStack(spacing: 5) {
                        Image(systemName: "arrow.up.and.down.and.arrow.left.and.right")
                            .font(.system(size: 9, weight: .medium))
                            .foregroundStyle(.white.opacity(0.32))
                        Text("Arraste a barra para mover · ⌥⇧V voz")
                            .font(.system(size: 10.5, weight: .regular))
                            .foregroundStyle(.white.opacity(0.40))
                            .lineLimit(1)
                    }
                    .allowsHitTesting(false)
                }

                Spacer(minLength: 8)

                HStack(spacing: 3) {
                    whisperIcon("diamond", id: "foot.prism", help: "Abrir Prism / ⚡ Pi · ⌥⇧Space", action: onOpenPrism)
                    whisperIcon("dot.radiowaves.left.and.right", id: "foot.ticker", help: "Alternar Ticker HUD · ⌥⇧⌘T") {
                        onLaunchMiniApp("ticker")
                    }
                    whisperIcon("camera.viewfinder", id: "foot.snap", help: "Capturar tela (SnapShot) · ⌘⇧X") {
                        onLaunchMiniApp("snapshot")
                    }
                    whisperIcon("slider.horizontal.3", id: "foot.appcfg", help: "Regras por App (\(activeAppLabel))", action: onConfigureCurrentApp)
                    whisperIcon("square.grid.2x2", id: "foot.hub", help: "Abrir MiniBox Hub · ⌘⇧M", action: onOpenHub)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
        }
        .frame(width: 460)
        .background {
            ZStack {
                orbitGlass(cornerRadius: 18, accentState: accentMode)
                    .allowsHitTesting(false)
                MiniBoxUniversalDragHandle(
                    onDragStarted: onDragStarted,
                    onDragFinished: onDragFinished,
                    onClick: {}
                )
            }
        }
    }

    private var brainPlaceholder: String {
        if isListening {
            return "Ouvindo (\(state.voiceController.language.shortLabel))…"
        }
        if let item = focusedPendingItem {
            let src = item.interaction?.provenance ?? item.source
            return "Responder \(src) ou perguntar algo…"
        }
        return "Fale ou digite para qualquer IA…"
    }

    // MARK: - Inline Contextual Slots

    private func pendingDecisionSlot(_ item: TickerItem) -> some View {
        let actions = item.interaction?.actions ?? []
        let source = item.interaction?.provenance.isEmpty == false ? item.interaction!.provenance : item.source

        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Text(source)
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(Self.warmAmber.opacity(0.92))
                Text("· #\(item.channel)")
                    .font(.system(size: 10.5))
                    .foregroundStyle(.white.opacity(0.38))

                Spacer()

                if pendingItems.count > 1 {
                    HStack(spacing: 4) {
                        Button {
                            state.selectedPendingIndex = (state.selectedPendingIndex - 1 + pendingItems.count) % pendingItems.count
                        } label: {
                            Image(systemName: "chevron.left")
                                .font(.system(size: 9.5, weight: .semibold))
                                .foregroundStyle(.white.opacity(0.5))
                                .frame(width: 18, height: 18)
                        }
                        .buttonStyle(.plain)

                        Text("\(min(state.selectedPendingIndex + 1, pendingItems.count))/\(pendingItems.count)")
                            .font(.system(size: 10, weight: .medium, design: .monospaced))
                            .foregroundStyle(.white.opacity(0.48))

                        Button {
                            state.selectedPendingIndex = (state.selectedPendingIndex + 1) % pendingItems.count
                        } label: {
                            Image(systemName: "chevron.right")
                                .font(.system(size: 9.5, weight: .semibold))
                                .foregroundStyle(.white.opacity(0.5))
                                .frame(width: 18, height: 18)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }

            Text(item.text)
                .font(.system(size: 12.5, weight: .medium))
                .foregroundStyle(.white.opacity(0.94))
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)

            if !actions.isEmpty {
                HStack(spacing: 6) {
                    ForEach(Array(actions.prefix(3).enumerated()), id: \.element.id) { index, action in
                        let isPrimary = index == 0 && action.style != .destructive
                        Button {
                            onCommitCardAction(item, action)
                        } label: {
                            Text(action.label)
                                .font(.system(size: 11, weight: isPrimary ? .semibold : .medium))
                                .foregroundStyle(
                                    isPrimary
                                        ? Color(red: 0.05, green: 0.06, blue: 0.09)
                                        : (action.style == .destructive
                                            ? Color(red: 1.0, green: 0.56, blue: 0.52)
                                            : Color.white.opacity(0.84))
                                )
                                .lineLimit(1)
                                .padding(.horizontal, 11)
                                .frame(height: 25)
                                .background(
                                    Capsule().fill(
                                        isPrimary
                                            ? Color.white.opacity(0.94)
                                            : Color.white.opacity(0.08)
                                    )
                                )
                        }
                        .buttonStyle(.plain)
                    }
                    Spacer(minLength: 0)
                }
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 11)
    }

    private func confirmationPreviewSlot(_ confirm: MiniBoxCapsulePendingConfirmation) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Text("Confirmar resposta · \(confirm.sourceName)")
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(Self.warmAmber)
                Spacer()
                Text(confirm.actionLabel)
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.92))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 2)
                    .background(Capsule().fill(Color.white.opacity(0.12)))
            }

            Text(confirm.headline)
                .font(.system(size: 11.5))
                .foregroundStyle(.white.opacity(0.62))
                .lineLimit(1)

            if confirm.requiresInput || !confirm.note.isEmpty {
                TextField("Nota para o agente…", text: Binding(
                    get: { state.pendingConfirmation?.note ?? "" },
                    set: { state.pendingConfirmation?.note = $0 }
                ))
                .textFieldStyle(.plain)
                .font(.system(size: 12))
                .foregroundStyle(.white.opacity(0.94))
                .padding(.horizontal, 9)
                .padding(.vertical, 6)
                .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.white.opacity(0.07)))
                .onSubmit { onConfirmRoutedReply() }
            }

            HStack(spacing: 8) {
                Button(action: onConfirmRoutedReply) {
                    Text("Confirmar ↩")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(Color(red: 0.05, green: 0.06, blue: 0.09))
                        .padding(.horizontal, 11)
                        .frame(height: 25)
                        .background(Capsule().fill(Color.white.opacity(0.94)))
                }
                .buttonStyle(.plain)

                Button("Cancelar", action: onCancelRoutedReply)
                    .buttonStyle(.plain)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.white.opacity(0.62))
                Spacer()
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }

    private func inlineNoteInputSlot(_ inline: (itemID: UUID, interactionID: String, actionID: String, actionLabel: String)) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(inline.actionLabel)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(Self.warmAmber)
                Spacer()
                Button("Cancelar") {
                    state.inlineInputAction = nil
                    state.inlineNoteText = ""
                    onContentStateChanged()
                }
                .buttonStyle(.plain)
                .font(.system(size: 10.5))
                .foregroundStyle(.white.opacity(0.52))
            }

            HStack(spacing: 8) {
                TextField("Digite a nota para o agente…", text: $state.inlineNoteText)
                    .textFieldStyle(.plain)
                    .font(.system(size: 12))
                    .foregroundStyle(.white)
                    .focused($isInlineNoteFocused)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 6)
                    .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.white.opacity(0.08)))
                    .onSubmit { onSubmitInlineNote() }

                Button(action: onSubmitInlineNote) {
                    Text("Enviar")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(Color(red: 0.05, green: 0.06, blue: 0.09))
                        .padding(.horizontal, 11)
                        .frame(height: 26)
                        .background(Capsule().fill(Color.white.opacity(0.94)))
                }
                .buttonStyle(.plain)
                .disabled(state.inlineNoteText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }

    // MARK: - Prism Orbit Glass Materiality & Micro-Chrome

    private enum CapsuleGlassAccent {
        case calm
        case decision
        case voice
    }

    private var hairlineDivider: some View {
        Rectangle()
            .fill(Color.white.opacity(0.08))
            .frame(height: 0.75)
            .padding(.horizontal, 14)
            .allowsHitTesting(false)
    }

    private func gripDots(opacity: Double) -> some View {
        VStack(spacing: 2.5) {
            ForEach(0..<3, id: \.self) { _ in
                HStack(spacing: 2.5) {
                    Circle().frame(width: 2.2, height: 2.2)
                    Circle().frame(width: 2.2, height: 2.2)
                }
            }
        }
        .foregroundStyle(Color.white.opacity(opacity))
        .frame(width: 10, height: 14)
    }

    private func whisperIcon(
        _ symbol: String,
        id: String,
        isActive: Bool = false,
        help: String,
        action: @escaping () -> Void
    ) -> some View {
        let hovered = hoveredToolID == id
        return Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(
                    isActive
                        ? Self.warmAmber
                        : Color.white.opacity(hovered ? 0.92 : 0.44)
                )
                .frame(width: 24, height: 22)
                .background(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(hovered ? Color.white.opacity(0.09) : Color.clear)
                )
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            withAnimation(.easeOut(duration: 0.1)) {
                hoveredToolID = hovering ? id : nil
                hoveredTooltip = hovering ? help : nil
            }
        }
        .help(help)
    }

    private func orbitGlass(cornerRadius: CGFloat, accentState: CapsuleGlassAccent) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        let ambientTint: Color = {
            switch accentState {
            case .calm: return Self.electricIndigo
            case .decision: return Self.warmAmber
            case .voice: return Color(red: 0.96, green: 0.40, blue: 0.36)
            }
        }()
        let borderColors: [Color] = {
            switch accentState {
            case .calm:
                return [.white.opacity(0.24), .white.opacity(0.09), .white.opacity(0.04)]
            case .decision:
                return [Self.warmAmber.opacity(0.48), .white.opacity(0.15), .white.opacity(0.06)]
            case .voice:
                return [Color(red: 0.98, green: 0.45, blue: 0.40).opacity(0.62), Self.electricIndigo.opacity(0.28), .white.opacity(0.08)]
            }
        }()

        return ZStack {
            VisualEffectBlur(material: .hudWindow, blendingMode: .behindWindow)
            Self.obsidian.opacity(0.80)
            LinearGradient(
                colors: [
                    Color.white.opacity(0.08),
                    Color.white.opacity(0.01),
                    ambientTint.opacity(0.06)
                ],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
        }
        .clipShape(shape)
        .overlay(
            shape
                .strokeBorder(
                    LinearGradient(
                        colors: borderColors,
                        startPoint: UnitPoint(x: 0.18, y: 0),
                        endPoint: UnitPoint(x: 0.82, y: 1)
                    ),
                    lineWidth: accentState == .calm ? 0.8 : 0.95
                )
                .allowsHitTesting(false)
        )
        .overlay(alignment: .top) {
            LinearGradient(
                colors: [.white.opacity(0), .white.opacity(0.24), .white.opacity(0)],
                startPoint: .leading,
                endPoint: .trailing
            )
            .frame(height: 1)
            .padding(.horizontal, 18)
            .padding(.top, 0.5)
            .allowsHitTesting(false)
        }
        .shadow(color: .black.opacity(0.46), radius: 18, x: 0, y: 10)
        .shadow(color: .black.opacity(0.22), radius: 3, x: 0, y: 1)
    }
}
