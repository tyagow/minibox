import MiniBoxCore
import SwiftUI

extension TickerMiniApp: MiniBoxTickerSurfaceBridge {
    public var feedSnapshot: MiniBoxTickerFeedSnapshot {
        .init(total: store.activeItems.count, pending: store.pendingActionItems.count)
    }

    public func setDetached(_ detached: Bool) {
        if detached { hudController.showHUD(userInitiated: true) }
        else { hudController.hideHUD(preservingEditing: hudController.state.expanded && hudController.state.isUserEditing) }
    }

    public func makeRail() -> AnyView { AnyView(TickerSurfaceView(controller: hudController, floating: false)) }
}

extension TickerHUDController {
    var visibleItems: [TickerItem] {
        if showingOutside { return store.pendingActionItems }
        let visible = store.visibleItems(mutedChannels: config.mutedChannels, focusFilter: config.focusFilter)
        return MiniBoxSurfaceFilter.apply(state.pinnedFilters, to: visible).filter {
            !state.muteInformational || $0.hasPendingInteraction || $0.priority != .normal || $0.isPinned
        }
    }

    var outside: [TickerItem] {
        let visible = Set(visibleItems.map(\.id))
        return store.pendingActionItems.filter { !visible.contains($0.id) }
    }

    func revealOutside() {
        let hidden = outside
        guard let first = hidden.first else { return }
        if commandOpen { closeCommand() }
        closeDetail()
        showingOutside = true
        expandTemporarily()
        if hidden.count == 1 { open(first) }
    }

    func openPendingDecision(_ item: TickerItem) {
        if bus.isPrismTickerVisible {
            if commandOpen { closeCommand() }
            bus.dock()
            open(item)
        } else {
            showHUDForIncomingDecision(item, userInitiated: true)
        }
    }

    /// A card the app opened by itself is not "read": the sender would see a false "viewed" and habits would be wrong.
    func open(_ item: TickerItem, byUser: Bool = true) {
        guard let current = store.activeItems.first(where: { $0.id == item.id }) else { closeDetail(); return }
        if incomingDecisionID == item.id { incomingDecisionID = nil }
        selectionGeneration += 1
        decisionVoice.stopListening(commitFinal: false)
        expandTemporarily()
        if byUser, let interaction = current.interaction, current.streamID == nil, interaction.status == .pending {
            TickerResponseBroker.shared.markViewed(interactionID: interaction.interactionID, store: store)
        }
        guard let current = store.items.first(where: { $0.id == item.id }) else { return }
        var queue = visibleItems
        if !queue.contains(where: { $0.id == item.id }) { queue.insert(current, at: 0) }
        frozenItems = queue
        state.select(current.id, userInitiated: true)
        state.isUserEditing = true
        detailChanges = reads.open(current)
        if byUser, !current.isRead { store.markRead(id: current.id) }
    }

    func didRespond(to id: UUID) {
        guard let updated = store.items.first(where: { $0.id == id }) else { closeDetail(); return }
        frozenItems = frozenItems?.map { $0.id == id ? updated : $0 }
        if !commandOpen { finishEditing() }
    }

    func closeDetail() {
        selectionGeneration += 1
        decisionVoice.stopListening(commitFinal: false)
        state.select(nil, userInitiated: true)
        detailChanges = []
        showingOutside = false
        if !commandOpen {
            restoreTemporaryFrame()
            resume()
        }
    }

    var focusedDecision: TickerItem? {
        frozenItems?.first { $0.id == state.selectedItemID && $0.hasPendingInteraction && $0.streamID == nil }
    }

    var hasUnsavedUserDraft: Bool {
        if commandOpen { return true }
        guard let item = focusedDecision else { return false }
        let draft = store.decisions.draft(for: item)
        return !draft.inputText.isEmpty || draft.hasUnconfirmedObserverDraft || draft.isDictating ||
            !draft.observerQuestion.isEmpty
    }

    var incomingDecision: TickerItem? {
        guard let incomingDecisionID else { return nil }
        return store.pendingActionItems.first { $0.id == incomingDecisionID }
    }

    func toggleVoice() {
        if let item = focusedDecision {
            expandTemporarily()
            store.decisions.draft(for: item).toggleVoice(for: item, using: decisionVoice)
        } else {
            openCommand()
            voice.toggleListening()
        }
    }

    func openCommand() {
        selectionGeneration += 1
        expandTemporarily()
        if frozenItems == nil { frozenItems = visibleItems }
        state.isUserEditing = true
        commandOpen = true
    }

    func closeCommand() {
        voice.stopListening(commitFinal: false)
        commandOpen = false
        if state.selectedItemID == nil {
            restoreTemporaryFrame()
            resume()
        }
    }

    func changeFilters(_ filters: [MiniBoxSurfaceFilter], mute: Bool? = nil) {
        closeDetail()
        state.pinnedFilters = filters
        if let mute { state.muteInformational = mute }
    }

    func pin(_ filter: MiniBoxSurfaceFilter) {
        if !state.pinnedFilters.contains(filter) { changeFilters(state.pinnedFilters + [filter]) }
    }

    func sendCommand() {
        let text = command.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        // A local zoom is safe during a draft. Keep the selection and all reply state intact.
        if state.selectedItemID != nil, let sizing = TickerHUDCommand.sizing(text, currentScale: config.readingScale) {
            command = ""
            closeCommand()
            applyCommand(sizing)
            return
        }
        let items = frozenItems ?? visibleItems
        let item = items.first { $0.id == state.selectedItemID } ?? items.first(where: \.hasPendingInteraction)
        guard let routeCommand else {
            returnCommand(text, reason: "O Prism ainda não está conectado ao Ticker")
            return
        }
        command = ""
        closeCommand()
        let generation = selectionGeneration
        Task { await routeCommand(text, item, generation) }
    }

    /// Applies one command and keeps the previous values for "Desfazer comando".
    public func applyCommand(_ command: TickerHUDCommand, userInitiated: Bool = true) {
        commandUndo = .init(config: config, urgency: urgency,
                            presentation: command.presentation == nil ? nil : presentation)
        command.applyPreferences(config: config, urgency: urgency)
        if let target = command.presentation {
            if userInitiated { closeDetail() }
            present(target, userInitiated: userInitiated)
        }
        if let isVisible = command.isVisible {
            if isVisible { showHUD(userInitiated: userInitiated) } else { hideHUD() }
        }
    }

    public func prepareReply(_ item: TickerItem, actionID: String, note: String) {
        guard let current = store.item(interactionID: item.interaction?.interactionID ?? ""),
              TickerDecisionSession.Key(current) == TickerDecisionSession.Key(item),
              let action = current.interaction?.actions.first(where: { $0.id == actionID }) else { return }
        open(current)
        guard let current = store.items.first(where: { $0.id == item.id }) else { return }
        let draft = store.decisions.draft(for: current)
        guard draft.inputText.isEmpty else { return }
        draft.prepare(.init(actionID: action.id, note: note, confidenceLabel: "Sugestão"), for: current)
    }

    func undoCommand() {
        guard let undo = commandUndo else { return }
        commandUndo = nil
        undo.restore(config: config, urgency: urgency)
        if let previous = undo.presentation {
            closeDetail()
            present(previous)
        }
    }
}
