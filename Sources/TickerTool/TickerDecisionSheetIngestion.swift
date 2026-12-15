import Foundation
import MiniBoxCore

public enum TickerDecisionStakes: String, Codable, Equatable, Sendable {
    case normal, high
}

public enum TickerDecisionChoice: String, Codable, Equatable, Sendable {
    case accept, opposite, change
}

public struct TickerParsedDecisionItem: Codable, Equatable, Sendable {
    public let id: String
    public let title: String
    public let recommendation: String
    public let meaning: String?
    public let ifAccept: String?
    public let ifOpposite: String?
    public let acceptLabel: String?
    public let oppositeLabel: String?
    public let stakes: TickerDecisionStakes
    public let evidence: [String]
    /// Set to true only by MiniBox, for an item read from prose without a recommendation. Absent on agent sheets.
    public let withoutRecommendation: Bool?

    public init(
        id: String, title: String, recommendation: String, meaning: String? = nil,
        ifAccept: String? = nil, ifOpposite: String? = nil, acceptLabel: String? = nil,
        oppositeLabel: String? = nil, stakes: TickerDecisionStakes = .normal, evidence: [String] = [],
        withoutRecommendation: Bool? = nil
    ) {
        self.withoutRecommendation = withoutRecommendation
        self.id = id
        self.title = title
        self.recommendation = recommendation
        self.meaning = meaning
        self.ifAccept = ifAccept
        self.ifOpposite = ifOpposite
        self.acceptLabel = acceptLabel
        self.oppositeLabel = oppositeLabel
        self.stakes = stakes
        self.evidence = evidence
    }
}

public struct TickerParsedDecisionSheet: Codable, Equatable, Sendable {
    public let title: String?
    public let summary: String?
    public let preselectNormalRecommendations: Bool
    public let items: [TickerParsedDecisionItem]

    public init(
        title: String? = nil, summary: String? = nil,
        preselectNormalRecommendations: Bool = true, items: [TickerParsedDecisionItem]
    ) {
        self.title = title
        self.summary = summary
        self.preselectNormalRecommendations = preselectNormalRecommendations
        self.items = items
    }
}

public struct TickerDecisionItemAnswer: Codable, Equatable, Sendable {
    public let choice: TickerDecisionChoice
    public let note: String?

    public init(choice: TickerDecisionChoice, note: String? = nil) {
        self.choice = choice
        self.note = note
    }

    public var isValid: Bool {
        choice != .change || note?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false
    }
}

public enum TickerDecisionSheetError: LocalizedError, Equatable, Sendable {
    case invalid(String)

    public var errorDescription: String? {
        switch self {
        case .invalid(let message): message
        }
    }
}

/// One decision MiniBox read from an agent's numbered prose. The ID was assigned by MiniBox (D1…Dn), so the
/// agent also gets its own number and title back to match each `decision_answers` entry.
public struct TickerConvertedDecision: Codable, Equatable, Sendable {
    public let id: String
    public let number: Int
    public let title: String

    public init(id: String, number: Int, title: String) {
        self.id = id
        self.number = number
        self.title = title
    }

    public func toDictionary() -> [String: Any] {
        ["id": id, "number": number, "title": title]
    }
}

public struct PassiveDecisionWarning: Equatable, Sendable {
    public let code: String
    public let message: String
    public let capabilityID: String
    public let examplePayload: String
}

public enum TickerDecisionSheetIngestion {
    private typealias Failure = TickerDecisionSheetError
    private static let idPattern = #"^[A-Za-z0-9._-]{1,32}$"#

    private static func text(_ value: Any?, _ path: String, limit: Int = .max) throws -> String? {
        guard let value else { return nil }
        guard let string = value as? String else { throw Failure.invalid("\(path) must be a string.") }
        let trimmed = string.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : String(trimmed.prefix(limit))
    }

    public static func parse(raw: Any?) throws -> TickerParsedDecisionSheet {
        guard let sheet = raw as? [String: Any] else {
            throw Failure.invalid("decision_sheet must be an object with an items array.")
        }
        guard let rows = sheet["items"] as? [[String: Any]], (1...12).contains(rows.count) else {
            throw Failure.invalid("decision_sheet.items must contain 1–12 objects with title and recommendation.")
        }
        let flag = sheet["preselect_normal_recommendations"] ?? sheet["preselectNormalRecommendations"] ?? true
        guard let preselect = flag as? Bool, CFGetTypeID(flag as CFTypeRef) == CFBooleanGetTypeID() else {
            throw Failure.invalid("decision_sheet.preselect_normal_recommendations must be true or false.")
        }

        var ids = Set<String>()
        let items = try rows.enumerated().map { index, row in
            let path = "decision_sheet.items[\(index)]"
            let rawID = try text(row["id"], "\(path).id", limit: 32) ?? "D\(index + 1)"
            let id = String(rawID.map { character in
                character.isASCII && (character.isLetter || character.isNumber || "._-".contains(character)) ? character : "_"
            })
            guard ids.insert(id).inserted else {
                throw Failure.invalid("\(path).id duplicates '\(id)'. Use unique IDs of 1–32 characters (A-Za-z0-9._-).")
            }
            func required(_ key: String, limit: Int) throws -> String {
                guard let value = try text(row[key], "\(path).\(key)"), value.count <= limit else {
                    throw Failure.invalid("\(path).\(key) must contain 1–\(limit) characters after trimming.")
                }
                return value
            }
            guard let level = (row["stakes"] ?? "normal") as? String,
                  let stakes = TickerDecisionStakes(rawValue: level) else {
                throw Failure.invalid("\(path).stakes must be 'normal' or 'high'.")
            }
            guard let evidence = (row["evidence"] ?? [String]()) as? [String] else {
                throw Failure.invalid("\(path).evidence must be an array of strings.")
            }
            return try TickerParsedDecisionItem(
                id: id, title: required("title", limit: 240), recommendation: required("recommendation", limit: 280),
                meaning: text(row["meaning"], "\(path).meaning", limit: 500),
                ifAccept: text(row["if_accept"] ?? row["ifAccept"], "\(path).if_accept", limit: 500),
                ifOpposite: text(row["if_opposite"] ?? row["ifOpposite"], "\(path).if_opposite", limit: 500),
                acceptLabel: text(row["accept_label"] ?? row["acceptLabel"], "\(path).accept_label", limit: 48),
                oppositeLabel: text(row["opposite_label"] ?? row["oppositeLabel"], "\(path).opposite_label", limit: 48),
                stakes: stakes, evidence: evidence.prefix(6).compactMap { try text($0, "\(path).evidence", limit: 240) }
            )
        }
        return try TickerParsedDecisionSheet(
            title: text(sheet["title"], "decision_sheet.title", limit: 240),
            summary: text(sheet["summary"], "decision_sheet.summary", limit: 500),
            preselectNormalRecommendations: preselect, items: items
        )
    }

    public static func parseAnswers(
        raw: Any?, sheet: TickerParsedDecisionSheet? = nil
    ) throws -> [String: TickerDecisionItemAnswer] {
        guard let rows = raw as? [String: Any] else {
            throw Failure.invalid("decision_answers must be an object keyed by decision_sheet item ID.")
        }
        var answers: [String: TickerDecisionItemAnswer] = [:]
        for (id, value) in rows {
            let path = "decision_answers.\(id)"
            guard id.wholeMatch(of: /[A-Za-z0-9._-]{1,32}/) != nil,
                  sheet?.items.contains(where: { $0.id == id }) != false else {
                throw Failure.invalid("\(path) must match a decision_sheet.items[].id.")
            }
            guard let row = value as? [String: Any], let name = row["choice"] as? String,
                  let choice = TickerDecisionChoice(rawValue: name) else {
                throw Failure.invalid("\(path).choice must be 'accept', 'opposite' or 'change'.")
            }
            let answer = try TickerDecisionItemAnswer(choice: choice, note: text(row["note"], "\(path).note"))
            guard answer.isValid else {
                throw Failure.invalid("\(path).note must be nonblank when choice is 'change'.")
            }
            answers[id] = answer
        }
        return answers
    }

    public static func serializeAnswers(_ answers: [String: TickerDecisionItemAnswer]) -> [String: Any] {
        answers.mapValues { answer in
            var row = ["choice": answer.choice.rawValue]
            row["note"] = answer.note
            return row
        }
    }

    public static func formatSummary(
        answers: [String: TickerDecisionItemAnswer], sheet: TickerParsedDecisionSheet
    ) -> String {
        sheet.items.compactMap { item in
            guard let answer = answers[item.id] else { return nil }
            let label = switch answer.choice {
            case .accept: item.acceptLabel ?? "Aceitar"
            case .opposite: item.oppositeLabel ?? "Oposto"
            case .change: "Alterar"
            }
            return "\(item.id) · \(item.title) — \(label)" + (answer.note.map { " — \($0)" } ?? "")
        }.joined(separator: "\n")
    }

    public static func detectPassiveDecisionCardWarning(
        templateID: String?, text: String, details: String?, fullContent: String?,
        actions: [(id: String, label: String, style: String)], hasDecisionSheet: Bool
    ) -> PassiveDecisionWarning? {
        // A visual review collects a variant and pins, not decisions: its own template is the right one.
        guard !hasDecisionSheet, templateID?.lowercased() != "visual_review" else { return nil }
        func normalized(_ value: String) -> String {
            value.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: Locale(identifier: "pt_BR"))
        }
        let body = normalized([text, details, fullContent].compactMap { $0 }.joined(separator: "\n"))
        let template = templateID?.lowercased()
        let explicitRequest = body.contains(/\b(?:preciso de \d+ respostas?|\d+ decisoes|confirma na pagina|este cartao nao aprova|need \d+ (?:decisions?|answers?)|waiting for your decisions?)\b/)

        // A binary approval may list deployment steps. Look for decisions, not just list markers.
        var multipleDecisions = false
        if let first = body.firstMatch(of: /(?:^|\s)1[.)]\s+/),
           let second = body[first.range.upperBound...].firstMatch(of: /\s2[.)]\s+/) {
            multipleDecisions = explicitRequest || template == "decision"
                || (body[first.range.upperBound..<second.range.lowerBound].contains("?")
                    && body[second.range.upperBound...].contains("?"))
        }
        guard explicitRequest || multipleDecisions || template == "decision" || template == "approval"
                || template == "decision_sheet" else { return nil }

        let passiveOnly = actions.allSatisfy { action in
            guard !["primary", "destructive"].contains(action.style.lowercased()) else { return false }
            let name = normalized(action.id + " " + action.label).replacingOccurrences(of: "_", with: " ")
            return name.contains(/\b(?:duvida|question|comment|comentario|ask|pedir contexto|falar|open|abrir|perguntar|need more context)\b/)
        }
        guard passiveOnly || multipleDecisions else { return nil }
        return PassiveDecisionWarning(
            code: "passive_decision_card",
            message: """
            Collect decisions in Radar. Do not offer only “Enviar dúvida” or require external confirmation. \
            Use template: "decision_sheet" with one decision_sheet.items entry per question (id, title, recommendation). \
            Read decision_answers by ID (accept, opposite or change with a note).
            """,
            capabilityID: "decision_sheet",
            examplePayload: MiniBoxCapabilityRegistry.decisionSheetExample
        )
    }

    public static func decisionSheetMCPSchema() -> [String: Any] {
        func string(_ limit: Int) -> [String: Any] { ["type": "string", "maxLength": limit] }
        let item: [String: Any] = [
            "type": "object", "required": ["title", "recommendation"],
            "properties": [
                "id": ["type": "string", "pattern": idPattern, "description": "Unique item ID. Defaults to D1, D2, …"],
                "title": ["type": "string", "maxLength": 240, "pattern": #"\S"#],
                "recommendation": ["type": "string", "maxLength": 280, "pattern": #"\S"#],
                "meaning": string(500), "if_accept": string(500), "if_opposite": string(500),
                "accept_label": string(48), "opposite_label": string(48),
                "stakes": ["type": "string", "enum": ["normal", "high"], "default": "normal"],
                "evidence": ["type": "array", "maxItems": 6, "items": string(240)]
            ] as [String: Any]
        ]
        return [
            "type": "object", "required": ["items"],
            "description": "Use template decision_sheet for 1–12 decisions. High stakes require explicit selection.",
            "properties": [
                "title": string(240), "summary": string(500),
                "preselect_normal_recommendations": ["type": "boolean", "default": true],
                "items": ["type": "array", "minItems": 1, "maxItems": 12, "items": item]
            ] as [String: Any]
        ]
    }

    public static func decisionAnswersResponseSchema() -> [String: Any] {
        let answer: [String: Any] = [
            "type": "object", "required": ["choice"],
            "properties": [
                "choice": ["type": "string", "enum": ["accept", "opposite", "change"]],
                "note": ["type": "string"]
            ] as [String: Any],
            "if": ["properties": ["choice": ["const": "change"]]],
            "then": ["required": ["note"], "properties": ["note": ["pattern": #"\S"#]]] as [String: Any]
        ]
        return [
            "type": "object",
            "properties": [
                "decision_answers": [
                    "type": "object", "description": "Answers keyed by decision_sheet item ID.",
                    "propertyNames": ["pattern": idPattern], "additionalProperties": answer
                ] as [String: Any]
            ]
        ]
    }
}
