import AppKit
import MiniBoxCore
import SwiftUI

/// Builds a richly styled `NSAttributedString` from Markdown so macOS `NSTextView`
/// provides native cross-paragraph text selection, Cmd+C copy, double/triple-click,
/// right-click context menu, hanging-indent lists, headings, TL;DR callouts, and code blocks.
@MainActor
public enum PrismAttributedMarkdownBuilder {
    public static func build(
        from markdown: String,
        accent: NSColor = NSColor(srgbRed: 0.36, green: 0.44, blue: 0.96, alpha: 1),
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
            if trimmed.hasPrefix("```") || trimmed.hasPrefix("~~~") {
                let fence = trimmed.prefix { $0 == trimmed.first }
                let language = trimmed.dropFirst(fence.count).split(whereSeparator: \.isWhitespace).first
                let lang = language.map(String.init) ?? "Código"
                idx += 1
                let start = idx
                while idx < lines.count {
                    let line = lines[idx].trimmingCharacters(in: .whitespaces)
                    if line.hasPrefix(fence), line.dropFirst(fence.count).allSatisfy({ $0 == fence.first }) { break }
                    idx += 1
                }
                let codeStr = lines[start..<idx].joined(separator: "\n")
                appendNewlineIfNeeded()
                if idx < lines.count {
                    if !codeStr.isEmpty { onCodeBlock?(output.length, lang, codeStr) }
                    idx += 1
                }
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

    /// Lightweight inline Markdown parser supporting **bold**, *italic*, and `inline code`.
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

            // Bold **...**
            if text[cursor...].hasPrefix("**"),
               let startInner = text.index(cursor, offsetBy: 2, limitedBy: text.endIndex),
               let closeRange = text.range(of: "**", range: startInner..<text.endIndex) {
                let inner = String(text[startInner..<closeRange.lowerBound])
                var attrs = baseAttrs
                attrs[.font] = boldFont
                attrs[.foregroundColor] = NSColor.white
                result.append(NSAttributedString(string: inner, attributes: attrs))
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
            while nextSpecial < text.endIndex && text[nextSpecial] != "`" && text[nextSpecial] != "*" {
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
    var accent: NSColor = NSColor(srgbRed: 0.36, green: 0.44, blue: 0.96, alpha: 1)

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
