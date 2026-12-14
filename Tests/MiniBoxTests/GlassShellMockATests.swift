import SwiftUI
import Testing
@testable import MiniBoxApp
@testable import MiniBoxCore
@testable import PrismTool
@testable import TickerTool

/// Mock A (Crystal Glass): one sheet of glass, no band or line under the bar, and one translucent capsule to write in.
@MainActor
@Suite("Glass shell matches Mock A")
struct GlassShellMockATests {
    private static func source(_ path: String) throws -> String {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        return try String(contentsOf: root.appendingPathComponent(path), encoding: .utf8)
    }

    private static var shell: EnvironmentValues {
        var values = EnvironmentValues()
        values.miniboxIsGlassShell = true
        return values
    }

    @Test("R18 on a pure white desktop even if the native blur provides no darkening")
    func whiteDesktopContrast() throws {
        let glass = MiniBoxTheme.GlassShell.self
        // Render the actual fills at the peak of the sheen. No assumed HUD gray or text shadow credit.
        func background(_ fill: Color) throws -> MiniBoxTheme.SRGB {
            let layers = ZStack { Color.white; glass.tint; Color.white.opacity(glass.sheenTopOpacity); fill }
                .frame(width: 8, height: 8)
            let bitmap = NSBitmapImageRep(cgImage: try #require(ImageRenderer(content: layers).cgImage))
            let rgb = try #require(bitmap.colorAt(x: 4, y: 4)?.usingColorSpace(.sRGB))
            return .init(r: rgb.redComponent, g: rgb.greenComponent, b: rgb.blueComponent)
        }
        for fill in [glass.card, glass.selected, glass.composer] {
            let surface = try background(fill)
            for ink in MiniBoxTheme.Obsidian.RGB.inks {
                let ratio = MiniBoxTheme.wcagContrastRatio(ink.color, surface)
                #expect(ratio >= 4.5, "\(ink.name) on \(surface.hex) is \(ratio)")
            }
            #expect(MiniBoxTheme.wcagContrastRatio(MiniBoxBarButton.ghostInk(isGlass: true), surface) >= 3)
        }
        let column = try background(glass.column)
        #expect(MiniBoxTheme.wcagContrastRatio(MiniBoxTheme.Obsidian.RGB.muted, column) >= 4.5)
        let pills = try background(MainGlassPalette.groupFill)
        #expect(MiniBoxTheme.wcagContrastRatio(MainGlassPalette.quietSRGB, pills) >= 4.5)
    }

    @Test("Standalone windows keep their solid composer and muted idle icons")
    func standaloneKeepsSolidLook() {
        #expect(MiniBoxBarButton.ghostInk(isGlass: false) == MiniBoxTheme.Obsidian.RGB.muted)
        #expect(ChatStyle.elevated.resolve(in: EnvironmentValues()) == ChatStyle.elevatedSRGB.color)
        #expect(ChatStyle.raisedOnGlass.resolve(in: EnvironmentValues()) == ChatStyle.raised)
    }

    @Test("Inside the shell the Chat composer and its pills are glass")
    func chatComposerIsGlass() {
        #expect(ChatStyle.elevated.resolve(in: Self.shell) == MiniBoxTheme.GlassShell.composer)
        #expect(ChatStyle.raisedOnGlass.resolve(in: Self.shell) == MiniBoxTheme.GlassShell.selected)
        #expect(MiniBoxTheme.GlassShell.composerOpacity < 1)
    }

    @Test("No band and no divider: the bar, the Radar strip and the Radar reply field")
    func noBandsOrDividers() throws {
        let window = try Self.source("Sources/MiniBoxApp/MainWindowView.swift")
        #expect(!window.contains("Rectangle().fill(MainGlassPalette.hairline)"))
        #expect(window.contains(".miniBoxWindowDragHandle(zoomOnDoubleClick: true)"))

        let radar = try Self.source("Sources/TickerTool/TickerSurfaceView.swift")
        #expect(radar.contains("Rectangle().fill(merged ? Color.clear : palette.line)"))
        #expect(!radar.contains("glass: Color.white.opacity(0.04)"))
        #expect(radar.contains("if !isGlass { Rectangle().fill(palette.specular)"))

        let dock = try Self.source("Sources/TickerTool/TickerDock.swift")
        #expect(dock.contains("@Environment(\\.miniboxIsGlassShell)"))
        #expect(dock.contains("MiniBoxTheme.GlassShell.composer"))

        let composer = try Self.source("Sources/PrismTool/ChatComposer.swift")
        #expect(composer.contains("MiniBoxTheme.GlassShell.composerRim"))
    }

    @Test("The Radar strip keeps the same height, so the first card does not move")
    func stripHeightUnchanged() {
        let metrics = MiniBoxScaleMetrics(text: 1.25, density: .balanced)
        #expect(TickerRadarChrome.chromeAboveFirstCard(metrics, floating: false, glass: true) == metrics.controlHeight(44) + 1)
    }
}
