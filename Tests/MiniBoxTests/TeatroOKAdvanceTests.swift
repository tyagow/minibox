import AppKit
import Foundation
import Testing
@testable import MiniBoxCore
@testable import TickerTool

/// W16M: "OK, li" waits while the AI's decisions are pending, and OK moves the Teatro to the next item without
/// archiving it. ⌘Z undoes the OK. Invented cards only; nothing reaches a model or a sender.
@MainActor @Suite("Teatro OK advances", .serialized)
struct TeatroOKAdvanceTests {
    typealias Rig = TeatroAnswerMapTests.Rig

    /// Three invented reports and the Teatro's list of them, in the Radar's order.
    static func threeReports(_ rig: Rig) throws -> [TickerTheaterMapEntry] {
        for title in ["Backup noturno concluído", "Teste de carga: 3 de 41 falharam", "Build 2.1.300 entregue"] {
            let item = try TeatroAnswerMapTests.report(rig.store, title)
            rig.store.markRead(id: item.id, isRead: false)
        }
        let entries = rig.hud.theaterMap(current: nil)
        try #require(entries.count == 3)
        return entries
    }

    // MARK: Rule 2

    @Test("OK, li is hidden while the decision dock has unanswered decisions, and returns once they are answered")
    func okHiddenWhileDecisionsPending() {
        #expect(!TickerTheaterReportActions.showsOK(decisionsPending: true))
        #expect(TickerTheaterReportActions.showsOK(decisionsPending: false))
    }

    // MARK: Rule 3

    @Test("OK marks the item read, keeps it on the Radar and moves the stage to the next row")
    func okAdvances() throws {
        let rig = try TeatroAnswerMapTests.rig()
        defer { rig.cleanup() }
        let entries = try Self.threeReports(rig)
        let first = try #require(rig.store.items.first { $0.id == entries[0].id })
        let navigator = TickerTheaterNavigator(itemID: first.id)

        let next = rig.hud.theaterOK(first, navigator: navigator)
        #expect(next == entries[1].id)
        #expect(navigator.itemID == entries[1].id)
        // Read, not archived: it stays on the Radar.
        #expect(rig.store.items.first { $0.id == first.id }?.isRead == true)
        #expect(rig.store.items.contains { $0.id == first.id })
        #expect(!rig.store.archivedItems.contains { $0.id == first.id })
        #expect(navigator.acknowledged[first.id] != nil)
        #expect(rig.hud.theaterMap(current: navigator.itemID).contains { $0.id == first.id })
    }

    @Test("OK on the last item stays on it and says it was marked as read")
    func okOnLastItemStays() throws {
        let rig = try TeatroAnswerMapTests.rig()
        defer { rig.cleanup() }
        let entries = try Self.threeReports(rig)
        let last = try #require(rig.store.items.first { $0.id == entries[2].id })
        let navigator = TickerTheaterNavigator(itemID: last.id)

        #expect(rig.hud.theaterOK(last, navigator: navigator) == nil)
        #expect(navigator.itemID == last.id)
        #expect(navigator.acknowledged[last.id] != nil)
        #expect(rig.store.items.first { $0.id == last.id }?.isRead == true)
    }

    @Test("⌘Z after OK makes the item unread again and brings it back on stage; ⌘Z after Arquivar still restores")
    func undoAfterOK() throws {
        let rig = try TeatroAnswerMapTests.rig()
        defer { rig.cleanup() }
        let entries = try Self.threeReports(rig)
        let first = try #require(rig.store.items.first { $0.id == entries[0].id })
        let navigator = TickerTheaterNavigator(itemID: first.id)

        rig.hud.theaterOK(first, navigator: navigator)
        #expect(navigator.itemID == entries[1].id)
        #expect(rig.hud.theaterUndo(navigator: navigator))
        #expect(navigator.itemID == first.id)
        #expect(rig.store.items.first { $0.id == first.id }?.isRead == false)
        #expect(navigator.acknowledged[first.id] == nil)

        // An item that was already read stays read after the undo; only the stage comes back.
        rig.store.markRead(id: first.id)
        let read = try #require(rig.store.items.first { $0.id == first.id })
        rig.hud.theaterOK(read, navigator: navigator)
        #expect(rig.hud.theaterUndo(navigator: navigator))
        #expect(navigator.itemID == first.id)
        #expect(rig.store.items.first { $0.id == first.id }?.isRead == true)

        // The archive's undo keeps working through the same key.
        let archived = rig.hud.theaterArchive(read, navigator: navigator)
        #expect(archived != nil)
        #expect(rig.hud.theaterUndo(navigator: navigator))
        #expect(rig.store.items.contains { $0.id == first.id })
        #expect(navigator.itemID == first.id)
        // Nothing left to undo.
        #expect(!rig.hud.theaterUndo(navigator: navigator))
    }
}
