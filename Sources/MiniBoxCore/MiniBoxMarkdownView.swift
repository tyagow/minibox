import AppKit
import SwiftUI

/// Pure SwiftUI Obsidian Markdown renderer for Radar cards and shared surfaces (Rule R02: zero `*Tool` imports).
public struct MiniBoxMarkdownView: View {
    @Environment(\.miniboxScale) private var metrics
    public let markdown: String
    public var accent: Color

    public init(markdown: String, accent: Color = MiniBoxTheme.signalGreen) {
        self.markdown = markdown
        self.accent = accent
    }

    public var body: some View {
        let blocks = MiniBoxMarkdownParser.parse(markdown)
        VStack(alignment: .leading, spacing: metrics.space(10)) {
            ForEach(Array(blocks.enumerated()), id: \.offset) { _, block in
                blockView(block)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder
    private func blockView(_ block: MiniBoxMarkdownBlock) -> some View {
        switch block {
        case .heading(let level, let text):
            inlineText(text)
                .font(metrics.font(level <= 1 ? 16 : level == 2 ? 14.5 : 13.5, weight: .bold))
                .foregroundStyle(MiniBoxTheme.Obsidian.ink)
                .padding(.top, level <= 2 ? metrics.space(4) : metrics.space(2))
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)

        case .paragraph(let text):
            inlineText(text)
                .font(metrics.font(.body))
                .foregroundStyle(MiniBoxTheme.Obsidian.ink.opacity(0.92))
                .lineSpacing(metrics.space(2))
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)

        case .quote(let text):
            inlineText(text)
                .font(metrics.font(.body))
                .italic()
                .foregroundStyle(MiniBoxTheme.Obsidian.muted)
                .padding(.leading, metrics.space(11))
                .overlay(alignment: .leading) {
                    Capsule().fill(accent.opacity(0.75)).frame(width: 3)
                }
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)

        case .list(let ordered, let items):
            VStack(alignment: .leading, spacing: metrics.space(5)) {
                ForEach(Array(items.enumerated()), id: \.offset) { index, entry in
                    HStack(alignment: .firstTextBaseline, spacing: metrics.space(7)) {
                        Text(ordered ? "\(index + 1)." : "•")
                            .font(metrics.font(.callout).weight(.semibold))
                            .foregroundStyle(accent)
                            .monospacedDigit()
                        inlineText(entry)
                            .font(metrics.font(.body))
                            .foregroundStyle(MiniBoxTheme.Obsidian.ink.opacity(0.92))
                            .fixedSize(horizontal: false, vertical: true)
                            .textSelection(.enabled)
                    }
                }
            }

        case .checklist(let items):
            VStack(alignment: .leading, spacing: metrics.space(5)) {
                ForEach(Array(items.enumerated()), id: \.offset) { _, entry in
                    HStack(alignment: .firstTextBaseline, spacing: metrics.space(7)) {
                        Image(systemName: entry.checked ? "checkmark.circle.fill" : "circle")
                            .font(.system(size: metrics.icon(12), weight: .semibold))
                            .foregroundStyle(entry.checked ? MiniBoxTheme.signalGreen : MiniBoxTheme.Obsidian.faint)
                        inlineText(entry.text)
                            .font(metrics.font(.body))
                            .foregroundStyle(entry.checked ? MiniBoxTheme.Obsidian.muted : MiniBoxTheme.Obsidian.ink)
                            .strikethrough(entry.checked, color: MiniBoxTheme.Obsidian.faint)
                            .fixedSize(horizontal: false, vertical: true)
                            .textSelection(.enabled)
                    }
                }
            }

        case .table(let headers, let rows):
            tableView(headers: headers, rows: rows)

        case .code(let language, let code):
            MiniBoxMarkdownCodeBlock(language: language, code: code)
        }
    }

    private func tableView(headers: [String], rows: [[String]]) -> some View {
        let shape = RoundedRectangle(cornerRadius: metrics.corner(9), style: .continuous)
        return VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top, spacing: metrics.space(12)) {
                ForEach(Array(headers.enumerated()), id: \.offset) { _, header in
                    inlineText(header)
                        .font(metrics.font(12, weight: .semibold))
                        .foregroundStyle(MiniBoxTheme.Obsidian.muted)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(.horizontal, metrics.space(12))
            .padding(.vertical, metrics.space(8))
            .background(MiniBoxTheme.Obsidian.inset)

            ForEach(Array(rows.enumerated()), id: \.offset) { rowIndex, row in
                Rectangle().fill(MiniBoxTheme.Obsidian.line).frame(height: 1)
                HStack(alignment: .top, spacing: metrics.space(12)) {
                    ForEach(0..<headers.count, id: \.self) { col in
                        let cell = col < row.count ? row[col] : ""
                        inlineText(cell)
                            .font(metrics.font(12.5))
                            .foregroundStyle(MiniBoxTheme.Obsidian.ink.opacity(0.92))
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .fixedSize(horizontal: false, vertical: true)
                            .textSelection(.enabled)
                    }
                }
                .padding(.horizontal, metrics.space(12))
                .padding(.vertical, metrics.space(8))
                .background(rowIndex.isMultiple(of: 2) ? MiniBoxTheme.Obsidian.card : MiniBoxTheme.Obsidian.canvas.opacity(0.55))
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(MiniBoxTheme.Obsidian.card, in: shape)
        .clipShape(shape)
        .overlay(shape.strokeBorder(MiniBoxTheme.Obsidian.line))
    }

    private func inlineText(_ raw: String) -> Text {
        if let attributed = try? AttributedString(
            markdown: raw,
            options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        ) {
            return Text(attributed)
        }
        return Text(verbatim: raw)
    }
}

private struct MiniBoxMarkdownCodeBlock: View {
    @Environment(\.miniboxScale) private var metrics
    let language: String
    let code: String
    @State private var copied = false

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: metrics.corner(9), style: .continuous)
        VStack(alignment: .leading, spacing: metrics.space(6)) {
            HStack {
                if !language.isEmpty {
                    Text(language.uppercased())
                        .font(metrics.font(10.5, weight: .semibold))
                        .foregroundStyle(MiniBoxTheme.Obsidian.faint)
                }
                Spacer(minLength: 0)
                Button(copied ? "Copiado" : "Copiar") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(code, forType: .string)
                    copied = true
                }
                .buttonStyle(.plain)
                .font(metrics.font(11, weight: .medium))
                .foregroundStyle(MiniBoxTheme.signalGreen)
            }
            ScrollView(.horizontal, showsIndicators: false) {
                Text(verbatim: code)
                    .font(metrics.font(.mono))
                    .foregroundStyle(MiniBoxTheme.Obsidian.ink.opacity(0.9))
                    .textSelection(.enabled)
            }
        }
        .padding(metrics.space(10))
        .background(MiniBoxTheme.Obsidian.inset, in: shape)
        .overlay(shape.strokeBorder(MiniBoxTheme.Obsidian.line))
    }
}

public enum MiniBoxMarkdownBlock: Equatable, Sendable {
    public struct CheckItem: Equatable, Sendable {
        public let checked: Bool
        public let text: String
        public init(checked: Bool, text: String) {
            self.checked = checked
            self.text = text
        }
    }

    case heading(level: Int, text: String)
    case paragraph(String)
    case quote(String)
    case list(ordered: Bool, items: [String])
    case checklist([CheckItem])
    case table(headers: [String], rows: [[String]])
    case code(language: String, code: String)
}

public enum MiniBoxMarkdownParser {
    public static func parse(_ markdown: String) -> [MiniBoxMarkdownBlock] {
        let lines = markdown.replacingOccurrences(of: "\r\n", with: "\n")
            .split(separator: "\n", omittingEmptySubsequences: false)
            .map(String.init)
        var blocks: [MiniBoxMarkdownBlock] = []
        var index = 0

        while index < lines.count {
            let line = lines[index]
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty {
                index += 1
                continue
            }

            // Fenced code block
            if trimmed.hasPrefix("```") {
                let lang = String(trimmed.dropFirst(3)).trimmingCharacters(in: .whitespaces)
                index += 1
                var codeLines: [String] = []
                while index < lines.count, !lines[index].trimmingCharacters(in: .whitespaces).hasPrefix("```") {
                    codeLines.append(lines[index])
                    index += 1
                }
                if index < lines.count { index += 1 }
                blocks.append(.code(language: lang, code: codeLines.joined(separator: "\n")))
                continue
            }

            // Heading
            if let heading = parseHeading(trimmed) {
                blocks.append(heading)
                index += 1
                continue
            }

            // GFM Table
            if index + 1 < lines.count,
               trimmed.contains("|"),
               isTableSeparator(lines[index + 1]) {
                let headers = splitTableRow(trimmed)
                index += 2
                var rows: [[String]] = []
                while index < lines.count {
                    let rowLine = lines[index].trimmingCharacters(in: .whitespaces)
                    guard !rowLine.isEmpty, rowLine.contains("|") else { break }
                    rows.append(splitTableRow(rowLine))
                    index += 1
                }
                if !headers.isEmpty {
                    blocks.append(.table(headers: headers, rows: rows))
                    continue
                }
            }

            // Blockquote
            if trimmed.hasPrefix(">") {
                var quoteLines: [String] = []
                while index < lines.count {
                    let t = lines[index].trimmingCharacters(in: .whitespaces)
                    guard t.hasPrefix(">") else { break }
                    quoteLines.append(String(t.dropFirst()).trimmingCharacters(in: .whitespaces))
                    index += 1
                }
                blocks.append(.quote(quoteLines.joined(separator: "\n")))
                continue
            }

            // Checklist
            if parseCheckItem(trimmed) != nil {
                var items: [MiniBoxMarkdownBlock.CheckItem] = []
                while index < lines.count, let item = parseCheckItem(lines[index].trimmingCharacters(in: .whitespaces)) {
                    items.append(item)
                    index += 1
                }
                blocks.append(.checklist(items))
                continue
            }

            // Unordered list
            if parseBulletItem(trimmed) != nil {
                var items: [String] = []
                while index < lines.count, let item = parseBulletItem(lines[index].trimmingCharacters(in: .whitespaces)) {
                    items.append(item)
                    index += 1
                }
                blocks.append(.list(ordered: false, items: items))
                continue
            }

            // Ordered list
            if parseOrderedItem(trimmed) != nil {
                var items: [String] = []
                while index < lines.count, let item = parseOrderedItem(lines[index].trimmingCharacters(in: .whitespaces)) {
                    items.append(item)
                    index += 1
                }
                blocks.append(.list(ordered: true, items: items))
                continue
            }

            // Horizontal rule
            if trimmed == "---" || trimmed == "***" || trimmed == "___" {
                index += 1
                continue
            }

            // Paragraph
            var paraLines: [String] = []
            while index < lines.count {
                let t = lines[index].trimmingCharacters(in: .whitespaces)
                if t.isEmpty || t.hasPrefix("```") || t.hasPrefix(">") || parseHeading(t) != nil
                    || parseCheckItem(t) != nil || parseBulletItem(t) != nil || parseOrderedItem(t) != nil
                    || (index + 1 < lines.count && t.contains("|") && isTableSeparator(lines[index + 1])) {
                    break
                }
                paraLines.append(t)
                index += 1
            }
            if !paraLines.isEmpty {
                blocks.append(.paragraph(paraLines.joined(separator: "\n")))
            } else {
                index += 1
            }
        }
        return blocks
    }

    private static func parseHeading(_ line: String) -> MiniBoxMarkdownBlock? {
        let hashes = line.prefix { $0 == "#" }
        guard !hashes.isEmpty, hashes.count <= 4 else { return nil }
        let rest = line.dropFirst(hashes.count)
        guard rest.first == " " else { return nil }
        let text = rest.trimmingCharacters(in: .whitespaces)
        return text.isEmpty ? nil : .heading(level: hashes.count, text: text)
    }

    private static func parseCheckItem(_ line: String) -> MiniBoxMarkdownBlock.CheckItem? {
        for (prefix, checked) in [("- [x] ", true), ("- [X] ", true), ("* [x] ", true), ("- [ ] ", false), ("* [ ] ", false)] {
            if line.hasPrefix(prefix) {
                return .init(checked: checked, text: String(line.dropFirst(prefix.count)).trimmingCharacters(in: .whitespaces))
            }
        }
        return nil
    }

    private static func parseBulletItem(_ line: String) -> String? {
        guard parseCheckItem(line) == nil else { return nil }
        for prefix in ["- ", "* ", "• "] where line.hasPrefix(prefix) {
            return String(line.dropFirst(prefix.count)).trimmingCharacters(in: .whitespaces)
        }
        return nil
    }

    private static func parseOrderedItem(_ line: String) -> String? {
        let digits = line.prefix { $0.isNumber }
        guard !digits.isEmpty else { return nil }
        let rest = line.dropFirst(digits.count)
        guard rest.hasPrefix(". ") else { return nil }
        return String(rest.dropFirst(2)).trimmingCharacters(in: .whitespaces)
    }

    private static func isTableSeparator(_ line: String) -> Bool {
        let t = line.trimmingCharacters(in: .whitespaces)
        guard t.contains("|"), t.contains("-") else { return false }
        let allowed = CharacterSet(charactersIn: "|-: ")
        return t.unicodeScalars.allSatisfy { allowed.contains($0) }
    }

    private static func splitTableRow(_ line: String) -> [String] {
        var s = line.trimmingCharacters(in: .whitespaces)
        if s.hasPrefix("|") { s.removeFirst() }
        if s.hasSuffix("|") { s.removeLast() }
        return s.split(separator: "|", omittingEmptySubsequences: false)
            .map { $0.trimmingCharacters(in: .whitespaces) }
    }
}
