import AppKit
import SwiftUI
import Testing
@testable import MiniBoxCore

struct MiniBoxTooltipTests {
    @Test func placementKeepsTheControlClearOnEitherDisplay() {
        let size = CGSize(width: 235, height: 44)
        let main = CGRect(x: 0, y: 64, width: 1440, height: 808)
        let left = CGRect(x: -1920, y: -250, width: 1920, height: 1056)
        func frame(_ anchor: CGRect, in screen: CGRect) -> CGRect {
            let origin = MiniBoxTooltipPlacement.origin(anchor: anchor, size: size, visible: screen)
            let result = CGRect(origin: origin, size: size)
            #expect(screen.contains(result))
            #expect(!anchor.intersects(result))
            return result
        }

        let bottom = CGRect(x: 0, y: main.minY, width: 28, height: 28)
        #expect(frame(bottom, in: main).minY > bottom.maxY)
        let top = CGRect(x: left.maxX - 32, y: left.maxY - 32, width: 32, height: 32)
        #expect(frame(top, in: left).maxY < top.minY)
        let corner = CGRect(origin: left.origin, size: top.size)
        #expect(frame(corner, in: left).minY > corner.maxY)
    }

    @Test func railTipsSitBesideTheIconAndFlipAtTheScreenEdge() {
        let size = CGSize(width: 160, height: 30)
        // His portrait BenQ, right of the MacBook, with negative y.
        let benq = CGRect(x: 2036, y: -67, width: 1080, height: 1920)
        let icon = CGRect(x: 2050, y: 900, width: 28, height: 28)
        let beside = CGRect(origin: MiniBoxTooltipPlacement.origin(anchor: icon, size: size, visible: benq, side: .trailing), size: size)
        #expect(beside.minX >= icon.maxX && beside.midY == icon.midY.rounded())
        // Two neighbouring icons get two different tips, each centred on its own icon.
        let next = icon.offsetBy(dx: 0, dy: -36)
        let second = CGRect(origin: MiniBoxTooltipPlacement.origin(anchor: next, size: size, visible: benq, side: .trailing), size: size)
        #expect(second.midY == next.midY.rounded() && second.midY != beside.midY)
        // At the right edge of the screen the tip flips to the left of the icon.
        let edgeIcon = CGRect(x: benq.maxX - 30, y: 500, width: 28, height: 28)
        let flipped = CGRect(origin: MiniBoxTooltipPlacement.origin(anchor: edgeIcon, size: size, visible: benq, side: .trailing), size: size)
        #expect(flipped.maxX <= edgeIcon.minX && benq.contains(flipped))
    }

    /// Logged in the installed app: a 32×32 rail icon reported the whole rail (35×796) or the whole page
    /// (1024×767) as its visible rect, so its tip landed in the middle of the window, far from the icon.
    @Test func tipsAnchorOnTheHoveredControlNeverOnItsContainer() {
        let icon = CGRect(x: 2054, y: 1580, width: 32, height: 32)
        let mouse = CGPoint(x: 2069, y: 1597)
        let rail = CGRect(x: 2052, y: 907, width: 35, height: 796)
        let page = CGRect(x: 2092, y: 996, width: 1024, height: 767)
        #expect(MiniBoxTooltipPlacement.anchor(candidates: [rail, icon], control: icon.size, mouse: mouse) == icon)
        #expect(MiniBoxTooltipPlacement.anchor(candidates: [page], control: icon.size, mouse: mouse).contains(mouse))
        #expect(MiniBoxTooltipPlacement.anchor(candidates: [page], control: icon.size, mouse: mouse).width <= 20)
        // A rect that does not hold the pointer is stale: fall back to the pointer.
        let elsewhere = icon.offsetBy(dx: 0, dy: -300)
        #expect(MiniBoxTooltipPlacement.anchor(candidates: [elsewhere], control: icon.size, mouse: mouse).contains(mouse))
        // Wide rows keep their own frame.
        let row = CGRect(x: 2400, y: 1000, width: 672, height: 30)
        #expect(MiniBoxTooltipPlacement.anchor(candidates: [row], control: row.size, mouse: CGPoint(x: 2600, y: 1012)) == row)
        // The tip then sits right beside the icon, on the requested side.
        let screen = CGRect(x: 2036, y: -67, width: 1080, height: 1920)
        let anchor = MiniBoxTooltipPlacement.anchor(candidates: [rail, icon], control: icon.size, mouse: mouse)
        let origin = MiniBoxTooltipPlacement.origin(anchor: anchor, size: CGSize(width: 195, height: 26), visible: screen, side: .trailing)
        #expect(origin.x == icon.maxX + 8 && abs((origin.y + 13) - icon.midY) < 1)
    }

    @Test func railReadingAndBottomBarTipsClearTheirNeighborsAtScreenEdges() {
        let screen = CGRect(x: -1440, y: 64, width: 1440, height: 810)
        let size = CGSize(width: 184, height: 36)
        func tip(_ icon: CGRect, side: Edge, neighbor: CGRect) -> CGRect {
            let origin = MiniBoxTooltipPlacement.origin(anchor: icon, size: size, visible: screen, side: side)
            let frame = CGRect(origin: origin, size: size)
            #expect(screen.contains(frame))
            #expect(!frame.intersects(icon))
            #expect(!frame.intersects(neighbor))
            return frame
        }

        let rail = CGRect(origin: screen.origin, size: CGSize(width: 32, height: 32))
        #expect(tip(rail, side: .trailing, neighbor: rail.offsetBy(dx: 0, dy: 38)).minX == rail.maxX + 8)
        let reading = CGRect(x: screen.maxX - 30, y: screen.maxY - 30, width: 30, height: 30)
        #expect(tip(reading, side: .bottom, neighbor: reading.offsetBy(dx: -36, dy: 0)).maxY == reading.minY - 8)
        let bottom = CGRect(x: screen.maxX - 30, y: screen.minY, width: 30, height: 30)
        #expect(tip(bottom, side: .top, neighbor: bottom.offsetBy(dx: -36, dy: 0)).minY == bottom.maxY + 8)
        // Clamping below would squeeze the gap to 6 pt. Flip above instead.
        let low = bottom.offsetBy(dx: 0, dy: size.height + 12)
        #expect(tip(low, side: .bottom, neighbor: low.offsetBy(dx: -36, dy: 0)).minY == low.maxY + 8)
    }

    /// Icon-only controls without a tooltip, per module, after W16H (2026-12-15). The five modules below hold at zero; a
    /// new icon-only `Button`, `Menu` or `Toggle` there needs `.miniBoxIconLabel(name:shortcut:side:)`. The Radar
    /// (TickerTool) is counted on its own and left to its author: its number may only go down.
    static let tooltipGaps: [String: Int] = [
        "PrismTool": 0, "SnapShotTool": 0, "DiskSweepTool": 0, "MiniBoxApp": 0, "MiniBoxCore": 0,
        "MiniBoxSharedCore": 0, "MiniBoxCatalog": 0,
    ]
    static let tickerToolGaps = 0

    @Test func iconButtonsHaveHelp() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let sources = root.appendingPathComponent("Sources")
        let files = try #require(FileManager.default.enumerator(at: sources, includingPropertiesForKeys: nil))
        var checked = 0
        var gaps: [String: [String]] = [:]
        while let file = files.nextObject() as? URL {
            guard file.pathExtension == "swift" else { continue }
            let source = try String(contentsOf: file, encoding: .utf8)
            guard source.contains("Button") || source.contains("Menu") || source.contains("Toggle") else { continue }
            let module = file.pathComponents[sources.pathComponents.count]
            let found = try audit(source, file: file.lastPathComponent)
            checked += found.checked
            if !found.gaps.isEmpty { gaps[module, default: []] += found.gaps }
        }
        #expect(checked > 0)
        for (module, list) in gaps.sorted(by: { $0.key < $1.key }) where module != "TickerTool" {
            let limit = Self.tooltipGaps[module] ?? 0
            #expect(list.count <= limit, "\(module) has \(list.count) icon-only controls without one tooltip, allowed \(limit):\n\(list.joined(separator: "\n"))")
            #expect(list.count >= limit, "\(module) dropped to \(list.count) gaps: lower MiniBoxTooltipTests.tooltipGaps to \(list.count)")
        }
        let ticker = gaps["TickerTool"] ?? []
        #expect(ticker.count <= Self.tickerToolGaps,
                "TickerTool gained icon-only controls without a tooltip (\(ticker.count), allowed \(Self.tickerToolGaps)):\n\(ticker.joined(separator: "\n"))")
    }

    @Test func glyphTitlesCountAsIcons() throws {
        let source = """
        Button("−") { down() }
        Button("+") { up() }.miniBoxIconLabel(name: "Aumentar")
        Button("") { hidden() }.keyboardShortcut(.cancelAction)
        Button { go() } label: { Text("→") }
        Button("100%") { reset() }
        Button { go() } label: { HStack { Image(systemName: "a"); Text("Abrir") } }
        """
        let found = try audit(source, file: "Sample.swift")
        #expect(found.checked == 3)
        #expect(found.gaps.count == 2, "\(found.gaps)")
    }

    /// Balance calls and closures so neither a nested action nor the next control can supply a missing tip.
    private func audit(_ source: String, file: String) throws -> (checked: Int, gaps: [String]) {
        let text = source as NSString
        let lexer = try NSRegularExpression(pattern: ##"//[^\n]*|/\*[\s\S]*?\*/|"""[\s\S]*?"""|"(?:\\.|[^"\\\n])*"|\w+|[^\s]"##)
        var ranges: [NSRange] = [], words: [String] = []
        for match in lexer.matches(in: source, range: NSRange(location: 0, length: text.length)) {
            let word = text.substring(with: match.range)
            guard !word.hasPrefix("//"), !word.hasPrefix("/*") else { continue }
            ranges.append(match.range)
            words.append(word)
        }
        words += ["", "", "", ""]
        var stack: [Int] = [], end: [Int: Int] = [:]
        for (i, word) in words.enumerated() {
            if word == "{" || word == "(" || word == "[" { stack.append(i) }
            if word == "}" || word == ")" || word == "]", let start = stack.popLast() { end[start] = i + 1 }
        }

        // A label with conditional text is icon-only unless both branches show words.
        func showsText(_ range: Range<Int>) -> Bool {
            var i = range.lowerBound
            while i < range.upperBound {
                if ["Text", "Label"].contains(words[i]), words[i + 1] == "(" {
                    // Text("→") or Text("−") draws a glyph, not a word: still an icon.
                    if words[i] == "Text", isGlyph(words[i + 2]), words[i + 3] == ")" { i += 4; continue }
                    return true
                }
                if words[i] == "if", let open = words[i..<range.upperBound].firstIndex(of: "{"), let next = end[open] {
                    if words[next] == "else", words[next + 1] == "{", let after = end[next + 1] {
                        if showsText(open..<next) && showsText(next + 1..<after) { return true }
                        i = after
                    } else { i = next }
                } else if words[i] == "(", let next = end[i] {
                    i = next // Text in accessibilityLabel or another modifier isn't visible.
                } else { i += 1 }
            }
            return false
        }

        var checked = 0
        var gaps: [String] = []
        for i in ranges.indices where ["Button", "Menu", "Toggle"].contains(words[i]) {
            var j = i + 1
            if words[j] == ".", words[j + 1] == "init" { j += 2 }
            let firstArgument = words[j + 1]
            guard words[j] == "(" || words[j] == "{" else { continue }
            var label: Range<Int>?
            // Button("−") titles itself with a glyph: an icon that needs a name. Button("") is a hidden shortcut.
            let glyphTitle = words[i] == "Button" && words[j] == "(" && isGlyph(words[j + 1]) && [")", ","].contains(words[j + 2])
            if words[j] == "(", let next = end[j] {
                var k = j + 1
                while k < next {
                    if words[k] == "label", words[k + 1] == ":" { label = k + 2..<(end[k + 2] ?? k + 3) }
                    k = end[k] ?? k + 1
                }
                j = next
            }
            if words[j] == "{", let next = end[j] {
                if words[i] != "Menu", ["action", "isOn", "role"].contains(firstArgument) { label = j..<next }
                j = next
            }
            while words[j + 1] == ":", words[j + 2] == "{", let next = end[j + 2] {
                if words[j] == "label" { label = j + 2..<next }
                j = next
            }
            var modifiers: [String] = []
            var emptyName = false
            while words[j] == "." {
                modifiers.append(words[j + 1])
                j += 2
                if modifiers.last == "miniBoxIconLabel", words[j + 3] == "\"\"" { emptyName = true }
                if words[j] == "(" { j = end[j] ?? j + 1 }
                if words[j] == "{" { j = end[j] ?? j + 1 }
            }
            let tipNames = ["miniBoxIconLabel", "miniBoxTooltip", "help"]
            var tips = modifiers.filter { tipNames.contains($0) }
            if let label {
                tips += label.filter { words[$0] == "." && tipNames.contains(words[$0 + 1]) }.map { words[$0 + 1] }
            }
            let hidden = words[i..<j].contains("iconOnly") && words[i..<j].contains("labelStyle")
            let icon = hidden || glyphTitle || label.map { !showsText($0) && !nonIcon(words[$0].joined(), file: file) } == true
            guard icon || emptyName || tips.count > 1 else { continue }
            checked += 1
            if emptyName || tips != ["miniBoxIconLabel"] || !modifiers.contains("miniBoxIconLabel") {
                let line = text.substring(to: ranges[i].location).components(separatedBy: "\n").count
                gaps.append("\(file):\(line) — use one .miniBoxIconLabel(name:shortcut:side:), found \(tips)")
            }
        }
        return (checked, gaps)
    }

    /// A string literal with no letter and no digit: an arrow, a sign, a dot. The empty string is a hidden shortcut button.
    private func isGlyph(_ token: String) -> Bool {
        guard token.count > 2, token.hasPrefix("\""), token.hasSuffix("\""), !token.contains("\\(") else { return false }
        return !token.dropFirst().dropLast().contains { $0.isLetter || $0.isNumber }
    }

    /// Known text helpers and transparent hit areas. Unknown custom labels require a name by default.
    private func nonIcon(_ body: String, file: String) -> Bool {
        switch file {
        case "MiniBoxDecisionSheetView.swift": return body.contains("tileLabel(label,")
        case "MiniBoxMarkdownView.swift": return body.hasPrefix("{inlineText(")
        case "MiniBoxVisualCanvasView.swift": return body.contains("track(bar,peak:")
        case "TickerRadarRow.swift": return body == "{label}"
        case "ChatSearchPanel.swift": return body.hasPrefix("{label.lineLimit(")
        case "ChatView.swift": return body.contains("label().lineLimit(") || body.hasPrefix("{Color.black.opacity(")
        case "TickerFocusDeck.swift": return body.hasPrefix("{rim.strokeBorder(")
        // The Audio Brief engine and voice menus show the selected name as text that follows the text size.
        case "AudioBriefPlayerHUD.swift", "AudioBriefVoicePicker.swift": return body.hasPrefix("{AudioBriefMenuLabel(title:")
        // The drawn controls that grow with the text: the switch reads its label (VoiceOver gets a real Toggle),
        // the menu picker shows the chosen value.
        case "MiniBoxScaledControls.swift":
            return body.contains("configuration.label") || body.hasPrefix("{MiniBoxMenuField(title:")
        // The glass disclosure shows its title (`configuration.label`) beside the chevron.
        case "SettingsHome.swift": return body.contains("configuration.label")
        case "SettingRow.swift": return body.hasPrefix("{Capsule().fill(configuration.isOn") || body == "{configuration.label}"
        default: return false
        }
    }
}
