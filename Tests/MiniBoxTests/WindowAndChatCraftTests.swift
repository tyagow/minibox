import AppKit
import SwiftUI
import Testing
@testable import MiniBoxApp
@testable import MiniBoxCore
@testable import PrismTool
@testable import TickerTool

@MainActor
@Suite("Craft Pass C1 & C5 — Obsidian Window Rail & Calm Chat Composer")
struct WindowAndChatCraftTests {
    @Test("Glass shell palette: dark-ink badges, and a smoked veil light enough for the desktop to glow through")
    func glassPaletteHexTokens() {
        #expect(MainGlassPalette.darkroomSRGB.hex == "#050507")
        #expect(MainGlassPalette.darkInkSRGB.hex == "#071013")
        // Mock A: frosted dark glass, not an opaque wall. The old 0.86 darkroom veil hid the desktop.
        #expect(MainGlassPalette.veilOpacity == MiniBoxTheme.GlassShell.tintOpacity)
        #expect(MainGlassPalette.veilOpacity >= 0.4 && MainGlassPalette.veilOpacity <= 0.5)
        #expect(MiniBoxTheme.GlassShell.tintSRGB.hex == MiniBoxTheme.SRGB(r: 0.055, g: 0.068, b: 0.095).hex)
    }

    @Test("Text on the glass shell passes R18 over the brightest blur, on the glass, a card and a selected card")
    func glassShellContrastPassesR18() {
        let surfaces = [MiniBoxTheme.GlassShell.backdrop(),
                        MiniBoxTheme.GlassShell.backdrop(white: MiniBoxTheme.GlassShell.cardOpacity),
                        MiniBoxTheme.GlassShell.backdrop(white: MiniBoxTheme.GlassShell.selectedOpacity)]
        for surface in surfaces {
            for ink in MiniBoxTheme.Obsidian.RGB.inks {
                let ratio = MiniBoxTheme.wcagContrastRatio(ink.color, surface)
                #expect(ratio >= 4.5, "\(ink.name) on \(surface.hex) is \(ratio)")
            }
            #expect(MiniBoxTheme.wcagContrastRatio(MainGlassPalette.quietSRGB, surface) >= 4.5)
        }
    }

    @Test("Pages paint nothing inside the glass shell and keep their solid canvas alone")
    func glassAwareFillFollowsTheShell() {
        var alone = EnvironmentValues()
        var shell = EnvironmentValues()
        shell.miniboxIsGlassShell = true
        alone.miniboxIsGlassShell = false
        let canvas = MiniBoxGlassAwareFill.miniboxPageCanvas
        #expect(canvas.resolve(in: alone) == MiniBoxTheme.Obsidian.canvas)
        #expect(canvas.resolve(in: shell) == .clear)
        let card = MiniBoxGlassAwareFill(solid: .red, glass: MiniBoxTheme.GlassShell.card)
        #expect(card.resolve(in: shell) == MiniBoxTheme.GlassShell.card)
        #expect(EnvironmentValues().miniboxIsGlassShell == false)
    }

    @Test("The opaque page walls are gone from the pages inside the main window")
    func noOpaqueWallsInsideTheShell() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        func source(_ path: String) throws -> String { try String(contentsOf: root.appendingPathComponent(path), encoding: .utf8) }
        let snapshot = try source("Sources/SnapShotTool/SnapShotPage.swift")
        let radar = try source("Sources/TickerTool/TickerSurfaceView.swift")
        let settings = try source("Sources/MiniBoxApp/Settings/SettingsHome.swift")
        let bar = try source("Sources/MiniBoxCore/MiniBoxPlaceBar.swift")
        #expect(!snapshot.contains(".background(Ink.canvas)"))
        #expect(!radar.contains(".background(palette.canvas)"))
        #expect(!settings.contains(".background(SettingsLook.canvas)"))
        #expect(!bar.contains(".background(MiniBoxTheme.Obsidian.canvas)"))
        let window = try source("Sources/MiniBoxApp/MainWindowView.swift")
        #expect(window.contains(".environment(\\.miniboxIsGlassShell, true)"))
        #expect(window.contains("GlassVibrancy(material: .hudWindow)"))
    }

    @Test("Radar inside the glass shell keeps one 44 pt strip above the first card")
    func radarOneStrip() {
        for (text, density) in [(1.0, MiniBoxVisualDensity.balanced), (1.25, .balanced), (1.44, .xl)] {
            let metrics = MiniBoxScaleMetrics(text: text, density: density)
            let glass = TickerRadarChrome.chromeAboveFirstCard(metrics, floating: false, glass: true)
            let stacked = TickerRadarChrome.chromeAboveFirstCard(metrics, floating: false)
            #expect(glass == metrics.controlHeight(44) + 1)
            #expect(glass < stacked)
        }
    }

    @Test("Glass pill badges and quiet pill text pass R18 WCAG contrast")
    func glassBadgeContrastPassesR18() {
        let coralRatio = MiniBoxTheme.wcagContrastRatio(MainGlassPalette.darkInkSRGB, MainGlassPalette.badgeCoralSRGB)
        let amberRatio = MiniBoxTheme.wcagContrastRatio(MainGlassPalette.darkInkSRGB, MainGlassPalette.badgeAmberSRGB)
        #expect(coralRatio >= 5.3)
        #expect(amberRatio >= 5.3)
        #expect(MiniBoxTheme.wcagContrastRatio(MainGlassPalette.quietSRGB, MainGlassPalette.darkroomSRGB) >= 4.5)
    }

    @Test("Glass bar is 44 pt at 100% and grows a little with large text")
    func glassBarHeight() {
        #expect(MainGlassPalette.barHeight(MiniBoxScaleMetrics(text: 1, density: .balanced)) == 44)
        #expect(MainGlassPalette.barHeight(MiniBoxScaleMetrics(text: 1.44, density: .xl)) <= 56)
    }

    @Test("Window buttons sit centered on the 44 pt glass bar, 14 pt in and 20 pt apart")
    func trafficLightsCentered() {
        let size = NSSize(width: 14, height: 16)
        let close = MainWindowController.trafficLightOrigin(index: 0, buttonSize: size, superviewHeight: 44)
        let zoom = MainWindowController.trafficLightOrigin(index: 2, buttonSize: size, superviewHeight: 44)
        #expect(close == NSPoint(x: 14, y: 14))
        #expect(zoom.x == 54)
        #expect(MainWindowController.trafficLightBarHeight == 44)
        // A taller bar for large text moves the buttons down with its centre.
        let tall = MainWindowController.trafficLightOrigin(index: 0, buttonSize: size, superviewHeight: 54, barHeight: 54)
        #expect(tall.y == 19)
    }

    @Test("C5 chat palette matches unified Obsidian surfaces and passes WCAG contrast")
    func chatPaletteAndContrast() {
        #expect(ChatStyle.voidSRGB.hex == "#07080B")
        #expect(ChatStyle.canvasSRGB.hex == "#0B0D12")
        #expect(ChatStyle.elevatedSRGB.hex == "#12151C")
        #expect(ChatStyle.raisedSRGB.hex == "#191D26")
        #expect(ChatStyle.inkSRGB.hex == "#EDF1F7")
        #expect(ChatStyle.mutedSRGB.hex == "#B6BECB")
        #expect(ChatStyle.faintSRGB.hex == "#9AA3B2")
        #expect(ChatStyle.darkInkSRGB.hex == "#071013")

        #expect(MiniBoxTheme.wcagContrastRatio(ChatStyle.inkSRGB, ChatStyle.elevatedSRGB) >= 10.0)
        #expect(MiniBoxTheme.wcagContrastRatio(ChatStyle.inkSRGB, ChatStyle.raisedSRGB) >= 10.0)
        #expect(MiniBoxTheme.wcagContrastRatio(ChatStyle.mutedSRGB, ChatStyle.canvasSRGB) >= 8.0)
        #expect(MiniBoxTheme.wcagContrastRatio(ChatStyle.faintSRGB, ChatStyle.canvasSRGB) >= 6.0)
    }

    @Test("C5 active send button accent colors strictly pass R18 WCAG contrast with darkInk")
    func sendButtonModeContrastPassesR18() {
        let modeSRGBs: [(PrismChatMode, MiniBoxTheme.SRGB)] = [
            (.fast, .init(r: 1.0, g: 0.80, b: 0.38)),
            (.web, .init(r: 0.46, g: 0.77, b: 1.0)),
            (.visual, .init(r: 0.82, g: 0.66, b: 1.0)),
            (.deep, .init(r: 0.42, g: 0.88, b: 0.74))
        ]
        for (mode, bg) in modeSRGBs {
            let ratio = MiniBoxTheme.wcagContrastRatio(ChatStyle.darkInkSRGB, bg)
            #expect(ratio >= 5.3, "Mode \(mode.rawValue) send button contrast \(ratio) below R18")
        }
    }

    @Test("C5 composer action groups keep every control visible, tooltipped, and free of duplicate fast chip")
    func composerActionGroupsContract() {
        let coordinator = ChatCoordinator()
        let view = ChatView(chat: coordinator, window: coordinator.main)
        let groups = view.composerActionGroups

        #expect(groups.count == 3)
        #expect(groups[0].map(\.id) == ["mode.fast", "mode.web", "mode.visual", "mode.deep"])
        #expect(groups[1].map(\.id) == ["folder", "skills", "memory", "instructions"])
        #expect(groups[2].map(\.id).prefix(3) == ["clipboard", "file", "shortcuts"])

        // Default fast mode stays calm (no duplicate amber chip beside the unified model/tier pill).
        let fastItem = groups[0].first { $0.id == "mode.fast" }
        #expect(fastItem?.isOn == true)
        #expect(fastItem?.calmWhenOn == true)

        // Every control has a non-empty tooltip & accessibility title.
        for item in groups.joined() {
            #expect(!item.title.isEmpty)
            #expect(!item.helpText.isEmpty)
        }
    }

    @Test("C5 ephemeral chat hides persistent memory and screen capture controls")
    func ephemeralComposerActionGroups() {
        let coordinator = ChatCoordinator()
        coordinator.openAnonymous(in: coordinator.main)
        let view = ChatView(chat: coordinator, window: coordinator.main)
        let ids = Set(view.composerActionGroups.joined().map(\.id))

        #expect(!ids.contains("memory"))
        #expect(!ids.contains("capture"))
        #expect(ids.contains("folder"))
        #expect(ids.contains("clipboard"))
        #expect(ids.contains("file"))
    }
}
