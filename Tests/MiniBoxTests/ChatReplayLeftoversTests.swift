import AppKit
import SwiftUI
import Testing
@testable import MiniBoxCore
@testable import PrismTool

/// Three leftovers of the Chat and Replay pass: the jump pill sits on the page, the welcome glyph is scaled once, and the
/// search panels hide the page under them without a second blur inside a window that already blurs (DESIGN_SYSTEM §6.5).
@MainActor
@Suite("Chat and Replay leftovers: pill on the page, one scale, no second blur")
struct ChatReplayLeftoversTests {
    private static let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()

    private func source(_ path: String) throws -> String {
        try String(contentsOf: Self.root.appendingPathComponent(path), encoding: .utf8)
    }

    /// Draws `view` offscreen at 1× and returns its pixels.
    static func pixels(_ view: some View, _ size: NSSize) async throws -> NSBitmapImageRep {
        _ = NSApplication.shared
        let host = NSHostingView(rootView: view.frame(width: size.width, height: size.height).environment(\.colorScheme, .dark))
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        defer { window.contentView = nil; window.close() }
        for _ in 0..<4 {
            host.layoutSubtreeIfNeeded()
            await Task.yield()
        }
        let rep = try #require(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size.width), pixelsHigh: Int(size.height),
                                                bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                                colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
        rep.size = size
        host.cacheDisplay(in: host.bounds, to: rep)
        return rep
    }

    // MARK: 1. The jump pill sits on the page

    @Test("The jump pill sits at the page's trailing edge, not at the scroll view's, at 1.0× and 1.44×")
    func pillOnThePage() async throws {
        let suite = "minibox.test.chat-pill.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        // With following paused the pill shows its lock button at once, without scrolling.
        defaults.set(false, forKey: PrismCardSession.autoScrollDefaultsKey)
        for text in [1.0, 1.44] {
            let metrics = MiniBoxScaleMetrics(text: text)
            let size = NSSize(width: 1200, height: 500), pageWidth: CGFloat = 500
            let view = PrismStickyScroll(anchor: "bottom", turn: nil, pageWidth: pageWidth) { Color.clear.frame(height: 1400) }
                .background(Color.black)
                .environment(\.miniboxScale, metrics)
                .defaultAppStorage(defaults)
            let rep = try await Self.pixels(view, size)
            // The rightmost lit pixel in the bottom band is the pill's trailing edge.
            var maxX = -1
            for y in Int(size.height) - 80..<Int(size.height) {
                for x in 0..<Int(size.width) {
                    guard let color = rep.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB) else { continue }
                    if color.redComponent + color.greenComponent + color.blueComponent > 0.15 { maxX = max(maxX, x) }
                }
            }
            let margin = metrics.space(ChatStyle.Thread.pageMargin)
            // The page is pageWidth wide, centered, inside its margin; the pill keeps its own 12 pt inset from that edge.
            let pageTrailing = (size.width + pageWidth) / 2
            #expect(maxX > 0, "no pill drawn at \(text)×")
            #expect(CGFloat(maxX) <= pageTrailing, "the pill runs past the page at \(text)×: \(maxX) > \(pageTrailing)")
            #expect(CGFloat(maxX) >= pageTrailing - metrics.space(12) - margin - 2,
                    "the pill left the page's trailing edge at \(text)×: \(maxX)")
        }
    }

    // MARK: 2. The welcome glyph is scaled once

    @Test("No glyph is scaled twice: metrics.font over metrics.icon multiplies text by density")
    func glyphScaledOnce() throws {
        let turns = try source("Sources/PrismTool/ChatTurns.swift")
        #expect(turns.contains(".font(metrics.font(26)).foregroundStyle(session.isEphemeral"), "the welcome glyph lost its one scale")
        let files = try FileManager.default.subpathsOfDirectory(atPath: Self.root.appendingPathComponent("Sources").path)
            .filter { $0.hasSuffix(".swift") }
        for file in files {
            let text = try source("Sources/" + file)
            for pattern in ["font(metrics.icon(", "iconFont(metrics.icon(", "font(metrics.space(", "iconFont(metrics.space("] {
                #expect(!text.contains(pattern), "\(file) scales a glyph twice with \(pattern)")
            }
        }
        // At 1.44× XL the glyph follows the text (37 pt), it no longer multiplies by the density too (51 pt).
        let metrics = MiniBoxScaleMetrics(text: 1.44, density: .xl)
        #expect(abs(26 * metrics.text - 37.44) < 0.01)
    }

    // MARK: 3. The search panels hide the page without a second blur

    /// A page of bright and dark stripes, different for each seed.
    private struct Page: View {
        let seed: Int
        var body: some View {
            VStack(spacing: 0) {
                ForEach(0..<20, id: \.self) { row in
                    (row % 2 == seed % 2 ? Color.white : Color.black).frame(height: 6)
                }
            }
        }
    }

    @Test("The panel backdrop hides the page under it at Vidro, Fosco and Sólido", arguments: [0.0, 0.6, 1.0])
    func panelBackdropHidesThePage(_ level: Double) async throws {
        let size = NSSize(width: 120, height: 120)
        func scene(_ seed: Int) -> some View {
            ZStack { Page(seed: seed); MiniBoxGlassBackdrop(.panel) }
                .environment(\.miniboxAppearanceLevel, level)
        }
        let a = try await Self.pixels(scene(0), size)
        let b = try await Self.pixels(scene(1), size)
        var worst = 0
        for y in 0..<Int(size.height) {
            for x in 0..<Int(size.width) {
                let ca = try #require(a.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB))
                let cb = try #require(b.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB))
                let d = max(abs(ca.redComponent - cb.redComponent), abs(ca.greenComponent - cb.greenComponent), abs(ca.blueComponent - cb.blueComponent))
                worst = max(worst, Int((d * 255).rounded()))
            }
        }
        #expect(worst == 0, "the page shows through the panel at level \(level): \(worst)/255")
    }

    @Test("The Chat and Replay search panels use the panel backdrop, never a second blur")
    func searchPanelsDoNotBlurTwice() throws {
        for path in ["Sources/PrismTool/ChatSearchPanel.swift", "Sources/SnapShotTool/ReplaySearchPanel.swift"] {
            let text = try source(path)
            #expect(text.contains("MiniBoxGlassBackdrop(.panel)"), "\(path) lost the panel backdrop")
            #expect(!text.contains("MiniBoxGlassBackdrop(.popover)"), "\(path) draws a second desktop blur inside the window")
        }
    }
}
