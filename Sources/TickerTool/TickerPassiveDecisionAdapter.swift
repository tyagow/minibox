import AppKit
import Foundation
import MiniBoxCore
import SwiftUI

// MARK: - Pure extraction

/// What Radar learned from a passive card that asks for several decisions in prose.
public struct TickerPassiveDecisionHint: Equatable, Sendable {
    public let decisions: [TickerPassiveDecisionAdapter.ExtractedDecision]
    /// Only a public `https://` page. Never `javascript:`, `file:`, `http:` or loopback.
    public let externalDecisionURL: URL?
    /// True when the sender wrote that the card itself approves nothing.
    public let saysCardApprovesNothing: Bool
}

/// Recognizes cards whose agent listed numbered decisions in Markdown but sent no native decision buttons
/// (only "Enviar dúvida", or "Este cartão não aprova nada"). Deterministic: no AI, no network.
public enum TickerPassiveDecisionAdapter {
    public enum Recommendation: String, Sendable {
        case yes, no, review

        public var label: String {
            switch self {
            case .yes: "sim"
            case .no: "não"
            case .review: "revisar"
            }
        }

        /// The sheet's line after "Recomendação: ".
        public var sheetText: String {
            switch self {
            case .yes: "sim, seguir com isso"
            case .no: "não seguir com isso"
            case .review: "o texto não diz sim ou não; leia e decida"
            }
        }

        /// Accepting the recommendation of a "no" means answering "Não". The tiles say the answer in plain words.
        var acceptLabel: String { self == .no ? "Não" : "Sim" }
        var oppositeLabel: String { self == .no ? "Sim" : "Não" }
    }

    public struct ExtractedDecision: Identifiable, Equatable, Sendable {
        public let number: Int
        public let title: String
        public let recommendation: Recommendation
        /// The sender's own words after the title, trimmed. Shown under the title.
        public let detail: String?
        public var id: Int { number }
    }

    public static let maxDecisions = 12

    public static func analyze(_ item: TickerItem) -> TickerPassiveDecisionHint? {
        guard item.interaction?.decisionSheet == nil else { return nil }
        let body = [item.text, item.details, item.fullContent].compactMap { $0 }.joined(separator: "\n")
        let folded = fold(body)
        guard folded.contains(/\b(?:recomendo|recomendad[oa]s?|recomendacao|recommend(?:ed|ation)?|decisoes|respostas)\b/) else {
            return nil
        }
        let decisions = extractDecisions(from: body)
        guard decisions.count >= 2 else { return nil }
        let approvesNothing = folded.contains(/(?:este cartao nao aprova|this card (?:does not|doesn't) approve)/)
        let actions = item.interaction?.actions ?? []
        guard approvesNothing || !hasPrimaryDecisionAction(actions) else { return nil }
        return TickerPassiveDecisionHint(
            decisions: decisions,
            externalDecisionURL: safeExternalURL(urlString: item.urlString, body: body),
            saysCardApprovesNothing: approvesNothing
        )
    }

    /// Numbered lines that read as decisions: `1. **Title** …` or `1. Question? …`.
    /// Stops when numbering restarts, so a later step list is not read as decisions.
    public static func extractDecisions(from body: String) -> [ExtractedDecision] {
        let lines = body.components(separatedBy: .newlines)
        var result: [ExtractedDecision] = []
        var index = 0
        while index < lines.count, result.count < maxDecisions {
            let line = lines[index]
            index += 1
            guard let match = line.firstMatch(of: /^\s*(\d{1,2})[.)]\s+(.+)$/), let number = Int(match.1) else { continue }
            if let last = result.last, number <= last.number { break }
            var continuation: [String] = []
            while index < lines.count {
                let next = lines[index].trimmingCharacters(in: .whitespaces)
                if next.isEmpty || next.hasPrefix("#") || next.firstMatch(of: /^\d{1,2}[.)]\s+/) != nil { break }
                continuation.append(next)
                index += 1
            }
            guard let parsed = splitTitle(String(match.2)) else { continue }
            let detail = ([parsed.rest] + continuation)
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
                .joined(separator: " ")
            result.append(ExtractedDecision(
                number: number,
                title: parsed.title,
                recommendation: classify(detail.isEmpty ? parsed.title : detail),
                detail: detail.isEmpty ? nil : String(detail.prefix(400))
            ))
        }
        return result
    }

    /// Bold title first, then a question. Lines that are neither are not decisions.
    static func splitTitle(_ raw: String) -> (title: String, rest: String)? {
        let text = raw.trimmingCharacters(in: .whitespaces)
        if let bold = text.firstMatch(of: /^\*\*(.+?)\*\*[:\s—–-]*/) {
            let title = String(bold.1).trimmingCharacters(in: .whitespaces)
            guard !title.isEmpty else { return nil }
            return (String(title.prefix(240)), String(text[bold.range.upperBound...]))
        }
        guard let mark = text.firstIndex(of: "?") else { return nil }
        let title = String(text[...mark]).trimmingCharacters(in: .whitespaces)
        return (String(title.prefix(240)), String(text[text.index(after: mark)...]))
    }

    /// Reads the clause after "Recomendo"/"Recommend". Without one, the decision needs review.
    static func classify(_ text: String) -> Recommendation {
        let folded = fold(text)
        guard let cue = folded.firstMatch(of: /\b(?:recomendo|recomendad[oa]|recomendacao|recommend(?:ed|ation)?|sugiro|suggest(?:ed)?)\b[:\s]*/) else {
            return .review
        }
        let clause = folded[cue.range.upperBound...].prefix(60)
        if clause.contains(/^(?:que\s+)?(?:nao|no|not|don'?t|against|rejeitar|reject|recusar|negar|evitar)\b/) { return .no }
        if clause.contains(/^(?:que\s+)?(?:sim|yes|aprovar|approve|aceitar|accept|seguir|go|manter|fazer|ir)\b/) { return .yes }
        return .review
    }

    /// A primary/destructive action, or one named like approve/reject, already lets Tiago decide in the card.
    public static func hasPrimaryDecisionAction(_ actions: [TickerCardAction]) -> Bool {
        actions.contains { action in
            if action.style == .primary || action.style == .destructive { return true }
            let name = fold(action.id + " " + action.label).replacingOccurrences(of: "_", with: " ")
            return name.contains(/\b(?:aprovar|aprovo|approve|aceitar|accept|confirmar|confirm|rejeitar|reject|recusar|decidir|decide|sim|yes|nao|no|go|ship)\b/)
        }
    }

    /// The sender's link first, then the first public HTTPS link in the body (a decisions page wins).
    public static func safeExternalURL(urlString: String?, body: String) -> URL? {
        if let urlString, let url = safeHTTPSURL(urlString) { return url }
        let candidates = body.matches(of: /https:\/\/[^\s<>"'`)\]]+/).compactMap { safeHTTPSURL(String($0.0)) }
        return candidates.first { $0.absoluteString.lowercased().contains("decis") } ?? candidates.first
    }

    static func safeHTTPSURL(_ raw: String) -> URL? {
        var text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        while let last = text.last, ".,;:!?*_".contains(last) { text.removeLast() }
        guard text.count <= 2048, let components = URLComponents(string: text),
              components.scheme?.lowercased() == "https",
              components.user == nil, components.password == nil,
              let host = components.host?.lowercased(), !host.isEmpty, host.contains(".") || host.contains(":"),
              !isLoopback(host), let url = components.url else { return nil }
        return url
    }

    private static func isLoopback(_ host: String) -> Bool {
        let bare = host.trimmingCharacters(in: CharacterSet(charactersIn: "[]"))
        return bare == "localhost" || bare.hasSuffix(".localhost") || bare.hasPrefix("127.")
            || bare == "0.0.0.0" || bare == "::1"
    }

    /// The native sheet for the decisions MiniBox read: IDs D1…Dn in reading order, the agent's words as meaning.
    /// Nothing is preselected, because MiniBox, not the agent, read the recommendation.
    public static func convertedSheet(for hint: TickerPassiveDecisionHint) -> TickerParsedDecisionSheet {
        let items = hint.decisions.enumerated().map { index, decision in
            TickerParsedDecisionItem(
                id: "D\(index + 1)", title: decision.title,
                recommendation: decision.recommendation.sheetText, meaning: decision.detail,
                acceptLabel: decision.recommendation.acceptLabel, oppositeLabel: decision.recommendation.oppositeLabel,
                withoutRecommendation: decision.recommendation == .review ? true : nil
            )
        }
        return TickerParsedDecisionSheet(preselectNormalRecommendations: false, items: items)
    }

    /// What the agent gets back to match each MiniBox ID with its own numbered decision.
    public static func convertedDecisions(for hint: TickerPassiveDecisionHint) -> [TickerConvertedDecision] {
        hint.decisions.enumerated().map { index, decision in
            TickerConvertedDecision(id: "D\(index + 1)", number: decision.number, title: decision.title)
        }
    }

    /// The same rules as a real decision sheet: every item answered, and a change always says what to change.
    public static func answerProblem(sheet: TickerParsedDecisionSheet, answers: [String: TickerDecisionItemAnswer]) -> String? {
        let missing = sheet.items.filter { answers[$0.id] == nil }
        if let first = missing.first {
            return missing.count == 1
                ? "Falta responder o item \(first.id) antes de enviar."
                : "Faltam \(missing.count) decisões pendentes (começando por \(first.id))."
        }
        if let invalid = sheet.items.first(where: { answers[$0.id]?.isValid == false }) {
            return "Escreva como prefere alterar o item \(invalid.id) antes de enviar."
        }
        return nil
    }

    /// The send button's words: what is still missing, or how many answers leave.
    public static func submitLabel(sheet: TickerParsedDecisionSheet, answers: [String: TickerDecisionItemAnswer]) -> (label: String, ready: Bool) {
        let pending = sheet.items.filter { answers[$0.id]?.isValid != true }.count
        if pending > 0 { return (pending == 1 ? "1 decisão pendente" : "\(pending) decisões pendentes", false) }
        let count = sheet.items.count
        return (count == 1 ? "Enviar 1 resposta" : "Enviar \(count) respostas", true)
    }

    /// The one quiet line above a converted sheet.
    public static func convertedNotice(source: String) -> String {
        "\(source) mandou estas decisões em texto. O MiniBox organizou para você responder aqui."
    }

    static func fold(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: Locale(identifier: "pt_BR"))
    }
}

