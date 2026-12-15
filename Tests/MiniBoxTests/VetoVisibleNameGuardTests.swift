import Foundation
import Testing

/// The product a person sees is called Veto. Text a person reads (Text, labels, buttons, help, menu titles,
/// subtitles, toasts, alerts) must not say "MiniBox". Type names, bundle ids, UserDefaults keys, file paths,
/// HTTP headers, MCP server names and agent protocol text keep the internal name and are not scanned.
@Suite("Veto: visible text never says MiniBox")
struct VetoVisibleNameGuardTests {
    /// Lines that open a string a person reads.
    static let visibleContext = try! NSRegularExpression(pattern: #"""
    (\b(Text|Label|Button|Toggle|TextField|SecureField|Section|Picker|MenuEntry|ActionMenuItem|NSMenuItem)\(\s*(title:\s*)?"|\.(help|accessibilityLabel|accessibilityHint|navigationTitle)\(\s*"|ToastHUD\.shared\.show\(|\b(messageText|informativeText|toolTip|placeholderString)\s*=|\b(title|subtitle|placeholder|prompt|message|detail|caption|hint|headline)\s*:\s*"|addButton\(withTitle:)
    """#)
    /// "MiniBox" as a word in the literal text (identifiers like MiniBoxTheme inside \( ) are removed first).
    static let brandWord = try! NSRegularExpression(pattern: #"MiniBox(?![A-Za-z])"#)
    static let interpolation = try! NSRegularExpression(pattern: #"\\\((?:[^()]|\([^()]*\))*\)"#)
    static let literal = try! NSRegularExpression(pattern: #""((?:[^"\\]|\\.)*)""#)

    /// `file: trimmed line` pairs that match the scan but are never shown to a person. Keep it short: today it is
    /// empty, because paths, headers, protocol text and LLM prompts do not use a visible-text call. Every entry must
    /// still match, so a stale entry fails too.
    static let allowlist: Set<String> = []
    static let triple = String(repeating: "\"", count: 3)

    static var root: URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    }

    static func matches(_ regex: NSRegularExpression, _ text: String) -> Bool {
        regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) != nil
    }

    static func saysMiniBox(_ literalText: String) -> Bool {
        let range = NSRange(literalText.startIndex..., in: literalText)
        let plain = interpolation.stringByReplacingMatches(in: literalText, range: range, withTemplate: "")
        return matches(brandWord, plain)
    }

    /// Visible lines of one source that say MiniBox. A multi-line literal counts when its opening line is visible.
    static func offenders(in source: String) -> [String] {
        var found: [String] = []
        var openBlock: Bool?
        for raw in source.components(separatedBy: .newlines) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if let visible = openBlock {
                if visible, saysMiniBox(line) { found.append(line) }
                if line.contains(Self.triple) { openBlock = nil }
                continue
            }
            if line.hasPrefix("//") { continue }
            if line.hasSuffix(Self.triple), line.components(separatedBy: Self.triple).count == 2 {
                openBlock = matches(visibleContext, line)
                continue
            }
            guard matches(visibleContext, line) else { continue }
            let ns = line as NSString
            let hit = literal.matches(in: line, range: NSRange(location: 0, length: ns.length))
                .contains { saysMiniBox(ns.substring(with: $0.range(at: 1))) }
            if hit { found.append(line) }
        }
        return found
    }

    @Test("No visible Swift literal in Sources says MiniBox")
    func noVisibleMiniBox() throws {
        let sources = Self.root.appendingPathComponent("Sources")
        let files = try #require(FileManager.default.enumerator(at: sources, includingPropertiesForKeys: nil))
        var scanned = 0
        var offenders: [String] = []
        var allowedSeen: Set<String> = []
        for case let url as URL in files where url.pathExtension == "swift" {
            scanned += 1
            let relative = url.path.replacingOccurrences(of: Self.root.path + "/", with: "")
            for line in Self.offenders(in: try String(contentsOf: url, encoding: .utf8)) {
                let key = "\(relative): \(line)"
                if Self.allowlist.contains(key) { allowedSeen.insert(key) } else { offenders.append(key) }
            }
        }
        #expect(scanned > 100, "scanned only \(scanned) Swift files; the Sources path is wrong")
        #expect(allowedSeen == Self.allowlist, "stale allowlist entries: \(Self.allowlist.subtracting(allowedSeen))")
        #expect(offenders.isEmpty, "Visible text must say Veto, not MiniBox:\n\(offenders.joined(separator: "\n"))")
    }

    @Test("The scan catches visible lines and skips internal ones")
    func scannerCatchesSamples() {
        let visible = [
            #"Text("MiniBox").font(.headline)"#,
            #"MenuEntry(title: "Sair do MiniBox", symbol: "power")"#,
            #"subtitle: "Vale para todo o MiniBox","#,
            #".help("Abrir o MiniBox")"#,
            #"ToastHUD.shared.show("O MiniBox salvou")"#,
            "alert.informativeText = \"\"\"\nO MiniBox precisa dela.\n\"\"\""
        ]
        for sample in visible { #expect(Self.offenders(in: sample).count == 1, "missed: \(sample)") }
        let internalLines = [
            #".appendingPathComponent("MiniBox", isDirectory: true)"#,
            #"request.setValue("MiniBox", forHTTPHeaderField: "X-Title")"#,
            #"Text("\(MiniBoxTheme.name) pronto")"#,
            #"title: "Veto", subtitle: "tudo do Veto num lugar só""#,
            "// Text(\"MiniBox\") in a comment"
        ]
        for sample in internalLines { #expect(Self.offenders(in: sample).isEmpty, "false hit: \(sample)") }
    }
}
