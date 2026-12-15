import Foundation

// Three views for plain prose reports, found without any AI: a score ("38 de 40 testes passaram"),
// a decision between named options, and an ordered list of steps. Every word they show is cut
// verbatim from one source line and keeps that line's span, so a reader can check it.

/// A cut of one source line, shown as written.
public struct SourcePhrase: Codable, Equatable, Hashable, Sendable {
    public enum Tone: String, Codable, Equatable, Hashable, Sendable { case positive, negative, neutral }
    public let text: String
    public let span: SpanRef
    public let tone: Tone
    public init(text: String, span: SpanRef, tone: Tone = .neutral) {
        self.text = text
        self.span = span
        self.tone = tone
    }
}

/// "38 de 40 testes passaram": the part, the whole and what was counted, with the other facts of the report.
public struct ScoreRingSpec: Codable, Equatable, Sendable {
    public let part: Double
    public let total: Double
    /// The literal score as written, such as "38 de 40".
    public let token: String
    /// What was counted, as written after the score ("testes passaram"); may be empty.
    public let subject: String
    public let span: SpanRef
    public let facts: [SourcePhrase]
    public let next: SourcePhrase?
    public var ratio: Double { total > 0 ? min(max(part / total, 0), 1) : 0 }
    public init(part: Double, total: Double, token: String, subject: String, span: SpanRef,
                facts: [SourcePhrase], next: SourcePhrase?) {
        self.part = part
        self.total = total
        self.token = token
        self.subject = subject
        self.span = span
        self.facts = facts
        self.next = next
    }
}

/// Two or more named options with what the text says about each, and the one the text recommends.
public struct ChoiceSpec: Codable, Equatable, Sendable {
    public struct Option: Codable, Equatable, Sendable {
        public let name: String
        public let facts: [String]
        public let span: SpanRef
        public init(name: String, facts: [String], span: SpanRef) {
            self.name = name
            self.facts = facts
            self.span = span
        }
    }
    public let options: [Option]
    /// The option the recommendation names; nil when the text recommends none.
    public let recommended: String?
    public let rationale: SourcePhrase?
    public init(options: [Option], recommended: String?, rationale: SourcePhrase?) {
        self.options = options
        self.recommended = recommended
        self.rationale = rationale
    }
}

/// Three or more steps in the order the text gives them.
public struct StepTrackSpec: Codable, Equatable, Sendable {
    public let steps: [SourcePhrase]
    public init(steps: [SourcePhrase]) { self.steps = steps }
}

// MARK: - Finding them in prose

enum ProseStory {
    struct Line { let text: String; let span: SpanRef }

    static func lines(_ document: IndexedSourceDocument) -> [Line] {
        document.messages.flatMap { message in
            message.lines.indices.compactMap { i in
                let text = message.lines[i].evidenceTrimmed
                guard !text.isEmpty, !text.contains("|"), !text.hasPrefix("```") else { return nil }
                return Line(text: message.lines[i], span: message.span(i))
            }
        }
    }

    /// Sentences of one line. A period ends a sentence only before a space and a capital or a digit.
    static func sentences(_ line: String) -> [String] {
        var result: [String] = []
        var current = ""
        let chars = Array(line)
        var i = 0
        while i < chars.count {
            current.append(chars[i])
            if ".!?".contains(chars[i]), i + 1 < chars.count, chars[i + 1].isWhitespace {
                var j = i + 1
                while j < chars.count, chars[j].isWhitespace { j += 1 }
                if j < chars.count, chars[j].isUppercase || chars[j].isNumber || "\"“".contains(chars[j]) {
                    result.append(current)
                    current = ""
                    i = j
                    continue
                }
            }
            i += 1
        }
        result.append(current)
        return result.map { $0.evidenceTrimmed.trimmingCharacters(in: CharacterSet(charactersIn: ".")) }
            .filter { !$0.isEmpty }
    }

    static func clauses(_ sentence: String) -> [String] {
        sentence.split(separator: ";").map { String($0).evidenceTrimmed }.filter { !$0.isEmpty }
    }

    static var nextPrefix: Regex<Substring> { /^(?i)(?:pr[oó]ximos?\s+passos?|next\s+steps?)\s*:\s*/ }

    static func tone(_ text: String) -> SourcePhrase.Tone {
        let key = text.evidenceKey
        if key.contains(/\b(?:nao foi necessari[oa]|(?:sem|nenhum|nenhuma|zero|nao houve|nao teve) (?:\w+ )?(?:erros?|falhas?|problemas?|bugs?)|no (?:new )?(?:errors?|failures?))\b/) { return .positive }
        if key.contains(/\b(?:falh\w*|erros?|timeouts?|bloquead\w*|quebr\w*|fail\w*|errors?|blocked|broken|crash\w*)\b/) { return .negative }
        if key.contains(/\b(?:conclui\w*|passaram|passou|aprovad\w*|sucesso|ok|succeeded|passed|done)\b/) { return .positive }
        return .neutral
    }

    // MARK: Score

    static func score(_ document: IndexedSourceDocument) -> ScoreRingSpec? {
        for line in lines(document) {
            for sentence in sentences(line.text) {
                for clause in clauses(sentence) {
                    guard let m = clause.firstMatch(of: /(\d{1,6})\s+(de|of|em)\s+(\d{1,6})\b\s*([^,;:()]{0,40})/),
                          let part = Double(m.1), let total = Double(m.3), total >= 2, part <= total else { continue }
                    let token = "\(m.1) \(m.2) \(m.3)"
                    guard line.text.contains(token) else { continue }
                    let subject = String(m.4).evidenceTrimmed
                    var facts: [SourcePhrase] = []
                    var next: SourcePhrase?
                    for other in sentences(line.text) {
                        if let n = other.firstMatch(of: nextPrefix) {
                            let rest = String(other[n.range.upperBound...]).evidenceTrimmed
                            if !rest.isEmpty { next = .init(text: rest, span: line.span) }
                            continue
                        }
                        for part in clauses(other) where !part.contains(token) && part.count <= 120 {
                            facts.append(.init(text: part, span: line.span, tone: tone(part)))
                        }
                    }
                    if next == nil, let after = lines(document).first(where: { $0.text.evidenceTrimmed.contains(nextPrefix) }),
                       let n = after.text.evidenceTrimmed.firstMatch(of: nextPrefix) {
                        let rest = String(after.text.evidenceTrimmed[n.range.upperBound...]).evidenceTrimmed
                            .trimmingCharacters(in: CharacterSet(charactersIn: "."))
                        if !rest.isEmpty { next = .init(text: rest, span: after.span) }
                    }
                    // A plain headline sentence with no number, such as "Deploy do build 412 concluído", is the title's job.
                    facts = facts.filter { $0.tone != .neutral || $0.text.contains(where: \.isNumber) }
                    return .init(part: part, total: total, token: token, subject: subject, span: line.span,
                                 facts: Array(facts.prefix(4)), next: next)
                }
            }
        }
        return nil
    }

    // MARK: Choice

    static func choice(_ document: IndexedSourceDocument) -> ChoiceSpec? {
        let all = lines(document)
        for line in all {
            for sentence in sentences(line.text) {
                guard let m = sentence.firstMatch(of: /([A-Z][\w.+#-]{1,30})\s+(?:ou|or|vs\.?|versus)\s+([A-Z][\w.+#-]{1,30})/) else { continue }
                let names = [String(m.1), String(m.2)]
                var options: [ChoiceSpec.Option] = []
                for name in names {
                    // "SQLite: zero servidor, leitura de 3 ms, 1 arquivo" on any line of the same message.
                    let found = all.lazy.filter { $0.span.msg == line.span.msg }.compactMap { other -> ChoiceSpec.Option? in
                        for s in sentences(other.text) where s.hasPrefix(name + ":") {
                            let body = String(s.dropFirst(name.count + 1)).evidenceTrimmed
                            let facts = body.split(separator: /,?\s+(?:mas|but)\s+|,\s*|;\s*/).map { String($0).evidenceTrimmed }
                                .filter { !$0.isEmpty && $0.count <= 60 }
                            if !facts.isEmpty { return .init(name: name, facts: Array(facts.prefix(3)), span: other.span) }
                        }
                        return nil
                    }.first
                    if let found { options.append(found) }
                }
                guard options.count == 2 else { continue }
                var recommended: String?
                var rationale: SourcePhrase?
                for other in all where other.span.msg == line.span.msg {
                    for s in sentences(other.text) where s.evidenceKey.contains(/\b(?:recomend\w*|recommend\w*|sugest\w*|suggest\w*)\b/) {
                        let named = names.filter { s.contains($0) }
                        let first = named.min { s.range(of: $0)!.lowerBound < s.range(of: $1)!.lowerBound }
                        if let first {
                            recommended = first
                            let colon = s.firstIndex(of: ":").map { s.index(after: $0) }
                            let text = colon.map { String(s[$0...]).evidenceTrimmed } ?? s
                            rationale = .init(text: text, span: other.span, tone: .positive)
                        }
                    }
                }
                return .init(options: options, recommended: recommended, rationale: rationale)
            }
        }
        return nil
    }

    // MARK: Steps

    static func steps(_ document: IndexedSourceDocument) -> StepTrackSpec? {
        // 1. Numbered or bulleted lines in a row.
        for message in document.messages {
            var run: [SourcePhrase] = []
            for (i, raw) in message.lines.enumerated() {
                let text = raw.evidenceTrimmed
                if let m = text.firstMatch(of: /^(?:\d{1,2}[.)]|[-•])\s+(.{3,90})$/) {
                    run.append(.init(text: String(m.1).evidenceTrimmed, span: message.span(i)))
                } else if !text.isEmpty {
                    if run.count >= 3 { return .init(steps: Array(run.prefix(7))) }
                    run = []
                }
            }
            if run.count >= 3 { return .init(steps: Array(run.prefix(7))) }
        }
        // 2. "Fluxo: a; b; c" or "a → b → c" on one line.
        for line in lines(document) {
            var text = line.text.evidenceTrimmed
            let arrows = text.split(separator: /\s*(?:→|->)\s*/).map { String($0).evidenceTrimmed }.filter { !$0.isEmpty }
            if arrows.count >= 3, arrows.allSatisfy({ $0.count <= 60 }) {
                return .init(steps: arrows.prefix(7).map { .init(text: $0, span: line.span) })
            }
            guard let colon = text.firstIndex(of: ":") else { continue }
            text = String(text[text.index(after: colon)...])
            let parts = text.split(separator: ";").map { String($0).evidenceTrimmed.trimmingCharacters(in: CharacterSet(charactersIn: ".")) }
                .filter { !$0.isEmpty }
            if parts.count >= 3, parts.allSatisfy({ $0.count <= 90 }) {
                return .init(steps: parts.prefix(7).map { .init(text: $0, span: line.span) })
            }
        }
        return nil
    }

    // MARK: Checking a proposal

    static func verified(_ phrase: SourcePhrase, in document: IndexedSourceDocument) -> Bool {
        !phrase.text.isEmpty && document.slice(for: phrase.span)?.contains(phrase.text) == true
    }

    static func verify(_ spec: ScoreRingSpec, in document: IndexedSourceDocument) -> ScoreRingSpec? {
        guard let line = document.slice(for: spec.span), line.contains(spec.token),
              let m = spec.token.wholeMatch(of: /(\d{1,6})\s+(?:de|of|em)\s+(\d{1,6})/),
              Double(m.1) == spec.part, Double(m.2) == spec.total, spec.total >= 2, spec.part <= spec.total,
              spec.subject.isEmpty || line.contains(spec.subject) else { return nil }
        let facts = spec.facts.filter { verified($0, in: document) }
        let next = spec.next.flatMap { verified($0, in: document) ? $0 : nil }
        return .init(part: spec.part, total: spec.total, token: spec.token, subject: spec.subject, span: spec.span,
                     facts: facts, next: next)
    }

    static func verify(_ spec: ChoiceSpec, in document: IndexedSourceDocument) -> ChoiceSpec? {
        let options = spec.options.compactMap { option -> ChoiceSpec.Option? in
            guard let line = document.slice(for: option.span), line.contains(option.name) else { return nil }
            let facts = option.facts.filter { line.contains($0) }
            return facts.isEmpty ? nil : .init(name: option.name, facts: facts, span: option.span)
        }
        guard options.count >= 2, Set(options.map(\.name)).count == options.count else { return nil }
        let rationale = spec.rationale.flatMap { verified($0, in: document) ? $0 : nil }
        let recommended = spec.recommended.flatMap { name in
            options.contains { $0.name == name } && rationale?.text.contains(name) == true ? name : nil
        }
        return .init(options: options, recommended: recommended, rationale: recommended == nil ? nil : rationale)
    }

    static func verify(_ spec: StepTrackSpec, in document: IndexedSourceDocument) -> StepTrackSpec? {
        let steps = spec.steps.filter { verified($0, in: document) }
        guard steps.count >= 3, steps.count == spec.steps.count else { return nil }
        return .init(steps: steps)
    }
}

public extension VisualBlockKind {
    /// The source phrases of a score, decision or steps view as plain sentences, for surfaces that only list sentences.
    var storyClaims: EvidenceClaimsSpec? {
        switch self {
        case .scoreRing(let s):
            let head = s.subject.isEmpty ? s.token : "\(s.token) \(s.subject)"
            return .init(claims: [.init(quote: head, span: s.span)] + (s.facts + [s.next].compactMap { $0 }).map {
                .init(quote: $0.text, span: $0.span)
            })
        case .choiceCards(let s):
            return .init(claims: s.options.flatMap { o in o.facts.map { .init(quote: $0, span: o.span) } }
                + [s.rationale].compactMap { $0 }.map { .init(quote: $0.text, span: $0.span) })
        case .stepTrack(let s):
            return .init(claims: s.steps.map { .init(quote: $0.text, span: $0.span) })
        default:
            return nil
        }
    }
}
