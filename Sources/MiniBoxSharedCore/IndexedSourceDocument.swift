import Foundation

public struct SpanRef: Codable, Equatable, Hashable, Sendable {
    public let msg: Int
    public let startLine: Int
    public let endLine: Int
    enum CodingKeys: String, CodingKey { case msg = "m", startLine = "s", endLine = "e" }

    public init(msg: Int, startLine: Int, endLine: Int? = nil) {
        self.msg = msg
        self.startLine = startLine
        self.endLine = endLine ?? startLine
    }
}

public enum EpistemicTag: String, Codable, Equatable, Hashable, Sendable {
    case observed = "obs", derived = "der", inferred = "inf"
}

public struct IndexedMessage: Codable, Equatable, Sendable {
    public let index: Int
    public let sourceLabel: String
    public let timestamp: Date?
    public let lines: [String]
    public let isAfterLastSeen: Bool

    public init(index: Int, sourceLabel: String, timestamp: Date? = nil, lines: [String], isAfterLastSeen: Bool = false) {
        self.index = index
        self.sourceLabel = sourceLabel
        self.timestamp = timestamp
        self.lines = lines
        self.isAfterLastSeen = isAfterLastSeen
    }

    func span(_ offset: Int) -> SpanRef { SpanRef(msg: index, startLine: offset + 1) }
}

public struct IndexedSourceDocument: Codable, Equatable, Sendable {
    public let messages: [IndexedMessage]

    public init(messages: [IndexedMessage]) { self.messages = messages }

    public init(text: String) {
        self.init(messages: [.init(index: 0, sourceLabel: "", lines: text.split(
            omittingEmptySubsequences: false, whereSeparator: \.isNewline
        ).map(String.init))])
    }

    public func slice(for span: SpanRef) -> String? {
        guard let message = messages.first(where: { $0.index == span.msg }),
              span.startLine > 0, span.startLine <= span.endLine, span.endLine <= message.lines.count else { return nil }
        return message.lines[(span.startLine - 1)..<span.endLine].joined(separator: "\n")
    }

    public func formattedPromptText(maxChars: Int = 14_000) -> String {
        var remaining = maxChars
        var result = ""
        for message in messages {
            for (offset, line) in message.lines.enumerated() {
                let prefix = (result.isEmpty ? "" : "\n") + "[M\(message.index):L\(String(format: "%02d", offset + 1))] "
                guard remaining >= prefix.count else { return result }
                let body = line.prefix(remaining - prefix.count)
                result += prefix + body
                remaining -= prefix.count + body.count
            }
        }
        return result
    }

    public func findVerifiedSpan(matching token: String, preferred: SpanRef? = nil, rescueRadius: Int = 2) -> SpanRef? {
        if let preferred, !token.isEmpty, slice(for: preferred) == token { return preferred }
        let needle = token.evidenceKey
        guard !needle.isEmpty else { return nil }
        func matches(_ text: String) -> Bool {
            let line = text.evidenceKey
            return line.ranges(of: needle).contains { range in
                let before = line[..<range.lowerBound].last
                let after = line[range.upperBound...].first
                return !(before?.isNumber == true && needle.first?.isNumber == true)
                    && !(after?.isNumber == true && needle.last?.isNumber == true)
                    && !(before?.isLetter == true && needle.first?.isLetter == true)
                    && !(after?.isLetter == true && needle.last?.isLetter == true)
                    && !(before == "." && needle.first?.isNumber == true)
                    && !(after == "." && line[range.upperBound...].dropFirst().first?.isNumber == true)
            }
        }
        if let preferred, let text = slice(for: preferred), matches(text) { return preferred }
        let candidates = messages.flatMap { message -> [SpanRef] in
            guard preferred == nil || preferred?.msg == message.index else { return [] }
            return message.lines.indices.compactMap { matches(message.lines[$0]) ? message.span($0) : nil }
        }
        return closestEvidence(candidates, to: preferred, radius: rescueRadius, span: { $0 })
    }
}

/// Never borrow evidence from a different message or break a tie by document order.
func closestEvidence<T>(_ candidates: [T], to preferred: SpanRef?, radius: Int = 2, span: (T) -> SpanRef) -> T? {
    guard let preferred else { return candidates.count == 1 ? candidates.first : nil }
    guard preferred.startLine >= 0, preferred.endLine >= preferred.startLine else { return nil }
    let local = candidates.filter { span($0).msg == preferred.msg }
    if local.count == 1 { return local.first }
    let distances = local.map { abs(span($0).startLine - preferred.startLine) }
    guard let min = distances.min(), min <= radius, distances.filter({ $0 == min }).count == 1,
          let index = distances.firstIndex(of: min) else { return nil }
    return local[index]
}

extension String {
    var evidenceKey: String {
        if !contains(where: \.isNumber) {
            return folding(options: [.diacriticInsensitive, .caseInsensitive], locale: Locale(identifier: "en_US_POSIX"))
                .replacing(/\s+/, with: " ").evidenceTrimmed
        }
        return folding(options: [.diacriticInsensitive, .caseInsensitive], locale: Locale(identifier: "en_US_POSIX"))
            .replacing(/(\d),(?=\d{3}(?:\D|$))/, with: { $0.1 })
            .replacing(/(\d),(?=\d)/, with: { "\($0.1)." })
            .replacing(/(\d)\s+(?=(?:ms|s|mb|gb|gib|req\/m|tok\/s)\b|%)/, with: { $0.1 })
            .replacing(/\s+/, with: " ").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var evidenceTrimmed: String { trimmingCharacters(in: .whitespacesAndNewlines) }

    var denotesUnknown: Bool {
        evidenceKey.contains(/\b(?:unknown|unmeasured|not measured|not available|n\/a|desconhecid[oa]|nao medid[oa]|sem medicao|nao informado)\b/)
            || ["?", "–", "—", "-"].contains(evidenceTrimmed)
    }
}

public struct TableRow: Codable, Equatable, Sendable {
    public let cells: [String]
    public let span: SpanRef
}

public struct ExtractedTable: Codable, Equatable, Sendable {
    public let headers: [String]
    public let headerSpan: SpanRef
    public let rows: [TableRow]
}

public struct ExtractedQuantity: Codable, Equatable, Sendable {
    public let label: String
    public let token: String
    public let value: Double
    public let unit: String
    public let column: String?
    public let span: SpanRef

    public init(label: String, token: String, value: Double, unit: String, column: String? = nil, span: SpanRef) {
        self.label = label
        self.token = token
        self.value = value
        self.unit = unit
        self.column = column
        self.span = span
    }
}

public struct ArithmeticContradiction: Codable, Equatable, Sendable {
    public let claimed: String
    public let computed: String
    public let expression: String
    public let span: SpanRef
}

public struct PartialListWarning: Codable, Equatable, Sendable {
    public let statedTotal: Int
    public let listedCount: Int
    public let unknownCount: Int
    public let label: String
    public let span: SpanRef
}

public struct VerifiableAnchor: Codable, Equatable, Sendable {
    public enum Kind: String, Codable, Sendable { case cidr24, ipv4, entity, incident, webACL, prRef }
    public let kind: Kind
    public let literal: String
    public let span: SpanRef
}

public struct HeatSpineMark: Codable, Equatable, Sendable {
    public enum Signal: String, Codable, Sendable { case number, entity, path, negation, decision, contradiction }
    public let signals: [Signal]
    public let span: SpanRef
    public let isNew: Bool
}

public struct EvidenceTable: Codable, Equatable, Sendable {
    public private(set) var tables: [ExtractedTable] = []
    public private(set) var quantities: [ExtractedQuantity] = []
    public private(set) var contradictions: [ArithmeticContradiction] = []
    public private(set) var partialWarnings: [PartialListWarning] = []
    public private(set) var anchors: [VerifiableAnchor] = []
    public private(set) var heatSpine: [HeatSpineMark] = []

    public static func extract(from doc: IndexedSourceDocument) -> Self {
        var result = Self()
        for message in doc.messages {
            let tables = parseTables(message)
            result.tables += tables
            result.partialWarnings += gaps(in: message, tables: tables)
            var tableLines = Set<Int>()
            for table in tables {
                tableLines.insert(table.headerSpan.startLine)
                tableLines.insert(table.headerSpan.startLine + 1)
                for row in table.rows {
                    tableLines.insert(row.span.startLine)
                    for (column, cell) in zip(table.headers, row.cells).dropFirst() {
                        result.readNumbers(cell, span: row.span, entity: row.cells[0], column: column)
                    }
                }
            }
            for (i, line) in message.lines.enumerated() {
                let span = message.span(i)
                if !tableLines.contains(i + 1) { result.readNumbers(line, span: span) }
                var signals: [HeatSpineMark.Signal] = []
                if line.contains(where: \.isNumber) {
                    signals.append(.number)
                    result.checkRatios(line, span: span)
                    if result.contradictions.last?.span == span { signals.append(.contradiction) }
                }
                result.readAnchors(line, span: span)
                if result.anchors.last?.span == span || line.contains(/\b[A-Z]{2,}\b/) { signals.append(.entity) }
                if line.contains(/(?:^|\s)(?:\.{0,2}\/|~\/)\S+/) { signals.append(.path) }
                if line.contains(/(?i)\b(?:no|not|never|não|sem|nunca|unprotected|blind)\b/) { signals.append(.negation) }
                if line.contains(/(?i)\b(?:approve|reject|decide|choose|deploy|aprovar|rejeitar|decidir|migrar)\b/) {
                    signals.append(.decision)
                }
                if !signals.isEmpty {
                    result.heatSpine.append(.init(signals: signals, span: span, isNew: message.isAfterLastSeen))
                }
            }
        }
        return result
    }

    private static func parseTables(_ message: IndexedMessage) -> [ExtractedTable] {
        func cells(_ line: String) -> [String] {
            var text = line.evidenceTrimmed[...]
            if text.first == "|" { text.removeFirst() }
            if text.last == "|", !text.hasSuffix("\\|") { text.removeLast() }
            var parts = [""]
            var escaped = false
            for char in text {
                if char == "|" && !escaped { parts.append("") }
                else {
                    if char == "|" && escaped { parts[parts.count - 1].removeLast() }
                    parts[parts.count - 1].append(char)
                }
                escaped = char == "\\" && !escaped
            }
            return parts.map(\.evidenceTrimmed)
        }
        let lines = message.lines
        var tables: [ExtractedTable] = []
        var i = 0
        while i + 1 < lines.count {
            guard lines[i].contains("|"), lines[i + 1].contains("|") else { i += 1; continue }
            let headers = cells(lines[i]), separators = cells(lines[i + 1])
            guard headers.count == separators.count,
                  separators.allSatisfy({ $0.wholeMatch(of: /:?-+:?/) != nil }) else { i += 1; continue }
            let headerSpan = message.span(i)
            i += 2
            var rows: [TableRow] = []
            while i < lines.count, lines[i].contains("|") {
                var row = Array(cells(lines[i]).prefix(headers.count))
                row += Array(repeating: "", count: headers.count - row.count)
                rows.append(.init(cells: row, span: message.span(i)))
                i += 1
            }
            tables.append(.init(headers: headers, headerSpan: headerSpan, rows: rows))
        }
        return tables
    }

    private mutating func readNumbers(_ text: String, span: SpanRef, entity: String? = nil, column: String? = nil) {
        guard text.contains(where: \.isNumber) else { return }
        let pattern = /(?i)(R?\$\s*)?([+-]?\d+(?:[.,]\d+)*)(?:\s*(%|(?:ms|s|MB|GB|GiB|req\/m|tok\/s)\b))?/
        var start = text.startIndex
        for match in text.matches(of: pattern) {
            let (raw, currency, number, suffix) = match.output
            let prefix = text[start..<match.range.lowerBound]
            start = match.range.upperBound
            guard prefix.last?.isLetter != true, let value = Double(String(number).evidenceKey), value.isFinite else { continue }
            let headerUnit = column?.firstMatch(of: /(?i)R?\$(?:\/M)?|%|\b(?:ms|s|MB|GB|GiB|req\/m|tok\/s)\b/)?.output
            let unit = currency ?? suffix ?? headerUnit ?? ""
            var label = String(prefix).trimmingCharacters(in: .whitespaces.union(.punctuationCharacters))
            if label.isEmpty, let previous = quantities.last, previous.span == span { label = previous.label }
            if label.isEmpty { label = String(text[start...].prefix(while: { !$0.isNumber })).evidenceTrimmed }
            quantities.append(.init(label: entity ?? label, token: String(raw), value: value,
                                    unit: String(unit).evidenceTrimmed, column: column, span: span))
        }
    }

    private mutating func checkRatios(_ line: String, span: SpanRef) {
        let ratio = /(?i)((\d+(?:[.,]\d+)*)\s*(?:\/|\bof\b)\s*(\d+(?:[.,]\d+)*))/
        // Pair adjacent figures only. "1 / 2 MB, CPU 94%" is not a swap claim.
        let after = /(?i)^\s*(?:MB|GB|GiB|ms|s)?[\s(=:,|~–-]*(\d+(?:[.,]\d+)*\s*%)/
        let before = /(\d+(?:[.,]\d+)*\s*%)[\s(=:,|~–-]*$/
        let ratios = line.matches(of: ratio)
        for (i, match) in ratios.enumerated() {
            let end = i + 1 < ratios.count ? ratios[i + 1].range.lowerBound : line.endIndex
            let tail = line[match.range.upperBound..<end]
            let claim = tail.firstMatch(of: after)?.1 ?? line[..<match.range.lowerBound].firstMatch(of: before)?.1
            guard let claim, let part = Double(String(match.2).evidenceKey),
                  let total = Double(String(match.3).evidenceKey), total > 0,
                  let stated = Double(String(claim.dropLast()).evidenceKey) else { continue }
            let actual = part / total * 100
            guard actual.isFinite, abs(actual - stated) > 1.5 else { continue }
            contradictions.append(.init(claimed: String(claim), computed: String(format: "%.1f%%", actual),
                                        expression: String(match.1), span: span))
        }
    }

    private mutating func readAnchors(_ line: String, span: SpanRef) {
        func add(_ kind: VerifiableAnchor.Kind, _ text: String) {
            anchors.append(.init(kind: kind, literal: text, span: span))
        }
        for match in line.matches(of: /\b(?:\d{1,3}\.){3}\d{1,3}\b/) {
            let parts = match.output.split(separator: ".")
            guard parts.allSatisfy({ UInt8($0) != nil }) else { continue }
            add(.ipv4, String(match.output))
            add(.cidr24, parts.prefix(3).joined(separator: ".") + ".0/24")
        }
        for match in line.matches(of: /(?i)\b(entity:[\w.:-]+|inc_[\w-]+|[\w.-]+\/[\w.-]+#\d+|WebACL[:=\/\s-]+[\w.-]+)/) {
            let literal = String(match.1)
            let key = literal.lowercased()
            let kind: VerifiableAnchor.Kind = key.hasPrefix("entity:") ? .entity :
                key.hasPrefix("inc_") ? .incident : key.contains("#") ? .prRef : .webACL
            add(kind, literal)
        }
    }

    /// Count one contiguous enumeration at a time. A "+N more" footer describes
    /// the same gap as its heading, so it must not create a second warning.
    private static func gaps(in message: IndexedMessage, tables: [ExtractedTable]) -> [PartialListWarning] {
        var warnings: [PartialListWarning] = []
        var total: Int?, heading: SpanRef?, label = "", listed = 0
        func finish(extra: Int = 0, at span: SpanRef? = nil) {
            defer { total = nil; heading = nil; label = ""; listed = 0 }
            guard (listed > 0 || extra > 0), let source = heading ?? span, extra <= Int.max - listed else { return }
            let known = max(total ?? 0, listed + extra)
            guard known > listed else { return }
            warnings.append(.init(statedTotal: known, listedCount: listed, unknownCount: known - listed,
                                  label: label, span: source))
        }
        let lines = message.lines
        var i = 0
        while i < lines.count {
            let span = message.span(i), line = lines[i].evidenceTrimmed
            i += 1
            if line.isEmpty { continue }
            if let table = tables.first(where: { $0.headerSpan == span }) {
                if listed > 0 { finish() }
                if label.isEmpty { label = table.headers[0] }
                i += 1
                for row in table.rows {
                    if row.cells[0].contains(/(?i)\+\s*\d+\s*(?:more|outros?|outras?)\b/) { break }
                    listed += 1
                    i += 1
                }
                continue
            }
            if let more = line.firstMatch(of: /(?i)\+\s*(\d+)\s*(?:more|outros?|outras?)\b/), let n = Int(more.1) {
                finish(extra: n, at: span)
            } else if line.contains(/^(?:[-*+•]|\d+[.)])\s+/)
                        || line.contains(/^(?:\d{1,3}\.){3}\d{1,3}\b/) {
                listed += 1
            } else {
                finish()
                if let title = line.firstMatch(of: /(?i)^(?:[#*>\s]*)(?:total[:\s]+)?(\d+)\s+([\p{L}][^%]*)$/),
                   let n = Int(title.1) {
                    total = n
                    label = String(title.2).trimmingCharacters(in: CharacterSet(charactersIn: ":* "))
                    heading = span
                }
            }
        }
        finish()
        return warnings
    }
}
