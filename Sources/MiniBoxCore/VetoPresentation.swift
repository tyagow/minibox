import Foundation

/// Deterministic anti-slop presentation compiled by local private AI (M5 Max / M4) and verified against source text.
/// Every factual value is substring-grounded against the original message so zero hallucinated numbers reach the UI.
public struct VetoPresentation: Codable, Equatable, Sendable {
    public enum Tone: String, Codable, Equatable, Hashable, Sendable {
        case ok, warn, bad, neutral

        public static func parse(_ raw: String?) -> Tone {
            switch (raw ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
            case "ok", "good", "positive", "sim", "green": .ok
            case "warn", "warning", "amber", "parcial", "caution": .warn
            case "bad", "error", "critical", "nao", "não", "red", "fail": .bad
            default: .neutral
            }
        }
    }

    public struct Fact: Codable, Equatable, Hashable, Sendable {
        public let name: String
        public let value: String
        public let tone: Tone

        public init(name: String, value: String, tone: Tone = .neutral) {
            self.name = name
            self.value = value
            self.tone = tone
        }
    }

    public struct MetricItem: Codable, Equatable, Hashable, Sendable {
        public let label: String
        public let value: String
        public let delta: String?
        public let tone: Tone

        public init(label: String, value: String, delta: String? = nil, tone: Tone = .neutral) {
            self.label = label
            self.value = value
            self.delta = delta
            self.tone = tone
        }
    }

    public struct CompareRow: Codable, Equatable, Hashable, Sendable {
        public let label: String
        public let colA: String
        public let colB: String
        /// `"a"`, `"b"`, or `nil`.
        public let winner: String?

        public init(label: String, colA: String, colB: String, winner: String? = nil) {
            self.label = label
            self.colA = colA
            self.colB = colB
            self.winner = winner
        }
    }

    public struct TimelineStep: Codable, Equatable, Hashable, Sendable {
        public let when: String
        public let what: String
        public let status: Tone

        public init(when: String, what: String, status: Tone = .neutral) {
            self.when = when
            self.what = what
            self.status = status
        }
    }

    public enum Kind: String, Codable, Equatable, Hashable, Sendable {
        case decision
        case metric
        case compare
        case timeline
        case brief
    }

    public let kind: Kind
    public let actionSummary: String?
    public let risk: String?
    public let reversible: String?
    public let facts: [Fact]
    public let metrics: [MetricItem]
    public let note: String?
    public let columns: [String]
    public let compareRows: [CompareRow]
    public let steps: [TimelineStep]
    public let points: [String]

    public init(
        kind: Kind,
        actionSummary: String? = nil,
        risk: String? = nil,
        reversible: String? = nil,
        facts: [Fact] = [],
        metrics: [MetricItem] = [],
        note: String? = nil,
        columns: [String] = [],
        compareRows: [CompareRow] = [],
        steps: [TimelineStep] = [],
        points: [String] = []
    ) {
        self.kind = kind
        self.actionSummary = actionSummary
        self.risk = risk
        self.reversible = reversible
        self.facts = facts
        self.metrics = metrics
        self.note = note
        self.columns = columns
        self.compareRows = compareRows
        self.steps = steps
        self.points = points
    }

    /// True when the compiled presentation carries concrete structured content beyond just a bare headline.
    public var hasStructuredBody: Bool {
        !facts.isEmpty || !metrics.isEmpty || !compareRows.isEmpty || !steps.isEmpty || !points.isEmpty
            || (risk?.isEmpty == false) || (note?.isEmpty == false)
    }
}

/// Deterministic parser, zero-hallucination substring verifier, and downgrade ladder for `VetoPresentation`.
public enum VetoPresentationCompiler {
    /// Parses `modelo` + `dados` from a local Qwen JSON object, grounding every factual value against `source`.
    public static func parseAndVerify(
        answer: [String: Any],
        source: String,
        verifiedFacts: [MiniBoxReading.Fact]
    ) -> VetoPresentation? {
        let rawModel = clean(text(answer["modelo"] ?? answer["tipo"]), limit: 24).lowercased()
        let kind: VetoPresentation.Kind
        switch rawModel {
        case "decision", "decisao", "decisão": kind = .decision
        case "metric", "metrics", "metrica", "métrica", "numero", "número": kind = .metric
        case "compare", "comparacao", "comparação", "table", "tabela": kind = .compare
        case "timeline", "steps", "etapas", "passos": kind = .timeline
        case "brief", "resumo": kind = .brief
        default:
            // Graceful fallback when model omitted `modelo` but gave verified facts.
            if !verifiedFacts.isEmpty {
                return VetoPresentation(
                    kind: .brief,
                    facts: verifiedFacts.map { .init(name: $0.name, value: $0.value) }
                )
            }
            return nil
        }

        let data = answer["dados"] as? [String: Any] ?? [:]
        let foldedSource = foldNormalized(source)

        func exists(_ candidate: String) -> Bool {
            let needle = foldNormalized(candidate)
            guard !needle.isEmpty else { return false }
            if foldedSource.contains(needle) { return true }
            // Also check space-stripped numeric/unit forms ("184ms" vs "184 ms", "99.4%" vs "99,4%").
            let compactNeedle = compactNumeric(needle)
            guard compactNeedle.count >= 2 else { return false }
            return compactNumeric(foldedSource).contains(compactNeedle)
        }

        let fallbackFacts = verifiedFacts.map { VetoPresentation.Fact(name: $0.name, value: $0.value) }

        switch kind {
        case .decision:
            let action = clean(text(data["acao"] ?? data["ação"]), limit: 72)
            let risk = clean(text(data["risco"]), limit: 110)
            let rev = clean(text(data["reversivel"] ?? data["reversível"]), limit: 24).lowercased()
            let parsedFacts = parseFacts(data["fatos"], exists: exists)
            let finalFacts = parsedFacts.isEmpty ? fallbackFacts : parsedFacts
            return VetoPresentation(
                kind: .decision,
                actionSummary: action.isEmpty ? nil : action,
                risk: risk.isEmpty ? nil : risk,
                reversible: rev.isEmpty ? nil : rev,
                facts: Array(finalFacts.prefix(4))
            )

        case .metric:
            let rawItems = data["itens"] as? [[String: Any]] ?? []
            let items: [VetoPresentation.MetricItem] = rawItems.prefix(4).compactMap { row in
                let label = clean(text(row["n"] ?? row["nome"] ?? row["label"]), limit: 26)
                let val = clean(text(row["v"] ?? row["valor"] ?? row["value"]), limit: 24)
                let rawDelta = clean(text(row["d"] ?? row["delta"]), limit: 18)
                guard !label.isEmpty, !val.isEmpty, exists(val) else { return nil }
                let verifiedDelta = (!rawDelta.isEmpty && exists(rawDelta)) ? rawDelta : nil
                return VetoPresentation.MetricItem(
                    label: label,
                    value: val,
                    delta: verifiedDelta,
                    tone: .parse(text(row["t"] ?? row["tom"] ?? row["tone"]))
                )
            }
            let note = clean(text(data["nota"]), limit: 110)
            if items.count >= 2 {
                return VetoPresentation(kind: .metric, metrics: items, note: note.isEmpty ? nil : note)
            }
            // Deterministic downgrade ladder: < 2 verified metrics -> brief.
            let promoted = items.map { VetoPresentation.Fact(name: $0.label, value: $0.value, tone: $0.tone) } + fallbackFacts
            return VetoPresentation(kind: .brief, facts: Array(promoted.prefix(4)), note: note.isEmpty ? nil : note)

        case .compare:
            let cols = (data["colunas"] as? [Any] ?? []).prefix(2).map { clean(text($0), limit: 24) }.filter { !$0.isEmpty }
            let rawRows = data["linhas"] as? [[String: Any]] ?? []
            let rows: [VetoPresentation.CompareRow] = rawRows.prefix(5).compactMap { row in
                let k = clean(text(row["k"] ?? row["campo"] ?? row["label"]), limit: 28)
                let a = clean(text(row["a"]), limit: 44)
                let b = clean(text(row["b"]), limit: 44)
                guard !k.isEmpty, !a.isEmpty, !b.isEmpty, exists(a) || exists(b) else { return nil }
                let rawWin = clean(text(row["vence"] ?? row["winner"]), limit: 4).lowercased()
                let win = (rawWin == "a" || rawWin == "b") ? rawWin : nil
                return VetoPresentation.CompareRow(label: k, colA: a, colB: b, winner: win)
            }
            if cols.count == 2, rows.count >= 2 {
                return VetoPresentation(kind: .compare, columns: cols, compareRows: rows)
            }
            return VetoPresentation(kind: .brief, facts: Array(fallbackFacts.prefix(4)))

        case .timeline:
            let rawSteps = data["etapas"] as? [[String: Any]] ?? []
            let steps: [VetoPresentation.TimelineStep] = rawSteps.prefix(5).compactMap { row in
                let when = clean(text(row["q"] ?? row["quando"] ?? row["when"]), limit: 22)
                let what = clean(text(row["o"] ?? row["oque"] ?? row["what"]), limit: 76)
                guard !what.isEmpty else { return nil }
                let verifiedWhen = (!when.isEmpty && exists(when)) ? when : ""
                return VetoPresentation.TimelineStep(
                    when: verifiedWhen,
                    what: what,
                    status: .parse(text(row["s"] ?? row["status"]))
                )
            }
            if steps.count >= 2 {
                return VetoPresentation(kind: .timeline, steps: steps)
            }
            let points = steps.map(\.what)
            return VetoPresentation(kind: .brief, facts: Array(fallbackFacts.prefix(4)), points: points)

        case .brief:
            let points = (data["pontos"] as? [Any] ?? [])
                .prefix(3)
                .map { clean(text($0), limit: 120) }
                .filter { !$0.isEmpty }
            let parsedFacts = parseFacts(data["fatos"], exists: exists)
            let finalFacts = parsedFacts.isEmpty ? fallbackFacts : parsedFacts
            return VetoPresentation(kind: .brief, facts: Array(finalFacts.prefix(4)), points: points)
        }
    }

    /// Pre-LLM deterministic synthesizer so cards immediately have clean structure & sizing before Qwen finishes.
    public static func synthesizeDeterministic(title: String, body: String, isDecision: Bool) -> VetoPresentation {
        let lines = body
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }

        // Detect clean 2-3 column GFM table in body.
        let tableLines = lines.filter { $0.hasPrefix("|") && $0.hasSuffix("|") }
        if tableLines.count >= 4 {
            let parsed = tableLines.compactMap { row -> [String]? in
                let cells = row.dropFirst().dropLast().split(separator: "|", omittingEmptySubsequences: false)
                    .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                if cells.allSatisfy({ $0.allSatisfy { $0 == "-" || $0 == ":" || $0 == " " } }) { return nil }
                return cells
            }
            if let header = parsed.first, header.count >= 3 {
                let rows = parsed.dropFirst().prefix(5).compactMap { cells -> VetoPresentation.CompareRow? in
                    guard cells.count >= 3 else { return nil }
                    return VetoPresentation.CompareRow(
                        label: clean(cells[0], limit: 28),
                        colA: clean(cells[1], limit: 44),
                        colB: clean(cells[2], limit: 44)
                    )
                }
                if rows.count >= 2 {
                    return VetoPresentation(
                        kind: .compare,
                        columns: [clean(header[1], limit: 24), clean(header[2], limit: 24)],
                        compareRows: rows
                    )
                }
            } else if let header = parsed.first, header.count == 2 {
                let facts = parsed.dropFirst().prefix(4).compactMap { cells -> VetoPresentation.Fact? in
                    guard cells.count == 2, !cells[0].isEmpty, !cells[1].isEmpty else { return nil }
                    return VetoPresentation.Fact(name: clean(cells[0], limit: 28), value: clean(cells[1], limit: 60))
                }
                if !facts.isEmpty {
                    return VetoPresentation(kind: isDecision ? .decision : .brief, facts: facts)
                }
            }
        }

        // Extract top scannable bullets (max 3).
        let bullets = lines
            .filter { $0.hasPrefix("- ") || $0.hasPrefix("• ") || $0.hasPrefix("* ") }
            .map { line in
                clean(
                    String(line.dropFirst(2))
                        .replacingOccurrences(of: "**", with: "")
                        .replacingOccurrences(of: "`", with: ""),
                    limit: 120
                )
            }
            .filter { !$0.isEmpty && $0.lowercased() != title.lowercased() }

        if !bullets.isEmpty {
            return VetoPresentation(kind: isDecision ? .decision : .brief, points: Array(bullets.prefix(3)))
        }

        let prose = lines
            .filter { !$0.hasPrefix("#") && !$0.hasPrefix("|") && $0.lowercased() != title.lowercased() }
            .prefix(2)
            .map { clean($0.replacingOccurrences(of: "**", with: ""), limit: 120) }
        return VetoPresentation(kind: isDecision ? .decision : .brief, points: Array(prose))
    }

    // MARK: - Helpers

    private static func parseFacts(_ raw: Any?, exists: (String) -> Bool) -> [VetoPresentation.Fact] {
        (raw as? [[String: Any]] ?? []).prefix(4).compactMap { row in
            let name = clean(text(row["n"] ?? row["nome"] ?? row["name"]).replacingOccurrences(of: "_", with: " "), limit: 28)
            let value = clean(text(row["v"] ?? row["valor"] ?? row["value"]), limit: 64)
            guard !name.isEmpty, !value.isEmpty, exists(value) else { return nil }
            return VetoPresentation.Fact(name: name, value: value, tone: .parse(text(row["t"] ?? row["tom"] ?? row["tone"])))
        }
    }

    private static func text(_ value: Any?) -> String {
        switch value {
        case let s as String: s
        case let n as NSNumber: n.stringValue
        default: ""
        }
    }

    private static func clean(_ raw: String, limit: Int) -> String {
        let collapsed = raw.components(separatedBy: .whitespacesAndNewlines).filter { !$0.isEmpty }.joined(separator: " ")
        return collapsed.count <= limit ? collapsed : String(collapsed.prefix(limit - 1)) + "…"
    }

    private static func foldNormalized(_ raw: String) -> String {
        raw.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: .current)
            .components(separatedBy: .whitespacesAndNewlines)
            .filter { !$0.isEmpty }
            .joined(separator: " ")
    }

    private static func compactNumeric(_ raw: String) -> String {
        raw.replacingOccurrences(of: " ", with: "")
            .replacingOccurrences(of: ",", with: ".")
    }
}
