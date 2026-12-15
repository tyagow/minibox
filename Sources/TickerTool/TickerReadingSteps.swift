import Foundation
import MiniBoxCore

/// The three steps of an opened card (W16X). Tiago (2026-12-15): "eu abro e é um wall de texto desconectado assumindo
/// que eu tenho contexto". A card opens on step 1, a short brief; step 2 shows the chapters, closed; step 3 the
/// original text. Nothing past step 1 shows until it is asked for.
enum TickerReadingStep: Int, Comparable, Sendable {
    /// "O que aconteceu", "O que precisa de você" and up to 3 context lines. Always shown.
    case brief = 1
    /// "Mais contexto": the chapters, each closed, one tap to open.
    case context
    /// "Texto original": the whole message, as the sender wrote it.
    case original

    static func < (a: Self, b: Self) -> Bool { a.rawValue < b.rawValue }

    var title: String {
        switch self {
        case .brief: "Resumo"
        case .context: "Mais contexto"
        case .original: "Texto original"
        }
    }
}

/// Step 1 of a reading: at most 60 words, says what happened, what the reader must do, and names the subject, so it
/// never assumes the reader remembers. Built from the private reading and the digest when they exist; otherwise
/// from the message itself, without Markdown. Pure: Teatro can show the same brief (W16X).
struct TickerReadingBrief: Equatable, Sendable {
    static let wordLimit = 60
    static let nothingToDo = "Nada para fazer."

    /// One sentence: "O que aconteceu".
    let happened: String
    /// One line: "O que precisa de você", or `nothingToDo`.
    let needs: String
    /// True when `needs` asks for something.
    let needsAction: Bool
    /// Up to 3 short lines that name the project or subject.
    let context: [String]

    var wordCount: Int { Self.words(happened) + Self.words(needs) + context.map(Self.words).reduce(0, +) }

    /// Everything a brief needs from a card, so the builder is pure and testable without a reader.
    struct Input: Sendable {
        var title: String
        var body: String
        /// The private reading's sentence, when the reading ran and is not a rule's verdict.
        var readingSentence: String?
        var digestSentence: String?
        /// Digest points with their labels ("Decisão", "Mudou", "Risco", "Próximo passo" or "").
        var points: [(label: String, text: String)] = []
        var missing: [String] = []
        var actions: [String] = []
        var asksInput = false
        var decisionCount = 0
        var pending = false
        /// The project or app the card came from ("Projeto Horta").
        var project: String?
    }

    static func make(for item: TickerItem, reading: MiniBoxReading?, digest: TickerReportDigest?) -> TickerReadingBrief {
        let origin = TickerCardOrigin.originLine(for: item)
        let project = origin.place.last { $0 != TickerCardOrigin.appName(item) } ?? origin.place.first
        let interaction = item.interaction
        let sheetItems = interaction?.decisionSheet?.items.count ?? 0
        let passive = sheetItems == 0 ? (TickerPassiveDecisionAdapter.analyze(item)?.decisions.count ?? 0) : 0
        let input = Input(
            title: item.text, body: item.reportBody,
            readingSentence: reading?.reason == "regra sua" ? nil : reading?.sentence,
            digestSentence: digest?.sentence,
            points: digest?.points.map { ($0.label, $0.text) } ?? [],
            missing: reading?.missing ?? [],
            actions: interaction?.actions.map(\.label) ?? [],
            asksInput: interaction?.input != nil,
            decisionCount: sheetItems + passive,
            pending: item.hasPendingInteraction,
            project: project)
        return make(input)
    }

    static func make(_ input: Input) -> TickerReadingBrief {
        let title = clean(input.title)
        let bodyLead = firstSentence(of: input.body)
        let candidates = [input.readingSentence, input.digestSentence, bodyLead, title].compactMap { $0 }.map(clean)
        let lead = candidates.first { !$0.isEmpty && $0 != "…" } ?? title
        var happened = clip(firstSentenceOnly(lead), words: 24)
        if happened.isEmpty { happened = "Mensagem sem texto." }

        // What the reader must do.
        var needs = nothingToDo
        var needsAction = false
        var usedPoint: String?
        if input.pending || input.decisionCount > 0 {
            needsAction = true
            if input.decisionCount > 1 {
                needs = "Decidir \(input.decisionCount) pontos."
            } else if !input.actions.isEmpty {
                let labels = input.actions.prefix(3).map { "“\(clip(clean($0), words: 3))”" }
                needs = "Escolher " + list(labels) + "."
            } else if input.asksInput || input.decisionCount == 1 {
                needs = input.decisionCount == 1 ? "Decidir 1 ponto." : "Responder com uma frase."
            } else {
                needs = "Responder."
            }
            if !input.missing.isEmpty {
                needs += " Falta: " + clip(input.missing.prefix(2).map(clean).joined(separator: ", "), words: 6)
            }
        } else if let ask = input.points.first(where: { $0.label == "Decisão" }) {
            needsAction = true
            usedPoint = ask.text
            needs = clip(firstSentenceOnly(clean(ask.text)), words: 16)
        }

        // Context: name the subject first, then the points the sender marked.
        var context: [String] = []
        func add(_ line: String) {
            let text = clip(line, words: 11)
            guard !text.isEmpty, context.count < 3,
                  !context.contains(where: { fold($0) == fold(text) }),
                  !fold(happened).contains(fold(text)), !fold(text).contains(fold(happened)) else { return }
            context.append(text)
        }
        if let project = input.project.map(clean), !project.isEmpty { add("Projeto: " + project) }
        let ordered = input.points.filter { $0.text != usedPoint }
        for point in ordered {
            let text = firstSentenceOnly(clean(point.text))
            let label = labelWord(point.label)
            add(label.isEmpty ? text : label + ": " + text)
        }
        if context.count < 3, !title.isEmpty, fold(title) != fold(happened), !fold(happened).contains(fold(title)) {
            add("Assunto: " + title)
        }
        if context.count < 2 {
            for heading in headings(in: input.body).prefix(3) { add("Trata de: " + heading) }
        }

        var brief = TickerReadingBrief(happened: happened, needs: needs, needsAction: needsAction, context: context)
        // The hard ceiling: drop context lines from the end, then shorten the sentence.
        while brief.wordCount > wordLimit, !brief.context.isEmpty {
            brief = TickerReadingBrief(happened: brief.happened, needs: brief.needs, needsAction: brief.needsAction,
                                       context: Array(brief.context.dropLast()))
        }
        if brief.wordCount > wordLimit {
            let room = max(6, wordLimit - words(brief.needs))
            brief = TickerReadingBrief(happened: clip(brief.happened, words: room), needs: clip(brief.needs, words: wordLimit - room),
                                       needsAction: brief.needsAction, context: [])
        }
        return brief
    }

    // MARK: - Text helpers

    static func words(_ text: String) -> Int { text.split(whereSeparator: \.isWhitespace).count }

    /// Markdown markers, links and runs of spaces removed: the words only.
    static func clean(_ raw: String) -> String {
        let lines = raw.components(separatedBy: .newlines).map(MiniBoxPlainText.line).filter { !$0.isEmpty }
        return lines.joined(separator: " ").split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    /// Cuts at `words` words and adds "…" when it cut.
    static func clip(_ text: String, words limit: Int) -> String {
        let parts = text.split(whereSeparator: \.isWhitespace)
        guard parts.count > limit else { return text }
        guard limit > 0 else { return "" }
        let kept = parts.prefix(limit).joined(separator: " ")
        return kept.trimmingCharacters(in: CharacterSet(charactersIn: ",;:-–—")) + "…"
    }

    static func firstSentenceOnly(_ text: String) -> String {
        var first = ""
        text.enumerateSubstrings(in: text.startIndex..<text.endIndex, options: .bySentences) { sentence, _, _, stop in
            if let sentence { first = sentence.trimmingCharacters(in: .whitespaces) }
            stop = true
        }
        return first.isEmpty ? text : first
    }

    /// The first sentence of prose in a Markdown body: headings, tables, code and rules are skipped.
    static func firstSentence(of body: String) -> String? {
        var fence = false
        for raw in body.components(separatedBy: .newlines) {
            let trimmed = raw.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("```") || trimmed.hasPrefix("~~~") { fence.toggle(); continue }
            guard !fence, !trimmed.isEmpty else { continue }
            switch MiniBoxPlainText.role(trimmed) {
            case .heading, .tableRow, .decoration: continue
            default: break
            }
            let text = MiniBoxPlainText.line(trimmed)
            if words(text) >= 4 { return firstSentenceOnly(text) }
        }
        return nil
    }

    static func headings(in body: String) -> [String] {
        body.components(separatedBy: .newlines).compactMap { raw in
            let trimmed = raw.trimmingCharacters(in: .whitespaces)
            guard case .heading(let level) = MiniBoxPlainText.role(trimmed), level >= 2 else { return nil }
            let text = MiniBoxPlainText.line(trimmed)
            return text.isEmpty ? nil : clip(text, words: 6)
        }
    }

    private static func labelWord(_ label: String) -> String {
        switch label {
        case "Mudou": "Mudou"
        case "Risco": "Risco"
        case "Próximo passo": "Próximo passo"
        case "Decisão": "Decisão"
        default: ""
        }
    }

    private static func list(_ items: [String]) -> String {
        guard items.count > 1 else { return items.first ?? "" }
        return items.dropLast().joined(separator: ", ") + " ou " + items[items.count - 1]
    }

    private static func fold(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
            .split(whereSeparator: { !$0.isLetter && !$0.isNumber }).joined(separator: " ")
    }
}

/// What the Foco shows after Arquivar (W16X). Tiago (2026-12-15): "quando arquivo não vejo a troca para outra".
/// The archived card leaves, and the next one arrives with "Próximo · 2 de 5 · de Agente Exemplo" for a moment;
/// an empty deck says "Tudo lido". Pure state: the view only times how long the label stays.
enum TickerArchiveHandoff: Equatable, Sendable {
    /// The card now in front, its place in what is left, and who sent it.
    case next(id: UUID, position: Int, total: Int, agent: String)
    /// Nothing left in the deck.
    case allRead

    /// How long the arrival label stays, in seconds.
    static let labelDuration: Double = 1.5
    static let allReadTitle = "Tudo lido"
    static let allReadDetail = "Nada novo por agora. Arquivadas ficam a um clique."

    var label: String {
        switch self {
        case .next(_, let position, let total, let agent):
            "Próximo · \(position) de \(total)" + (agent.isEmpty ? "" : " · de \(agent)")
        case .allRead: Self.allReadTitle
        }
    }

    /// The hand-off after `archived` left a deck that showed `before` (front first, in deck order) with `front` in
    /// front, and now shows `after`. Nil when the front card did not leave: then nothing changes under the reader.
    static func after(archiving archived: Set<UUID>, before: [TickerItem], front: UUID?, after: [TickerItem]) -> TickerArchiveHandoff? {
        guard let front, archived.contains(front) else { return nil }
        guard !after.isEmpty else { return .allRead }
        let left = Set(after.map(\.id))
        let start = before.firstIndex { $0.id == front } ?? 0
        // The card that was next after the archived one, else the one before it, else the deck's first.
        let following = before.dropFirst(start + 1).first { left.contains($0.id) }
            ?? before.prefix(start).last { left.contains($0.id) }
        let target = following.flatMap { card in after.first { $0.id == card.id } } ?? after[0]
        let position = (after.firstIndex { $0.id == target.id } ?? 0) + 1
        let agent = TickerCardOrigin.originLine(for: target).who ?? ""
        return .next(id: target.id, position: position, total: after.count, agent: agent)
    }

    /// The item the label stands on; nil for "Tudo lido".
    var arrivalID: UUID? {
        if case .next(let id, _, _, _) = self { return id }
        return nil
    }

    /// Desfazer brought cards back: the hand-off no longer describes the deck, so it goes away at once.
    func afterRestore(_ restored: Set<UUID>) -> TickerArchiveHandoff? {
        restored.isEmpty ? self : nil
    }
}
