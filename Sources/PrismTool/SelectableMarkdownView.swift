import AppKit
import MiniBoxCore
import SwiftUI

private struct PrismMarkdownFence {
    let language: String?
    let code: String
    let bodyRange: Range<Int>
    let closed: Bool
    let next: Int

    init?(_ lines: [String], at index: Int) {
        let line = lines[index].trimmingCharacters(in: .whitespaces)
        guard line.hasPrefix("```") || line.hasPrefix("~~~") else { return nil }
        let marker = line.prefix { $0 == line.first }
        language = line.dropFirst(marker.count).split(whereSeparator: \.isWhitespace).first.map(String.init)
        let start = index + 1
        var end = start
        while end < lines.count {
            let candidate = lines[end].trimmingCharacters(in: .whitespaces)
            if candidate.hasPrefix(marker), candidate.allSatisfy({ $0 == marker.first }) { break }
            end += 1
        }
        bodyRange = start..<end
        code = lines[bodyRange].joined(separator: "\n")
        closed = end < lines.count
        next = closed ? end + 1 : end
    }
}

enum PrismMarkdownSegment: Equatable, Sendable {
    case prose(String)
    case table(headers: [String], rows: [[String]])
    case codeBlock(language: String?, code: String)
    case visual(PrismVisualArtifact)
    case pendingMermaid
}

enum PrismRichMarkdownParser {
    static func parse(_ markdown: String, isRunning: Bool = true) -> [PrismMarkdownSegment] {
        let trimmed = markdown.trimmingCharacters(in: .whitespacesAndNewlines)
        let prefix = trimmed.prefix(15).lowercased()
        if prefix.hasPrefix("<html") || prefix.hasPrefix("<!doctype html") {
            let lower = trimmed.lowercased()
            let hasClosing = lower.contains("</html>")
            let endsWithClosing = lower.hasSuffix("</html>")
            if endsWithClosing || (!isRunning && !hasClosing) {
                return [.visual(.html(trimmed))]
            }
        }
        // Most turns are plain Markdown. Avoid splitting the whole thread on every streaming update.
        guard markdown.contains("|") || markdown.contains("```") || markdown.contains("~~~")
            || markdown.localizedCaseInsensitiveContains("<svg")
            || markdown.localizedCaseInsensitiveContains("<html")
            || markdown.localizedCaseInsensitiveContains("<!doctype html") else {
            return trimmed.isEmpty ? [] : [.prose(trimmed)]
        }
        let lines = markdown.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline).map(String.init)
        var result: [PrismMarkdownSegment] = []
        var prose: [String] = []
        func appendText(_ text: Substring) {
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty { result.append(.prose(trimmed)) }
        }
        func flushProse() {
            let text = prose.joined(separator: "\n")
            prose.removeAll(keepingCapacity: true)
            var start = text.startIndex
            // Skip inline code examples. Fenced code never enters this buffer.
            let mayContainVisual = text.localizedCaseInsensitiveContains("<svg")
                || text.localizedCaseInsensitiveContains("<html")
                || text.localizedCaseInsensitiveContains("<!doctype html")
            if mayContainVisual {
                let pattern = /(?is)`[^`\n]*`|<!doctype\s+html\b[^>]*>\s*(?:<!--.*?-->\s*)*(?:<html\b|<head\b|<body\b)[^>]*>.*?<\/html\s*>|<html\b[^>]*>.*?<\/html\s*>|<svg\b[^>]*>.*?<\/svg\s*>/
                for match in text.matches(of: pattern) where match.0.first == "<" {
                    appendText(text[start..<match.range.lowerBound])
                    let raw = String(match.0)
                    if raw.prefix(4).lowercased() == "<svg" {
                        result.append(.visual(.svg(raw)))
                    } else {
                        result.append(.visual(.html(raw)))
                    }
                    start = match.range.upperBound
                }
            }
            appendText(text[start...])
        }

        var index = 0
        while index < lines.count {
            if let fence = PrismMarkdownFence(lines, at: index) {
                flushProse()
                let normalizedLang = fence.language?.trimmingCharacters(in: .whitespacesAndNewlines)
                let lowerLang = normalizedLang?.lowercased()
                let isFenceReady = fence.closed || !isRunning
                if lowerLang == "mermaid" {
                    if isRunning && !fence.closed {
                        // The finished lines are drawn while the next one is still arriving.
                        let ready = fence.code.split(whereSeparator: \.isNewline).dropLast().joined(separator: "\n")
                        result.append(MiniBoxDiagram(mermaid: ready) == nil ? .pendingMermaid : .visual(.mermaid(ready)))
                    } else {
                        result.append(.visual(.mermaid(fence.code)))
                    }
                } else if Self.isHTMLLanguage(normalizedLang), isFenceReady {
                    result.append(.visual(.html(fence.code)))
                } else if Self.isSVGLanguage(normalizedLang), isFenceReady {
                    result.append(.visual(.svg(fence.code)))
                } else if (normalizedLang == nil || normalizedLang?.isEmpty == true),
                          isFenceReady,
                          Self.looksLikeHTMLDocument(fence.code) {
                    result.append(.visual(.html(fence.code)))
                } else {
                    result.append(.codeBlock(language: fence.language, code: fence.code))
                }
                index = fence.next
            } else if index + 1 < lines.count, lines[index].contains("|"), lines[index + 1].contains("-"),
                      let headers = cells(lines[index]), let separator = cells(lines[index + 1]),
                      separator.count == headers.count, separator.allSatisfy({ $0.wholeMatch(of: /:?-+:?/) != nil }) {
                flushProse()
                index += 2
                var rows: [[String]] = []
                while index < lines.count, let row = cells(lines[index]) {
                    rows.append(row)
                    index += 1
                }
                result.append(.table(headers: headers, rows: rows))
            } else {
                prose.append(lines[index])
                index += 1
            }
        }
        flushProse()
        return result
    }

    static func isHTMLLanguage(_ language: String?) -> Bool {
        guard let raw = language?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else {
            return false
        }
        let lower = raw.lowercased()
        let base = lower.split(whereSeparator: { $0 == ":" || $0 == ";" || $0 == "," }).first.map(String.init) ?? lower
        return base == "html" || base == "htm" || base == "xhtml"
    }

    static func isSVGLanguage(_ language: String?) -> Bool {
        guard let raw = language?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else {
            return false
        }
        let lower = raw.lowercased()
        let base = lower.split(whereSeparator: { $0 == ":" || $0 == ";" || $0 == "," }).first.map(String.init) ?? lower
        return base == "svg"
    }

    static func looksLikeHTMLDocument(_ code: String) -> Bool {
        let trimmed = code.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }
        let lower = trimmed.lowercased()
        if lower.hasPrefix("<!doctype html") || lower.hasPrefix("<html") {
            return true
        }
        return lower.contains("<style") && (
            lower.contains("<div")
            || lower.contains("<section")
            || lower.contains("<main")
            || lower.contains("<body")
        )
    }

    // Repair only matching Mermaid fences, leaving examples in other languages
    // and the surrounding answer intact for history, selection and copy.
    static func replacingMermaid(_ source: String, with replacement: String, in markdown: String) -> String? {
        var lines = markdown.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline).map(String.init)
        var index = 0
        var matches: [Range<Int>] = []
        while index < lines.count {
            guard let fence = PrismMarkdownFence(lines, at: index) else { index += 1; continue }
            if fence.language?.lowercased() == "mermaid",
               fence.code.trimmingCharacters(in: .whitespacesAndNewlines) == source {
                matches.append(fence.bodyRange)
            }
            index = fence.next
        }
        guard !matches.isEmpty else { return nil }
        for range in matches.reversed() { lines.replaceSubrange(range, with: [replacement]) }
        return lines.joined(separator: "\n")
    }

    private static func cells(_ line: String) -> [String]? {
        guard line.contains("|") else { return nil }
        let text = line.trimmingCharacters(in: .whitespaces)
        guard !text.hasPrefix("```"), !text.hasPrefix("~~~") else { return nil }
        var parts = [""]
        var inCode = false
        for char in text {
            if char == "`" { inCode.toggle() }
            if char == "|", parts[parts.count - 1].hasSuffix("\\") {
                parts[parts.count - 1].removeLast()
            } else if char == "|", !inCode {
                parts.append("")
                continue
            }
            parts[parts.count - 1].append(char)
        }
        guard parts.count > 1 else { return nil }
        if parts.first == "" { parts.removeFirst() }
        if parts.last == "" { parts.removeLast() }
        return parts.isEmpty ? nil : parts.map { $0.trimmingCharacters(in: .whitespaces) }
    }
}

struct PrismRichMarkdownView: View {
    let segments: [PrismMarkdownSegment]
    let isRunning: Bool
    var isHealing = false
    var onStudio: ((Int) -> Void)?
    var selectedIndex: Int?
    var onMermaidError: ((String, String) -> Void)?
    @Environment(\.miniboxScale) private var metrics
    @State private var cardWidth: CGFloat = 0

    var body: some View {
        VStack(alignment: .leading, spacing: metrics.space(10)) {
            ForEach(segments.indices, id: \.self) { index in
                switch segments[index] {
                case .prose(let text):
                    SelectableMarkdownView(markdown: text)
                case .pendingMermaid:
                    HStack(spacing: metrics.space(9)) {
                        ProgressView().controlSize(.small)
                        Text("Desenhando…").font(metrics.font(.callout))
                    }
                    .foregroundStyle(.white.opacity(0.78))
                    .frame(maxWidth: .infinity, minHeight: metrics.space(72))
                    .background(Color.black.opacity(0.28), in: RoundedRectangle(cornerRadius: MiniBoxTheme.Radius.card))
                case .visual(let artifact):
                    if selectedIndex == index {
                        HStack(spacing: metrics.space(10)) {
                            Image(systemName: "rectangle.split.2x1")
                            Text(artifact.kind == .mermaid ? "Diagrama" : artifact.kind.rawValue.uppercased()).fontWeight(.semibold)
                            Spacer()
                            Label("Aberto ao lado", systemImage: "arrow.up.right")
                        }
                        .font(metrics.font(.callout))
                        .foregroundStyle(prismAccent)
                        .padding(metrics.space(12))
                        .background(prismAccent.opacity(0.13), in: RoundedRectangle(cornerRadius: MiniBoxTheme.Radius.card))
                        .overlay(RoundedRectangle(cornerRadius: MiniBoxTheme.Radius.card).strokeBorder(prismAccent.opacity(0.35)))
                    } else {
                        PrismInlineVisual(artifact: artifact, isRunning: isRunning, isHealing: isHealing,
                                          onMermaidError: onMermaidError, onStudio: onStudio.map { open in { open(index) } })
                    }
                case .codeBlock(let language, let code):
                    card(language ?? "Código", symbol: "chevron.left.forwardslash.chevron.right",
                         copyTitle: "Copiar", source: code, index: index) {
                        Text(verbatim: code)
                            .font(metrics.font(.mono))
                            .fixedSize()
                            .padding(metrics.space(12))
                            .textSelection(.enabled)
                    }
                case .table(let headers, let rows):
                    let data = [headers] + rows
                    let tsv = data.map { $0.joined(separator: "\t") }.joined(separator: "\n")
                    card("Tabela", symbol: "tablecells", copyTitle: "Copiar tabela", source: tsv, index: index) {
                        Grid(alignment: .leading, horizontalSpacing: 0, verticalSpacing: 0) {
                            ForEach(data.indices, id: \.self) { row in
                                GridRow {
                                    ForEach(data[row].indices, id: \.self) { column in
                                        let value = data[row][column]
                                        Text((try? AttributedString(markdown: value,
                                            options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))) ?? AttributedString(value))
                                            .font(metrics.font(12, weight: row == 0 ? .semibold : .regular))
                                            .monospacedDigit()
                                            .fixedSize()
                                            .padding(.horizontal, metrics.space(12))
                                            .padding(.vertical, metrics.space(7))
                                            .frame(minWidth: cardWidth / CGFloat(headers.count),
                                                   maxWidth: .infinity, alignment: .leading)
                                    }
                                }
                                .background(.white.opacity(row == 0 ? 0.085 : (row.isMultiple(of: 2) ? 0.035 : 0)))
                            }
                        }
                        .textSelection(.enabled)
                    }
                }
            }
        }
    }

    private func card(_ title: String, symbol: String, copyTitle: String, source: String, index: Int,
                      @ViewBuilder content: () -> some View) -> some View {
        VStack(spacing: 0) {
            HStack {
                Label(title, systemImage: symbol)
                    .foregroundStyle(prismAccent)
                    .lineLimit(1)
                Spacer(minLength: 4)
                if let onStudio {
                    Button { onStudio(index) } label: { Label("Abrir ao lado", systemImage: "rectangle.righthalf.inset.filled") }
                        .buttonStyle(.plain).fixedSize()
                }
                Button {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(source, forType: .string)
                    ToastHUD.shared.show(title: "Copiado", symbolName: "doc.on.clipboard.fill", accent: MiniBoxTheme.signalGreen)
                } label: {
                    Label(onStudio == nil ? copyTitle : "Copiar", systemImage: "doc.on.doc")
                }
                .buttonStyle(.plain)
                .fixedSize()
            }
            .font(metrics.font(11, weight: .medium))
            .padding(.horizontal, metrics.space(12))
            .padding(.vertical, metrics.space(7))
            .background(.white.opacity(0.035))
            ScrollView(.horizontal) {
                content()
            }
            .fixedSize(horizontal: false, vertical: true)
            .onGeometryChange(for: CGFloat.self, of: { $0.size.width }) { cardWidth = $0 }
        }
        .foregroundStyle(.white.opacity(0.9))
        .background(MiniBoxGlassAwareFill(solid: MiniBoxTheme.Obsidian.canvas, glass: MiniBoxTheme.GlassShell.card))
        .clipShape(RoundedRectangle(cornerRadius: MiniBoxTheme.Radius.card, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: MiniBoxTheme.Radius.card, style: .continuous)
            .strokeBorder(MiniBoxTheme.Obsidian.lineStrong, lineWidth: 0.75))
    }
}

/// Builds a richly styled `NSAttributedString` from Markdown so macOS `NSTextView`
/// provides native cross-paragraph text selection, Cmd+C copy, double/triple-click,
/// right-click context menu, hanging-indent lists, headings, TL;DR callouts, and code blocks.
@MainActor
public enum PrismAttributedMarkdownBuilder {
    public static func build(
        from markdown: String,
        accent: NSColor = MiniBoxTheme.PlaceAccent.chat.nsColor,
        fontScale: CGFloat = 1,
        onCodeBlock: ((_ headerOffset: Int, _ language: String, _ code: String) -> Void)? = nil
    ) -> NSAttributedString {
        let scale = MiniBoxDisplayScale.clamp(fontScale)
        let output = NSMutableAttributedString()
        let lines = markdown.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline).map(String.init)
        var idx = 0

        let bodyFont = NSFont.systemFont(ofSize: 13.5 * scale, weight: .regular)
        let boldFont = NSFont.systemFont(ofSize: 13.5 * scale, weight: .semibold)
        let italicFont = NSFontManager.shared.convert(bodyFont, toHaveTrait: .italicFontMask)
        let monoFont = NSFont.monospacedSystemFont(ofSize: 12.2 * scale, weight: .regular)
        let bodyColor = NSColor.white.withAlphaComponent(0.92)
        let mutedColor = NSColor.white.withAlphaComponent(0.62)
        let codeBg = NSColor.white.withAlphaComponent(0.10)
        let codeBlockBg = NSColor.black.withAlphaComponent(0.32)

        func appendNewlineIfNeeded() {
            if output.length > 0 {
                output.append(NSAttributedString(string: "\n"))
            }
        }

        while idx < lines.count {
            let rawLine = lines[idx]
            let trimmed = rawLine.trimmingCharacters(in: .whitespaces)

            if trimmed.isEmpty {
                idx += 1
                continue
            }

            // Use the same fence boundaries for display and copy, even while an answer streams.
            if let fence = PrismMarkdownFence(lines, at: idx) {
                let lang = fence.language ?? "Código"
                let codeStr = fence.code
                idx = fence.next
                appendNewlineIfNeeded()
                if fence.closed, !codeStr.isEmpty { onCodeBlock?(output.length, lang, codeStr) }
                let codePara = NSMutableParagraphStyle()
                codePara.lineSpacing = 3
                codePara.paragraphSpacingBefore = 6
                codePara.paragraphSpacing = 10
                codePara.firstLineHeadIndent = 10
                codePara.headIndent = 10 * scale
                codePara.tailIndent = -10

                let hPara = NSMutableParagraphStyle()
                hPara.paragraphSpacingBefore = 8
                hPara.minimumLineHeight = 22 * scale
                hPara.paragraphSpacing = 2
                hPara.firstLineHeadIndent = 10
                hPara.headIndent = 10 * scale
                output.append(NSAttributedString(string: "\(lang)\n", attributes: [
                    .font: NSFont.monospacedSystemFont(ofSize: 10.5 * scale, weight: .semibold),
                    .foregroundColor: accent.withAlphaComponent(0.9),
                    .backgroundColor: codeBlockBg,
                    .paragraphStyle: hPara
                ]))

                output.append(NSAttributedString(string: codeStr, attributes: [
                    .font: monoFont,
                    .foregroundColor: NSColor.white.withAlphaComponent(0.90),
                    .backgroundColor: codeBlockBg,
                    .paragraphStyle: codePara
                ]))
                continue
            }

            // 2. Horizontal rule
            if trimmed == "---" || trimmed == "***" || trimmed == "___" {
                appendNewlineIfNeeded()
                let hrPara = NSMutableParagraphStyle()
                hrPara.paragraphSpacingBefore = 6
                hrPara.paragraphSpacing = 6
                output.append(NSAttributedString(string: "────────────────────────", attributes: [
                    .font: NSFont.systemFont(ofSize: 10 * scale),
                    .foregroundColor: NSColor.white.withAlphaComponent(0.18),
                    .paragraphStyle: hrPara
                ]))
                idx += 1
                continue
            }

            // 3. TL;DR highlight line
            let strippedForTLDR = trimmed.replacingOccurrences(of: "^[-*•]\\s*", with: "", options: .regularExpression)
            if let range = strippedForTLDR.range(of: "^\\*{0,2}TL;?DR:?\\*{0,2}:?\\s*", options: [.regularExpression, .caseInsensitive]) {
                let body = String(strippedForTLDR[range.upperBound...]).trimmingCharacters(in: .whitespaces)
                if !body.isEmpty {
                    appendNewlineIfNeeded()
                    let para = NSMutableParagraphStyle()
                    para.lineSpacing = 4
                    para.paragraphSpacing = 10
                    para.firstLineHeadIndent = 2
                    para.headIndent = 2 * scale

                    let lineAttr = NSMutableAttributedString(string: "TL;DR  ", attributes: [
                        .font: NSFont.monospacedSystemFont(ofSize: 11 * scale, weight: .bold),
                        .foregroundColor: accent,
                        .paragraphStyle: para
                    ])
                    lineAttr.append(parseInline(body, baseFont: boldFont, boldFont: boldFont, italicFont: italicFont, monoFont: monoFont, color: .white, codeBg: codeBg, paragraphStyle: para))
                    output.append(lineAttr)
                    idx += 1
                    continue
                }
            }

            // 4. Headings (#, ##, ###)
            if trimmed.hasPrefix("### ") || trimmed.hasPrefix("## ") || trimmed.hasPrefix("# ") {
                let level: Int
                let text: String
                if trimmed.hasPrefix("### ") { level = 3; text = String(trimmed.dropFirst(4)) }
                else if trimmed.hasPrefix("## ") { level = 2; text = String(trimmed.dropFirst(3)) }
                else { level = 1; text = String(trimmed.dropFirst(2)) }

                appendNewlineIfNeeded()
                let size: CGFloat = level == 1 ? 16.5 : (level == 2 ? 15 : 14)
                let hFont = NSFont.systemFont(ofSize: size * scale, weight: .bold)
                let para = NSMutableParagraphStyle()
                para.paragraphSpacingBefore = output.length == 0 ? 0 : 10
                para.paragraphSpacing = 4
                output.append(parseInline(text, baseFont: hFont, boldFont: hFont, italicFont: italicFont, monoFont: monoFont, color: .white, codeBg: codeBg, paragraphStyle: para))
                idx += 1
                continue
            }

            // 5. Blockquote
            if trimmed.hasPrefix("> ") {
                appendNewlineIfNeeded()
                let para = NSMutableParagraphStyle()
                para.lineSpacing = 3.5
                para.firstLineHeadIndent = 12
                para.headIndent = 12 * scale
                para.paragraphSpacing = 6
                let text = String(trimmed.dropFirst(2))
                output.append(parseInline(text, baseFont: italicFont, boldFont: boldFont, italicFont: italicFont, monoFont: monoFont, color: mutedColor, codeBg: codeBg, paragraphStyle: para))
                idx += 1
                continue
            }

            // 6. Bulleted list item with proper hanging indent
            if trimmed.hasPrefix("- ") || trimmed.hasPrefix("* ") || trimmed.hasPrefix("• ") {
                appendNewlineIfNeeded()
                let para = NSMutableParagraphStyle()
                para.lineSpacing = 3.5
                para.firstLineHeadIndent = 4
                para.headIndent = 18 * scale
                para.paragraphSpacing = 5

                let bullet = NSMutableAttributedString(string: "•  ", attributes: [
                    .font: NSFont.systemFont(ofSize: 13.5 * scale, weight: .bold),
                    .foregroundColor: accent,
                    .paragraphStyle: para
                ])
                let content = String(trimmed.dropFirst(2))
                bullet.append(parseInline(content, baseFont: bodyFont, boldFont: boldFont, italicFont: italicFont, monoFont: monoFont, color: bodyColor, codeBg: codeBg, paragraphStyle: para))
                output.append(bullet)
                idx += 1
                continue
            }

            // 7. Numbered list item with hanging indent
            if let dot = trimmed.firstIndex(of: "."),
               dot > trimmed.startIndex,
               trimmed[..<dot].allSatisfy(\.isNumber),
               trimmed.index(after: dot) < trimmed.endIndex,
               trimmed[trimmed.index(after: dot)] == " " {
                appendNewlineIfNeeded()
                let num = String(trimmed[..<dot])
                let content = String(trimmed[trimmed.index(dot, offsetBy: 2)...])

                let para = NSMutableParagraphStyle()
                para.lineSpacing = 3.5
                para.firstLineHeadIndent = 2
                para.headIndent = 22 * scale
                para.paragraphSpacing = 5

                let prefix = NSMutableAttributedString(string: "\(num). ", attributes: [
                    .font: NSFont.monospacedDigitSystemFont(ofSize: 12.5 * scale, weight: .semibold),
                    .foregroundColor: accent,
                    .paragraphStyle: para
                ])
                prefix.append(parseInline(content, baseFont: bodyFont, boldFont: boldFont, italicFont: italicFont, monoFont: monoFont, color: bodyColor, codeBg: codeBg, paragraphStyle: para))
                output.append(prefix)
                idx += 1
                continue
            }

            // 8. Standard paragraph (merge adjacent plain lines)
            var paraLines = [trimmed]
            idx += 1
            while idx < lines.count {
                let next = lines[idx].trimmingCharacters(in: .whitespaces)
                if next.isEmpty || next.hasPrefix("#") || next.hasPrefix("- ") || next.hasPrefix("* ")
                    || next.hasPrefix("• ") || next.hasPrefix("```") || next.hasPrefix("~~~") || next.hasPrefix("> ")
                    || next == "---" || next == "***" {
                    break
                }
                paraLines.append(next)
                idx += 1
            }

            appendNewlineIfNeeded()
            let para = NSMutableParagraphStyle()
            para.lineSpacing = 4
            para.paragraphSpacing = 8
            output.append(parseInline(paraLines.joined(separator: " "), baseFont: bodyFont, boldFont: boldFont, italicFont: italicFont, monoFont: monoFont, color: bodyColor, codeBg: codeBg, paragraphStyle: para))
        }

        return output
    }

    /// The `[title](url)` at the start of `text`. Only web addresses become links.
    private static func link(in text: Substring) -> (title: String, url: URL, end: String.Index)? {
        guard text.first == "[", let middle = text.range(of: "]("), middle.lowerBound > text.index(after: text.startIndex) else { return nil }
        let title = text[text.index(after: text.startIndex)..<middle.lowerBound]
        guard !title.contains("\n") else { return nil }
        var depth = 1
        var index = middle.upperBound
        while index < text.endIndex, !text[index].isWhitespace {
            if text[index] == "(" { depth += 1 }
            if text[index] == ")" { depth -= 1 }
            if depth == 0 { break }
            index = text.index(after: index)
        }
        guard depth == 0, let url = URL(string: String(text[middle.upperBound..<index])), url.host() != nil,
              ["http", "https"].contains(url.scheme?.lowercased() ?? "") else { return nil }
        return (String(title), url, text.index(after: index))
    }

    /// Lightweight inline Markdown parser supporting **bold**, *italic*, `inline code`, and [links](url).
    private static func parseInline(
        _ text: String,
        baseFont: NSFont,
        boldFont: NSFont,
        italicFont: NSFont,
        monoFont: NSFont,
        color: NSColor,
        codeBg: NSColor,
        paragraphStyle: NSParagraphStyle
    ) -> NSAttributedString {
        let baseAttrs: [NSAttributedString.Key: Any] = [
            .font: baseFont,
            .foregroundColor: color,
            .paragraphStyle: paragraphStyle
        ]
        let result = NSMutableAttributedString()
        var cursor = text.startIndex

        while cursor < text.endIndex {
            // Inline code `...`
            if text[cursor] == "`",
               let nextIdx = text.index(cursor, offsetBy: 1, limitedBy: text.endIndex),
               let close = text[nextIdx...].firstIndex(of: "`") {
                let inner = String(text[nextIdx..<close])
                var attrs = baseAttrs
                attrs[.font] = monoFont
                attrs[.backgroundColor] = codeBg
                result.append(NSAttributedString(string: " \(inner) ", attributes: attrs))
                cursor = text.index(after: close)
                continue
            }

            if let link = link(in: text[cursor...]) {
                var attrs = baseAttrs
                attrs[.link] = link.url
                attrs[.underlineStyle] = NSUnderlineStyle.single.rawValue
                attrs[.toolTip] = link.url.absoluteString
                result.append(NSAttributedString(string: link.title, attributes: attrs))
                cursor = link.end
                continue
            }

            // Bold **...**
            if text[cursor...].hasPrefix("**"),
               let startInner = text.index(cursor, offsetBy: 2, limitedBy: text.endIndex),
               let closeRange = text.range(of: "**", range: startInner..<text.endIndex) {
                let inner = String(text[startInner..<closeRange.lowerBound])
                result.append(parseInline(inner, baseFont: boldFont, boldFont: boldFont, italicFont: italicFont, monoFont: monoFont,
                                          color: .white, codeBg: codeBg, paragraphStyle: paragraphStyle))
                cursor = closeRange.upperBound
                continue
            }

            // Italic *...* (single asterisk, not followed by space)
            if text[cursor] == "*",
               let startInner = text.index(cursor, offsetBy: 1, limitedBy: text.endIndex),
               startInner < text.endIndex,
               text[startInner] != " ",
               let close = text[startInner...].firstIndex(of: "*") {
                let inner = String(text[startInner..<close])
                var attrs = baseAttrs
                attrs[.font] = italicFont
                result.append(NSAttributedString(string: inner, attributes: attrs))
                cursor = text.index(after: close)
                continue
            }

            // Plain character run up to next special delimiter
            var nextSpecial = text.index(after: cursor)
            while nextSpecial < text.endIndex && !"`*[".contains(text[nextSpecial]) {
                nextSpecial = text.index(after: nextSpecial)
            }
            result.append(NSAttributedString(string: String(text[cursor..<nextSpecial]), attributes: baseAttrs))
            cursor = nextSpecial
        }

        return result
    }
}

/// Auto-sizing native macOS `NSTextView` for buttery-smooth, full cross-paragraph text selection & Cmd+C copy.
struct SelectableMarkdownView: NSViewRepresentable {
    @Environment(\.miniboxScale) private var metrics
    let markdown: String
    var accent: NSColor = MiniBoxTheme.PlaceAccent.chat.nsColor

    func makeNSView(context: Context) -> AutoSizingTextView {
        let tv = AutoSizingTextView()
        tv.isEditable = false
        tv.isSelectable = true
        tv.drawsBackground = false
        tv.isRichText = true
        tv.importsGraphics = false
        tv.isVerticallyResizable = true
        tv.isHorizontallyResizable = false
        tv.textContainerInset = NSSize(width: 0, height: 2)
        tv.textContainer?.lineFragmentPadding = 0
        tv.textContainer?.widthTracksTextView = true
        tv.selectedTextAttributes = [
            .backgroundColor: accent.withAlphaComponent(0.38),
            .foregroundColor: NSColor.white
        ]
        tv.linkTextAttributes = [.cursor: NSCursor.pointingHand]
        tv.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        tv.setContentHuggingPriority(.required, for: .vertical)
        return tv
    }

    func updateNSView(_ tv: AutoSizingTextView, context: Context) {
        guard context.coordinator.lastMarkdown != markdown || context.coordinator.scale != metrics.text else { return }
        context.coordinator.lastMarkdown = markdown
        context.coordinator.scale = metrics.text

        // Preserve any active selection if user is highlighting while streaming finishes
        let savedRanges = tv.selectedRanges
        var blocks: [AutoSizingTextView.CodeBlock] = []
        let attributed = PrismAttributedMarkdownBuilder.build(from: markdown, accent: accent, fontScale: metrics.text) {
            blocks.append(.init(offset: $0, language: $1, code: $2))
        }
        tv.textStorage?.setAttributedString(attributed)
        tv.setCodeBlocks(blocks)

        let maxLen = attributed.length
        let validRanges = savedRanges.compactMap { val -> NSValue? in
            let r = val.rangeValue
            guard r.location <= maxLen else { return nil }
            let clampedLen = min(r.length, maxLen - r.location)
            return clampedLen > 0 ? NSValue(range: NSRange(location: r.location, length: clampedLen)) : nil
        }
        if !validRanges.isEmpty {
            tv.selectedRanges = validRanges
        }

        tv.invalidateIntrinsicContentSize()
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    final class Coordinator {
        var scale: CGFloat = 1
        var lastMarkdown: String = ""
    }
}

final class AutoSizingTextView: NSTextView {
    override var mouseDownCanMoveWindow: Bool { false }

    struct CodeBlock: Equatable {
        let offset: Int
        let language: String
        let code: String
    }

    private(set) var blocks: [CodeBlock] = []
    private var buttons: [NSButton] = []

    func setCodeBlocks(_ newBlocks: [CodeBlock]) {
        guard newBlocks != blocks else { return }
        blocks = newBlocks
        while buttons.count > blocks.count { buttons.removeLast().removeFromSuperview() }
        for (index, block) in blocks.enumerated() {
            if index == buttons.count {
                let button = NSButton(title: "", target: self, action: #selector(copyCode(_:)))
                button.controlSize = .small
                button.bezelStyle = .accessoryBarAction
                button.tag = index
                addSubview(button)
                buttons.append(button)
            }
            buttons[index].title = "Copiar \(block.language)"
            buttons[index].sizeToFit()
        }
        needsLayout = true
    }

    @objc private func copyCode(_ sender: NSButton) {
        guard blocks.indices.contains(sender.tag) else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(blocks[sender.tag].code, forType: .string)
        ToastHUD.shared.show(title: "Código copiado", symbolName: "doc.on.clipboard.fill", accent: MiniBoxTheme.signalGreen)
    }

    override func layout() {
        super.layout()
        invalidateIntrinsicContentSize()
        guard !buttons.isEmpty, let layoutManager, let textContainer else { return }
        layoutManager.ensureLayout(for: textContainer)
        for (block, button) in zip(blocks, buttons) where block.offset < (textStorage?.length ?? 0) {
            let glyph = layoutManager.glyphIndexForCharacter(at: block.offset)
            let line = layoutManager.lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil)
            button.setFrameOrigin(NSPoint(x: max(0, bounds.width - button.frame.width - 8),
                                          y: textContainerOrigin.y + line.midY - button.frame.height / 2))
        }
    }

    override var intrinsicContentSize: NSSize {
        guard let layoutManager, let textContainer else {
            return super.intrinsicContentSize
        }
        let width = bounds.width > 10 ? bounds.width : 540
        textContainer.containerSize = NSSize(width: width, height: .greatestFiniteMagnitude)
        layoutManager.ensureLayout(for: textContainer)
        let used = layoutManager.usedRect(for: textContainer)
        return NSSize(
            width: NSView.noIntrinsicMetric,
            height: ceil(used.height + textContainerInset.height * 2 + 4)
        )
    }
}
