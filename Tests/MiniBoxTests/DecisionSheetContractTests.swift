import Foundation
import MiniBoxCore
import Testing
import TickerTool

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

    @Test func gen3DeltaAndPublishedExample() throws {
        let tracker = MiniBoxProtocolDeltaTracker()
        #expect(MiniBoxCapabilityRegistry.currentGeneration == 3)
        for previous in [1, 2] {
            let key = "gen-\(previous)"
            let delta = try #require(tracker.consumeUpdate(for: key, clientKnownGeneration: previous))
            #expect(delta.previousGeneration == previous && delta.protocolGeneration == 3)
            #expect(delta.newCapabilities.map(\.id) == ["decision_sheet"])
            #expect(tracker.consumeUpdate(for: key, clientKnownGeneration: previous) == nil)
        }
        #expect(tracker.consumeUpdate(for: "new", clientKnownGeneration: 3) == nil)
        let skill = MiniBoxAgentSkillInstaller.canonicalSkillMarkdown()
        let block = try #require(skill.components(separatedBy: "```json\n").dropFirst()
            .map { $0.components(separatedBy: "\n```")[0] }.first { $0.contains("decision_sheet") })
        #expect(MiniBoxCapabilityRegistry.latestHighlights().first?.examplePayload == block)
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
}
