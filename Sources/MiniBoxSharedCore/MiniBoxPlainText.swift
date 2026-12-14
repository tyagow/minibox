import Foundation

/// Markdown source as a reader sees it: the words and the numbers, never the syntax.
///
/// Use it for any sentence, chip, quote or claim shown to the user. Keep the raw line for
/// proof lookups (`IndexedSourceDocument.findVerifiedSpan`), and show `line(_:)` of it.
public enum MiniBoxPlainText {
    /// The role a source line plays, so a view can style it without showing its marker.
    public enum Role: Equatable, Sendable {
        case heading(level: Int)
        case bullet
        case numbered
        case quote
        case tableRow
        case paragraph
        /// A fence, a rule or a table separator: nothing to read.
        case decoration
    }

    /// One source line without Markdown syntax. Returns "" for fences, rules and table separators.
    public static func line(_ raw: String) -> String {
        parse(raw).text
    }

    public static func role(_ raw: String) -> Role {
        parse(raw).role
    }

    /// True when the line has nothing to read once the syntax is gone.
    public static func isDecorative(_ raw: String) -> Bool {
        parse(raw).text.isEmpty
    }

    /// The plain cells of a table row, so a view can draw a real table. `[]` for a separator row,
    /// nil when the line is not a table row. Empty cells keep their column.
    public static func tableCells(_ raw: String) -> [String]? {
        var s = Substring(raw.trimmingCharacters(in: .whitespaces))
        while s.first == ">" { s = s.dropFirst().drop { $0 == " " } }
        guard s.first == "|" || (s.filter({ $0 == "|" }).count >= 2 && s.last == "|") else { return nil }
        var cells = s.split(separator: "|", omittingEmptySubsequences: false).map { $0.trimmingCharacters(in: .whitespaces) }
        if cells.first?.isEmpty == true { cells.removeFirst() }
        if cells.last?.isEmpty == true { cells.removeLast() }
        guard !cells.isEmpty else { return nil }
        if cells.allSatisfy({ $0.isEmpty || isSeparatorCell($0) }) { return [] }
        return cells.map { collapse(inline($0)) }
    }

    /// A whole Markdown text, one plain line per readable source line. Code inside fences is kept as is.
    public static func text(_ raw: String) -> String {
        var out: [String] = []
        var fence: Substring?
        for line in raw.replacingOccurrences(of: "\r\n", with: "\n").split(separator: "\n", omittingEmptySubsequences: false) {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if let open = fence {
                if trimmed.hasPrefix(open) { fence = nil } else { out.append(String(line)) }
                continue
            }
            if let marker = fenceMarker(trimmed) { fence = marker; continue }
            let plain = Self.line(String(line))
            if !plain.isEmpty || trimmed.isEmpty { out.append(plain) }
        }
        return out.joined(separator: "\n")
            .replacingOccurrences(of: #"\n{3,}"#, with: "\n\n", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// "```", "```swift" and "~~~" open or close a code block.
    public static func fenceMarker(_ trimmed: String) -> Substring? {
        if trimmed.hasPrefix("```") { return "```" }
        if trimmed.hasPrefix("~~~") { return "~~~" }
        return nil
    }

    // MARK: - Parsing

    private static func parse(_ raw: String) -> (text: String, role: Role) {
        var s = Substring(raw.trimmingCharacters(in: .whitespaces))
        if s.isEmpty { return ("", .paragraph) }
        if fenceMarker(String(s)) != nil { return ("", .decoration) }
        if isRule(s) { return ("", .decoration) }

        var role = Role.paragraph
        // Block quotes: "> text", "> > text".
        var quoted = false
        while s.first == ">" {
            quoted = true
            s = s.dropFirst().drop { $0 == " " }
        }
        if quoted { role = .quote }

        if s.first == "|" || (s.contains("|") && s.filter({ $0 == "|" }).count >= 2 && s.last == "|") {
            let cells = s.split(separator: "|", omittingEmptySubsequences: false)
                .map { $0.trimmingCharacters(in: .whitespaces) }
                .filter { !$0.isEmpty }
            if cells.isEmpty || cells.allSatisfy(isSeparatorCell) { return ("", .decoration) }
            let text = cells.map { inline($0) }.filter { !$0.isEmpty }.joined(separator: " · ")
            return (collapse(text), .tableRow)
        }

        if let level = headingLevel(s) {
            s = s.dropFirst(level).drop { $0 == " " }
            // Closing hashes: "## Title ##".
            while s.last == "#" { s = s.dropLast() }
            role = .heading(level: level)
        } else if let rest = bulletRest(s) {
            s = rest
            role = .bullet
            // Task lists: "- [ ] item", "- [x] item".
            if s.hasPrefix("[ ] ") || s.hasPrefix("[x] ") || s.hasPrefix("[X] ") { s = s.dropFirst(4) }
        } else if isNumbered(s) {
            role = .numbered
        }
        let text = collapse(inline(String(s)))
        return (text, text.isEmpty ? .decoration : role)
    }

    private static func isRule(_ s: Substring) -> Bool {
        let chars = s.filter { $0 != " " }
        guard chars.count >= 3, let first = chars.first, "-*_=".contains(first) else { return false }
        return chars.allSatisfy { $0 == first }
    }

    private static func isSeparatorCell(_ cell: String) -> Bool {
        !cell.isEmpty && cell.allSatisfy { "-:= ".contains($0) } && cell.contains("-")
    }

    private static func headingLevel(_ s: Substring) -> Int? {
        let hashes = s.prefix { $0 == "#" }.count
        guard (1...6).contains(hashes) else { return nil }
        let after = s.dropFirst(hashes)
        return after.isEmpty || after.first == " " ? hashes : nil
    }

    private static func bulletRest(_ s: Substring) -> Substring? {
        guard let first = s.first, "-*+•".contains(first) else { return nil }
        let after = s.dropFirst()
        guard after.first == " " else { return nil }
        return after.drop { $0 == " " }
    }

    private static func isNumbered(_ s: Substring) -> Bool {
        let digits = s.prefix { $0.isNumber }
        guard !digits.isEmpty, digits.count <= 3 else { return false }
        let after = s.dropFirst(digits.count)
        return (after.hasPrefix(". ") || after.hasPrefix(") "))
    }

    private static func collapse(_ s: String) -> String {
        s.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    // MARK: - Inline syntax

    private struct Rule: @unchecked Sendable {
        let regex: NSRegularExpression
        let template: String
    }

    private static func rule(_ pattern: String, _ template: String) -> Rule? {
        // The patterns are literals; the tests prove each one compiles and applies.
        (try? NSRegularExpression(pattern: pattern)).map { Rule(regex: $0, template: template) }
    }

    /// Order matters: images before links, strong before emphasis.
    private static let rules: [Rule] = [Rule?](arrayLiteral:
        rule(#"!\[([^\]]*)\]\([^)]*\)"#, "$1"),
        rule(#"\[([^\]]+)\]\([^)]*\)"#, "$1"),
        rule(#"\[([^\]]+)\]\[[^\]]*\]"#, "$1"),
        rule(#"<(https?://[^>\s]+)>"#, "$1"),
        rule(#"(?i)<br\s*/?>"#, " "),
        rule(#"</?(?:b|i|em|strong|code|kbd|sub|sup|u|mark|span)(?:\s[^>]*)?>"#, ""),
        rule(#"``+\s?(.+?)\s?``+"#, "$1"),
        rule(#"`([^`]+)`"#, "$1"),
        rule(#"\*\*\*(?=\S)(.+?)(?<=\S)\*\*\*"#, "$1"),
        rule(#"\*\*(?=\S)(.+?)(?<=\S)\*\*"#, "$1"),
        rule(#"(?<![\w_])__(?=\S)(.+?)(?<=\S)__(?![\w_])"#, "$1"),
        rule(#"~~(?=\S)(.+?)(?<=\S)~~"#, "$1"),
        rule(#"(?<![\w*\\])\*(?=[^\s*])(.+?)(?<=[^\s*\\])\*(?![\w*])"#, "$1"),
        rule(#"(?<![\w\\])_(?=[^\s_])(.+?)(?<=[^\s_\\])_(?![\w])"#, "$1"),
        rule(#"\\([\\`*_{}\[\]()#+\-.!|>~])"#, "$1")
    ).compactMap { $0 }

    /// 15 when every pattern compiled.
    static var ruleCount: Int { rules.count }

    /// Inline Markdown removed from one line of text.
    public static func inline(_ raw: String) -> String {
        guard raw.contains(where: { "*_`[]<~\\!".contains($0) }) else { return raw }
        var text = raw
        for rule in rules {
            let range = NSRange(text.startIndex..., in: text)
            text = rule.regex.stringByReplacingMatches(in: text, range: range, withTemplate: rule.template)
        }
        return text
    }
}
