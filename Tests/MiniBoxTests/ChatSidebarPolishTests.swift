import AppKit
import Foundation
import SwiftUI
import Testing
@testable import MiniBoxCore
@testable import PrismTool

/// Tiago, 2026-12-14: "a side bar no chat tem uma barra quadrada, não condiz". The list, the rail and the drawer are one
/// rounded glass column built from tokens, and their text stays legible at Vidro, Fosco and Sólido.
@MainActor @Suite("Chat sidebar: rounded glass, token rows, legible at every glass step", .serialized)
struct ChatSidebarPolishTests {
    // MARK: Shape

    /// A backdrop no view of the Chat ever paints, so a pixel of it means "nothing drawn here".
    private static let probe = NSColor(srgbRed: 1, green: 0, blue: 1, alpha: 1)

    private func render(_ view: some View, _ size: NSSize, name: String) async throws -> NSBitmapImageRep {
        _ = NSApplication.shared
        let root = ZStack(alignment: .topLeading) {
            Color(nsColor: Self.probe)
            view
        }
        .frame(width: size.width, height: size.height)
        .environment(\.colorScheme, .dark)
        .environment(\.miniboxIsGlassShell, true)
        .environment(\.miniboxScale, MiniBoxScaleMetrics(text: 1))
        let host = NSHostingView(rootView: root)
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        defer { window.contentView = nil; window.close() }
        for _ in 0..<4 {
            host.layoutSubtreeIfNeeded()
            try await Task.sleep(for: .milliseconds(60))
        }
        let rep = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: rep)
        if let dir = ProcessInfo.processInfo.environment["MINIBOX_CHAT_POLISH_DIR"] {
            try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: dir).appendingPathComponent("probe-\(name).png"))
        }
        return rep
    }

    /// True when the pixel at a point (in view points, top-left origin) is the probe color: nothing covered it.
    private func isProbe(_ rep: NSBitmapImageRep, _ point: CGPoint, in size: NSSize) -> Bool {
        let scale = CGFloat(rep.pixelsWide) / size.width
        guard let color = rep.colorAt(x: Int(point.x * scale), y: Int(point.y * scale))?.usingColorSpace(.sRGB) else { return false }
        return color.redComponent > 0.8 && color.greenComponent < 0.4 && color.blueComponent > 0.8
    }

    @Test("The rail is a rounded column inset from the window edges, never a square strip")
    func railIsRounded() async throws {
        let chat = ChatCoordinator()
        let size = NSSize(width: 90, height: 420)
        let rep = try await render(ChatRail(chat: chat, window: chat.main, onToggleList: {}, onMove: nil, onNew: {}, onAnonymous: {}, onSearch: {}),
                                   size, name: "rail")
        // The window's left edge and the top and bottom corners show the desktop: the column is inset and rounded.
        for point in [CGPoint(x: 1, y: 1), CGPoint(x: 1, y: size.height / 2), CGPoint(x: 1, y: size.height - 2)] {
            #expect(isProbe(rep, point, in: size), "the rail paints \(point): a square strip against the window edge")
        }
        // The column itself is there: its middle is covered.
        #expect(!isProbe(rep, CGPoint(x: 34, y: size.height / 2), in: size), "the rail paints no column at all")
    }

    @Test("The list and the drawer are rounded panels: their corners show what is behind")
    func listIsRounded() async throws {
        let chat = ChatCoordinator()
        let size = NSSize(width: 260, height: 420)
        for floats in [false, true] {
            let list = ChatList(chat: chat, window: chat.main, onSearch: {}, showsTools: true, onToggleList: {}, onMove: nil,
                                onNew: {}, onAnonymous: {}, floats: floats)
            let rep = try await render(list, size, name: floats ? "drawer" : "list")
            for corner in [CGPoint(x: 1, y: 1), CGPoint(x: size.width - 2, y: 1), CGPoint(x: 1, y: size.height - 2),
                           CGPoint(x: size.width - 2, y: size.height - 2)] {
                #expect(isProbe(rep, corner, in: size), "the \(floats ? "drawer" : "list") has a square corner at \(corner)")
            }
            #expect(!isProbe(rep, CGPoint(x: size.width / 2, y: size.height / 2), in: size))
        }
    }

    // MARK: Tokens

    @Test("Rows, radii and insets of the sidebar come from the design tokens, on the 4 pt grid")
    func rowsComeFromTokens() {
        #expect(ChatStyle.Sidebar.radius == MiniBoxTheme.Radius.panel)
        #expect(ChatStyle.Sidebar.rowRadius == MiniBoxTheme.Radius.card)
        for value in [ChatStyle.Sidebar.rowHeight, ChatStyle.Sidebar.margin, ChatStyle.Sidebar.inset, ChatStyle.Sidebar.textInset] {
            #expect(value.truncatingRemainder(dividingBy: 4) == 0, "\(value) is off the 4 pt grid")
        }
        // A two-line row is taller than the smallest target (STYLE_GUIDE §6.3).
        #expect(ChatStyle.Sidebar.rowHeight >= 30)
        // Rows, headers and the search field start their text at the same distance from the column edge.
        #expect(ChatStyle.Sidebar.inset + ChatStyle.Sidebar.textInset == 20)
    }

    private static let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()

    private func source(_ file: String) throws -> [String] {
        try String(contentsOf: Self.root.appendingPathComponent("Sources/PrismTool/\(file)"), encoding: .utf8)
            .components(separatedBy: "\n").filter { !$0.trimmingCharacters(in: .whitespaces).hasPrefix("//") }
    }

    @Test("The sidebar file has no raw ink, raw fill, square fill or raw motion")
    func sidebarFileUsesTokensOnly() throws {
        let lines = try source("ChatList.swift")
        let banned = [".white.opacity(", "Color.white", ".background(ChatStyle.column)", ".background(ChatStyle.panel)",
                      ".spring(", "easeOut(duration", "foregroundStyle(.white)"]
        for needle in banned {
            let hits = lines.enumerated().filter { $0.element.contains(needle) }.map { "ChatList.swift:\($0.offset + 1)" }
            #expect(hits.isEmpty, "\(needle) in \(hits): use ChatStyle.Sidebar, MiniBoxTheme.Obsidian or MiniBoxTheme.Motion")
        }
        // Every rounded shape in the sidebar takes a named radius.
        for (index, line) in lines.enumerated() where line.contains("cornerRadius:") {
            #expect(line.contains("ChatStyle.Sidebar.") || line.contains("MiniBoxTheme.Radius."), "ChatList.swift:\(index + 1) has a radius without a token")
        }
    }

    @Test("Nothing dims the whole Chat: the drawer, the model switcher and the drop target sit on glass, not on a black veil")
    func nothingDimsTheWindow() throws {
        let lines = try source("ChatView.swift")
        let hits = lines.enumerated().filter { $0.element.contains("Color.black.opacity(") }.map { "ChatView.swift:\($0.offset + 1)" }
        #expect(hits.isEmpty, "a full-window black veil at \(hits) (docs/DESIGN_SYSTEM.md §6.3: nothing dims)")
        #expect(lines.contains { $0.contains("sidebar(floats: true)") }, "the drawer is not the floating rounded list")
        // Without the dim, a panel over the answer needs an opaque floor, or the answer text ghosts through its rows.
        let switcher = try source("ChatModelSwitcher.swift")
        #expect(switcher.contains { $0.contains("ChatFloatingGlass()") }, "the model switcher lets the answer show through")
        #expect(try source("ChatStyle.swift").contains { $0.contains("ChatFloatingGlass()") }, "the drawer lets the answer show through")
    }

    // MARK: Contrast

    typealias SRGB = MiniBoxTheme.SRGB

    /// The list column as the eye sees it: the desktop, the stage veil and tint of the main window, then the column fill.
    static func column(level: Double, over desktop: SRGB) -> SRGB {
        let window = MiniBoxAppearanceMath.seen(MiniBoxTheme.GlassShell.tintSRGB, opacity: MiniBoxTheme.GlassShell.tintOpacity,
                                                level: level, over: desktop)
        return MiniBoxAppearanceMath.blend(MiniBoxTheme.GlassShell.cardSRGB, over: window, opacity: MiniBoxTheme.GlassShell.columnOpacity)
    }

    @Test("Every sidebar text passes 4.5:1 on the column, on the selected row and on the drawer, at Vidro, Fosco and Sólido")
    func sidebarTextIsLegible() {
        let desktops = [("white", SRGB(r: 1, g: 1, b: 1)), ("black", SRGB(r: 0, g: 0, b: 0)), ("sunset", SRGB(r: 0.98, g: 0.72, b: 0.36))]
        let accent = MiniBoxTheme.PlaceAccent.chat
        for step in MiniBoxTransparency.allCases {
            for (desktopName, desktop) in desktops {
                let column = Self.column(level: step.level, over: desktop)
                let selected = MiniBoxAppearanceMath.blend(accent, over: column, opacity: ChatStyle.Sidebar.selectedOpacity)
                // The drawer lays the popover glass (98% at Vidro, opaque at Sólido) over the conversation.
                let drawer = MiniBoxAppearanceMath.blend(MiniBoxTheme.VetoGlass.popoverStops[0], over: column,
                                                         opacity: MiniBoxAppearanceMath.popoverOpacity(step.level))
                for (surfaceName, surface) in [("column", column), ("selected row", selected), ("drawer", drawer)] {
                    // Group headers sit between rows, never on a selected row.
                    for (inkName, ink) in ChatStyle.Sidebar.inks where !(inkName == "header" && surfaceName == "selected row") {
                        let ratio = MiniBoxTheme.wcagContrastRatio(ink, surface)
                        #expect(ratio >= 4.5, "\(inkName) on the \(surfaceName) at \(step.title) over a \(desktopName) desktop: \(ratio)")
                    }
                }
                // "Respondendo…" is written in the accent on the column.
                #expect(MiniBoxTheme.wcagContrastRatio(accent, column) >= 4.5, "accent on the column at \(step.title) over \(desktopName)")
            }
        }
    }
}
