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
        let items = displayItems
        let shown: (TickerItem) -> Bool = { [self] in browsing || showFiltered || reader.placement($0) != .filtered }
        switch presentation {
        case .bar: return items.filter(shown)
        case .list:
            let feed = feedRows(items)
            return feed.groups.filter { !layout.isCollapsed($0) }.flatMap(\.items) + (showFiltered ? feed.cut : [])
        case .columns: return groups(by: columnGrouping, items.filter(shown)).flatMap(\.items)
        case .focus: return focusOrder.items
        case .paths: return decisions
        case .recap: return recap.lanes.flatMap(\.items)
        case .filter: return showFiltered ? filteredItems(items) : []
        }
    }

    /// Sender-marked urgent messages come first in both the filter and its keyboard queue.
    func filteredItems(_ items: [TickerItem]) -> [TickerItem] {
        let cut = items.filter { reader.placement($0) == .filtered }
        return cut.filter { $0.priority != .normal } + cut.filter { $0.priority == .normal }
    }

    var columnGrouping: TickerRadarGrouping { lens == .sources ? .agent : layout.columnGrouping }

    /// The list and keyboard navigation share the same disclosure and story folding decisions.
    func feedRows(_ items: [TickerItem]) -> (groups: [TickerRadarGroup], cut: [TickerItem], daily: [TickerRadarGroup]) {
        if browsing {
            var sections = groups(by: layout.listGrouping, items)
            if layout.listGrouping == .need, let index = sections.firstIndex(where: { $0.id == TickerRadarGroup.filteredID }) {
                let filtered = sections.remove(at: index)
                return (sections, filtered.items, [])
            }
            return (sections, [], [])
        }
        var visible: [TickerItem] = [], cut: [TickerItem] = [], digest: [TickerItem] = []
        for item in items {
            if reader.placement(item) != .filtered { visible.append(item) }
            else if reader.sourceRules[item.sourceKey]?.mode == .daily { digest.append(item) }
            else { cut.append(item) }
        }
        let byDay = Dictionary(grouping: digest) {
            Calendar.current.startOfDay(for: $0.updatedAt)
        }
        let daily = byDay.keys.sorted(by: >).flatMap { day in
            groups(by: .agent, byDay[day] ?? []).map { group in
                TickerRadarGroup(id: "\(day.timeIntervalSince1970)-" + group.id,
                    title: group.title + " · " + day.formatted(.dateTime.day().month().locale(Locale(identifier: "pt_BR"))), items: group.items)
            }
        }
        let requests = visible.filter(\.requestedByUser)
        var sections = groups(by: layout.listGrouping, storyController.rows(visible.filter { !$0.requestedByUser }))
        if !requests.isEmpty {
            let index = sections.prefix { layout.listGrouping == .need && $0.id == "0" }.count
            sections.insert(.init(id: "requests", title: "Pedidos por você", items: requests), at: index)
        }
        return (sections, cut, daily)
    }

    func groups(by grouping: TickerRadarGrouping, _ items: [TickerItem]) -> [TickerRadarGroup] {
        if lens == .sources {
            return Dictionary(grouping: items, by: \.sourceKey).compactMap { key, cards -> TickerRadarGroup? in
                guard let first = cards.first else { return nil }
                return TickerRadarGroup(id: key, title: first.sourceName, items: cards)
            }.sorted { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending }
        }
        // A row answered from the Lista keeps its place while it says it was sent.
        return TickerRadarGroup.make(items, by: grouping, place: { self.listPlacement($0) })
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

    /// Paths always has one decision open. The app opens it, so the sender never sees a false "viewed".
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
        // A whisper about one card never keeps talking over another.
        if state.selectedItemID != item.id { handsFree.cancelWhisper(); resetExternalModel() }
        if incomingDecisionID == item.id { incomingDecisionID = nil }
        selectionGeneration += 1
        decisionVoice.stopListening(commitFinal: false)
        if !(place == .floating && presentationMode.isFluid) {
            expandTemporarily()
        }
        if byUser, let interaction = current.interaction, current.streamID == nil, interaction.status == .pending {
            TickerResponseBroker.shared.markViewed(interactionID: interaction.interactionID, store: store)
        }
        guard let current = store.items.first(where: { $0.id == item.id }) else { return }
        var items = visibleItems
        if !items.contains(where: { $0.id == item.id }) { items.insert(current, at: 0) }
        frozenItems = items
        if presentation == .focus, focusOrder.items.contains(where: { $0.id == current.id }) { focusPreviewID = current.id }
        state.select(current.id, userInitiated: true)
        // A card that opened by itself protects nothing yet.
        state.isUserEditing = byUser || state.isUserEditing
        if byUser {
            reader.recordUsed(current)
            if !current.isRead { store.markRead(id: current.id) }
        }
        if place == .floating && presentationMode.isFluid {
            config.isHUDVisible = true
            fluid.openReading(for: current)
        }
    }

    func didRespond(to id: UUID) {
        if let item = store.items.first(where: { $0.id == id }) { reader.recordUsed(item) }
        refreshAnswer(id)
        leaveAfterSending(id)
    }

    func refreshAnswer(_ id: UUID) {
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
        handsFree.cancelWhisper()
        selectionGeneration += 1
        decisionVoice.stopListening(commitFinal: false)
        state.select(nil, userInitiated: true)
        showingOutside = false
        if place == .floating && presentationMode.isFluid {
            fluid.closeReading()
        }
        if !commandOpen {
            restoreTemporaryFrame()
            resume()
        }
    }

    var focusedDecision: TickerItem? {
        frozenItems?.first { $0.id == state.selectedItemID && $0.isAnswerablePendingInteraction }
    }

    /// No agent may move, resize or hide a window the user is working in.
    var isProtected: Bool { state.isUserEditing || hasUnsavedUserDraft }

    var hasUnsavedUserDraft: Bool {
        if commandOpen { return true }
        guard let item = focusedDecision else { return false }
        let draft = store.decisions.draft(for: item)
        return !draft.inputText.isEmpty || draft.hasUnconfirmedObserverDraft || draft.isSendingRemote || decisionVoice.state.isListening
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
        if let item = frozenItems?.first(where: { $0.id == state.selectedItemID }) {
            expandTemporarily()
            dictate(about: item)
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
        let preview = presentation == .focus ? focusOrder.item(at: 0) : nil
        let item = items.first { $0.id == state.selectedItemID } ?? preview ?? items.first(where: \.hasPendingInteraction)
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
        var addedRule: MiniBoxFilterRule?
        if let kind = command.filterRuleKind, let text = command.filterRuleText {
            addedRule = reader.addRule(kind: kind, text: text)
        }
        commandUndo = .init(config: config, urgency: urgency,
                            presentation: command.presentation == nil ? nil : presentation,
                            addedRuleID: addedRule?.id)
        command.applyPreferences(config: config, urgency: urgency)
        if let addedRule {
            ToastHUD.shared.show(
                title: "Regra salva no filtro",
                subtitle: "\(addedRule.kindLabel): \(addedRule.text)",
                symbolName: "line.3.horizontal.decrease.circle.fill",
                accent: MiniBoxTheme.signalGreen
            )
        }
        if let target = command.presentation {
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
        if let addedRuleID = undo.addedRuleID { _ = reader.removeRule(id: addedRuleID) }
        if let previous = undo.presentation {
            present(previous)
        }
    }
}
