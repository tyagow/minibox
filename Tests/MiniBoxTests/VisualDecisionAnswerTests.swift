import Foundation
import SwiftUI
import Testing
@testable import MiniBoxCore
@testable import MiniBoxSharedCore
@testable import TickerTool

/// The Decisão lens: a card that asks can be answered from it, a report says it only informs.
@MainActor @Suite("Decisão lens answers")
struct VisualDecisionAnswerTests {
    static let report = """
    Comparamos Postgres ou SQLite para o cache local.
    Postgres: aguenta muitos acessos, mas precisa de um servidor.
    SQLite: é um arquivo só, abre na hora.
    Recomendo SQLite, porque o cache é de um usuário só.
    """

    static func spec() throws -> ChoiceSpec {
        let result = VisualSceneCompiler.compileTier0(title: "Cache", body: report)
        for block in result.spec.blocks { if case .choiceCards(let s) = block.kind { return s } }
        var history = VisualSceneReframeHistory(current: result)
        history.selectLens(.choice)
        for block in history.current.spec.blocks { if case .choiceCards(let s) = block.kind { return s } }
        throw CancellationError()
    }

    @Test("Options match the card's answers by name, ignoring case and accents, or not at all")
    func matching() {
        let choices: [VisualCanvasAnswer.Choice] = [.init(id: "pg", label: "Ficar no postgres"), .init(id: "lite", label: "Usar SQLITE")]
        #expect(VisualCanvasAnswer.match(options: ["Postgres", "SQLite"], choices: choices) == ["Postgres": "pg", "SQLite": "lite"])
        #expect(VisualCanvasAnswer.match(options: ["Março"], choices: [.init(id: "m", label: "Fechar em marco")]) == ["Março": "m"])
        // One option without its own answer: no option becomes a button.
        #expect(VisualCanvasAnswer.match(options: ["Postgres", "SQLite"], choices: [.init(id: "ok", label: "Aprovar")]) == nil)
        // A name inside a longer word is not a match.
        #expect(VisualCanvasAnswer.match(options: ["SQL"], choices: [.init(id: "x", label: "SQLite")]) == nil)
    }

    @Test("A report is read only, matching answers make the options clickable, other answers become buttons")
    func modes() throws {
        let spec = try Self.spec()
        #expect(ChoiceLensMode.resolve(spec, answer: nil) == .readOnly)
        let matching = VisualCanvasAnswer(choices: [.init(id: "pg", label: "Postgres"), .init(id: "lite", label: "SQLite")]) { _ in }
        #expect(ChoiceLensMode.resolve(spec, answer: matching) == .options(["Postgres": "pg", "SQLite": "lite"]))
        let other = VisualCanvasAnswer(choices: [.init(id: "yes", label: "Aprovar"), .init(id: "no", label: "Recusar")]) { _ in }
        #expect(ChoiceLensMode.resolve(spec, answer: other) == .buttons)
    }

    private static func radar() throws -> (TickerStore, TickerHUDController, () -> Void) {
        let suite = "minibox.test.decisao.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(suite + ".json")
        let reader = TickerReader(defaults: defaults) { _, _ in
            #"{"veredito":"precisa","frase":"Uma escolha inventada.","motivo":"inventado","falta":[],"fatos":[],"trecho":""}"#
        }
        let store = TickerStore(storageURL: url)
        let config = TickerConfigStore(defaults: defaults)
        config.isHUDVisible = false
        let controller = TickerHUDController(store: store, config: config, urgency: .init(defaults: defaults),
                                             place: .main, defaults: defaults, reader: reader)
        controller.choiceUndo.sleep = { _ in try? await Task.sleep(for: .seconds(3600)) }
        return (store, controller, {
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: url)
        })
    }

    @Test("Choosing an option in the lens starts the card's undo window with the matching answer, and sends nothing yet")
    func optionGoesThroughUndoWindow() throws {
        let (store, controller, cleanup) = try Self.radar()
        defer { cleanup() }
        let actions: [TickerCardAction] = [.init(id: "pick_pg", label: "Postgres"), .init(id: "pick_lite", label: "SQLite", style: .primary)]
        let item = try #require(store.post(text: "Qual cache?", fullContent: Self.report, source: "Teste",
                                           interaction: TickerInteractionState(templateID: "decision", actions: actions)))
        let draft = store.decisions.draft(for: item)
        let answer = try #require(controller.visualCanvasAnswer(for: item, draft: draft, animation: nil))
        guard case .options(let map) = ChoiceLensMode.resolve(try Self.spec(), answer: answer) else {
            Issue.record("the options should match the card's answers"); return
        }
        answer.choose(try #require(map["SQLite"]))
        #expect(controller.choiceUndo.pending[item.id]?.actionID == "pick_lite")
        #expect(store.activeItems.first { $0.id == item.id }?.isAnswerablePendingInteraction == true)
    }

    @Test("A report has no answers, so the lens gets nothing to send")
    func reportHasNoAnswer() throws {
        let (store, controller, cleanup) = try Self.radar()
        defer { cleanup() }
        let item = try #require(store.post(text: "Cache", fullContent: Self.report, source: "Teste", messageType: "report"))
        #expect(controller.visualCanvasAnswer(for: item, draft: store.decisions.draft(for: item), animation: nil) == nil)
    }
}
