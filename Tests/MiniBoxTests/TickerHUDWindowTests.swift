import SwiftUI
import Testing
@testable import MiniBoxCore
@testable import TickerTool

@MainActor
struct TickerHUDWindowTests {
    @Test func compactListFollowsTheAvailableColumnAndKeepsItsModeInsideTheBand() {
        #expect(TickerRadarLayout.compactList(width: 240, text: 1, wasCompact: false))
        #expect(TickerRadarLayout.compactList(width: 780, text: 1, wasCompact: true))
        #expect(!TickerRadarLayout.compactList(width: 780, text: 1, wasCompact: false))
        #expect(!TickerRadarLayout.compactList(width: 810, text: 1, wasCompact: true))
    }

    private func isolated(_ test: (TickerHUDController, UserDefaults) throws -> Void) throws {
        let suite = "minibox.test.presets.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(suite + ".json")
        let hud = TickerHUDController(store: TickerStore(storageURL: url), config: .init(defaults: defaults),
                                      urgency: .init(defaults: defaults), defaults: defaults)
        // The Radar opens on the screen under the pointer; pin that screen so the real mouse cannot move it mid-test.
        hud.pointerScreenFrameOverride = NSScreen.screens.first?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        defer {
            hud.hideHUD()
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: url)
        }
        try test(hud, defaults)
    }

    /// The one persisted frame: where the window rests when nothing expands it for a while.
    private func restingFrame(_ defaults: UserDefaults) -> NSRect? {
        defaults.string(forKey: TickerHUDController.frameKey).map(NSRectFromString)
    }

    @Test func archivePersistsAndBulkTriageKeepsOpenDecisions() throws {
        try isolated { hud, defaults in
            let store = hud.store
            let action = TickerCardAction(id: "ok", label: "OK")
            let pending = try #require(store.post(text: "Decidir", interaction: .init(actions: [action])))
            store.markRead(id: pending.id)
            let read = try #require(store.post(text: "Lida"))
            store.markRead(id: read.id)
            let replied = try #require(store.post(text: "Respondida", interaction: .init(status: .responded, actions: [action])))
            let info = try #require(store.post(text: "Informe", fullContent: "Detalhes", pinned: true))
            #expect(store.archive(id: info.id) == info)
            #expect(store.archive(id: info.id) == nil)
            let reloaded = TickerStore(storageURL: store.storageURL)
            #expect(reloaded.archivedItems.map(\.id) == [info.id])
            #expect(reloaded.restoreArchived(id: info.id))
            store.reload()
            #expect(store.archivedItems.isEmpty)
            #expect(store.activeItems.first?.fullContent == "Detalhes")
            let batch = store.archiveCompletedAndRead()
            // The pinned card stays: only its own Arquivar takes it off the board.
            #expect(Set(batch.map(\.id)) == [read.id, replied.id])
            #expect(store.activeItems.contains { $0.id == info.id })
            #expect(store.archive(id: info.id) != nil)
            store.reload()
            #expect(Set(store.archivedItems.map(\.id)) == [read.id, replied.id, info.id])
            #expect(store.activeItems.map(\.id) == [pending.id])
            #expect(store.pendingActionItems.first?.id == pending.id)

            let newer = try #require(store.post(text: "Outra decisão", interaction: .init(actions: [action])))
            hud.moveSelection(by: 1)
            #expect(hud.state.selectedItemID == newer.id)
            hud.moveSelection(by: 1)
            #expect(hud.state.selectedItemID == pending.id)
            hud.moveSelection(by: -1)
            #expect(hud.state.selectedItemID == newer.id)
        }
    }

    @Test func archivingAdvancesAndUndoRestoresSelectionAndBatch() throws {
        try isolated { hud, _ in
            let next = try #require(hud.store.post(text: "Próxima"))
            let first = try #require(hud.store.post(text: "Primeira", details: "Original", pinned: true))
            hud.open(first)
            let original = try #require(hud.store.activeItems.first)
            hud.archiveItem(first)
            #expect(hud.state.selectedItemID == next.id)
            #expect(hud.frozenItems?.map(\.id) == [next.id])
            #expect(hud.undoArchive())
            #expect(hud.state.selectedItemID == first.id)
            #expect(hud.store.activeItems.first == original)
            hud.archiveCompleted()
            // The pinned card stays; only the plain one leaves in the batch.
            #expect(hud.store.activeItems.map(\.id) == [first.id])
            #expect(hud.undoArchive())
            #expect(hud.store.activeItems.map(\.id) == [first.id, next.id])
            #expect(hud.store.archivedItems.isEmpty)
        }
    }

    @Test func everyViewKeepsItsOwnSizeAndTheWindowKeepsOneFrame() throws {
        try isolated { hud, defaults in
            let width = hud.pointerScreenFrameOverride?.width ?? 1440
            let before = Set(defaults.dictionaryRepresentation().keys)
            hud.present(.bar, userInitiated: false)
            #expect(hud.presentation == .bar)
            #expect(restingFrame(defaults)?.size == CGSize(width: min(920, width * 0.68).rounded(), height: 56))
            hud.present(.columns, userInitiated: false)
            #expect(hud.presentation == .columns && restingFrame(defaults)?.size == TickerHUDPresentation.columns.firstSize)
            hud.layout.sizes["focus"] = CGSize(width: 500, height: 600)
            hud.present(.focus, userInitiated: false)
            #expect(restingFrame(defaults)?.size == CGSize(width: 500, height: 600))
            let keys = Set(defaults.dictionaryRepresentation().keys).subtracting(before)
            #expect(keys == [TickerHUDController.frameKey, "minibox.ticker.radar.floating"])
            let reopened = TickerHUDController(store: hud.store, config: hud.config, urgency: hud.urgency, defaults: defaults)
            #expect(reopened.presentation == .focus && reopened.activeDisplayFrame == hud.activeDisplayFrame)
            hud.resetFloatingPosition()
            #expect(defaults.string(forKey: TickerHUDController.frameKey) == nil)
        }
    }

    @Test func numberKeysFollowTheIcons() throws {
        try isolated { hud, defaults in
            #expect(hud.presentView(key: "2") && hud.layout.view == .columns)
            let report = try #require(hud.store.post(text: "Revisão semanal", messageType: "report"))
            hud.open(report)
            #expect(hud.presentView(key: "3") && hud.layout.view == .focus)
            #expect(hud.state.selectedItemID == nil && hud.queue.first?.id == report.id)
            #expect(!hud.presentView(key: "7") && !hud.presentView(key: "x"))
            let main = TickerHUDController(store: hud.store, config: hud.config, place: .main, defaults: defaults)
            #expect(main.presentView(key: "1") && main.presentation == .list)
        }
    }

    @Test func glassRailAndSectionsRememberIndependentChoices() throws {
        try isolated { hud, defaults in
            let main = TickerHUDController(store: hud.store, config: hud.config, place: .main, defaults: defaults)
            let news = try #require(hud.store.post(text: "Atualização"))
            let waiting = try #require(hud.store.post(text: "Decidir?", interaction: .init(actions: [.init(id: "ok", label: "OK")])))
            let groups = main.feedRows(main.displayItems).groups
            let first = try #require(groups.first)
            let last = try #require(groups.last)
            #expect(!main.showFiltered)
            main.showFiltered = true
            main.layout.railCollapsed = true
            main.layout.toggle(first)
            #expect(main.queue.map(\.id) == [news.id])
            main.layout.toggle(last)
            let saved = TickerRadarLayout.load(.main, from: defaults)
            #expect(saved.railCollapsed && saved.isCollapsed(first) && saved.isCollapsed(last))
            #expect(saved.filteredExpanded == true)
            main.layout.toggle(first)
            #expect(main.queue.map(\.id) == [waiting.id])
            #expect(!TickerRadarLayout.load(.floating, from: defaults).railCollapsed)
        }
    }

    @Test func glassFocusOrdersByUrgencyAndMovesWithoutMarkingViewed() throws {
        try isolated { hud, defaults in
            let main = TickerHUDController(store: hud.store, config: hud.config, place: .main, defaults: defaults)
            let action = TickerCardAction(id: "ok", label: "OK")
            let urgent = try #require(hud.store.post(text: "Urgente?", priority: .breaking, interaction: .init(actions: [action])))
            let normal = try #require(hud.store.post(text: "Outra?", interaction: .init(actions: [action])))
            main.present(.focus)
            #expect(main.focusOrder.layers.map(\.id) == [urgent.id, normal.id])
            main.focusPreviewID = main.focusOrder.item(at: 1)?.id
            #expect(main.focusOrder.layers.map(\.id) == [normal.id, urgent.id])
            #expect(main.focusOrder.item(at: -1)?.id == urgent.id)
            #expect(hud.store.items.allSatisfy { !$0.isRead && $0.interaction?.status == .pending })
            let report = try #require(hud.store.post(text: "Galeria pronta", messageType: "report"))
            #expect(main.focusOrder.news.map(\.id) == [report.id] && main.focusOrder.items.count == 2)
        }
    }

    @Test func focusKeysOnlyOpenThePreviewAndLeaveCommandsAlone() throws {
        try isolated { hud, defaults in
            let main = TickerHUDController(store: hud.store, config: hud.config, place: .main, defaults: defaults)
            main.present(.focus)
            let deck = TickerFocusDeck(controller: main, palette: .init(accent: TickerTheme.radar))
            #expect(deck.handlePreviewKey(.return) == .ignored)
            let item = try #require(hud.store.post(text: "Publicar?", interaction: .init(actions: [.init(id: "yes", label: "Sim")])))
            main.focusPreviewID = item.id
            main.openCommand()
            #expect(deck.handlePreviewKey(.return) == .ignored)
            #expect(deck.handlePreviewKey(.escape) == .ignored)
            main.closeCommand()
            #expect(deck.handlePreviewKey(.escape) == .handled)
            #expect(main.focusPreviewID == nil && main.state.selectedItemID == nil)
            #expect(deck.handlePreviewKey(.return) == .handled)
            #expect(main.state.selectedItemID == item.id && hud.store.pendingActionItems.first?.id == item.id)
        }
    }

    @Test func focusNewsEndsOnAWholeWord() throws {
        func pixels(_ title: some View) throws -> Data {
            let view = title.font(.system(size: 19, weight: .semibold)).frame(width: 120, alignment: .leading)
            let image = try #require(ImageRenderer(content: view).cgImage)
            return try #require(image.dataProvider?.data as Data?)
        }
        let actual = try pixels(TickerFocusHeadline(title: "Publicar amanhã com segurança"))
        let expected = try pixels(Text("Publicar\namanhã…"))
        #expect(actual == expected)
    }

    @Test func restingGlassRowHasNoToolIcons() throws {
        try isolated { hud, _ in
            let item = try #require(hud.store.post(text: "Informe"))
            hud.store.markRead(id: item.id)
            hud.layout.details = []
            let row = TickerRadarRow(controller: hud, palette: .init(accent: TickerTheme.radar), item: item, layout: .list(wide: true))
                .frame(width: 1000).environment(\.miniboxIsGlassShell, true)
            let bitmap = NSBitmapImageRep(cgImage: try #require(ImageRenderer(content: row).cgImage))
            // No metadata or metric in this fixture. Only the row background should be here.
            let hasInk = (840..<990).contains { (bitmap.colorAt(x: $0, y: bitmap.pixelsHigh / 2)?.alphaComponent ?? 1) > 0.8 }
            #expect(!hasInk)
        }
    }

    @Test func focusOpensOnReportsAndReturnsToTheSamePreview() throws {
        try isolated { hud, defaults in
            let main = TickerHUDController(store: hud.store, config: hud.config, place: .main, defaults: defaults)
            let report = try #require(hud.store.post(text: "Roteiro revisado", messageType: "report"))
            let other = try #require(hud.store.post(text: "Legendas prontas", messageType: "report"))
            main.open(report)
            main.present(.focus)
            #expect(main.state.selectedItemID == nil && main.focusOrder.news.isEmpty)
            #expect(main.focusOrder.layers.map(\.id) == [report.id, other.id])
            let deck = TickerFocusDeck(controller: main, palette: .init(accent: TickerTheme.radar))
            #expect(deck.handlePreviewKey(.return) == .handled && main.state.selectedItemID == report.id)
            TickerRadarChrome.backButton(main).action()
            #expect(main.state.selectedItemID == nil && main.focusOrder.item(at: 0)?.id == report.id)
            main.open(other)
            main.applyCommand(try #require(TickerHUDCommand.parse("modo foco", currentScale: 1)))
            #expect(main.state.selectedItemID == nil && main.focusOrder.item(at: 0)?.id == other.id)
        }
    }

    @Test func pathsShowsTheNextDecisionWithoutAClickAndNeverMarksItSeen() throws {
        try isolated { hud, _ in
            let action = TickerCardAction(id: "ok", label: "OK")
            let first = try #require(hud.store.post(text: "Primeira", interaction: .init(actions: [action])))
            let second = try #require(hud.store.post(text: "Segunda", interaction: .init(actions: [action])))
            hud.present(.paths)
            hud.openNextDecision()
            #expect(hud.state.selectedItemID == second.id && !hud.isProtected)
            #expect(hud.store.items.allSatisfy { !$0.isRead && $0.interaction?.status == .pending })
            let id = try #require(second.interaction?.interactionID)
            _ = TickerResponseBroker.shared.commitResponse(interactionID: id, actionID: "ok", store: hud.store)
            hud.didRespond(to: second.id)
            hud.leave(second.id)
            #expect(hud.state.selectedItemID == first.id && hud.answeredID == second.id)
            let last = try #require(first.interaction?.interactionID)
            _ = TickerResponseBroker.shared.commitResponse(interactionID: last, actionID: "ok", store: hud.store)
            hud.didRespond(to: first.id)
            hud.leave(first.id)
            #expect(hud.state.selectedItemID == nil)
        }
    }

    @Test func agentsCannotResizeTheWindowDuringAnEdit() throws {
        try isolated { hud, defaults in
            hud.present(.bar)
            let bar = try #require(restingFrame(defaults))
            let item = try #require(hud.store.post(text: "Decidir", interaction: .init(actions: [.init(id: "ok", label: "OK")])))
            hud.open(item)
            var command = TickerHUDCommand()
            command.presentation = .list
            hud.applyCommand(command, userInitiated: false)
            #expect(hud.presentation == .bar && hud.state.selectedItemID == item.id)
            #expect(restingFrame(defaults) == bar)
        }
    }

    @Test func undoRestoresPreferencesAndWindowState() throws {
        try isolated { hud, _ in
            hud.present(.bar)
            let config = hud.config
            config.focusFilter = .unreadOnly
            config.mutedChannels = ["ruido"]
            config.displayScale.set(readingScale: 1.3, density: .compact)
            var command = TickerHUDCommand()
            command.presentation = .list
            command.focusFilter = .all
            command.dndEnabled = true
            command.muteChannels = ["news"]
            command.readingScale = 1.8
            command.density = .xl
            hud.applyCommand(command)
            #expect(hud.presentation == .list && hud.urgency.dndEnabled)
            #expect(config.focusFilter == .all && config.mutedChannels == ["ruido", "news"])
            #expect(config.displayScale.metrics == .init(text: 1.8, density: .xl))
            hud.undoCommand()
            #expect(hud.presentation == .bar && !hud.urgency.dndEnabled && hud.commandUndo == nil)
            #expect(config.focusFilter == .unreadOnly && config.mutedChannels == ["ruido"])
            #expect(config.displayScale.metrics == .init(text: 1.3, density: .compact))
        }
    }

    @Test func maximizeWhileReadingPreservesRestingBar() throws {
        try isolated { hud, defaults in
            hud.present(.bar)
            let bar = try #require(restingFrame(defaults))
            hud.open(try #require(hud.store.post(text: "Ler")))
            let reading = hud.activeDisplayFrame
            hud.toggleMaximize()
            #expect(hud.isMaximized && restingFrame(defaults) == bar)
            hud.toggleMaximize()
            #expect(!hud.isMaximized && hud.activeDisplayFrame == reading)
            hud.toggleMaximize()
            hud.closeDetail()
            #expect(!hud.isMaximized && hud.activeDisplayFrame == bar && hud.presentation == .bar)
            #expect(restingFrame(defaults) == bar)
        }
    }

    @Test func toggleRestoresExactBarFrame() throws {
        try isolated { hud, defaults in
            hud.present(.bar)
            let bar = try #require(restingFrame(defaults))
            hud.hideHUD()
            hud.toggleHUD()
            #expect(hud.config.isHUDVisible && hud.presentation == .bar)
            #expect(restingFrame(defaults) == bar)
        }
    }

    @Test func arrivalNeverMovesGrowsOrReplacesWhatTheUserHasOpen() throws {
        try isolated { hud, defaults in
            hud.present(.bar)
            let bar = try #require(restingFrame(defaults))
            let first = try #require(hud.store.post(text: "Primeira", interaction: .init(actions: [.init(id: "ok", label: "OK")])))
            hud.receiveIncoming(first)
            #expect(hud.state.selectedItemID == nil && hud.incomingDecision?.id == first.id)
            #expect(hud.activeDisplayFrame == bar && hud.presentation == .bar)
            hud.open(first)
            let draft = hud.store.decisions.draft(for: first)
            draft.inputText = "Minha resposta"
            draft.focusedField = .note
            draft.selection = NSRange(location: 3, length: 2)
            let second = try #require(hud.store.post(text: "Segunda", interaction: .init(actions: [.init(id: "go", label: "Ir")])))
            hud.receiveIncoming(second)
            #expect(hud.state.selectedItemID == first.id && hud.incomingDecision?.id == second.id)
            #expect(hud.store.decisions.draft(for: first) === draft)
            #expect(draft.inputText == "Minha resposta" && draft.focusedField == .note)
            #expect(draft.selection == NSRange(location: 3, length: 2))
            hud.closeDetail()
            #expect(hud.presentation == .bar && restingFrame(defaults) == bar)
        }
    }

    @Test func agentReplyReplacesTheAnsweredCardButNeverAnUnansweredOne() throws {
        try isolated { hud, _ in
            let item = try #require(hud.store.post(text: "Apagar?", interaction: .init(actions: [.init(id: "ok", label: "OK")])))
            hud.open(item)
            var next = try #require(hud.store.items.first)
            next.text = "Outra pergunta"
            hud.receiveIncoming(next)
            #expect(hud.frozenItems?.first?.text == "Apagar?")

            let id = try #require(item.interaction?.interactionID)
            guard case .committed = TickerResponseBroker.shared.commitResponse(
                interactionID: id, actionID: "ok", store: hud.store) else { Issue.record("Expected a saved answer"); return }
            hud.didRespond(to: item.id)
            #expect(hud.focusedDecision == nil && !hud.state.isUserEditing)
            hud.receiveIncoming(next)
            #expect(hud.focusedDecision?.text == "Outra pergunta" && hud.state.isUserEditing)
        }
    }

    @Test func decisionWakesAHiddenWindowAsABarAndChangesNothingElse() throws {
        try isolated { hud, defaults in
            hud.present(.bar)
            let bar = try #require(restingFrame(defaults))
            hud.hideHUD()
            hud.store.onItemPosted = { [weak hud] item, _ in hud?.receiveIncoming(item) }
            let incoming = try #require(hud.store.post(text: "Oculto", interaction: .init(actions: [.init(id: "ok", label: "OK")])))
            #expect(hud.state.selectedItemID == nil && hud.incomingDecision?.id == incoming.id)
            #expect(hud.config.isHUDVisible && hud.activeDisplayFrame == bar && restingFrame(defaults) == bar)
        }
    }
}
