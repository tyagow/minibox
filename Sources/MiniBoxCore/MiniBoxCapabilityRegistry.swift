import Foundation

public struct MiniBoxCapability: Codable, Equatable, Hashable, Sendable, Identifiable {
    public enum Status: String, Codable, Sendable {
        case active, deprecated
    }

    public let id: String
    public let sinceGeneration: Int
    public let title: String
    public let summary: String
    public let howToUse: String
    public let examplePayload: String?
    public let status: Status

    public init(
        id: String, sinceGeneration: Int, title: String, summary: String, howToUse: String,
        examplePayload: String? = nil, status: Status = .active
    ) {
        self.id = id
        self.sinceGeneration = sinceGeneration
        self.title = title
        self.summary = summary
        self.howToUse = howToUse
        self.examplePayload = examplePayload
        self.status = status
    }

    public func toDictionary() -> [String: Any] {
        var result: [String: Any] = [
            "id": id, "since_generation": sinceGeneration, "title": title,
            "summary": summary, "how_to_use": howToUse, "status": status.rawValue
        ]
        result["example_payload"] = examplePayload
        return result
    }
}

public enum MiniBoxCapabilityRegistry: Sendable {
    public static let currentGeneration: Int = 3
    public static let discoveryRuleLine = "Never assume a capability is unsupported from memory; check `GET /api/v1/capabilities` or `minibox_agent_instructions`, and adopt any `minibox_update` delta immediately."

    static let decisionSheetExample = #"{"text":"Adotar a fila única?","template":"decision_sheet","full_content":"Duas filas duplicam a triagem. O piloto levou 8 min em vez de 12.","decision_sheet":{"title":"Triagem","preselect_normal_recommendations":true,"items":[{"id":"D1","title":"Unificar as filas?","recommendation":"Usar uma fila.","meaning":"Uma equipe faz a triagem.","if_accept":"Migrar as duas filas.","if_opposite":"Manter filas separadas.","stakes":"normal","evidence":["Piloto de 8 min vs. 12 min"]}]}}"#

    public static let all: [MiniBoxCapability] = [
        .init(
            id: "rich_context_full_content", sinceGeneration: 1, title: "Rich context",
            summary: "MiniBox’s private local AI compiles complete evidence into calm Layer 1 and Layer 2 views.",
            howToUse: "For ticker_post (POST /api/items) and decisions, put a short headline in text and full, unabridged evidence in full_content."
        ),
        .init(
            id: "two_way_decisions", sinceGeneration: 1, title: "Two-way decisions",
            summary: "Ask for a decision, continue the conversation and confirm the outcome.",
            howToUse: """
            Use ticker_ask or ticker_post_interactive (POST /api/interactions) with multi_turn: true. \
            Continue with ticker_reply (POST /api/interactions/<id>/reply). \
            For each response use ticker_update (PATCH /api/items/<item_id>) with response_id and \
            agent_receipt_phase: received, then completed or failed with agent_receipt_detail.
            """
        ),
        .init(
            id: "structured_evidence_blocks", sinceGeneration: 1, title: "Structured evidence",
            summary: "Show native KPI metrics, time-series charts and Mermaid diagrams alongside forms, choices and checklists.",
            howToUse: "Use ticker_post_interactive (POST /api/interactions) with visual.metrics, visual.series, visual.diagram_mermaid and blocks of type text_input, choice_group or checklist."
        ),
        .init(
            id: "visual_mock_review", sinceGeneration: 2, title: "Visual mock review",
            summary: "Compare A/B/C UI mocks side by side in an offline sandbox and receive numbered pin comments (#1/#2/#3).",
            howToUse: """
            Use ticker_ask or ticker_post_interactive (POST /api/interactions) with template: "visual_review" and \
            visual_mock: { variants: [{ id, label, format, html|svg|content_base64|file_path }] }. \
            Send inline HTML/SVG or PNG/JPEG as base64 or a local file path. \
            Read TickerUserResponse.selected_variant_id and visual_pins: [{ number, variant_id, x_pct, y_pct, note }].
            """,
            examplePayload: #"{"text":"Which label is clearer?","full_content":"Compare the checkout buttons.","template":"visual_review","visual_mock":{"variants":[{"id":"a","label":"A","format":"html","html":"<button>Buy</button>"},{"id":"b","label":"B","format":"html","html":"<button>Pay</button>"}]}}"#
        ),
        .init(
            id: "decision_sheet", sinceGeneration: 3, title: "Two-way decision sheets",
            summary: "Collect 1–12 structured decisions in Radar. Never offer only “Enviar dúvida” or require confirmation on another page.",
            howToUse: """
            Use ticker_ask or ticker_post_interactive (POST /api/interactions) with template: "decision_sheet" and \
            decision_sheet: { items: [{ id, title, recommendation, stakes }] }. Only normal stakes may be preselected. \
            Read TickerUserResponse.decision_answers by item ID. Choices are accept, opposite or change (note required for change).
            """,
            examplePayload: decisionSheetExample, status: .active
        )
    ]

    public static func capabilities(since generation: Int) -> [MiniBoxCapability] {
        all.filter { $0.status == .active && $0.sinceGeneration > generation }
    }

    public static func latestHighlights() -> [MiniBoxCapability] {
        all.filter { $0.status == .active && $0.sinceGeneration == currentGeneration }
    }

    public static func manifestDictionary(serverVersion: String, serverPort: Int) -> [String: Any] {
        let base = "http://127.0.0.1:\(serverPort)"
        return [
            "protocol_generation": currentGeneration,
            "server_version": serverVersion,
            "endpoints": [
                "health": "\(base)/health", "mcp": "\(base)/mcp",
                "capabilities": "\(base)/api/v1/capabilities", "instructions": "\(base)/api/v1/instructions",
                "rest_items": "\(base)/api/items", "interactions": "\(base)/api/interactions"
            ],
            "capabilities": all.map { $0.toDictionary() },
            "discovery_rule": discoveryRuleLine
        ]
    }

    public static func compactHealthSummary() -> [String: Any] {
        ["protocol_generation": currentGeneration, "capability_ids": capabilities(since: 0).map(\.id)]
    }

    public static func agentInstructionsMarkdown(serverPort: Int) -> String {
        let lines = capabilities(since: 0).map {
            "- **\($0.title)** (`\($0.id)`, gen \($0.sinceGeneration)): \($0.summary) \($0.howToUse)"
        }
        return """
        ### MiniBox capabilities (protocol generation \(currentGeneration))
        \(discoveryRuleLine)
        Local manifest: `http://127.0.0.1:\(serverPort)/api/v1/capabilities`

        \(lines.joined(separator: "\n"))
        """
    }
}

public struct MiniBoxProtocolUpdate: Equatable, Sendable {
    public let protocolGeneration: Int
    public let previousGeneration: Int?
    public let newCapabilities: [MiniBoxCapability]
    public let capabilitiesEndpoint: String
    public let instructionsTool: String

    public func toDictionary() -> [String: Any] {
        var result: [String: Any] = [
            "protocol_generation": protocolGeneration,
            "new_capabilities": newCapabilities.map { $0.toDictionary() },
            "capabilities_endpoint": capabilitiesEndpoint,
            "instructions_tool": instructionsTool
        ]
        result["previous_generation"] = previousGeneration
        return result
    }
}

public final class MiniBoxProtocolDeltaTracker: @unchecked Sendable {
    private let lock = NSLock()
    // Oldest first. A single bounded list keeps generation and recency in sync under the lock.
    private var clients: [(key: String, generation: Int)] = []

    public init() {}

    public func consumeUpdate(
        for clientKey: String,
        clientKnownGeneration: Int? = nil,
        currentGeneration: Int = MiniBoxCapabilityRegistry.currentGeneration,
        capabilities: [MiniBoxCapability] = MiniBoxCapabilityRegistry.all
    ) -> MiniBoxProtocolUpdate? {
        let known = advance(clientKey, known: clientKnownGeneration ?? 0, to: currentGeneration)
        guard known < currentGeneration else { return nil }
        // Announce only the current release. The manifest retains the full capability history.
        let delta = capabilities.filter { $0.status == .active && $0.sinceGeneration == currentGeneration }
        return MiniBoxProtocolUpdate(
            protocolGeneration: currentGeneration, previousGeneration: known == 0 ? nil : known,
            newCapabilities: delta, capabilitiesEndpoint: "/api/v1/capabilities",
            instructionsTool: "minibox_agent_instructions"
        )
    }

    public func markSeen(clientKey: String, generation: Int = MiniBoxCapabilityRegistry.currentGeneration) {
        _ = advance(clientKey, known: 0, to: generation)
    }

    public func reset() {
        lock.withLock { clients.removeAll() }
    }

    /// Atomically claim this generation and return what the client already knew.
    private func advance(_ clientKey: String, known: Int, to generation: Int) -> Int {
        let key = clientKey.trimmingCharacters(in: .whitespacesAndNewlines)
        return lock.withLock {
            let index = clients.firstIndex { $0.key == key }
            let stored = index.map { clients.remove(at: $0).generation } ?? 0
            let effectiveKnown = max(known, stored)
            if clients.count == 256 { clients.removeFirst() }
            clients.append((key, max(effectiveKnown, generation)))
            return effectiveKnown
        }
    }
}
