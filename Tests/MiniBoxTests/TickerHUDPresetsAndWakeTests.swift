import SwiftUI
import Testing
@testable import MiniBoxCore
@testable import TickerTool

@MainActor
struct TickerHUDPresetsAndWakeTests {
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
                                      modeStore: .init(defaults: defaults), deckStore: .init(defaults: defaults),
                                      bus: .init(defaults: defaults), defaults: defaults)
        defer {
            hud.hideHUD()
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: url)
        }
        try test(hud, defaults)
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

    @Test func presetsPersist() throws {
        try isolated { hud, defaults in
            let width = NSApp == nil ? 1440 : NSScreen.screens.first { $0.frame.contains(NSEvent.mouseLocation) }?.visibleFrame.width ?? 1440
            @MainActor func check(_ preset: TickerSurfacePreset, _ size: CGSize, _ depth: MiniBoxSurfaceState.Depth,
                       _ mode: TickerHUDViewMode) throws {
                hud.applySurfacePreset(preset, userInitiated: false)
                let frame = try #require(hud.rule.frame)
                #expect(frame.size == size)
                #expect(MiniBoxSurfaceState.depth(width: frame.width, height: frame.height) == depth)
                #expect(hud.modeStore.viewMode == mode)
                #expect(defaults.string(forKey: "minibox.ticker.surfaceFrame") == NSStringFromRect(frame))
            }
            try check(.pill, .init(width: 380, height: 54), .whisper, .calmPill)
            try check(.strip, .init(width: min(920, width * 0.68).rounded(), height: 56), .whisper, .strip)
            try check(.inbox, .init(width: 460, height: 560), .stack, .inboxStack)
            try check(.split, .init(width: 900, height: 640), .wideSplit, .focus)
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

    @Test func maximizeDuringWakePreservesRestingPill() throws {
        try isolated { hud, defaults in
            hud.applySurfacePreset(.pill)
            let pill = try #require(hud.rule.frame)
            hud.showHUDForIncomingDecision()
            let decision = hud.activeDisplayFrame
            hud.toggleMaximize()
            #expect(hud.isMaximized && hud.rule.frame == pill)
            hud.toggleMaximize()
            #expect(!hud.isMaximized && hud.activeDisplayFrame == decision)
            hud.toggleMaximize()
            hud.closeDetail()
            #expect(!hud.isMaximized && hud.activeDisplayFrame == pill && hud.modeStore.viewMode == .calmPill)
            #expect(defaults.string(forKey: "minibox.ticker.surfaceFrame") == NSStringFromRect(pill))
        }
    }

    @Test func toggleRestoresExactPillFrame() throws {
        try isolated { hud, defaults in
            let bridge = Bridge()
            defer { withExtendedLifetime(bridge) {} }
            hud.bus.connect(bridge) {}
            hud.applySurfacePreset(.pill)
            let pill = try #require(hud.rule.frame)
            hud.hideHUD()
            hud.toggleHUD()
            #expect(hud.config.isHUDVisible && hud.modeStore.viewMode == .calmPill)
            #expect(hud.rule.frame == pill)
            #expect(defaults.string(forKey: "minibox.ticker.surfaceFrame") == NSStringFromRect(pill))
        }
    }

    @Test func newDecisionReplacesStaleSelectionAndRestoresStrip() throws {
        try isolated { hud, defaults in
            hud.applySurfacePreset(.strip)
            let strip = try #require(hud.rule.frame)
            let old = try #require(hud.store.post(text: "Anterior", interaction: .init(actions: [.init(id: "ok", label: "OK")])))
            hud.open(old)
            let new = try #require(hud.store.post(text: "Nova", interaction: .init(actions: [.init(id: "go", label: "Ir")])))
            hud.showHUDForIncomingDecision(new)
            #expect(hud.state.selectedItemID == new.id && hud.focusedDecision?.id == new.id)
            #expect(hud.activeDisplayFrame.height >= 540)
            #expect(hud.rule.frame == strip)
            #expect(defaults.string(forKey: "minibox.ticker.surfaceFrame") == NSStringFromRect(strip))
            let draft = hud.store.decisions.draft(for: new)
            draft.inputText = "Minha resposta"
            hud.receiveIncoming(old, urgency: .init(defaults: defaults))
            #expect(hud.state.selectedItemID == new.id && hud.incomingDecision?.id == old.id)
            #expect(draft.inputText == "Minha resposta")
            hud.closeDetail()
            #expect(hud.rule.frame == strip && hud.modeStore.viewMode == .strip)
            #expect(defaults.string(forKey: "minibox.ticker.surfaceFrame") == NSStringFromRect(strip))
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
            hud.applySurfacePreset(.pill)
            hud.hideHUD()
            bus.connect(bridge) {}
            let urgency = TickerUrgencyStore(defaults: defaults)
            hud.store.onItemPosted = { [weak hud] item, _ in hud?.receiveIncoming(item, urgency: urgency) }
            let decision = TickerInteractionState(actions: [.init(id: "ok", label: "OK")])
            bus.prismWindowVisible = true
            _ = try #require(hud.store.post(text: "Visível", interaction: decision))
            #expect(bus.isPrismTickerVisible && !bus.detached && !hud.config.isHUDVisible)
            bus.prismWindowVisible = false
            let incoming = try #require(hud.store.post(text: "Oculto", interaction: decision))
            #expect(hud.state.selectedItemID == incoming.id)
            #expect(bus.detached && hud.config.isHUDVisible)
            #expect(hud.modeStore.viewMode == .focus || hud.modeStore.viewMode == .inboxStack)
            #expect(hud.activeDisplayFrame.width >= 460 && hud.activeDisplayFrame.height >= 560)
            #expect(hud.rule.frame?.size == CGSize(width: 380, height: 54))
            hud.hideHUD()
            bus.dock(reveal: false)
            bus.prismWindowVisible = true
            bus.setPaneMode(.prismOnly)
            _ = try #require(hud.store.post(text: "Só Prism", interaction: decision))
            #expect(bus.detached && hud.config.isHUDVisible)
        }
    }
}
