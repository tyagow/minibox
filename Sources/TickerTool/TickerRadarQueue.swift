import MiniBoxCore
import SwiftUI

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

    /// The rows on screen, in screen order.
    var queue: [TickerItem] {
        let items = frozenItems ?? visibleItems
        let shown: (TickerItem) -> Bool = { [self] in showFiltered || reader.placement($0) != .filtered }
        switch presentation {
        case .bar: return items.filter(shown)
        case .list: return groups(by: layout.listGrouping, items.filter(shown)).flatMap(\.items)
        case .columns: return groups(by: layout.columnGrouping, items.filter(shown)).flatMap(\.items)
        case .focus, .paths: return decisions
        case .recap: return recap.lanes.flatMap(\.items)
        case .filter: return items.filter { reader.placement($0) == .filtered }
        }
    }

    func groups(by grouping: TickerRadarGrouping, _ items: [TickerItem]) -> [TickerRadarGroup] {
        TickerRadarGroup.make(items, by: grouping, place: reader.placement)
    }

    /// What needs the user. The open one stays until the user moves on, also after the answer.
    var decisions: [TickerItem] {
        (frozenItems ?? visibleItems).filter { reader.placement($0) == .needsYou || $0.id == state.selectedItemID }
    }

    var recap: TickerRecap { TickerRecap(frozenItems ?? visibleItems, minutes: layout.recapMinutes, place: reader.placement) }

    var hint: TickerRadarHint? {
        let items = visibleItems
        let waiting = items.filter { reader.placement($0) == .needsYou }
        let cut = items.filter { reader.placement($0) == .filtered && $0.priority != .normal }
        return .pick(layout: layout, waitingAgents: Set(waiting.map(\.source)).count, waiting: waiting.count, filteredUrgent: cut.count)
    }

    /// Focus and Paths always have one decision open. The app opens it, so the sender never sees a false "viewed".
    func openNextDecision(after id: UUID? = nil) {
        let waiting = visibleItems.filter { reader.placement($0) == .needsYou && $0.id != id }
        if let next = waiting.first { open(next, byUser: false) } else if id != nil || state.selectedItemID == nil { closeDetail() }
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
        if place == .floating, !isVisible { showHUD(userInitiated: true) }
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
        var items = visibleItems
        if !items.contains(where: { $0.id == item.id }) { items.insert(current, at: 0) }
        frozenItems = items
        state.select(current.id, userInitiated: true)
        // A card that opened by itself protects nothing yet.
        state.isUserEditing = byUser || state.isUserEditing
        if byUser, !current.isRead { store.markRead(id: current.id) }
    }

    func didRespond(to id: UUID) {
        guard let updated = store.items.first(where: { $0.id == id }) else { closeDetail(); return }
        frozenItems = frozenItems?.map { $0.id == id ? updated : $0 }
        showReceipt(of: id)
        guard !commandOpen else { return }
        finishEditing()
        // One decision at a time: the next one comes without a click.
        if [.focus, .paths].contains(presentation) { openNextDecision(after: id) }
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

    /// No agent may move, resize or hide a window the user is working in.
    var isProtected: Bool { state.isUserEditing || hasUnsavedUserDraft }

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
            returnCommand(text, reason: "O Chat está desligado. Ligue em Ajustes")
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
