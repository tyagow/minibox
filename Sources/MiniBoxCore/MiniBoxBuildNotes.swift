import Foundation

/// One installed build as `docs/BUILDS.md` describes it: what changed for the person and how to test it.
public struct MiniBoxBuildNote: Sendable, Equatable, Identifiable {
    public let build: Int
    public let date: String
    public let changes: [String]
    public let steps: [String]

    public var id: Int { build }

    public init(build: Int, date: String, changes: [String], steps: [String]) {
        self.build = build
        self.date = date
        self.changes = changes
        self.steps = steps
    }
}

/// Reads `docs/BUILDS.md`, which `scripts/build-app.sh` copies into the app as `Resources/BUILDS.md`.
public enum MiniBoxBuildNotes {
    /// Entries newest first. "Próximo build" and entries with nothing written are left out.
    public static func parse(_ markdown: String) -> [MiniBoxBuildNote] {
        var notes: [MiniBoxBuildNote] = []
        var build: Int?
        var date = ""
        var changes: [String] = []
        var steps: [String] = []
        var section: Section = .none

        func flush() {
            if let build, !changes.isEmpty || !steps.isEmpty {
                notes.append(MiniBoxBuildNote(build: build, date: date, changes: changes, steps: steps))
            }
            build = nil
            date = ""
            changes = []
            steps = []
            section = .none
        }

        for raw in markdown.split(whereSeparator: \.isNewline) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("## ") {
                flush()
                (build, date) = header(String(line.dropFirst(3)))
            } else if line.hasPrefix("### ") {
                let name = line.dropFirst(4).lowercased()
                section = name.contains("testar") ? .steps : name.contains("mudou") ? .changes : .none
            } else if build != nil, let item = item(line) {
                switch section {
                case .changes: changes.append(item)
                case .steps: steps.append(item)
                case .none: break
                }
            }
        }
        flush()
        return notes.sorted { $0.build > $1.build }
    }

    /// The notes shipped inside this app, or none when the bundle has no `BUILDS.md`.
    public static func bundled(_ bundle: Bundle = .main) -> [MiniBoxBuildNote] {
        guard let url = bundle.url(forResource: "BUILDS", withExtension: "md"),
              let text = try? String(contentsOf: url, encoding: .utf8) else { return [] }
        return parse(text)
    }

    /// This app's build number (`CFBundleVersion`), or nil when it runs outside a bundle.
    public static func installedBuild(_ bundle: Bundle = .main) -> Int? {
        (bundle.infoDictionary?["CFBundleVersion"] as? String).flatMap { Int($0) }
    }

    private enum Section { case none, changes, steps }

    /// "Build 469 · 15/12/2026 09:46" → (469, "15/12/2026 09:46"). Any other header is not a build.
    private static func header(_ text: String) -> (Int?, String) {
        let parts = text.components(separatedBy: "·").map { $0.trimmingCharacters(in: .whitespaces) }
        guard let first = parts.first, first.lowercased().hasPrefix("build "),
              let number = Int(first.dropFirst(6).trimmingCharacters(in: .whitespaces)) else { return (nil, "") }
        return (number, parts.dropFirst().joined(separator: " · "))
    }

    /// "- texto" or "1. texto" → "texto", without Markdown bold or code marks.
    private static func item(_ line: String) -> String? {
        var text: Substring
        if line.hasPrefix("- ") || line.hasPrefix("* ") {
            text = line.dropFirst(2)
        } else if let dot = line.firstIndex(of: "."), dot > line.startIndex,
                  line[..<dot].allSatisfy(\.isNumber), line[line.index(after: dot)...].hasPrefix(" ") {
            text = line[line.index(dot, offsetBy: 2)...]
        } else {
            return nil
        }
        let clean = text.replacingOccurrences(of: "**", with: "").replacingOccurrences(of: "`", with: "")
            .trimmingCharacters(in: .whitespaces)
        return clean.isEmpty ? nil : clean
    }
}
