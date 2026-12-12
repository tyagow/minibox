import SwiftUI
import Testing
@testable import MiniBoxCore
@testable import TickerTool

@MainActor
struct TickerHUDWindowTests {
    private final class Bridge: MiniBoxTickerSurfaceBridge {
        let feedSnapshot = MiniBoxTickerFeedSnapshot(total: 0, pending: 0)
        func setDetached(_ detached: Bool) {}
        func makeRail() -> AnyView { AnyView(EmptyView()) }
    }

    private func isolated(_ test: (TickerHUDController, UserDefaults) throws -> Void) throws {
        let suite = "minibox.test.presets.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(suite + ".json")
        let hud = TickerHUDController(store: TickerStore(storageURL: url, defaults: defaults), config: .init(defaults: defaults),
                                      bus: .init(defaults: defaults), urgency: .init(defaults: defaults), defaults: defaults)
        defer {
            hud.hideHUD()
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: url)
        }
        try test(hud, defaults)
    }

    /// The one persisted frame: where the window rests when nothing expands it for a while.
    private func restingFrame(_ defaults: UserDefaults) -> NSRect? {
        defaults.string(forKey: "minibox.ticker.surfaceFrame").map(NSRectFromString)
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
            let reloaded = TickerStore(storageURL: store.storageURL, defaults: defaults)
            #expect(reloaded.archivedItems.map(\.id) == [info.id])
            #expect(reloaded.restoreArchived(id: info.id))
            store.reload()
            #expect(store.archivedItems.isEmpty)
            #expect(store.activeItems.first?.fullContent == "Detalhes")
            let batch = store.archiveCompletedAndRead()
            #expect(Set(batch.map(\.id)) == [read.id, replied.id, info.id])
            store.reload()
            #expect(store.archivedItems.map(\.id) == batch.map(\.id))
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
            #expect(hud.state.selectedItemID == nil && hud.store.activeItems.isEmpty)
            #expect(hud.undoArchive())
            #expect(hud.store.activeItems.map(\.id) == [first.id, next.id])
            #expect(hud.store.archivedItems.isEmpty)
        }
    }

    @Test func theWindowHasTwoStatesAndOnePersistedFrame() throws {
        try isolated { hud, defaults in
            let width = NSApp == nil ? 1440 : NSScreen.screens.first { $0.frame.contains(NSEvent.mouseLocation) }?.visibleFrame.width ?? 1440
            #expect(TickerHUDPresentation.allCases == [.bar, .inbox])
            let before = Set(defaults.dictionaryRepresentation().keys)
            hud.present(.bar, userInitiated: false)
            #expect(hud.presentation == .bar)
            #expect(restingFrame(defaults)?.size == CGSize(width: min(920, width * 0.68).rounded(), height: 56))
            hud.present(.inbox, userInitiated: false)
            #expect(hud.presentation == .inbox)
            #expect(restingFrame(defaults)?.size == CGSize(width: 460, height: 560))
            #expect(Set(defaults.dictionaryRepresentation().keys).subtracting(before) == ["minibox.ticker.surfaceFrame"])
            let reopened = TickerHUDController(store: hud.store, config: hud.config, bus: hud.bus,
                                               urgency: hud.urgency, defaults: defaults)
            #expect(reopened.presentation == .inbox && reopened.activeDisplayFrame == hud.activeDisplayFrame)
            hud.resetFloatingPosition()
            #expect(defaults.string(forKey: "minibox.ticker.surfaceFrame") == nil)
        }
    }

    @Test func agentsCannotResizeTheWindowDuringAnEdit() throws {
        try isolated { hud, defaults in
            hud.present(.bar)
            let bar = try #require(restingFrame(defaults))
            let item = try #require(hud.store.post(text: "Decidir", interaction: .init(actions: [.init(id: "ok", label: "OK")])))
            hud.open(item)
            var command = TickerHUDCommand()
            command.presentation = .inbox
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
            command.presentation = .inbox
            command.focusFilter = .all
            command.dndEnabled = true
            command.muteChannels = ["news"]
            command.readingScale = 1.8
            command.density = .xl
            hud.applyCommand(command)
            #expect(hud.presentation == .inbox && hud.urgency.dndEnabled)
            #expect(config.focusFilter == .all && config.mutedChannels == ["ruido", "news"])
            #expect(config.displayScale.metrics == .init(text: 1.8, density: .xl))
            hud.undoCommand()
            #expect(hud.presentation == .bar && !hud.urgency.dndEnabled && hud.commandUndo == nil)
            #expect(config.focusFilter == .unreadOnly && config.mutedChannels == ["ruido"])
            #expect(config.displayScale.metrics == .init(text: 1.3, density: .compact))
        }
    }

    @Test func decisionWakeCentersOnTheActiveDisplayAndFitsXL() {
        let screen = NSRect(x: -1440, y: 90, width: 1440, height: 850)
        let inbox = TickerHUDController.decisionFrame(in: screen, itemCount: 1, textScale: 1)
        let split = TickerHUDController.decisionFrame(in: screen, itemCount: 2, textScale: 1)
        let xl = TickerHUDController.decisionFrame(in: screen, itemCount: 1, textScale: 1.44)
        #expect(inbox.width > 460 && inbox.width < 640 && inbox.midX == screen.midX)
        #expect(split.width >= 900 && split.midX == screen.midX)
        #expect(xl.width > split.width && screen.contains(xl) && xl.midY >= screen.midY)
    }

    @Test func maximizeDuringWakePreservesRestingBar() throws {
        try isolated { hud, defaults in
            hud.present(.bar)
            let bar = try #require(restingFrame(defaults))
            hud.showHUDForIncomingDecision()
            let decision = hud.activeDisplayFrame
            hud.toggleMaximize()
            #expect(hud.isMaximized && restingFrame(defaults) == bar)
            hud.toggleMaximize()
            #expect(!hud.isMaximized && hud.activeDisplayFrame == decision)
            hud.toggleMaximize()
            hud.closeDetail()
            #expect(!hud.isMaximized && hud.activeDisplayFrame == bar && hud.presentation == .bar)
            #expect(restingFrame(defaults) == bar)
        }
    }

    @Test func toggleRestoresExactBarFrame() throws {
        try isolated { hud, defaults in
            let bridge = Bridge()
            defer { withExtendedLifetime(bridge) {} }
            hud.bus.connect(bridge) {}
            hud.present(.bar)
            let bar = try #require(restingFrame(defaults))
            hud.hideHUD()
            hud.toggleHUD()
            #expect(hud.config.isHUDVisible && hud.presentation == .bar)
            #expect(restingFrame(defaults) == bar)
        }
    }

    @Test func newDecisionReplacesStaleSelectionAndRestoresBar() throws {
        try isolated { hud, defaults in
            hud.present(.bar)
            let bar = try #require(restingFrame(defaults))
            let old = try #require(hud.store.post(text: "Anterior", interaction: .init(actions: [.init(id: "ok", label: "OK")])))
            hud.open(old)
            let new = try #require(hud.store.post(text: "Nova", interaction: .init(actions: [.init(id: "go", label: "Ir")])))
            hud.showHUDForIncomingDecision(new)
            #expect(hud.state.selectedItemID == new.id && hud.focusedDecision?.id == new.id)
            #expect(hud.activeDisplayFrame.height >= 540)
            #expect(restingFrame(defaults) == bar)
            let draft = hud.store.decisions.draft(for: new)
            draft.inputText = "Minha resposta"
            hud.receiveIncoming(old)
            #expect(hud.state.selectedItemID == new.id && hud.incomingDecision?.id == old.id)
            #expect(draft.inputText == "Minha resposta")
            hud.closeDetail()
            #expect(hud.presentation == .bar && restingFrame(defaults) == bar)
        }
    }

    @Test func closingAutoWakeRestoresDockWithoutRevealingPrism() throws {
        try isolated { hud, defaults in
            let bridge = Bridge()
            defer { withExtendedLifetime(bridge) {} }
            var reveals = 0
            hud.bus.connect(bridge) { reveals += 1 }
            hud.bus.setPaneMode(.tickerOnly)
            hud.showHUDForIncomingDecision()
            #expect(hud.bus.detached && hud.config.isHUDVisible)
            hud.hideHUD()
            #expect(!hud.bus.detached && hud.bus.paneMode == .tickerOnly)
            #expect(MiniBoxUnifiedSurfaceBus(defaults: defaults).paneMode == .tickerOnly)
            #expect(reveals == 0)
        }
    }

    @Test func decisionWakesOnlyWithoutVisibleRail() throws {
        try isolated { hud, defaults in
            let bus = hud.bus
            let bridge = Bridge()
            defer { withExtendedLifetime(bridge) {} }
            hud.present(.bar)
            let bar = try #require(restingFrame(defaults))
            hud.hideHUD()
            bus.connect(bridge) {}
            hud.store.onItemPosted = { [weak hud] item, _ in hud?.receiveIncoming(item) }
            let decision = TickerInteractionState(actions: [.init(id: "ok", label: "OK")])
            bus.prismWindowVisible = true
            _ = try #require(hud.store.post(text: "Visível", interaction: decision))
            #expect(bus.isPrismTickerVisible && !bus.detached && !hud.config.isHUDVisible)
            bus.prismWindowVisible = false
            let incoming = try #require(hud.store.post(text: "Oculto", interaction: decision))
            #expect(hud.state.selectedItemID == incoming.id)
            #expect(bus.detached && hud.config.isHUDVisible)
            #expect(hud.activeDisplayFrame.width >= 460 && hud.activeDisplayFrame.height >= 560)
            #expect(restingFrame(defaults) == bar)
            hud.hideHUD()
            bus.dock(reveal: false)
            bus.prismWindowVisible = true
            bus.setPaneMode(.prismOnly)
            _ = try #require(hud.store.post(text: "Só Prism", interaction: decision))
            #expect(bus.detached && hud.config.isHUDVisible)
        }
    }
}
