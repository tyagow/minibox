import AppKit
import SwiftUI
import Testing
@testable import MiniBoxCore
@testable import TickerTool

/// Tiago, build 284: "o fundo ficou cinza ao invés de transparente". The floating Radar painted an opaque
/// `Obsidian.canvas` page. Every Radar place must be glass: drawn over a magenta backdrop, the backdrop shows through.
@MainActor @Suite(.serialized)
struct RadarGlassBackgroundTests {
    /// Draws the view over pure magenta in a real window and returns the pixel at a share of its size.
    static func pixels(_ view: some View, size: NSSize, at shares: [CGPoint]) async throws -> [(r: Double, g: Double, b: Double)] {
        _ = NSApplication.shared
        let scene = ZStack { Color(red: 1, green: 0, blue: 1); view }
            .frame(width: size.width, height: size.height)
            .environment(\.miniboxShellNativeBlur, false)
            .environment(\.colorScheme, .dark)
        let host = NSHostingView(rootView: scene)
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        defer { window.contentView = nil; window.close() }
        for _ in 0..<3 {
            host.layoutSubtreeIfNeeded()
            try await Task.sleep(for: .milliseconds(40))
        }
        let rep = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: rep)
        return try shares.map { share in
            let color = try #require(rep.colorAt(x: Int(CGFloat(rep.pixelsWide) * share.x), y: Int(CGFloat(rep.pixelsHigh) * share.y))?
                .usingColorSpace(.sRGB))
            return (color.redComponent, color.greenComponent, color.blueComponent)
        }
    }

    /// Spread over the window, so text and icons cannot hide the background at every point.
    static let samples = [CGPoint(x: 0.5, y: 0.93), CGPoint(x: 0.12, y: 0.62), CGPoint(x: 0.88, y: 0.62),
                          CGPoint(x: 0.3, y: 0.82), CGPoint(x: 0.7, y: 0.82)]

    /// Magenta behind navy glass: red and blue both above green. Opaque Obsidian, white ink and gray are neutral.
    /// The pane lets about 8% of the desktop through at Vidro, the most that keeps 4.5:1 over white (RadarGlassTextContrastTests).
    static func showsBackdrop(_ c: (r: Double, g: Double, b: Double)) -> Bool { c.r > c.g + 0.03 && c.b > c.g + 0.08 }

    private static func radar(place: TickerRadarPlace) throws -> (TickerHUDController, () -> Void) {
        let suite = "minibox.test.radar-glass.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(suite + ".json")
        let hud = TickerHUDController(store: TickerStore(storageURL: url), config: .init(defaults: defaults),
                                      urgency: .init(defaults: defaults), place: place, defaults: defaults)
        return (hud, {
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: url)
        })
    }

    @Test("The floating Radar is translucent navy glass in every view, empty state included",
          arguments: [TickerHUDPresentation.list, .recap, .focus, .columns])
    func floatingRadarIsGlass(_ view: TickerHUDPresentation) async throws {
        let (hud, cleanup) = try Self.radar(place: .floating)
        defer { cleanup() }
        hud.layout.view = view
        #expect(hud.store.activeItems.isEmpty)
        let size = NSSize(width: 730, height: 650)
        let colors = try await Self.pixels(TickerSurfaceView(controller: hud), size: size, at: Self.samples)
        // An opaque Obsidian page reads (11, 13, 18) everywhere: no magenta behind it can show.
        #expect(colors.filter(Self.showsBackdrop).count >= 3, "The floating Radar paints an opaque page in \(view): \(colors)")
    }

    @Test("Inside the main window the Radar paints nothing: the main window's glass is behind it")
    func mainRadarPaintsNothing() async throws {
        let (hud, cleanup) = try Self.radar(place: .main)
        defer { cleanup() }
        let colors = try await Self.pixels(TickerSurfaceView(controller: hud).environment(\.miniboxIsGlassShell, true),
                                           size: NSSize(width: 900, height: 640), at: Self.samples)
        #expect(colors.filter { $0.r > 0.8 && $0.b > 0.8 && Self.showsBackdrop($0) }.count >= 3, "The Radar place paints over the main window glass: \(colors)")
    }

    @Test("Every floating window rounds like the main window")
    func shellTokens() {
        #expect(MiniBoxWindowShell.radius == MiniBoxTheme.GlassShell.windowRadius)
        #expect(MiniBoxWindowLayout.cornerRadius == MiniBoxTheme.GlassShell.windowRadius)
    }
}
