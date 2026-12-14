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

    @Test("Text and icons on the lighter top of the glass still pass R18")
    func topOfTheGlassContrast() {
        let glass = MiniBoxTheme.GlassShell.self
        // Inactive place names sit on the places capsule, under the brightest part of the sheen.
        let pills = glass.backdrop(white: glass.sheenTopOpacity + MainGlassPalette.groupFillOpacity)
        #expect(MiniBoxTheme.wcagContrastRatio(MainGlassPalette.quietSRGB, pills) >= 4.5)
        // Idle strip icons are one step quieter, still at least 3:1 (non-text) on a card of glass under the sheen.
        let strip = glass.backdrop(white: glass.sheenTopOpacity + glass.cardOpacity)
        #expect(MiniBoxTheme.wcagContrastRatio(MiniBoxBarButton.ghostInk(isGlass: true), strip) >= 3)
        // The composer placeholder (faint) on the glass capsule.
        let composer = glass.backdrop(white: glass.composerOpacity)
        #expect(MiniBoxTheme.wcagContrastRatio(MiniBoxTheme.Obsidian.RGB.faint, composer) >= 4.5)
        #expect(MiniBoxTheme.wcagContrastRatio(MiniBoxTheme.Obsidian.RGB.ink, composer) >= 4.5)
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
        #expect(MiniBoxTheme.GlassShell.composerOpacity >= 0.08 && MiniBoxTheme.GlassShell.composerOpacity <= 0.10)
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
