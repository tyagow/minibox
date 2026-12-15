import AppKit
import Foundation
import SwiftUI
import Testing
@testable import MiniBoxCore
@testable import TickerTool

/// W16W (Tiago, 2026-12-15, option "C · As duas coisas"): Teatro opens inside the Veto window as a Radar lens, and
/// every Foco card has a mask that puts that card on stage in the same window. The detached Radar keeps the Teatro
/// window. Invented items only; nothing here reads the screen, the real Radar board or the app's data.
@MainActor @Suite(.serialized)
struct TheaterInWindowTests {
    @MainActor struct Rig {
        let store: TickerStore
        let main: TickerHUDController
        let floating: TickerHUDController

        init() throws {
            let suite = "minibox.test.theater-in-window.\(UUID())"
            let defaults = try #require(UserDefaults(suiteName: suite))
            let url = FileManager.default.temporaryDirectory.appendingPathComponent(suite + ".json")
            store = TickerStore(storageURL: url)
            let config = TickerConfigStore(defaults: defaults)
            let reader = TickerReader { _, _ in nil }
            floating = TickerHUDController(store: store, config: config, urgency: .init(defaults: defaults),
                                           place: .floating, defaults: defaults, reader: reader)
            main = TickerHUDController(store: store, config: config, urgency: .init(defaults: defaults),
                                       place: .main, defaults: defaults, reader: reader)
            main.theaterOwner = floating
            // The main window's Radar is on screen (the surface sets this on appear).
            main.surfaceHost = TickerHostWindowBox()
            for index in 1...3 {
                store.post(text: "Decisão inventada \(index)?", source: "Agente de teste \(index)",
                           interaction: .init(actions: [.init(id: "sim", label: "Sim", style: .primary), .init(id: "nao", label: "Não")]))
            }
        }

        var deck: [TickerItem] { main.focusOrder.items }
    }

    // MARK: The lens

    @Test func theLensListEndsWithTeatro() throws {
        let lenses = TickerRadarChrome.lenses
        let last = try #require(lenses.last)
        #expect(last.mode == .theater)
        #expect(last.name == "Teatro · um card no palco")
        #expect(last.shortcut == "6")
        #expect(TickerHUDPresentation.theater.symbolName == MiniBoxTheaterEntry.symbol)
        #expect(NSImage(systemSymbolName: TickerHUDPresentation.theater.symbolName, accessibilityDescription: nil) != nil)
        let others: [TickerHUDPresentation] = [.list, .columns, .focus, .recap, .paths]
        let firstFive: [TickerHUDPresentation] = lenses.prefix(5).map(\.mode)
        #expect(firstFive == others)
        let six = TickerLensKeys.lens(key: "6", modifiers: [], typing: false)
        #expect(six == .theater)
        let typed = TickerLensKeys.lens(key: "6", modifiers: [], typing: true)
        #expect(typed == nil)
    }

    @Test func theSavedLensNeverBecomesTeatro() throws {
        let rig = try Rig()
        rig.main.present(.focus)
        let first = try #require(rig.deck.first)
        rig.main.present(.theater)
        #expect(rig.main.theaterLens?.navigator.itemID == first.id)
        #expect(rig.main.shownLens == .theater)
        #expect(rig.main.layout.view == .focus, "Foco stays the saved lens while the card is on stage")
        // Another lens chosen from the segment leaves the Teatro.
        rig.main.present(.list)
        #expect(rig.main.theaterLens == nil)
        #expect(rig.main.shownLens == .list)
    }

    @Test func anAgentNeverTakesTheStage() throws {
        let rig = try Rig()
        rig.main.present(.focus)
        rig.main.openTheater()
        rig.main.present(.list, userInitiated: false)
        #expect(rig.main.theaterLens != nil)
        #expect(rig.main.layout.view == .focus)
    }

    // MARK: One entry point, two hosts

    @Test func theMainWindowStagesTheCardInItself() throws {
        let rig = try Rig()
        rig.main.present(.focus)
        let target = try #require(rig.deck.last)
        rig.main.openTheater(target)
        #expect(rig.main.hostsTheaterInWindow)
        #expect(rig.main.theaterLens?.navigator.itemID == target.id)
        #expect(!TickerTheaterWindowController.shared.isShowing, "no second window")
        // ⌘⇧T and the 🎭 of the glass bar keep the card on stage.
        #expect(rig.main.theaterTarget?.id == target.id)
        rig.main.openTheater()
        #expect(rig.main.theaterLens?.navigator.itemID == target.id)
        // Another card asked while on stage takes the stage in place.
        let other = try #require(rig.deck.first)
        rig.main.openTheater(other)
        #expect(rig.main.theaterLens?.navigator.itemID == other.id)
    }

    @Test func theDetachedRadarKeepsTheTeatroWindow() throws {
        let rig = try Rig()
        rig.floating.surfaceHost = TickerHostWindowBox()
        #expect(!rig.floating.hostsTheaterInWindow)
        // The main window without its Radar on screen (Chat, Estúdio…) opens the Teatro window too.
        rig.main.surfaceHost = nil
        #expect(!rig.main.hostsTheaterInWindow)
        let entry = try TheaterEntryTests.source("Sources/TickerTool/TickerTheaterEntry.swift")
        let body = try #require(entry.components(separatedBy: "func openTheater(").last?.components(separatedBy: "\n    }").first)
        let inWindow = try #require(body.range(of: "if hostsTheaterInWindow {"))
        let window = try #require(body.range(of: "TickerTheaterWindowController.shared.open(item: item, controller: theaterController"))
        #expect(inWindow.lowerBound < window.lowerBound)
        // The detached Radar's Teatro lens goes through the same call.
        let hud = try TheaterEntryTests.source("Sources/TickerTool/TickerHUDWindow.swift")
        #expect(hud.contains("if presentation == .theater {\n            if userInitiated { openTheater() }"))
    }

    @Test func aBoundButHiddenMainWindowDoesNotStage() throws {
        let rig = try Rig()
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 200, height: 100), styleMask: .borderless,
                              backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        let host = TickerHostWindowBox()
        host.window = window
        rig.main.surfaceHost = host
        #expect(!rig.main.hostsTheaterInWindow, "a window that is not on screen")
        window.close()
    }

    // MARK: Esc

    @Test func escReturnsToTheLensAndTheFocoCard() throws {
        let rig = try Rig()
        rig.main.present(.focus)
        let second = try #require(rig.deck.dropFirst().first)
        rig.main.focusPreviewID = second.id
        let index = rig.main.focusOrder.index
        // The mask of the side card on the right (item 1 from the front).
        let side = try #require(rig.main.focusOrder.item(at: 1))
        rig.main.openTheater(side)
        #expect(rig.main.theaterLens?.navigator.itemID == side.id)
        let closed = Self.viewer(open: false)
        var left = false
        let used = TickerTheaterLensState.escape(controller: rig.main.theaterController, itemID: side.id, typing: false,
                                                 viewer: closed) { rig.main.leaveTheaterLens(); left = true }
        #expect(used && left)
        #expect(rig.main.theaterLens == nil)
        #expect(rig.main.shownLens == .focus)
        #expect(rig.main.focusOrder.item(at: 0)?.id == second.id, "the Foco keeps the card that was in front")
        #expect(rig.main.focusOrder.index == index)
    }

    @Test func escWhileTypingStaysWithTheField() throws {
        let rig = try Rig()
        rig.main.present(.focus)
        rig.main.openTheater()
        let id = try #require(rig.main.theaterLens?.navigator.itemID)
        let used = TickerTheaterLensState.escape(controller: rig.main.theaterController, itemID: id, typing: true,
                                                 viewer: Self.viewer(open: false)) { rig.main.leaveTheaterLens() }
        #expect(!used)
        #expect(rig.main.theaterLens != nil)
    }

    @Test func theBackNameSaysWhereEscGoes() {
        #expect(TickerTheaterLensState.backName(to: .focus) == "Voltar ao Foco")
        #expect(TickerTheaterLensState.backName(to: .list) == "Voltar à Lista")
        #expect(TickerTheaterLensState.backName(to: .paths) == "Voltar aos Caminhos")
    }

    // MARK: The mask on Foco cards

    @Test func theMaskOpensThatExactCard() throws {
        let rig = try Rig()
        rig.main.present(.focus)
        let front = try #require(rig.main.focusOrder.item(at: 0))
        let left = try #require(rig.main.focusOrder.item(at: 1))
        let right = try #require(rig.main.focusOrder.item(at: -1))
        for card in [front, left, right] {
            rig.main.openTheater(card)
            #expect(rig.main.theaterLens?.navigator.itemID == card.id)
            rig.main.leaveTheaterLens()
            #expect(rig.main.focusOrder.item(at: 0)?.id == front.id, "a side card's mask leaves the Foco where it was")
        }
        // The mask calls the one entry with its own card, on every layer of the deck.
        let lens = try TheaterEntryTests.source("Sources/TickerTool/TickerTheaterLens.swift")
        #expect(lens.contains("Button { controller.openTheater(item) }"))
        #expect(lens.contains(".miniBoxIconLabel(name: TickerTheaterEntry.cardName, shortcut: TickerTheaterEntry.keycap"))
        #expect(TickerTheaterEntry.cardName == "Abrir no Teatro")
        let deck = try TheaterEntryTests.source("Sources/TickerTool/TickerFocusDeck.swift")
        #expect(deck.contains(".overlay(alignment: Self.maskCorner(side: side)) { mask(item, front: front, side: side) }"))
        #expect(TickerFocusDeck.maskCorner(side: 0) == .bottomTrailing)
        #expect(TickerFocusDeck.maskCorner(side: -1) == .topLeading)
        #expect(TickerFocusDeck.maskCorner(side: 1) == .topTrailing)
    }

    // MARK: The same controller path as the Teatro window

    @Test func answersInTheLensTakeTheTeatroPathAndItsUndoWindow() async throws {
        let rig = try Rig()
        rig.main.present(.focus)
        let card = try #require(rig.deck.first)
        rig.main.openTheater(card)
        let lens = try #require(rig.main.theaterLens)
        let view = TickerTheaterLensView(controller: rig.main, lens: lens, lenses: AnyView(EmptyView()))
        #expect(view.speaker === rig.floating, "the lens speaks through the detached Radar, as the Teatro window does")
        #expect(view.speaker === rig.main.theaterController)

        // The stage's dock answer: the same scheduleChoice the Teatro window's dock uses, with its undo window.
        let action = try #require(card.interaction?.actions.first)
        let draft = rig.store.decisions.draft(for: card)
        let waits = view.speaker.scheduleChoice(action, for: card, draft: draft, confirmed: false)
        #expect(waits)
        #expect(rig.floating.choiceUndo.pending[card.id] != nil)
        // Esc first cancels the choice in its window (nothing sent, the stage stays), then leaves the lens.
        let closed = Self.viewer(open: false)
        let first = TickerTheaterLensState.escape(controller: view.speaker, itemID: card.id, typing: false, viewer: closed) {
            rig.main.leaveTheaterLens()
        }
        #expect(first)
        #expect(rig.floating.choiceUndo.pending[card.id] == nil)
        #expect(rig.main.theaterLens != nil)
        #expect(rig.store.items.first { $0.id == card.id }?.interaction?.response == nil, "nothing was sent")
        let second = TickerTheaterLensState.escape(controller: view.speaker, itemID: card.id, typing: false, viewer: closed) {
            rig.main.leaveTheaterLens()
        }
        #expect(second)
        #expect(rig.main.theaterLens == nil)
    }

    @Test func archiveAndOKUseTheTeatroNavigator() throws {
        let rig = try Rig()
        rig.main.present(.focus)
        let card = try #require(rig.deck.first)
        rig.main.openTheater(card)
        let lens = try #require(rig.main.theaterLens)
        let next = rig.floating.theaterArchive(card, navigator: lens.navigator)
        #expect(next != nil)
        #expect(lens.navigator.itemID == next)
        #expect(rig.floating.theaterUndo(navigator: lens.navigator))
        #expect(lens.navigator.itemID == card.id)
    }

    // MARK: Helpers

    static func viewer(open: Bool) -> TickerEscapeOrder.Viewer {
        TickerEscapeOrder.Viewer(isOpen: { open }, close: {})
    }
}
