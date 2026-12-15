import AppKit
import Foundation
import Testing
@testable import MiniBoxCore
@testable import TickerTool

/// W16L: the Teatro answers through the Radar's undo window, a report gets OK and Arquivar, and the Radar's items
/// sit in the Teatro's column. Invented cards only; nothing reaches a model or a sender.
@MainActor @Suite("Teatro answers and items", .serialized)
struct TeatroAnswerMapTests {
    struct Rig {
        let store: TickerStore
        let hud: TickerHUDController
        let defaults: UserDefaults
        let cleanup: () -> Void
    }

    static func rig() throws -> Rig {
        let suite = "minibox.test.teatro-w16l.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(suite + ".json")
        let store = TickerStore(storageURL: url)
        let config = TickerConfigStore(defaults: defaults)
        config.isHUDVisible = false
        let hud = TickerHUDController(store: store, config: config, urgency: .init(defaults: defaults), place: .main,
                                      defaults: defaults, reader: TickerReader(defaults: defaults) { _, _ in nil })
        // The window never ends by itself: the test ends it.
        hud.choiceUndo.sleep = { _ in try? await Task.sleep(for: .seconds(3600)) }
        return Rig(store: store, hud: hud, defaults: defaults, cleanup: {
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: url)
        })
    }

    /// A report from an agent that can receive an answer, like the build report Tiago opened.
    static func report(_ store: TickerStore, _ title: String = "Build 2.1.300 entregue") throws -> TickerItem {
        var item = try #require(store.post(text: title, fullContent: "O build passou. Aprovar o atraso de 350 ms?",
                                           source: "Agente Teste", messageType: "report"))
        item.authenticatedPrincipalID = "local:agente-teste"
        store.restore(item)
        return try #require(store.items.first { $0.id == item.id })
    }

    static func ask(_ store: TickerStore, _ title: String) throws -> TickerItem {
        try #require(store.post(text: title, source: "Agente Teste",
                                interaction: TickerInteractionState(templateID: "decision", ownerPrincipalID: "agente-teste",
                                                                    actions: [.init(id: "yes", label: "Publicar", style: .primary),
                                                                              .init(id: "no", label: "Adiar")])))
    }

    // MARK: 1. A click in the Teatro

    @Test("A Teatro stage click waits in the Radar's undo window; Desfazer sends nothing; the end of the window sends once")
    func stageClickUsesTheUndoWindow() throws {
        let rig = try Self.rig()
        defer { rig.cleanup() }
        let item = try Self.report(rig.store)
        let words = "1. Aprovar o atraso de 350 ms? Aprovar"
        var sent: [Bool] = []
        #expect(rig.hud.scheduleWords(words, label: "Aprovar", actionID: TickerTheaterWords.decisions, about: item) { sent.append($0) })
        let waiting = try #require(rig.hud.choiceUndo.pending[item.id])
        #expect(waiting.actionID == TickerTheaterWords.decisions)
        #expect(waiting.duration == TickerChoiceUndo.window)
        #expect(waiting.headline == "Enviando “Aprovar”…")
        #expect(rig.store.items.first { $0.id == item.id }?.interaction?.response == nil, "nothing leaves during the window")
        // Esc in the Teatro reaches this card's window, as in the Radar.
        #expect(TickerEscapeOrder.step(viewerOpen: false, pending: [waiting], onlyItemID: item.id, openItemID: nil) == .cancelChoice(item.id))

        // Desfazer: nothing was sent, and the buttons come back.
        #expect(rig.hud.choiceUndo.cancel(item.id))
        #expect(rig.hud.choiceUndo.pending[item.id] == nil)
        #expect(rig.store.items.first { $0.id == item.id }?.interaction?.response == nil)
        #expect(sent.isEmpty)

        // A second click, left to run: the same askSender as the reply box, once, then the receipt.
        #expect(rig.hud.scheduleWords(words, label: "Aprovar", actionID: TickerTheaterWords.decisions, about: item) { sent.append($0) })
        rig.hud.choiceUndo.fire(item.id)
        rig.hud.choiceUndo.fire(item.id)
        #expect(sent == [true])
        let saved = try #require(rig.store.items.first { $0.id == item.id }?.interaction)
        #expect(saved.response?.inputText == words)
        #expect(TickerTheaterAnswerState.evaluate(saved, sender: item.source) != nil, "the receipt band takes the dock's place")
    }

    @Test("A plain report suggests one question; a click sends only the question, once, after the undo window")
    func reportSuggestsOneQuestion() throws {
        let rig = try Self.rig()
        defer { rig.cleanup() }
        let item = try Self.report(rig.store)
        #expect(TickerTheaterDock.suggestsFirstQuestion(item, decisionDock: false, alreadySent: false))
        #expect(!TickerTheaterDock.suggestsFirstQuestion(item, decisionDock: true, alreadySent: false), "the dock's answers come first")
        #expect(!TickerTheaterDock.suggestsFirstQuestion(item, decisionDock: false, alreadySent: true), "sent once, never offered again")
        let ask = try Self.ask(rig.store, "Publicar o build agora?")
        #expect(!TickerTheaterDock.suggestsFirstQuestion(ask, decisionDock: false, alreadySent: false), "a card with its own question")

        let question = TheaterDecisionReply.firstQuestion("Como eu testo isso?")
        var sent: [Bool] = []
        #expect(rig.hud.scheduleWords(question, label: TheaterDirectorScript.Cut.askLabel, actionID: TickerTheaterWords.firstQuestion,
                                      about: item) { sent.append($0) })
        // A second click inside the window changes nothing: one message, not two.
        #expect(rig.hud.scheduleWords(question, label: TheaterDirectorScript.Cut.askLabel, actionID: TickerTheaterWords.firstQuestion,
                                      about: item) { sent.append($0) })
        #expect(rig.hud.choiceUndo.pending[item.id]?.headline == "Enviando “Perguntar ao agente”…")
        rig.hud.choiceUndo.fire(item.id)
        #expect(sent == [true])
        #expect(rig.store.items.first { $0.id == item.id }?.interaction?.response?.inputText == "Como eu testo isso?")
    }

    @Test("A decision card keeps its own buttons in the Teatro; their click is the Radar's scheduleChoice")
    func decisionCardKeepsItsButtons() throws {
        let rig = try Self.rig()
        defer { rig.cleanup() }
        let ask = try Self.ask(rig.store, "Publicar o build agora?")
        #expect(TickerTheaterDock.hasOwnAnswers(ask))
        let publish = try #require(ask.interaction?.actions.first)
        #expect(rig.hud.scheduleChoice(publish, for: ask, draft: rig.store.decisions.draft(for: ask), confirmed: false))
        #expect(rig.hud.choiceUndo.pending[ask.id]?.actionID == "yes")
        // A report, and a card whose only button opens the reply box, let the AI's decision dock answer.
        #expect(!TickerTheaterDock.hasOwnAnswers(try Self.report(rig.store)))
        let reply = try #require(rig.store.post(text: "Diga o prazo", source: "Agente Teste",
                                                interaction: TickerInteractionState(ownerPrincipalID: "agente-teste",
                                                                                    actions: [.init(id: "reply", label: "Responder")])))
        #expect(!TickerTheaterDock.hasOwnAnswers(reply))
        // A sender that cannot receive gets no window: the dock says why in words instead.
        var mute = try #require(rig.store.post(text: "Aviso local", source: "Feed", messageType: "report"))
        mute.authenticatedPrincipalID = nil
        rig.store.restore(mute)
        #expect(!rig.hud.scheduleWords("oi", label: "oi", actionID: TickerTheaterWords.firstQuestion, about: mute))
    }

    // MARK: 2. OK and Arquivar on a report

    @Test("A report gets OK and Arquivar: OK marks it read, Arquivar moves the stage on, ⌘Z brings it back")
    func reportOKAndArchive() throws {
        let rig = try Self.rig()
        defer { rig.cleanup() }
        let first = try Self.report(rig.store, "Backup concluído")
        let report = try Self.report(rig.store)
        let ask = try Self.ask(rig.store, "Revisar o contrato?")
        #expect(TickerTheaterReportActions.applies(to: report, waiting: false))
        #expect(!TickerTheaterReportActions.applies(to: report, waiting: true))
        #expect(!TickerTheaterReportActions.applies(to: ask, waiting: false))

        rig.store.markRead(id: report.id, isRead: false)
        let navigator = TickerTheaterNavigator(itemID: report.id)
        rig.hud.theaterOK(report, navigator: navigator)
        #expect(rig.store.items.first { $0.id == report.id }?.isRead == true)
        #expect(navigator.acknowledged[report.id] != nil)

        let entries = rig.hud.theaterMap(current: report.id)
        let expected = TickerTheaterMap.successor(of: report.id, in: entries)
        let next = rig.hud.theaterArchive(report, navigator: navigator)
        #expect(next != nil && next == expected && navigator.itemID == next)
        #expect(rig.store.archivedItems.contains { $0.id == report.id })
        #expect(!rig.store.items.contains { $0.id == report.id })
        #expect(rig.hud.theaterUndoArchive(navigator: navigator))
        #expect(rig.store.items.contains { $0.id == report.id })
        #expect(navigator.itemID == report.id)
        _ = first
    }

    @Test("The Teatro's keys are the Radar's: Return OK, E and ⌫ archive, ⌘Z undo, none while typing")
    func keys() {
        #expect(TickerTheaterKeys.command(key: "\r", keyCode: 36, modifiers: [], typing: false) == .ok)
        #expect(TickerTheaterKeys.command(key: "\u{3}", keyCode: 76, modifiers: [], typing: false) == .ok)
        #expect(TickerTheaterKeys.command(key: "e", keyCode: 14, modifiers: [], typing: false) == .archive)
        #expect(TickerTheaterKeys.command(key: "\u{7f}", keyCode: 51, modifiers: [], typing: false) == .archive)
        #expect(TickerTheaterKeys.command(key: "\u{f728}", keyCode: 117, modifiers: [], typing: false) == .archive)
        #expect(TickerTheaterKeys.command(key: "z", keyCode: 6, modifiers: .command, typing: false) == .undoArchive)
        #expect(TickerTheaterKeys.command(key: "\u{f701}", keyCode: 125, modifiers: [], typing: false) == .next)
        #expect(TickerTheaterKeys.command(key: "j", keyCode: 38, modifiers: [], typing: false) == .next)
        #expect(TickerTheaterKeys.command(key: "\u{f700}", keyCode: 126, modifiers: [], typing: false) == .previous)
        #expect(TickerTheaterKeys.command(key: "k", keyCode: 40, modifiers: [], typing: false) == .previous)
        for (key, code) in [("\r", UInt16(36)), ("e", 14), ("\u{7f}", 51), ("j", 38), ("\u{f701}", 125)] {
            #expect(TickerTheaterKeys.command(key: key, keyCode: code, modifiers: [], typing: true) == nil, "typing \(key)")
        }
        #expect(TickerTheaterKeys.command(key: "e", keyCode: 14, modifiers: .command, typing: false) == nil)
    }

    // MARK: 3. Itens do Radar

    static func entry(_ group: TickerTheaterMapEntry.Group, _ status: TickerTheaterMapEntry.Status) -> TickerTheaterMapEntry {
        TickerTheaterMapEntry(id: UUID(), title: "Item inventado", source: "Agente", group: group, status: status)
    }

    @Test("Itens do Radar lists Precisa de você first, says each status, and clicking or ↑ ↓ switches the item")
    func mapSwitchesTheItem() throws {
        let rig = try Self.rig()
        defer { rig.cleanup() }
        let report = try Self.report(rig.store)
        let ask = try Self.ask(rig.store, "Publicar agora?")
        let answered = try Self.ask(rig.store, "Escolher a cor")
        let id = try #require(answered.interaction?.interactionID)
        _ = rig.store.updateInteraction(interactionID: id) { state in
            state.status = .responded
            state.response = TickerUserResponse(actionID: "yes", actionLabel: "Publicar")
        }
        let items = rig.store.items
        let place: (TickerItem) -> TickerPlacement = { $0.hasPendingInteraction ? .needsYou : .goodToKnow }
        let entries = TickerTheaterMap.entries(items, current: report.id, waiting: [], placement: place, title: \.text)
        #expect(entries.first?.id == ask.id && entries.first?.group == .needsYou)
        let groups: [TickerTheaterMapEntry.Group] = entries.map { (entry: TickerTheaterMapEntry) -> TickerTheaterMapEntry.Group in entry.group }
        let sortedGroups: [TickerTheaterMapEntry.Group] = groups.sorted { (a: TickerTheaterMapEntry.Group, b: TickerTheaterMapEntry.Group) -> Bool in a.rawValue < b.rawValue }
        #expect(groups == sortedGroups)
        #expect(entries.first { $0.id == ask.id }?.status == .needsAnswer)
        #expect(entries.first { $0.id == report.id }?.status == .report)
        #expect(entries.first { $0.id == answered.id }?.status == .answered)
        let sending = TickerTheaterMap.entries(items, current: report.id, waiting: [ask.id], placement: place, title: \.text)
        #expect(sending.first { $0.id == ask.id }?.status == .sending)
        #expect(Set([TickerTheaterMapEntry.Status.needsAnswer, .sending, .answered, .report].map(\.label)).count == 4)
        // A filtered item stays out unless it is the one on stage.
        let filtered = TickerTheaterMap.entries(items, current: report.id, waiting: [],
                                                placement: { $0.id == ask.id ? .filtered : .goodToKnow }, title: \.text)
        #expect(!filtered.contains { $0.id == ask.id })

        let navigator = TickerTheaterNavigator(itemID: report.id)
        var shown: [UUID] = []
        navigator.onChange = { shown.append($0) }
        navigator.select(ask.id)
        #expect(navigator.itemID == ask.id && shown == [ask.id])
        navigator.select(ask.id)
        #expect(shown == [ask.id], "selecting the item on stage changes nothing")
        // ↓ from the first row goes to the second, ↑ comes back, and the ends hold.
        #expect(navigator.step(1, in: entries))
        #expect(navigator.itemID == entries[1].id)
        #expect(navigator.step(-1, in: entries))
        #expect(navigator.itemID == entries[0].id)
        #expect(!navigator.step(-1, in: entries))
        navigator.select(entries[entries.count - 1].id)
        #expect(!navigator.step(1, in: entries))
    }

    @Test("Collapsed, the items are dots around the one on stage")
    func dotsWindow() {
        let many = (0..<20).map { _ in Self.entry(.goodToKnow, .report) }
        let shown = TickerTheaterMap.dotWindow(many, current: many[10].id)
        #expect(shown.count == TickerTheaterMap.maxDots)
        #expect(shown.contains { $0.id == many[10].id })
        #expect(TickerTheaterMap.dotWindow(many, current: many[0].id).first?.id == many[0].id)
        #expect(TickerTheaterMap.dotWindow(many, current: many[19].id).last?.id == many[19].id)
        let six = (0..<6).map { _ in Self.entry(.needsYou, .needsAnswer) }
        #expect(TickerTheaterMap.dotWindow(six, current: six[2].id).count == 6)
        #expect(TickerTheaterMap.successor(of: six[5].id, in: six) == six[4].id)
        #expect(TickerTheaterMap.successor(of: six[0].id, in: [six[0]]) == nil)
    }

    @Test("The Itens do Radar toggle is remembered under minibox.ticker.*")
    func togglePersists() throws {
        let rig = try Self.rig()
        defer { rig.cleanup() }
        #expect(TickerTheaterMap.openKey.hasPrefix("minibox.ticker."))
        #expect(!TickerTheaterMap.isOpen(rig.defaults))
        TickerTheaterMap.setOpen(true, in: rig.defaults)
        #expect(TickerTheaterMap.isOpen(rig.defaults))
        #expect(rig.defaults.bool(forKey: TickerTheaterMap.openKey))
        // The Teatro reads the Radar's own preferences, so the next Teatro opens the same way.
        #expect(TickerTheaterMap.isOpen(rig.hud.defaults))
        TickerTheaterMap.setOpen(false, in: rig.hud.defaults)
        #expect(!TickerTheaterMap.isOpen(rig.defaults))
    }
}
