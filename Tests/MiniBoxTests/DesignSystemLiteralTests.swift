import Foundation
import SwiftUI
import Testing
@testable import MiniBoxCore
@testable import PrismTool

/// docs/DESIGN_SYSTEM.md §7: the files that were moved onto the shared tokens stay there. A new color written as
/// numbers, or a corner radius written as a number, fails here. Add a token to MiniBoxTheme instead.
@Suite("Design system: no new color or radius literals in consolidated files")
struct DesignSystemLiteralTests {
    /// The files that use only tokens, and the color lines each may still hold (with why, in the doc).
    static let guarded: [String: Set<String>] = [
        "Sources/PrismTool/ChatList.swift": [],
        "Sources/PrismTool/ChatSearch.swift": [],
        "Sources/PrismTool/ChatSearchPanel.swift": [],
        "Sources/SnapShotTool/ReplaySearchPanel.swift": [],
        "Sources/PrismTool/ChatStyle.swift": [
            // Known divergences, listed in DESIGN_SYSTEM.md §8: near Obsidian glass and raised, not equal.
            "static let panel = Color(red: 14 / 255, green: 17 / 255, blue: 23 / 255)",
            "static let control = Color(red: 0.102, green: 0.118, blue: 0.157)",
            // The four answer modes have their own accents.
            "case .fast: return Color(red: 1.0, green: 0.80, blue: 0.38)",
            "case .web: return Color(red: 0.46, green: 0.77, blue: 1.0)",
            "case .visual: return Color(red: 0.82, green: 0.66, blue: 1.0)",
            "case .deep: return Color(red: 0.42, green: 0.88, blue: 0.74)"
        ]
    ]

    private static let colorLiteral = try! NSRegularExpression(pattern: #"\b(Color\((red|white|hue):|NSColor\((srgbRed|red|white|calibratedRed|deviceRed):|SRGB\(r:)"#)
    private static let radiusLiteral = try! NSRegularExpression(pattern: #"(cornerRadius:\s*[0-9]|\.corner\(\s*[0-9])"#)

    private static func source(_ path: String) throws -> String {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        return try String(contentsOf: root.appendingPathComponent(path), encoding: .utf8)
    }

    /// Lines that match, trimmed, without comment lines.
    static func matches(_ regex: NSRegularExpression, in text: String) -> [String] {
        text.components(separatedBy: .newlines).map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.hasPrefix("//") && !$0.hasPrefix("///") }
            .filter { regex.firstMatch(in: $0, range: NSRange($0.startIndex..., in: $0)) != nil }
    }

    @Test("Consolidated files hold no new color literal")
    func noNewColorLiterals() throws {
        for (path, allowed) in Self.guarded {
            let found = Self.matches(Self.colorLiteral, in: try Self.source(path))
            let extra = found.filter { !allowed.contains($0) }
            #expect(extra.isEmpty, "\(path) has color literals; use a MiniBoxTheme token: \(extra)")
        }
    }

    @Test("Consolidated files hold no corner radius written as a number")
    func noRadiusLiterals() throws {
        for path in Self.guarded.keys {
            let found = Self.matches(Self.radiusLiteral, in: try Self.source(path))
            #expect(found.isEmpty, "\(path) has radius literals; use MiniBoxTheme.Radius: \(found)")
        }
    }

    @Test("The guard itself catches a literal")
    func guardWorks() {
        #expect(Self.matches(Self.colorLiteral, in: "let x = Color(red: 1, green: 0, blue: 0)").count == 1)
        #expect(Self.matches(Self.colorLiteral, in: "let x = MiniBoxTheme.SRGB(r: 1, g: 0, b: 0)").count == 1)
        #expect(Self.matches(Self.radiusLiteral, in: "RoundedRectangle(cornerRadius: 12)").count == 1)
        #expect(Self.matches(Self.radiusLiteral, in: "metrics.corner(10)").count == 1)
        #expect(Self.matches(Self.radiusLiteral, in: "metrics.corner(MiniBoxTheme.Radius.card)").isEmpty)
        #expect(Self.matches(Self.colorLiteral, in: "// Color(red: 1, green: 0, blue: 0)").isEmpty)
    }

    @Test("The Chat copies of Obsidian are the Obsidian values, and the Chat violet is the place token")
    func chatUsesSharedTokens() {
        let obsidian = MiniBoxTheme.Obsidian.RGB.self
        #expect(ChatStyle.voidSRGB == obsidian.void && ChatStyle.canvasSRGB == obsidian.canvas)
        #expect(ChatStyle.elevatedSRGB == obsidian.elevated && ChatStyle.raisedSRGB == obsidian.raised)
        #expect(ChatStyle.inkSRGB == obsidian.ink && ChatStyle.mutedSRGB == obsidian.muted && ChatStyle.faintSRGB == obsidian.faint)
        #expect(ChatStyle.darkInkSRGB == obsidian.darkInk)
        #expect(MiniBoxTheme.PlaceAccent.chat.hex == "#BBAAFF")
        #expect(MiniBoxTheme.PlaceAccent.radar.hex == "#FF8A63")
        #expect(MiniBoxTheme.PlaceAccent.snapshot.hex == "#73CCE8")
    }
}
