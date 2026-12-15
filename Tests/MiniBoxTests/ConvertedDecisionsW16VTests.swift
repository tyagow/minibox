import Foundation
import Testing
@testable import MiniBoxCore
@testable import TickerTool

/// W16V: decisions an agent sends as numbered prose become a native sheet, Tiago's answers go back as the same
/// `decision_answers` a real sheet sends (plus `converted_from_text`), and the agent gets one contract note.
/// Invented agents and content only. Everything runs in-process: no port, no app data.
@MainActor @Suite(.serialized)
struct ConvertedDecisionsW16VTests {
    typealias JSON = [String: Any]
    typealias Adapter = TickerPassiveDecisionAdapter

    /// An in-process MiniBox with a temporary board: the MCP handler and its broker, nothing else.
    @MainActor final class World {
        let store: TickerStore
        let broker = TickerResponseBroker()
        let handler: TickerMCPHandler
        private let suite: String
        private let dir: URL

        init() throws {
            suite = "minibox.test.w16v.\(UUID())"
            dir = FileManager.default.temporaryDirectory.appendingPathComponent(suite, isDirectory: true)
            let defaults = try #require(UserDefaults(suiteName: suite))
            store = TickerStore(storageURL: dir.appendingPathComponent("board.json"))
            handler = TickerMCPHandler(store: store, config: .init(defaults: defaults), broker: broker,
                                       principalStore: .init(defaults: defaults, secretStore: TickerInMemoryPrincipalSecretStore(),
                                                             responseBroker: broker))
        }

        func tearDown() {
            UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: dir)
        }

        func call(_ tool: String, _ arguments: JSON) async throws -> JSON {
            let body: JSON = ["jsonrpc": "2.0", "id": 1, "method": "tools/call", "params": ["name": tool, "arguments": arguments]]
            let response = await handler.handleAsync(.init(method: "POST", path: "/mcp", body: try JSONSerialization.data(withJSONObject: body)))
            response.onTransportDelivered?()
            let root = try #require(try JSONSerialization.jsonObject(with: response.body) as? JSON)
            let content = try #require((root["result"] as? JSON)?["content"] as? [JSON])
            return try #require(try JSONSerialization.jsonObject(with: Data((content[0]["text"] as? String ?? "").utf8)) as? JSON)
        }

        func inbox(_ session: String) async throws -> JSON { try await call("ticker_inbox", ["session_id": session]) }
    }

    static let prose = RadarW16VRenderTests.prose
    static let headline = "Horta inventada: 4 decisões antes de seguir"

    static func hint() throws -> TickerPassiveDecisionHint {
        try #require(Adapter.analyze(TickerItem(text: headline, fullContent: prose, source: "Agente Horta de teste")))
    }

    static func allAccepted(_ count: Int) -> [String: TickerDecisionItemAnswer] {
        var answers: [String: TickerDecisionItemAnswer] = [:]
        for index in 1...count { answers["D\(index)"] = .init(choice: .accept) }
        return answers
    }

    // MARK: Extraction → sheet

    @Test func proseBecomesASheetWithStableIDsRecommendationsAndMeaning() throws {
        let sheet = Adapter.convertedSheet(for: try Self.hint())
        #expect(sheet.items.map(\.id) == ["D1", "D2", "D3", "D4"])
        #expect(sheet.items.map(\.title) == [
            "Trocar a mangueira inventada por gotejamento?", "Plantar o canteiro B antes da chuva inventada?",
            "Comprar 12 mudas de alface inventada?", "Mover a composteira para o fundo?",
        ])
        let recommendations: [String] = sheet.items.map(\.recommendation)
        let expected: [String] = ["sim, seguir com isso", "não seguir com isso", "sim, seguir com isso",
                                  "o texto não diz sim ou não; leia e decida"]
        #expect(recommendations == expected)
        let firstMeaning = sheet.items[0].meaning ?? ""
        #expect(firstMeaning.contains("40% menos água"))
        // Accepting a "não" recommendation answers "Não": the tiles say the answer itself.
        #expect(sheet.items[1].acceptLabel == "Não" && sheet.items[1].oppositeLabel == "Sim")
        #expect(sheet.items[0].acceptLabel == "Sim" && sheet.items[0].oppositeLabel == "Não")
        #expect(sheet.items.allSatisfy { $0.stakes == .normal })
        // No tile claims "Recomendado" where the agent recommended nothing.
        #expect(sheet.items.map(\.withoutRecommendation) == [nil, nil, nil, true])
        let shown = TickerReadingView.decisionSheet(from: sheet)
        #expect(shown.items.map(\.marksRecommendedTile) == [true, true, true, false])
        // MiniBox read the recommendation, so nothing is preselected for Tiago.
        #expect(!sheet.preselectNormalRecommendations)
        let refs = Adapter.convertedDecisions(for: try Self.hint())
        #expect(refs.map(\.id) == ["D1", "D2", "D3", "D4"] && refs.map(\.number) == [1, 2, 3, 4])
        // The sheet passes the same parser a real decision_sheet passes.
        let raw: JSON = ["items": sheet.items.map { ["id": $0.id, "title": $0.title, "recommendation": $0.recommendation] }]
        let parsed = try TickerDecisionSheetIngestion.parse(raw: raw)
        #expect(parsed.items.map(\.id) == sheet.items.map(\.id))
    }

    @Test func partialAnswersFollowTheDecisionSheetRules() throws {
        let sheet = Adapter.convertedSheet(for: try Self.hint())
        var answers: [String: TickerDecisionItemAnswer] = ["D1": .init(choice: .accept)]
        #expect(Adapter.answerProblem(sheet: sheet, answers: answers) == "Faltam 3 decisões pendentes (começando por D2).")
        let pendingLabel = Adapter.submitLabel(sheet: sheet, answers: answers)
        #expect(pendingLabel.label == "3 decisões pendentes" && !pendingLabel.ready)
        answers = Self.allAccepted(4)
        answers["D4"] = .init(choice: .change, note: "  ")
        #expect(Adapter.answerProblem(sheet: sheet, answers: answers) == "Escreva como prefere alterar o item D4 antes de enviar.")
        answers["D4"] = .init(choice: .change, note: "Só depois de medir o quintal inventado")
        #expect(Adapter.answerProblem(sheet: sheet, answers: answers) == nil)
        let ready = Adapter.submitLabel(sheet: sheet, answers: answers)
        #expect(ready.label == "Enviar 4 respostas" && ready.ready)
    }

    // MARK: Answer path

    /// (a) A plain update with no question at all: answers reach the agent as decision_answers + converted_from_text.
    @Test func plainUpdateWithoutInteractionSendsStructuredAnswers() async throws {
        let world = try World()
        defer { world.tearDown() }
        let posted = try await world.call("ticker_post", ["text": Self.headline, "full_content": Self.prose,
                                                          "source": "Agente Horta de teste", "session_id": "horta-teste"])
        let warning = try #require(posted["contract_warning"] as? JSON)
        #expect(warning["code"] as? String == "passive_decision_card")
        let item = try #require(world.store.items.first)
        #expect(item.interaction == nil && item.canReachSender)

        // Nothing goes to the agent before Tiago submits, and an incomplete sheet sends nothing.
        let before = try await world.inbox("horta-teste")
        #expect((before["responses"] as? [JSON])?.isEmpty == true)
        let partial = world.broker.commitConvertedDecisions(itemID: item.id, answers: ["D1": .init(choice: .accept)], store: world.store)
        #expect(partial == .needsAnswers("Faltam 3 decisões pendentes (começando por D2)."))
        #expect(world.store.items.first?.interaction == nil)
        let stillEmpty = try await world.inbox("horta-teste")
        #expect((stillEmpty["responses"] as? [JSON])?.isEmpty == true)

        var answers = Self.allAccepted(4)
        answers["D2"] = .init(choice: .opposite)
        answers["D4"] = .init(choice: .change, note: "Mover só a metade")
        guard case .committed(let response) = world.broker.commitConvertedDecisions(itemID: item.id, answers: answers, store: world.store) else {
            Issue.record("Expected the converted answers to commit")
            return
        }
        #expect(response.responderKind == "human" && response.actionID == "submit_decisions")
        let row = try #require((try await world.inbox("horta-teste"))["responses"] as? [JSON]).first
        try Self.expectConvertedPayload(try #require(row))
        // The card now carries the sheet it was answered with, so it shows the answers and is never converted twice.
        let answered = try #require(world.store.items.first)
        #expect(answered.interaction?.decisionSheet?.items.count == 4)
        #expect(Adapter.analyze(answered) == nil)
    }

    /// (b) A card whose only button is "Enviar dúvida": the same payload, and that button is never needed.
    @Test func cardWithOnlyEnviarDuvidaSendsStructuredAnswers() async throws {
        let world = try World()
        defer { world.tearDown() }
        let posted = try await world.call("ticker_post_interactive", [
            "text": Self.headline, "full_content": Self.prose, "source": "Agente Horta de teste", "session_id": "horta-duvida",
            "actions": [["id": "duvida", "label": "Enviar dúvida", "style": "secondary"]],
        ])
        #expect((posted["contract_warning"] as? JSON)?["code"] as? String == "passive_decision_card")
        let item = try #require(world.store.items.first)
        let interactionID = try #require(item.interaction?.interactionID)
        // The converted action is refused without the answers it carries.
        let bare = world.broker.commitResponse(interactionID: interactionID, actionID: "submit_decisions", store: world.store)
        #expect(bare == .invalidAction)
        guard case .committed = world.broker.commitConvertedDecisions(itemID: item.id, answers: Self.allAccepted(4),
                                                                       note: "Pode seguir.", store: world.store) else {
            Issue.record("Expected the converted answers to commit")
            return
        }
        let row = try #require((try await world.inbox("horta-duvida"))["responses"] as? [JSON]).first
        let payload = try #require(row)
        try Self.expectConvertedPayload(payload, opposite: nil, change: nil)
        let note = payload["input_text"] as? String ?? ""
        #expect(note.hasPrefix("Pode seguir."))
    }

    static func expectConvertedPayload(_ row: JSON, opposite: String? = "D2", change: String? = "D4") throws {
        #expect(row["converted_from_text"] as? Bool == true)
        #expect(row["action_id"] as? String == "submit_decisions")
        #expect(row["responder_kind"] as? String == "human")
        let answers = try #require(row["decision_answers"] as? [String: JSON])
        #expect(Set(answers.keys) == ["D1", "D2", "D3", "D4"])
        for (id, answer) in answers {
            let expected = id == opposite ? "opposite" : id == change ? "change" : "accept"
            #expect(answer["choice"] as? String == expected, "\(id)")
        }
        if let change { #expect(answers[change]?["note"] as? String == "Mover só a metade") }
        let refs = try #require(row["converted_decisions"] as? [JSON])
        #expect(refs.map { $0["id"] as? String } == ["D1", "D2", "D3", "D4"])
        #expect(refs.map { $0["number"] as? Int } == [1, 2, 3, 4])
        #expect(refs.first?["title"] as? String == "Trocar a mangueira inventada por gotejamento?")
        let summary = row["input_text"] as? String ?? ""
        #expect(summary.contains("D1 · Trocar a mangueira inventada por gotejamento? — Sim"))
    }

    // MARK: Teach

    @Test func theContractNoteReachesTheAgentOnceAndIsNeverAnAnswer() async throws {
        let world = try World()
        defer { world.tearDown() }
        let args: JSON = ["text": Self.headline, "full_content": Self.prose, "source": "Agente Horta de teste", "session_id": "horta-nota"]
        let first = try await world.call("ticker_post", args)
        #expect(first["contract_warning"] != nil)
        let inbox = try await world.inbox("horta-nota")
        let notes = try #require(inbox["contract_notes"] as? [JSON])
        #expect(notes.count == 1)
        let note = try #require(notes.first)
        #expect(note["code"] as? String == "passive_decision_card")
        #expect(note["kind"] as? String == "contract_note" && note["from"] as? String == "minibox")
        #expect(note["counts_as_answer"] as? Bool == false)
        #expect(note["example_payload"] as? String == MiniBoxCapabilityRegistry.decisionSheetExample)
        #expect((note["message"] as? String)?.contains("decision_sheet") == true)
        // Not a reply, not a card: no response row, no new Radar item, nothing pending for Tiago.
        #expect((inbox["responses"] as? [JSON])?.isEmpty == true)
        #expect(world.store.items.count == 1)
        #expect(world.store.items.allSatisfy { $0.interaction?.response == nil })

        // Delivered once. A second prose post the same day still gets the post-time warning, but no second note.
        let again = try await world.inbox("horta-nota")
        #expect(again["contract_notes"] == nil)
        var second = args
        second["text"] = "Horta inventada: mais 4 decisões"
        let repeated = try await world.call("ticker_post", second)
        #expect((repeated["contract_warning"] as? JSON)?["code"] as? String == "passive_decision_card")
        let later = try await world.inbox("horta-nota")
        #expect(later["contract_notes"] == nil)
        // Another agent learns on its own.
        var other = args
        other["session_id"] = "pomar-nota"
        _ = try await world.call("ticker_post", other)
        let otherInbox = try await world.inbox("pomar-nota")
        #expect((otherInbox["contract_notes"] as? [JSON])?.count == 1)
    }

    @Test func theListenerWakesForANoteAndTheBookKeeps24Hours() async throws {
        let world = try World()
        defer { world.tearDown() }
        _ = try await world.call("ticker_post", ["text": Self.headline, "full_content": Self.prose,
                                                 "source": "Agente Horta de teste", "session_id": "horta-escuta"])
        let woke = try await world.call("ticker_wait", ["session_id": "horta-escuta", "wait_ms": 1000])
        #expect(woke["timed_out"] as? Bool == false)
        #expect((woke["contract_notes"] as? [JSON])?.count == 1)

        var book = TickerContractNoteBook()
        let warning = PassiveDecisionWarning(code: "passive_decision_card", message: "Use decision_sheet.",
                                             capabilityID: "decision_sheet", examplePayload: "{}")
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        let card = UUID()
        let queued = book.queue(warning, principalID: "local:horta", itemID: card, now: start)
        let note = try #require(queued)
        let hourLater = book.queue(warning, principalID: "local:horta", itemID: card, now: start.addingTimeInterval(3600))
        #expect(hourLater == nil)
        book.markDelivered([note.id], principalID: "local:horta")
        #expect(book.pending(for: "local:horta").isEmpty)
        let almostDay = book.queue(warning, principalID: "local:horta", itemID: card, now: start.addingTimeInterval(86_399))
        #expect(almostDay == nil)
        let nextDay = book.queue(warning, principalID: "local:horta", itemID: card, now: start.addingTimeInterval(86_401))
        #expect(nextDay != nil)
    }

    // MARK: Unchanged and removed

    @Test func aRealDecisionSheetCardIsUnchanged() async throws {
        let world = try World()
        defer { world.tearDown() }
        let posted = try await world.call("ticker_post_interactive", [
            "text": "Horta inventada: 2 decisões", "full_content": Self.prose, "source": "Agente Horta de teste",
            "session_id": "horta-folha", "template": "decision_sheet",
            "actions": [["id": "submit_decisions", "label": "Enviar", "style": "primary"]],
            "decision_sheet": ["items": [
                ["id": "D1", "title": "Trocar a mangueira?", "recommendation": "Sim"],
                ["id": "D2", "title": "Plantar o canteiro B?", "recommendation": "Não"],
            ]],
        ])
        #expect(posted["contract_warning"] == nil)
        let item = try #require(world.store.items.first)
        #expect(Adapter.analyze(item) == nil)
        let draft = world.store.decisions.draft(for: item)
        #expect(draft.decisionAnswers["D1"]?.choice == .accept)
        guard case .committed = world.store.decisions.commit(draft, actionID: "submit_decisions", explicitClick: true, store: world.store) else {
            Issue.record("Expected the real sheet to commit")
            return
        }
        let inbox = try await world.inbox("horta-folha")
        let row = try #require((inbox["responses"] as? [JSON])?.first)
        #expect(row["converted_from_text"] == nil && row["converted_decisions"] == nil)
        #expect((row["decision_answers"] as? [String: JSON])?.keys.sorted() == ["D1", "D2"])
        #expect(inbox["contract_notes"] == nil)
    }

    @Test func theAgentContractSaysProseIsConverted() {
        let rule = MiniBoxCapabilityRegistry.convertedDecisionsRule
        #expect(rule.contains("converted_from_text") && rule.contains("send decision_sheet directly"))
        #expect(TickerProtocolContract.initializeInstructions.contains(rule))
        let capability = MiniBoxCapabilityRegistry.all.first { $0.id == "decision_sheet" }
        #expect(capability?.howToUse.contains(rule) == true)
    }

    /// Tiago never confirms outside the Radar: the old banner's wording is gone from every source file.
    @Test func noScreenSendsTiagoToTheAgentsPage() throws {
        let sources = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("Sources", isDirectory: true)
        let files = try #require(FileManager.default.enumerator(at: sources, includingPropertiesForKeys: nil))
        var hits: [String] = []
        for case let url as URL in files where url.pathExtension == "swift" {
            let text = try String(contentsOf: url, encoding: .utf8)
            if text.contains("Decida na página dele") || text.contains("Abrir página externa") { hits.append(url.lastPathComponent) }
        }
        #expect(hits.isEmpty, "\(hits)")
    }
}
