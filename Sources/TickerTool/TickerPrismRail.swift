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
        return MiniBoxSurfaceFilter.apply(state.pinnedFilters, to: visible)
            .map { (item: $0, place: reader.placement($0).rawValue) }
            .sorted { a, b in
                if a.place != b.place { return a.place < b.place }
                if a.item.isPinned != b.item.isPinned { return a.item.isPinned }
                if a.item.hasPendingInteraction != b.item.hasPendingInteraction { return a.item.hasPendingInteraction }
                return a.item.updatedAt > b.item.updatedAt
            }.map(\.item)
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
        if commandOpen { closeCommand() }
        if bus.isPrismTickerVisible { bus.dock() } else if !isVisible { showHUD(userInitiated: true) }
        open(item)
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
        if byUser, !current.isRead { store.markRead(id: current.id) }
    }

    func didRespond(to id: UUID) {
        guard let updated = store.items.first(where: { $0.id == id }) else { closeDetail(); return }
        frozenItems = frozenItems?.map { $0.id == id ? updated : $0 }
        showReceipt(of: id)
        if !commandOpen { finishEditing() }
    }

    /// The open list is frozen to protect what the user is writing. Once a card is answered there is nothing to protect,
    /// so the agent's next message appears in place instead of behind the old one.
    func refreshAnswered(_ item: TickerItem) {
        guard let index = frozenItems?.firstIndex(where: { $0.id == item.id }),
              frozenItems?[index].hasPendingInteraction == false else { return }
        frozenItems?[index] = item
        if state.selectedItemID == item.id, focusedDecision != nil { state.isUserEditing = true }
    }

    func closeDetail() {
        selectionGeneration += 1
        decisionVoice.stopListening(commitFinal: false)
        state.select(nil, userInitiated: true)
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
        // A verdict that arrives after the alert wins: noise leaves the bar by itself.
        return store.activeItems.first {
            $0.id == incomingDecisionID && ($0.hasPendingInteraction || !$0.isRead)
                && reader.placement($0) != .filtered
        }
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

    func changeFilters(_ filters: [MiniBoxSurfaceFilter]) {
        closeDetail()
        state.pinnedFilters = filters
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

    /// One click: the agent gets the list of what is missing, as an answer that approves nothing.
    @discardableResult
    func askForContext(_ item: TickerItem) -> Bool {
        guard let current = store.items.first(where: { $0.id == item.id }), current.hasPendingInteraction,
              current.streamID == nil, let interaction = current.interaction else { return false }
        let missing = reader.reading(for: current)?.missing ?? []
        let note = "Ainda não decidi. Faltam dados: "
            + (missing.isEmpty ? "o que muda, o impacto, o risco e como desfazer" : missing.joined(separator: "; ")) + "."
        guard case .committed = TickerResponseBroker.shared.commitResponse(
            interactionID: interaction.interactionID, actionID: TickerCardAction.needMoreContext.id, inputText: note, store: store)
        else { return false }
        didRespond(to: item.id)
        return true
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
