import Foundation
import MiniBoxCore
import Testing
@testable import TickerTool

struct DecisionSheetContractTests {
    private typealias Ingestion = TickerDecisionSheetIngestion
    private let headline = "Plano pronto: review 27% mais barata e as 4 vistas. Preciso de 4 respostas"
    private let questions = [
        "Aprovar o plano?",
        "Infraestrutura comum do devops com um leitor em vez de dois?",
        "Subir o limite mensal de US$ 300 para US$ 450?",
        "Construir direto dos protótipos, sem novo desenho?"
    ]
    private let item = ["title": " Proceed? ", "recommendation": " Yes "]

    @Test func brainReviewSheetAndAnswers() throws {
        let rows = questions.enumerated().map { index, question in
            ["title": question, "recommendation": "Recomendo sim.", "stakes": index == 2 ? "high" : "normal"]
        }
        let sheet = try Ingestion.parse(raw: ["title": headline, "items": rows] as [String: Any])
        #expect(sheet.title == headline)
        #expect(sheet.items.map(\.title) == questions)
        #expect(sheet.items.map(\.id) == ["D1", "D2", "D3", "D4"])
        #expect(sheet.items[2].stakes == .high)
        #expect(sheet.preselectNormalRecommendations)

        let answers = try Ingestion.parseAnswers(raw: [
            "D3": ["choice": "change", "note": "  Manter US$ 300  "],
            "D2": ["choice": "opposite"], "D1": ["choice": "accept"]
        ], sheet: sheet)
        #expect(answers["D3"] == TickerDecisionItemAnswer(choice: .change, note: "Manter US$ 300"))
        let serialized = Ingestion.serializeAnswers(answers)
        #expect(JSONSerialization.isValidJSONObject(serialized))
        #expect(try Ingestion.parseAnswers(raw: serialized) == answers)
        let summary = Ingestion.formatSummary(answers: answers, sheet: sheet)
        #expect(summary.split(separator: "\n").map { String($0.prefix(2)) } == ["D1", "D2", "D3"])
        #expect(summary.contains("Manter US$ 300"))
        #expect(summary.contains(questions[1]))
    }

    @Test func normalizesAliasesAndCapsOptionalFields() throws {
        let long = String(repeating: "á", count: 510)
        let row: [String: Any] = [
            "id": "  a b._- ", "title": " Test ", "recommendation": " Yes ",
            "meaning": long, "ifAccept": long, "if_opposite": " No ",
            "accept_label": long, "oppositeLabel": " Skip ", "evidence": Array(repeating: long, count: 7)
        ]
        let raw: [String: Any] = [
            "title": long, "summary": long, "preselectNormalRecommendations": false, "items": [row]
        ]
        let sheet = try Ingestion.parse(raw: raw)
        #expect(sheet.title?.count == 240)
        #expect(sheet.summary?.count == 500)
        #expect(!sheet.preselectNormalRecommendations)
        let parsed = try #require(sheet.items.first)
        #expect(parsed.id == "a_b._-")
        #expect(parsed.title == "Test" && parsed.recommendation == "Yes")
        #expect(parsed.meaning?.count == 500 && parsed.ifAccept?.count == 500)
        #expect(parsed.ifOpposite == "No")
        #expect(parsed.acceptLabel?.count == 48 && parsed.oppositeLabel == "Skip")
        #expect(parsed.evidence.count == 6 && parsed.evidence.first?.count == 240)
        #expect(parsed.stakes == .normal)
        let other = try Ingestion.parse(raw: ["items": [
            ["id": " ", "title": "One", "recommendation": "Yes", "acceptLabel": "Go", "ifOpposite": "Stop"],
            ["id": String(repeating: "x", count: 33), "title": "Two", "recommendation": "No"]
        ]])
        #expect(other.items[0].id == "D1" && other.items[1].id.count == 32)
        #expect(other.items[0].acceptLabel == "Go" && other.items[0].ifOpposite == "Stop")
    }

    @Test func enforcesSheetBoundsAndIdentity() throws {
        let rows = Array(repeating: item, count: 12)
        #expect(try Ingestion.parse(raw: ["items": rows]).items.count == 12)
        #expect(throws: TickerDecisionSheetError.self) { try Ingestion.parse(raw: ["items": []]) }
        #expect(throws: TickerDecisionSheetError.self) { try Ingestion.parse(raw: ["items": rows + [item]]) }
        let duplicates = ["a b", "a_b"].map { id in item.merging(["id": id]) { _, new in new } }
        #expect(throws: TickerDecisionSheetError.self) { try Ingestion.parse(raw: ["items": duplicates]) }
        for (key, value) in [("title", " "), ("recommendation", "\n"), ("stakes", "urgent"),
                             ("title", String(repeating: "x", count: 241)),
                             ("recommendation", String(repeating: "x", count: 281))] {
            var bad = item
            bad[key] = value
            #expect(throws: TickerDecisionSheetError.self) { try Ingestion.parse(raw: ["items": [bad]]) }
        }
    }

    @Test func rejectsAmbiguousAnswers() throws {
        let sheet = try Ingestion.parse(raw: ["items": [item]])
        #expect(!TickerDecisionItemAnswer(choice: .change).isValid)
        #expect(throws: TickerDecisionSheetError.self) {
            try Ingestion.parseAnswers(raw: ["D1": ["choice": "change", "note": " \n "]], sheet: sheet)
        }
        #expect(throws: TickerDecisionSheetError.self) {
            try Ingestion.parseAnswers(raw: ["D2": ["choice": "accept"]], sheet: sheet)
        }
        #expect(throws: TickerDecisionSheetError.self) {
            try Ingestion.parseAnswers(raw: ["D1": ["choice": "maybe"]])
        }
    }

    /// A visual review asks for a variant and pins. Its passive "need more context" button is not a missing decision sheet.
    @Test func visualReviewNeverGetsThePassiveDecisionWarning() {
        let actions = [(id: "ok", label: "OK", style: "secondary"),
                       (id: "need_more_context", label: "Need more context", style: "secondary")]
        let body = "1. Qual variante fica? 2. Onde a dica cobre o texto?"
        #expect(Ingestion.detectPassiveDecisionCardWarning(
            templateID: "visual_review", text: "Revisar o card", details: nil, fullContent: body, actions: actions, hasDecisionSheet: false
        ) == nil)
        #expect(Ingestion.detectPassiveDecisionCardWarning(
            templateID: "decision", text: "Revisar o card", details: nil, fullContent: body, actions: actions, hasDecisionSheet: false
        ) != nil)
    }

    @Test func warnsOnlyForMissingDecisionControls() throws {
        let passive = [(id: "duvida", label: "Enviar dúvida", style: "secondary")]
        let active = [(id: "approve", label: "Approve", style: "primary"),
                      (id: "reject", label: "Reject", style: "destructive")]
        let prose = questions.enumerated().map { "\($0.offset + 1). **\($0.element)** Recomendo sim." }.joined(separator: "\n")
        let warning = try #require(Ingestion.detectPassiveDecisionCardWarning(
            templateID: "decision", text: headline, details: "Este cartão não aprova nada. Você confirma na página do Praxis.",
            fullContent: prose, actions: passive, hasDecisionSheet: false
        ))
        #expect(warning.capabilityID == "decision_sheet")
        #expect(warning.message.contains("decision_answers"))
        let example = try #require(try JSONSerialization.jsonObject(with: Data(warning.examplePayload.utf8)) as? [String: Any])
        #expect(try Ingestion.parse(raw: example["decision_sheet"]).items.count == 1)
        #expect(Ingestion.detectPassiveDecisionCardWarning(
            templateID: nil, text: headline, details: nil, fullContent: nil, actions: passive, hasDecisionSheet: false
        ) != nil)
        #expect(Ingestion.detectPassiveDecisionCardWarning(
            templateID: nil, text: "Plan", details: "Waiting for your decisions", fullContent: nil, actions: [], hasDecisionSheet: false
        ) != nil)
        #expect(Ingestion.detectPassiveDecisionCardWarning(
            templateID: "decision", text: headline, details: nil, fullContent: prose, actions: active, hasDecisionSheet: false
        ) != nil)
        #expect(Ingestion.detectPassiveDecisionCardWarning(
            templateID: "approval", text: "Approve deploy?", details: nil, fullContent: "1. Build 2. Deploy", actions: active, hasDecisionSheet: false
        ) == nil)
        #expect(Ingestion.detectPassiveDecisionCardWarning(
            templateID: "read_ack", text: "Deploy completed", details: nil, fullContent: "1. Built 2. Shipped", actions: [], hasDecisionSheet: false
        ) == nil)
        #expect(Ingestion.detectPassiveDecisionCardWarning(
            templateID: "decision_sheet", text: headline, details: nil, fullContent: prose, actions: [], hasDecisionSheet: true
        ) == nil)
    }

    @Test func gen5DeltaAndPublishedExample() throws {
        let tracker = MiniBoxProtocolDeltaTracker()
        #expect(MiniBoxCapabilityRegistry.currentGeneration == 5)
        for previous in [1, 2, 3, 4] {
            let key = "gen-\(previous)"
            let delta = try #require(tracker.consumeUpdate(for: key, clientKnownGeneration: previous))
            #expect(delta.previousGeneration == previous && delta.protocolGeneration == 5)
            #expect(delta.newCapabilities.map(\.id) == ["session_delivery"])
            #expect(tracker.consumeUpdate(for: key, clientKnownGeneration: previous) == nil)
        }
        #expect(tracker.consumeUpdate(for: "new", clientKnownGeneration: 5) == nil)
        let skill = MiniBoxAgentSkillInstaller.canonicalSkillMarkdown()
        for term in ["scripts/minibox-listen.sh", "ticker_wait", "ticker_answer", "mode=inform", "t3code"] {
            #expect(skill.contains(term) && TickerProtocolContract.initializeInstructions.contains(term))
        }
        let block = try #require(skill.components(separatedBy: "```json\n").dropFirst()
            .map { $0.components(separatedBy: "\n```")[0] }.first { $0.contains("decision_sheet") })
        #expect(MiniBoxCapabilityRegistry.all.first { $0.id == "decision_sheet" }?.examplePayload == block)
        let payload = try #require(try JSONSerialization.jsonObject(with: Data(block.utf8)) as? [String: Any])
        #expect(payload["template"] as? String == "decision_sheet")
        let sheet = try Ingestion.parse(raw: payload["decision_sheet"])
        #expect(sheet.items.first?.id == "D1")
        #expect(sheet.items.first?.ifAccept != nil && sheet.items.first?.ifOpposite != nil)
        #expect(sheet.preselectNormalRecommendations)
        for prompt in [skill, MiniBoxAgentSkillInstaller.shortPrompt, MiniBoxAgentSkillInstaller.quickTalkToMePrompt(),
                       MiniBoxAgentSkillInstaller.quickTalkToMePrompt(english: true)] {
            #expect(prompt.contains("decision_sheet") && prompt.contains("decision_answers") && prompt.contains("Enviar dúvida"))
        }
        #expect(JSONSerialization.isValidJSONObject(Ingestion.decisionSheetMCPSchema()))
        #expect(JSONSerialization.isValidJSONObject(Ingestion.decisionAnswersResponseSchema()))
    }

    @MainActor
    @Test func endToEndMCPDecisionSheetAndPassiveWarning() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("minibox.test.ds.\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let suite = "minibox.test.ds.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer {
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: dir)
        }

        let store = TickerStore(storageURL: dir.appendingPathComponent("board.json"), feedsStorageURL: dir.appendingPathComponent("feeds.json"))
        let broker = TickerResponseBroker()
        let handler = TickerMCPHandler(
            store: store,
            config: TickerConfigStore(defaults: defaults),
            broker: broker,
            templateStore: TickerTemplateStore(storageURL: dir.appendingPathComponent("templates.json")),
            principalStore: TickerPrincipalStore(defaults: defaults, secretStore: TickerInMemoryPrincipalSecretStore(), responseBroker: broker)
        )

        // 1. Passive brain-review card with only "Enviar dúvida" emits contract_warning automatically.
        let passiveBody: [String: Any] = [
            "text": headline,
            "details": "Este cartão não aprova nada. Você confirma na página.",
            "full_content": "1. Aprovar o plano?\n2. Subir limite para US$ 450?",
            "template": "decision",
            "actions": [["id": "duvida", "label": "Enviar dúvida", "style": "secondary"]]
        ]
        let passiveData = try JSONSerialization.data(withJSONObject: passiveBody)
        let passiveResp = handler.handle(TickerHTTPRequest(method: "POST", path: "/api/interactions", body: passiveData))
        #expect(passiveResp.statusCode == 201)
        let passiveJSON = try #require(try JSONSerialization.jsonObject(with: passiveResp.body) as? [String: Any])
        let warning = try #require(passiveJSON["contract_warning"] as? [String: Any])
        #expect(warning["code"] as? String == "passive_decision_card")
        #expect(warning["capability_id"] as? String == "decision_sheet")

        // 2. Real 2-way decision_sheet card with high-stakes item D3 enforces safety & returns decision_answers.
        let sheetBody: [String: Any] = [
            "text": headline,
            "details": "4 decisões do plano",
            "full_content": "Custo médio cai de US$ 495 para US$ 360 (-27%).",
            "template": "decision_sheet",
            "decision_sheet": [
                "title": "Plano de Review",
                "preselect_normal_recommendations": true,
                "items": [
                    ["id": "D1", "title": "Aprovar o plano?", "recommendation": "Sim", "stakes": "normal"],
                    ["id": "D2", "title": "Um leitor no devops comum?", "recommendation": "Sim (-US$ 77/mês)", "stakes": "normal"],
                    ["id": "D3", "title": "Subir limite mensal para US$ 450?", "recommendation": "Sim (teto de US$ 450)", "stakes": "high"],
                    ["id": "D4", "title": "Construir direto dos protótipos?", "recommendation": "Sim", "stakes": "normal"]
                ]
            ]
        ]
        let sheetData = try JSONSerialization.data(withJSONObject: sheetBody)
        let sheetResp = handler.handle(TickerHTTPRequest(method: "POST", path: "/api/interactions", body: sheetData))
        #expect(sheetResp.statusCode == 201)
        let sheetJSON = try #require(try JSONSerialization.jsonObject(with: sheetResp.body) as? [String: Any])
        #expect(sheetJSON["contract_warning"] == nil)
        let ixID = try #require(sheetJSON["interaction_id"] as? String)
        let item = try #require(store.item(interactionID: ixID))

        // Draft pre-selects normal D1/D2/D4, NEVER high-stakes D3.
        let draft = store.decisions.draft(for: item)
        #expect(draft.decisionAnswers["D1"]?.choice == .accept)
        #expect(draft.decisionAnswers["D2"]?.choice == .accept)
        #expect(draft.decisionAnswers["D3"] == nil)
        #expect(draft.decisionAnswers["D4"]?.choice == .accept)

        // Commit blocked while D3 is pending.
        #expect(store.decisions.commit(draft, actionID: "submit_decisions", explicitClick: true, store: store) == nil)
        #expect(draft.commitFeedback?.contains("D3") == true)

        // Setting D3 to change without note still blocks; adding note succeeds and returns decision_answers!
        draft.decisionAnswers["D3"] = TickerDecisionItemAnswer(choice: .change, note: "   ")
        #expect(store.decisions.commit(draft, actionID: "submit_decisions", explicitClick: true, store: store) == nil)
        draft.decisionAnswers["D3"] = TickerDecisionItemAnswer(choice: .change, note: "Subir para US$ 400 primeiro")

        let commit = store.decisions.commit(draft, actionID: "submit_decisions", explicitClick: true, store: store)
        guard case .committed(let response) = commit else {
            Issue.record("Expected committed response")
            return
        }
        #expect(response.decisionAnswers["D1"]?.choice == .accept)
        #expect(response.decisionAnswers["D3"]?.choice == .change)
        #expect(response.decisionAnswers["D3"]?.note == "Subir para US$ 400 primeiro")
        let responseDict = response.toDictionary()
        let serializedAnswers = try #require(responseDict["decision_answers"] as? [String: [String: Any]])
        #expect(serializedAnswers["D3"]?["choice"] as? String == "change")
        #expect(serializedAnswers["D3"]?["note"] as? String == "Subir para US$ 400 primeiro")
    }
}
