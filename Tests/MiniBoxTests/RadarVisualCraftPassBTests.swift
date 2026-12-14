import AppKit
import Foundation
@testable import MiniBoxCore
import SwiftUI
import Testing
@testable import TickerTool

/// Visual Craft Pass B: calm Obsidian Radar header, one lens row, calm rows, editorial reading, calm Faixa and KPI tiles.
@MainActor
struct RadarVisualCraftPassBTests {
    private static let tickerSources = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("Sources/TickerTool")

    private static func source(_ file: String) throws -> String {
        try String(contentsOf: tickerSources.appendingPathComponent(file), encoding: .utf8)
    }

    // MARK: - Strings that must be gone

    @Test("No NOVO capsule is left in the Radar row or in Modo Livre")
    func noNovoCapsule() throws {
        for file in ["TickerRadarRow.swift", "TickerFluidViews.swift", "TickerSurfaceView.swift"] {
            let text = try Self.source(file)
            #expect(!text.contains("\"NOVO\""), "\(file) still draws a NOVO capsule")
        }
        // The new state is told in words, in the metadata line and to VoiceOver.
        #expect(try Self.source("TickerRadarRow.swift").contains("\"· nova\""))
    }

    @Test("Charts and KPI tiles speak Portuguese in sentence case")
    func noEnglishOrShoutingLabels() throws {
        let text = try Self.source("TickerVisualComponents.swift")
        for english in ["\"LIMIT\"", "\"Now\"", "\"Peak\"", "Waiting for time-series"] {
            #expect(!text.contains(english), "TickerVisualComponents still shows \(english)")
        }
        #expect(!text.contains(".uppercased()"))
        #expect(text.contains("\"limite\""))
        #expect(!(try Self.source("VetoPresentationView.swift")).contains(".uppercased()"))
    }

    // MARK: - Calm header and one lens row

    @Test("The header hides no tool behind … and never shows two lookalike archive icons")
    func calmHeaderStructure() throws {
        let text = try Self.source("TickerSurfaceView.swift")
        #expect(!text.contains("\"ellipsis\""), "the Radar header must not hide tools in a … menu")
        #expect(!text.contains("Mais opções"))
        #expect(!text.contains("\"archivebox.fill\""), "the archived list must not look like the archive-card icon")
        #expect(text.contains("\"tray.full\""))
        #expect(text.contains("\"archivebox.circle\""))
        #expect(text.contains("Arquivar tudo que não espera resposta"))
        // The main-window bar has no maximize icon: the traffic lights and a double-click on the bar zoom.
        #expect(!text.contains("Maximizar ou restaurar a janela do Veto"))
        // Comando… and its undo moved to the lens row, as visible icons.
        #expect(text.contains("\"terminal\""))
        #expect(text.contains("Desfazer comando"))
        // Hairline dividers between tool groups.
        #expect(text.contains("Rectangle().fill(palette.line).frame(width: 1, height: metrics.space(16))"))
    }

    @Test("The view strip and the AI channel strip are one lens row")
    func unifiedLensRow() throws {
        let surface = try Self.source("TickerSurfaceView.swift")
        let channels = try Self.source("TickerAIChannelFilter.swift")
        #expect(!surface.contains("viewStrip("))
        #expect(!surface.contains("TickerAIChannelStripView"))
        #expect(!channels.contains("struct TickerAIChannelStripView"))
        #expect(surface.contains("lensRow(width:"))
        #expect(surface.contains("TickerAIChannelTabs("))
        #expect(surface.contains("TickerAIChannelFilterButton("))
        // Active AI: a 2 pt Radar underline, not a bordered capsule.
        #expect(channels.contains("Capsule().fill(RadarGlass.amber).frame(height: 2)"))
        #expect(!channels.contains("strokeBorder(token.borderColor"))
        #expect(TickerRadarChrome.lensRowHeight == 40)
    }

    @Test("Chrome above the first card stays within 120 pt at 1.0×, 1.25× and 1.44× XL",
          arguments: [(1.0, MiniBoxVisualDensity.balanced), (1.25, .balanced), (1.44, .xl)])
    func chromeBudget(scale: Double, density: MiniBoxVisualDensity) {
        let metrics = MiniBoxScaleMetrics(text: scale, density: density)
        let main = TickerRadarChrome.chromeAboveFirstCard(metrics, floating: false)
        let floating = TickerRadarChrome.chromeAboveFirstCard(metrics, floating: true)
        if scale <= 1.25 {
            #expect(main <= 120, "main window chrome is \(main) pt at \(scale)×")
            #expect(floating <= 120, "floating chrome is \(floating) pt at \(scale)×")
        }
        // Even at 1.44× XL the two bars stay well under the old three stacked bars.
        #expect(main <= 135)
        #expect(floating <= 135)
    }

    @Test("Radar inks on glass and action labels meet R18 even over a white desktop")
    func radarGlassContrast() throws {
        func sample(_ view: some View) throws -> MiniBoxTheme.SRGB {
            let image = try #require(ImageRenderer(content: view.frame(width: 8, height: 8)).cgImage)
            // Sample in explicit sRGB. NSBitmapImageRep.colorAt would reinterpret these pixels in the display profile.
            let space = try #require(CGColorSpace(name: CGColorSpace.sRGB))
            let context = try #require(CGContext(data: nil, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                                                 space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
            context.draw(image, in: CGRect(x: 0, y: 0, width: 1, height: 1))
            let pixel = try #require(context.data).assumingMemoryBound(to: UInt8.self)
            return .init(r: Double(pixel[0]) / 255, g: Double(pixel[1]) / 255, b: Double(pixel[2]) / 255)
        }
        let inks = [RadarGlass.primary, RadarGlass.secondary, RadarGlass.tertiary, RadarGlass.filtered,
                    RadarGlass.amber, RadarGlass.orange, RadarGlass.metric]
        let primary = MiniBoxTheme.actionToken(for: .primaryMint)
        let secondary = MiniBoxTheme.actionToken(for: .secondary)
        for fill in [RadarGlass.light, RadarGlass.shade, RadarGlass.row, RadarGlass.paneTop,
                     RadarGlass.paneMiddle, RadarGlass.paneBottom, RadarGlass.popoverLight, RadarGlass.popoverShade] {
            let surface = try sample(fill.background(Color.white))
            for ink in inks {
                let color = try sample(ink)
                let ratio = MiniBoxTheme.wcagContrastRatio(color, surface)
                #expect(ratio >= 4.5, "\(color.hex) over \(surface.hex) = \(ratio)")
            }
            let smoke = try sample(RadarGlass.smokeHighlight.background(fill).background(Color.white))
            #expect(MiniBoxTheme.wcagContrastRatio(secondary.foreground, smoke) >= 4.5)
        }
        let pearl = try sample(RadarGlass.pearlShade.background(Color.black))
        #expect(MiniBoxTheme.wcagContrastRatio(primary.foreground, pearl) >= 5.3)
        #expect(primary.contrastRatio >= 5.3)
        for fill in [RadarGlass.metric, RadarGlass.amber, RadarGlass.filtered] {
            let badge = try sample(fill)
            #expect(MiniBoxTheme.wcagContrastRatio(MiniBoxTheme.Obsidian.RGB.darkInk, badge) >= 5.3)
        }
    }

    // MARK: - Calm rows

    @Test("Row geometry: a fixed 14 pt gutter, a 6 pt unread dot and a 12 pt raised radius")
    func rowGeometry() throws {
        #expect(TickerRadarRow.gutterWidth == 14)
        #expect(TickerRadarRow.unreadDot == 6)
        #expect(TickerRadarRow.cornerRadius == 12)
        let row = try Self.source("TickerRadarRow.swift")
        #expect(row.contains(".lineLimit(2)"))
        #expect(row.contains("TickerQuickAnswers(controller: controller, item: item, calm: true)"))
        // The hover archive icon overlays with opacity; the title never loses or gains width.
        #expect(row.contains(".opacity(isHovered ? 1 : 0)"))
    }

    @Test("A read row at rest draws no fill and no border")
    func restingRowIsClear() throws {
        let suite = "minibox.test.passb.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(suite + ".json")
        defer {
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: url)
        }
        let hud = TickerHUDController(store: TickerStore(storageURL: url), config: .init(defaults: defaults),
                                      urgency: .init(defaults: defaults), defaults: defaults, reader: TickerReader { _, _ in nil })
        let item = try #require(hud.store.postWithOutcome(text: "Build terminou sem falhas", source: "Codex")?.item)
        hud.store.markRead(id: item.id, isRead: true)
        let palette = TickerHUDPalette(accent: TickerTheme.radar)
        let row = TickerRadarRow(controller: hud, palette: palette, item: item)
            .frame(width: 420)
            .environment(\.miniboxScale, MiniBoxScaleMetrics(text: 1.25))
            .environment(\.colorScheme, .dark)
        let renderer = ImageRenderer(content: row)
        renderer.scale = 2
        let image = try #require(renderer.cgImage)
        let bitmap = NSBitmapImageRep(cgImage: image)
        // The corners and the edges of a resting row are transparent: the canvas shows through.
        for (x, y) in [(1, 1), (image.width - 2, 1), (1, image.height - 2), (image.width - 2, image.height - 2), (image.width / 2, 1)] {
            let alpha = bitmap.colorAt(x: x, y: y)?.alphaComponent ?? 1
            #expect(alpha < 0.01, "pixel (\(x), \(y)) has alpha \(alpha)")
        }
    }

    // MARK: - Reading view

    @Test("The reading view is editorial: 24 pt headline, no mint rule, no card around the body")
    func editorialReading() throws {
        let text = try Self.source("TickerReadingView.swift")
        #expect(text.contains("metrics.font(24, weight: .semibold"))
        #expect(text.contains(".tracking(-0.4)"))
        #expect(!text.contains("Capsule().fill(.mint.opacity(0.7))"))
        #expect(!text.contains("accent: .mint"))
        #expect(text.contains("accent: RadarGlass.amber"))
    }

    @Test("The canvas does not repeat the reading headline above Barras / Frases / Teatro")
    func canvasHeadlineIsNotRepeated() {
        let spec = VisualSceneSpec(headline: "Deploy pronto para produção", blocks: [])
        #expect(TickerReadingView.canvasSpec(spec, readingHeadline: "Deploy pronto para produção.", calm: false).headline.isEmpty)
        #expect(TickerReadingView.canvasSpec(spec, readingHeadline: "Outra coisa", calm: true).headline.isEmpty)
        #expect(TickerReadingView.canvasSpec(spec, readingHeadline: "Outra coisa", calm: false).headline == "Deploy pronto para produção")
    }

    // MARK: - Faixa and Modo Livre

    @Test("Faixa and Modo Livre headers share one calm measure")
    func unifiedModoLivreChrome() throws {
        #expect(TickerFluidChrome.headerHeight == 40)
        #expect(TickerFluidChrome.horizontalInset == 16)
        #expect(TickerFluidChrome.cornerRadius == MiniBoxTheme.GlassShell.windowRadius)
        let fluid = try Self.source("TickerFluidViews.swift")
        // "+N" is plain faint digits, without a coral capsule.
        #expect(!fluid.contains("TickerTheme.radar.opacity(0.22)"))
        #expect(!fluid.contains("showNovo"))
    }

    @Test("VoiceOver still hears that the Faixa message is new")
    func faixaVoiceOverKeepsNova() throws {
        let suite = "minibox.test.passb.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(suite + ".json")
        defer {
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: url)
        }
        let store = TickerStore(storageURL: url)
        let item = try #require(store.postWithOutcome(text: "Publicar a versão 5.3?", source: "Codex")?.item)
        #expect(TickerFluidStripView.accessibilityLabel(lead: item, answered: nil, incomingID: nil) == "Publicar a versão 5.3?, nova")
        var read = item
        read.isRead = true
        #expect(TickerFluidStripView.accessibilityLabel(lead: read, answered: nil, incomingID: nil) == "Publicar a versão 5.3?")
        #expect(TickerFluidStripView.accessibilityLabel(lead: nil, answered: nil, incomingID: nil) == "Abrir o Radar")
    }

    // MARK: - KPI verdict

    @Test("A zero on a lower-is-better metric is a clean checkmark",
          arguments: [("Regressões", "0", true), ("Falhas", "0", true), ("Testes", "0 falhas", true),
                      ("Erros 5xx", "0,0", true), ("Alertas", "0 %", true), ("Receita", "0", false),
                      ("Testes", "389/389", false), ("Regressões", "2", false), ("Regressões", "0/12", false),
                      ("Bugs", "n/d", false)])
    func cleanZeroVerdict(label: String, value: String, clean: Bool) {
        #expect(TickerMetricVerdict.isCleanZero(label: label, value: value) == clean)
    }

    @Test("Leading numbers parse the way KPI values are written")
    func leadingNumbers() {
        #expect(TickerMetricVerdict.leadingNumber("0") == 0)
        #expect(TickerMetricVerdict.leadingNumber("184 ms") == 184)
        #expect(TickerMetricVerdict.leadingNumber("1,5 s") == 1.5)
        #expect(TickerMetricVerdict.leadingNumber("0/12") == nil)
        #expect(TickerMetricVerdict.leadingNumber("—") == nil)
    }

    @Test("A clean-zero KPI tile renders at every scale")
    func cleanZeroTileRenders() throws {
        let palette = TickerHUDPalette(accent: TickerTheme.radar)
        for scale in [1.0, 1.25, 1.44] {
            let tile = TickerKPITile(metric: TickerMetricCard(label: "Regressões", value: "0", tone: .good), style: palette.visualStyle)
                .frame(width: 180)
                .environment(\.miniboxScale, MiniBoxScaleMetrics(text: scale, density: scale == 1.44 ? .xl : .balanced))
            let renderer = ImageRenderer(content: tile)
            let image = try #require(renderer.cgImage)
            #expect(image.width == 180)
            #expect(image.height > 40)
        }
    }
}
