import CoreGraphics
import Foundation

/// A diagram as data. The AI writes Mermaid, this type reads it, and the app draws it.
/// The same text always gives the same drawing, and a new view never needs the AI again.
public struct MiniBoxDiagram: Equatable, Sendable {
    public enum Kind: Sendable { case flow, sequence, timeline, mindmap, pie }
    public enum Shape: Sendable { case step, decision, terminal, data }

    public struct Node: Equatable, Sendable, Identifiable {
        public let id: String
        public var label: String
        public var shape = Shape.step
        public var group: String?
        public var detail: String?
        public var value: Double?
        public var depth = 0
    }

    public struct Edge: Equatable, Sendable {
        public let from: String
        public let to: String
        public var label = ""
        public var isDashed = false
    }

    public private(set) var kind = Kind.flow
    public private(set) var title: String?
    public private(set) var nodes: [Node] = []
    public private(set) var edges: [Edge] = []
    public private(set) var groups: [String] = []
    private var positions: [String: Int] = [:]

    /// Returns nil when one line is not understood. A drawing that silently misses a step would be a lie.
    public init?(mermaid source: String) {
        var lines = source.split(whereSeparator: \.isNewline).map(String.init)
        if lines.first?.trimmed == "---", let end = lines.dropFirst().firstIndex(where: { $0.trimmed == "---" }) {
            title = lines[1..<end].first { $0.trimmed.hasPrefix("title:") }.map { Self.clean(String($0.trimmed.dropFirst(6))) }
            lines.removeSubrange(0...end)
        }
        lines.removeAll { $0.trimmed.isEmpty || $0.trimmed.hasPrefix("%%") }
        guard let first = lines.first?.trimmed, let head = first.split(whereSeparator: { $0 == " " || $0 == ";" }).first else { return nil }
        let body = Array(lines.dropFirst())
        let isRead: Bool
        switch String(head) {
        case "flowchart", "graph":
            let inline = first.split(separator: ";").dropFirst().map(String.init)
            isRead = readFlow(inline + body.flatMap(Self.statements))
        case "stateDiagram", "stateDiagram-v2": isRead = readStates(body.map(\.trimmed))
        case "sequenceDiagram": kind = .sequence; isRead = readSequence(body.map(\.trimmed))
        case "timeline": kind = .timeline; isRead = readTimeline(body.map(\.trimmed))
        case "mindmap": kind = .mindmap; isRead = readMindmap(body)
        case "pie": kind = .pie; isRead = readPie([String(first.dropFirst(3))] + body)
        default: return nil
        }
        guard isRead, !nodes.isEmpty else { return nil }
        for group in nodes.compactMap(\.group) where !groups.contains(group) { groups.append(group) }
        groups.removeAll { group in !nodes.contains { $0.group == group } }
    }

    // MARK: Graph

    /// Reading order: a step comes after everything that leads to it. Loops are cut at the edge that goes back.
    public var order: [String] {
        guard kind == .flow else { return nodes.map(\.id) }
        let rank = ranks
        return nodes.enumerated().sorted { (rank[$0.element.id] ?? 0, $0.offset) < (rank[$1.element.id] ?? 0, $1.offset) }.map(\.element.id)
    }

    /// Edges that close a loop.
    public var backEdges: Set<Int> {
        var state: [String: Int] = [:]
        var back = Set<Int>()
        let out = Dictionary(grouping: edges.indices, by: { edges[$0].from })
        func visit(_ id: String) {
            state[id] = 1
            for index in out[id] ?? [] {
                let next = edges[index].to
                if state[next] == 1 { back.insert(index) } else if state[next] == nil { visit(next) }
            }
            state[id] = 2
        }
        for node in nodes where state[node.id] == nil { visit(node.id) }
        return back
    }

    var ranks: [String: Int] {
        let back = backEdges
        var rank = Dictionary(uniqueKeysWithValues: nodes.map { ($0.id, 0) })
        let forward = edges.indices.filter { !back.contains($0) }
        for _ in nodes {
            var isStable = true
            for index in forward {
                let next = (rank[edges[index].from] ?? 0) + 1
                if next > rank[edges[index].to] ?? 0 { rank[edges[index].to] = next; isStable = false }
            }
            if isStable { break }
        }
        return rank
    }

    // MARK: Reading

    private mutating func add(_ node: Node, isDeclared: Bool = true) {
        if let index = positions[node.id] {
            if isDeclared { nodes[index].label = node.label; nodes[index].shape = node.shape }
            if nodes[index].group == nil { nodes[index].group = node.group }
        } else {
            positions[node.id] = nodes.count
            nodes.append(node)
        }
    }

    /// Splits on `;` outside quotes and brackets.
    private static func statements(_ line: String) -> [String] {
        var parts = [""], isQuoted = false, depth = 0
        for char in line {
            if char == "\"" { isQuoted.toggle() }
            if !isQuoted, "[({".contains(char) { depth += 1 }
            if !isQuoted, "])}".contains(char) { depth -= 1 }
            if char == ";", !isQuoted, depth <= 0 { parts.append("") } else { parts[parts.count - 1].append(char) }
        }
        return parts.map(\.trimmed).filter { !$0.isEmpty }
    }

    static func clean(_ raw: String) -> String {
        var text = raw.trimmed
        if text.count > 1, text.first == "\"", text.last == "\"" { text = String(text.dropFirst().dropLast()) }
        text = text.replacing(/(?i)<br\s*\/?>|\\n/, with: " ").replacing(/<\/?[a-zA-Z][^>]*>/, with: "")
        for (code, char) in [("#quot;", "\""), ("&quot;", "\""), ("&amp;", "&"), ("&lt;", "<"), ("&gt;", ">"), ("**", ""), ("`", "")] {
            text = text.replacingOccurrences(of: code, with: char)
        }
        return text.split(separator: " ").joined(separator: " ")
    }

    private mutating func readFlow(_ lines: [String]) -> Bool {
        var stack: [String] = []
        for line in lines {
            let word = line.split(separator: " ").first.map(String.init) ?? ""
            switch word {
            case "style", "classDef", "class", "linkStyle", "click", "direction", "accTitle:", "accDescr:": continue
            case "end": _ = stack.popLast(); continue
            case "subgraph":
                let name = String(line.dropFirst(8)).trimmed
                let bracket = name.firstIndex(of: "[").map { String(name[name.index(after: $0)...].dropLast()) }
                stack.append(Self.clean(bracket ?? name))
                groups.append(stack[stack.count - 1])
            default:
                guard readChain(line, group: stack.last) else { return false }
            }
        }
        return true
    }

    private mutating func readChain(_ line: String, group: String?) -> Bool {
        var rest = Substring(line)
        guard var left = readNodes(&rest, group: group) else { return false }
        while !rest.trimmed.isEmpty {
            rest = rest.drop(while: \.isWhitespace)
            var label = "", isDashed = false
            if let arrow = rest.prefixMatch(of: /<?(?:--+[>ox](?=\s|\|)|--+>|---+|==+>|===+|-\.+->?)/) {
                isDashed = arrow.output.contains(".")
                rest = rest[arrow.range.upperBound...]
            } else if let arrow = rest.prefixMatch(of: /<?(?:--|==|-\.)\s*([^\s>|].*?)\s*(?:--+[>ox]?|==+>?|\.+->?)/) {
                label = Self.clean(String(arrow.output.1))
                isDashed = arrow.output.0.contains("-.")
                rest = rest[arrow.range.upperBound...]
            } else { return false }
            rest = rest.drop(while: \.isWhitespace)
            if rest.first == "|" {
                let text = rest.dropFirst()
                guard let end = text.firstIndex(of: "|") else { return false }
                label = Self.clean(String(text[..<end]))
                rest = text[text.index(after: end)...]
            }
            guard let right = readNodes(&rest, group: group) else { return false }
            for from in left { for to in right { edges.append(Edge(from: from, to: to, label: label, isDashed: isDashed)) } }
            left = right
        }
        return true
    }

    /// One node, or several joined by `&`.
    private mutating func readNodes(_ rest: inout Substring, group: String?) -> [String]? {
        var ids: [String] = []
        repeat {
            if !ids.isEmpty { rest = rest.drop(while: \.isWhitespace).dropFirst() }
            rest = rest.drop(while: \.isWhitespace)
            guard let name = rest.prefixMatch(of: /[\p{L}\p{N}_]+(?:[.\-][\p{L}\p{N}_]+)*/) else { return nil }
            let id = String(name.output)
            rest = rest[name.range.upperBound...]
            let brackets: [(String, String, Shape)] = [
                ("(((", ")))", .terminal), ("((", "))", .terminal), ("([", "])", .terminal), ("[[", "]]", .step), ("[(", ")]", .data),
                ("{{", "}}", .step), ("[/", "]", .data), ("[\\", "]", .data), ("(", ")", .step), ("[", "]", .step), ("{", "}", .decision), (">", "]", .step)
            ]
            if let (open, close, shape) = brackets.first(where: { rest.hasPrefix($0.0) }) {
                let body = rest.dropFirst(open.count)
                var from = body.startIndex
                if body.first == "\"" {
                    guard let quote = body.dropFirst().firstIndex(of: "\"") else { return nil }
                    from = body.index(after: quote)
                }
                guard let end = body[from...].range(of: close) else { return nil }
                var label = String(body[..<end.lowerBound])
                if shape == .data, let last = label.last, "/\\".contains(last) { label.removeLast() }
                add(Node(id: id, label: Self.clean(label), shape: shape, group: group))
                rest = body[end.upperBound...]
            } else {
                add(Node(id: id, label: id, group: group), isDeclared: false)
            }
            if let style = rest.prefixMatch(of: /:::[\w-]+/) { rest = rest[style.range.upperBound...] }
            ids.append(id)
        } while rest.drop(while: \.isWhitespace).first == "&"
        return ids
    }

    private mutating func readStates(_ lines: [String]) -> Bool {
        var stack: [String] = []
        func name(_ raw: String, isStart: Bool) -> Node {
            raw == "[*]" ? Node(id: isStart ? "[inicio]" : "[fim]", label: isStart ? "Início" : "Fim", shape: .terminal, group: stack.last)
                : Node(id: raw, label: raw, group: stack.last)
        }
        for line in lines {
            if line.hasPrefix("direction") || line.hasPrefix("classDef") || line.hasPrefix("class ") { continue }
            if line == "}" { _ = stack.popLast(); continue }
            if let match = line.wholeMatch(of: /state\s+"(.+)"\s+as\s+(\S+)/) {
                add(Node(id: String(match.2), label: Self.clean(String(match.1)), group: stack.last))
            } else if let match = line.wholeMatch(of: /state\s+(\S+)\s*\{/) {
                stack.append(String(match.1))
            } else if let match = line.wholeMatch(of: /(\S+)\s*-->\s*([^\s:]+)\s*(?::\s*(.*))?/) {
                let from = name(String(match.1), isStart: true), to = name(String(match.2), isStart: false)
                add(from, isDeclared: false)
                add(to, isDeclared: false)
                edges.append(Edge(from: from.id, to: to.id, label: Self.clean(String(match.3 ?? ""))))
            } else if let match = line.wholeMatch(of: /(\w+)\s*:\s*(.+)/) {
                add(Node(id: String(match.1), label: Self.clean(String(match.2)), group: stack.last))
            } else { return false }
        }
        return true
    }

    private mutating func readSequence(_ lines: [String]) -> Bool {
        var names: [String: String] = [:], stack: [String] = []
        func person(_ id: Substring) -> String { names[id.trimmed] ?? id.trimmed }
        for line in lines {
            if let match = line.wholeMatch(of: /(?:participant|actor)\s+(.+?)(?:\s+as\s+(.+))?/) {
                names[match.1.trimmed] = Self.clean(String(match.2 ?? match.1))
                groups.append(person(match.1))
            } else if line.wholeMatch(of: /(?:autonumber|activate|deactivate|title:?)\b.*/) != nil {
                if line.hasPrefix("title") { title = Self.clean(String(line.dropFirst(5).drop { $0 == ":" })) }
            } else if line == "end" {
                _ = stack.popLast()
            } else if let match = line.wholeMatch(of: /(loop|alt|opt|par|critical|break|rect|box)\b\s*(.*)/) {
                let isFrame = match.1 == "rect" || match.1 == "box"
                stack.append(isFrame ? "" : (match.1 == "loop" ? "Repete: " : "") + Self.clean(String(match.2)))
            } else if let match = line.wholeMatch(of: /(?:else|and|option)\b\s*(.*)/) {
                if !stack.isEmpty { stack[stack.count - 1] = match.1.isEmpty ? "Senão" : Self.clean(String(match.1)) }
            } else if let match = line.wholeMatch(of: /(?i)note\s+(?:over|left of|right of)\s+([^:,]+)[^:]*:\s*(.+)/) {
                let context = stack.filter { !$0.isEmpty }.joined(separator: " · ")
                add(Node(id: "m\(nodes.count)", label: Self.clean(String(match.2)), shape: .data, group: person(match.1),
                         detail: context.isEmpty ? nil : context))
            } else if let match = line.wholeMatch(of: /([^\-:]+?)\s*(--?(?:>>|>|x|\)))\s*[+\-]?\s*([^:]+?)\s*:\s*(.*)/) {
                let from = person(match.1), to = person(match.3)
                for name in [from, to] where !groups.contains(name) { groups.append(name) }
                let context = stack.filter { !$0.isEmpty }.joined(separator: " · ")
                let target = from == to ? "" : "para " + to
                if let last = nodes.last {
                    edges.append(Edge(from: last.id, to: "m\(nodes.count)", isDashed: match.2.hasPrefix("--")))
                }
                add(Node(id: "m\(nodes.count)", label: Self.clean(String(match.4)), group: from,
                         detail: [context, target].filter { !$0.isEmpty }.joined(separator: " · ")))
            } else { return false }
        }
        return true
    }

    private mutating func readTimeline(_ lines: [String]) -> Bool {
        var section = "", period = ""
        for line in lines {
            if line.hasPrefix("title") { title = Self.clean(String(line.dropFirst(5))); continue }
            if line.hasPrefix("section") { section = Self.clean(String(line.dropFirst(7))); continue }
            let parts = line.split(separator: " : ", omittingEmptySubsequences: false).flatMap { $0.hasPrefix(": ") ? ["", String($0.dropFirst(2))] : [String($0)] }
            if let first = parts.first, !first.trimmed.isEmpty { period = Self.clean(first) }
            let name = [section, period].filter { !$0.isEmpty }.joined(separator: " · ")
            let events = parts.dropFirst().map(Self.clean).filter { !$0.isEmpty }
            for event in events.isEmpty ? [period] : events {
                add(Node(id: "t\(nodes.count)", label: event, group: events.isEmpty ? (section.isEmpty ? nil : section) : name))
            }
        }
        return true
    }

    private mutating func readMindmap(_ lines: [String]) -> Bool {
        var parents: [(indent: Int, id: String)] = []
        for line in lines {
            let indent = line.prefix(while: \.isWhitespace).reduce(0) { $0 + ($1 == "\t" ? 4 : 1) }
            let raw = line.trimmed
            if raw.hasPrefix("::") { continue }
            let match = raw.wholeMatch(of: /[\w\-]*\s*(?:\(\(|\{\{|\[|\(|\)\))(.+?)(?:\)\)|\}\}|\]|\)|\(\()/)
            while let last = parents.last, last.indent >= indent { parents.removeLast() }
            let id = "i\(nodes.count)"
            add(Node(id: id, label: Self.clean(match.map { String($0.1) } ?? raw), shape: nodes.isEmpty ? .terminal : .step, depth: parents.count))
            if let parent = parents.last { edges.append(Edge(from: parent.id, to: id)) }
            parents.append((indent, id))
        }
        return true
    }

    private mutating func readPie(_ lines: [String]) -> Bool {
        for raw in lines {
            let line = raw.trimmed.replacing(/^showData\s*/, with: "")
            if line.isEmpty { continue }
            if line.hasPrefix("title") { title = Self.clean(String(line.dropFirst(5))); continue }
            guard let match = line.wholeMatch(of: /"(.+)"\s*:\s*([\d.]+)/), let value = Double(match.2) else { return false }
            add(Node(id: "p\(nodes.count)", label: Self.clean(String(match.1)), value: value))
        }
        return nodes.contains { ($0.value ?? 0) > 0 }
    }
}

private extension StringProtocol {
    var trimmed: String { trimmingCharacters(in: .whitespacesAndNewlines) }
}
