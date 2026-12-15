import Foundation
import MiniBoxCore

extension TickerItem {
    var reportBody: String {
        let title = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let detail = details?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let full = fullContent?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        var parts: [String] = []
        if !detail.isEmpty, detail != title, !full.contains(detail) { parts.append(detail) }
        if !full.isEmpty, full != title { parts.append(full) }
        return parts.joined(separator: "\n\n")
    }
}

/// Display only. An extract must never stand in for the private verdict or enable a quick answer.
struct TickerReportDigest: Sendable {
    struct Point: Sendable {
        let label: String
        let text: String
    }
    let sentence: String
    let points: [Point]
    let metrics: [MiniBoxReading.Fact]
    let byAI: Bool
    private(set) var hasTable = false
    private(set) var hasOutline = false

    init(body: String, reading: MiniBoxReading?) {
        let presentation = reading?.presentation
        var summary = "", first = "", title = "", section = ""
        var highlights: [String: String] = [:]
        var extras: [String] = [], tableRows: [String] = []
        var numbers: [MiniBoxReading.Fact] = []
        func metric(_ name: String, _ value: String) {
            let fact = MiniBoxReading.Fact(name: name, value: value)
            guard numbers.count < 3, !name.isEmpty, name.count <= 24, value.count <= 20,
                  value.contains(where: \.isNumber), !numbers.contains(where: { Self.repeats(fact, $0) }) else { return }
            numbers.append(fact)
        }
        for entry in presentation?.metrics ?? [] { metric(entry.label, entry.value) }
        for fact in reading?.facts ?? [] { metric(fact.name, fact.value) }

        func collect(_ raw: String, bullet: Bool = false) {
            if !first.isEmpty, section.isEmpty, !bullet, !raw.contains("**"), !raw.contains(":"),
               numbers.count == 3 || !raw.contains(where: \.isNumber) { return }
            let plain = Self.plain(raw)
            let parts = plain.split(separator: ":", maxSplits: 1)
            let inline = parts.count == 2 ? Self.label(String(parts[0])) : ""
            let label = inline.isEmpty ? section : inline
            let text = inline.isEmpty ? plain : String(parts[1]).trimmingCharacters(in: .whitespaces)
            guard !text.isEmpty else { return }
            if first.isEmpty { first = text }
            if label == "Resumo" {
                if summary.isEmpty { summary = text }
            } else if !label.isEmpty, highlights[label] == nil {
                highlights[label] = text
            }
            if extras.count < 5 {
                if bullet { extras.append(text) }
                else if let bold = raw.firstMatch(of: /\*\*([^*]+)\*\*/),
                        bold.1.count > 12, !bold.1.hasSuffix(":") {
                    extras.append(String(bold.1))
                }
            }
            if numbers.count < 3, text.contains(where: \.isNumber) {
                if parts.count == 2, inline.isEmpty {
                    let value = parts[1].trimmingCharacters(in: .whitespaces)
                    if value.first?.isNumber == true { metric(String(parts[0]), value) }
                }
                for match in text.matches(of: /(?:^|[^\w.\/,#])([+-]?\d+(?:[.,]\d+)*%?)\s+([\p{L}]{2,20})\b/) {
                    let unit = String(match.2)
                    if !["de", "do", "da", "em", "no", "na", "para", "com", "por"].contains(unit.lowercased()) {
                        metric(unit, String(match.1))
                    }
                }
            }
        }
        for block in MiniBoxMarkdownParser.parse(body) {
            switch block {
            case .heading(let level, let text):
                if level == 2 { hasOutline = true }
                if level == 1, title.isEmpty { title = Self.plain(text) }
                section = Self.label(Self.plain(text))
            case .paragraph(let text), .quote(let text): collect(text)
            case .list(_, let items): for item in items.prefix(4) { collect(item, bullet: true) }
            case .checklist(let items): for item in items.prefix(4) where !item.checked { collect(item.text, bullet: true) }
            case .table(let headers, let rows):
                hasTable = true
                for row in rows.prefix(2) {
                    let cells = row.map(Self.plain)
                    for (header, value) in zip(headers.dropFirst(), cells.dropFirst()) where value.first?.isNumber == true {
                        metric(headers.count == 2 ? cells[0] : Self.plain(header), value)
                    }
                    if tableRows.count < 2 { tableRows.append(cells.joined(separator: " · ")) }
                }
            case .code: break
            }
        }
        let ai = reading?.reason == "regra sua" ? "" : Self.plain(reading?.sentence ?? "")
        byAI = !ai.isEmpty
        let lead = [ai, summary, first, title, tableRows.first ?? ""].first { !$0.isEmpty } ?? ""
        sentence = Self.short(lead, sentences: 2, limit: 180)
        metrics = numbers
        if let risk = presentation?.risk, !risk.isEmpty { highlights["Risco"] = risk }
        var selected: [Point] = []
        func add(_ label: String, _ text: String) {
            let excerpt = Self.short(Self.plain(text), sentences: 1, limit: 104)
            guard !excerpt.isEmpty, selected.count < 3, !lead.contains(excerpt),
                  !selected.contains(where: { $0.text == excerpt }) else { return }
            selected.append(.init(label: label, text: excerpt))
        }
        for label in ["Mudou", "Decisão", "Risco", "Próximo passo"] {
            if let text = highlights[label] { add(label, text) }
        }
        for point in (presentation?.points ?? []) + extras + tableRows { add("", point) }
        points = selected
    }

    private static func label(_ raw: String) -> String {
        let key = raw.lowercased().trimmingCharacters(in: .decimalDigits.union(.punctuationCharacters).union(.whitespaces))
        switch key {
        case "resumo", "resumo executivo", "o que é": return "Resumo"
        case "o que mudou", "mudanças", "novidades": return "Mudou"
        case "decisão", "decisões", "o que precisa de você": return "Decisão"
        case "risco", "riscos": return "Risco"
        case "próximo passo", "próximos passos": return "Próximo passo"
        default: return ""
        }
    }

    /// Two facts say the same number when their values are equal, or when they carry the same digits and one's
    /// words sit inside the other's: "dias · 3" repeats "Prazo · 3 dias"; "Fila · 3" does not.
    static func repeats(_ a: MiniBoxReading.Fact, _ b: MiniBoxReading.Fact) -> Bool {
        func fold(_ text: String) -> String {
            text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
                .split(whereSeparator: { !$0.isLetter && !$0.isNumber }).joined(separator: " ")
        }
        func digits(_ text: String) -> [Substring] { text.split(whereSeparator: { !$0.isNumber }) }
        if fold(a.value) == fold(b.value) { return true }
        guard !digits(a.value).isEmpty, digits(a.value) == digits(b.value) else { return false }
        let x = fold(a.value + " " + a.name), y = fold(b.value + " " + b.name)
        return x.contains(y) || y.contains(x)
    }

    private static func plain(_ raw: String) -> String {
        let text = raw.contains(where: { "*_[`".contains($0) }) ? String(MiniBoxMarkdownParser.inline(raw).characters) : raw
        return text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    private static func short(_ text: String, sentences: Int, limit: Int) -> String {
        var result: [String] = []
        text.enumerateSubstrings(in: text.startIndex..<text.endIndex, options: .bySentences) { sentence, _, _, stop in
            if let sentence { result.append(sentence.trimmingCharacters(in: .whitespaces)) }
            stop = result.count == sentences
        }
        let clean = result.isEmpty ? text : result.joined(separator: " ")
        return clean.count <= limit ? clean : String(clean.prefix(limit - 1)) + "…"
    }
}
