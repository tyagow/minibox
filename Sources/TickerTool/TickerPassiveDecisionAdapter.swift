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

/// How Tiago answers one extracted decision before the reply goes to the agent.
public enum TickerPassiveDecisionChoice: String, CaseIterable, Sendable {
    case accept, opposite, adjust

    public var label: String {
        switch self {
        case .accept: "Aceitar"
        case .opposite: "Oposto"
        case .adjust: "Ajustar"
        }
    }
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

    /// The numbered reply placed in the composer. Tiago reviews and sends it himself.
    public static func structuredReply(
        for hint: TickerPassiveDecisionHint,
        choices: [Int: TickerPassiveDecisionChoice],
        notes: [Int: String] = [:]
    ) -> String {
        let count = hint.decisions.count
        var lines = ["Respostas às \(count) \(count == 1 ? "decisão" : "decisões"):"]
        for decision in hint.decisions {
            let answer: String
            switch choices[decision.number] {
            case .accept?: answer = "Aceito a recomendação (\(decision.recommendation.label))"
            case .opposite?: answer = "Quero o oposto da recomendação (\(decision.recommendation.label))"
            case .adjust?:
                let note = notes[decision.number]?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                answer = note.isEmpty ? "Ajustar (explico abaixo)" : "Ajustar: \(note)"
            case nil: answer = "Sem resposta ainda"
            }
            lines.append("\(decision.number). \(decision.title) — \(answer)")
        }
        return lines.joined(separator: "\n")
    }

    static func fold(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: Locale(identifier: "pt_BR"))
    }
}

// MARK: - View

/// Calm banner for a passive multi-decision card: says why there are no native buttons,
/// opens the sender's page, and prepares a numbered reply in the composer. It never sends or approves.
struct TickerPassiveDecisionAdapterView: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.miniboxScale) private var metrics
    let hint: TickerPassiveDecisionHint
    let source: String
    let palette: TickerHUDPalette
    /// Puts the prepared text in the card's one field. The caller decides where that field is.
    let onPrepareReply: (String) -> Void

    @State private var expanded = false
    @State private var choices: [Int: TickerPassiveDecisionChoice] = [:]
    @State private var notes: [Int: String] = [:]

    private var warning: MiniBoxTheme.ActionToken { MiniBoxTheme.actionToken(for: .warning) }
    private var secondary: MiniBoxTheme.ActionToken { MiniBoxTheme.actionToken(for: .secondary) }
    private var positive: MiniBoxTheme.ActionToken { MiniBoxTheme.actionToken(for: .positive) }

    var body: some View {
        VStack(alignment: .leading, spacing: metrics.space(10)) {
            header
            actionsRow
            if expanded { checklist.transition(.opacity.combined(with: .move(edge: .top))) }
        }
        .padding(metrics.space(12))
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(warning.backgroundColor.opacity(0.55), in: RoundedRectangle(cornerRadius: metrics.corner(MiniBoxTheme.Radius.card), style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: metrics.corner(MiniBoxTheme.Radius.card), style: .continuous)
                .strokeBorder(warning.borderColor, lineWidth: 0.75)
                .allowsHitTesting(false)
        )
        .animation(reduceMotion ? nil : MiniBoxTheme.Motion.settle, value: expanded)
    }

    private var header: some View {
        HStack(alignment: .top, spacing: metrics.space(8)) {
            Image(systemName: "list.number")
                .font(metrics.iconFont(13, weight: .semibold))
                .foregroundStyle(warning.foregroundColor)
                .padding(.top, 1)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: metrics.space(3)) {
                Text("Este agente enviou \(hint.decisions.count) decisões em texto sem botões nativos")
                    .font(metrics.font(13, weight: .semibold))
                    .foregroundStyle(palette.primaryText)
                Text(explanation)
                    .font(metrics.font(12))
                    .foregroundStyle(palette.secondaryText)
            }
            .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var explanation: String {
        let base = hint.saysCardApprovesNothing
            ? "\(source) diz que este cartão não aprova nada."
            : "\(source) não mandou botões de decisão."
        return hint.externalDecisionURL == nil
            ? base + " Responda por aqui; nada é enviado sem você."
            : base + " Decida na página dele ou responda por aqui; nada é enviado sem você."
    }

    private var actionsRow: some View {
        HStack(spacing: metrics.space(8)) {
            if let url = hint.externalDecisionURL {
                pillButton(title: "Abrir página externa", symbol: "arrow.up.right.square", token: secondary,
                           help: "Abrir \(url.host() ?? url.absoluteString) no navegador") {
                    NSWorkspace.shared.open(url)
                }
            }
            pillButton(title: "Responder decisões por aqui", symbol: expanded ? "chevron.up" : "checklist", token: secondary,
                       help: expanded ? "Fechar a lista de decisões" : "Responder cada decisão neste cartão") {
                expanded.toggle()
            }
        }
    }

    private var checklist: some View {
        VStack(alignment: .leading, spacing: metrics.space(8)) {
            ForEach(hint.decisions) { decision in
                decisionRow(decision)
            }
            HStack {
                Spacer(minLength: 0)
                pillButton(title: "Preparar resposta estruturada", symbol: "text.badge.checkmark", token: positive,
                           help: "Escrever a resposta numerada no campo do cartão. Você revisa e envia.") {
                    onPrepareReply(TickerPassiveDecisionAdapter.structuredReply(for: hint, choices: choices, notes: notes))
                    ToastHUD.shared.show(title: "Resposta preparada", subtitle: "Revise no campo e envie quando quiser.",
                                         symbolName: "text.badge.checkmark", accent: MiniBoxTheme.signalGreen)
                }
            }
        }
        .padding(.top, metrics.space(2))
    }

    private func decisionRow(_ decision: TickerPassiveDecisionAdapter.ExtractedDecision) -> some View {
        VStack(alignment: .leading, spacing: metrics.space(5)) {
            HStack(alignment: .firstTextBaseline, spacing: metrics.space(6)) {
                Text("\(decision.number).")
                    .font(metrics.font(12, weight: .semibold).monospacedDigit())
                    .foregroundStyle(palette.tertiaryText)
                VStack(alignment: .leading, spacing: metrics.space(2)) {
                    Text(decision.title)
                        .font(metrics.font(12.5, weight: .semibold))
                        .foregroundStyle(palette.primaryText)
                    Text("Recomendação: \(decision.recommendation.label)")
                        .font(metrics.font(11))
                        .foregroundStyle(palette.secondaryText)
                }
                .fixedSize(horizontal: false, vertical: true)
            }
            HStack(spacing: metrics.space(6)) {
                ForEach(TickerPassiveDecisionChoice.allCases, id: \.self) { choice in
                    choiceButton(choice, for: decision)
                }
            }
            .padding(.leading, metrics.space(18))
            if choices[decision.number] == .adjust {
                TextField("O que ajustar na decisão \(decision.number)?", text: Binding(
                    get: { notes[decision.number] ?? "" },
                    set: { notes[decision.number] = $0 }
                ))
                .textFieldStyle(.miniBoxField)
                .font(metrics.font(12))
                .padding(.leading, metrics.space(18))
                .accessibilityLabel("Ajuste da decisão \(decision.number)")
            }
        }
    }

    private func choiceButton(_ choice: TickerPassiveDecisionChoice,
                              for decision: TickerPassiveDecisionAdapter.ExtractedDecision) -> some View {
        let selected = choices[decision.number] == choice
        let token = selected ? (choice == .opposite ? MiniBoxTheme.actionToken(for: .destructive) : positive) : secondary
        return Button {
            choices[decision.number] = selected ? nil : choice
        } label: {
            Text(choice.label)
                .font(metrics.font(11.5, weight: .semibold))
                .foregroundStyle(token.foregroundColor)
                .padding(.horizontal, metrics.space(10))
                .frame(minHeight: metrics.space(28))
                .background(token.backgroundColor, in: RoundedRectangle(cornerRadius: metrics.corner(MiniBoxTheme.Radius.control), style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: metrics.corner(MiniBoxTheme.Radius.control), style: .continuous)
                    .strokeBorder(token.borderColor, lineWidth: 0.75).allowsHitTesting(false))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("\(choice.label) na decisão \(decision.number)")
        .accessibilityLabel("\(choice.label) na decisão \(decision.number): \(decision.title)")
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func pillButton(title: String, symbol: String, token: MiniBoxTheme.ActionToken,
                            help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: symbol)
                .font(metrics.font(12, weight: .semibold))
                .foregroundStyle(token.foregroundColor)
                .padding(.horizontal, metrics.space(11))
                .frame(minHeight: metrics.space(30))
                .background(token.backgroundColor, in: RoundedRectangle(cornerRadius: metrics.corner(MiniBoxTheme.Radius.control), style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: metrics.corner(MiniBoxTheme.Radius.control), style: .continuous)
                    .strokeBorder(token.borderColor, lineWidth: 0.75).allowsHitTesting(false))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(help)
        .accessibilityLabel(title)
    }
}
