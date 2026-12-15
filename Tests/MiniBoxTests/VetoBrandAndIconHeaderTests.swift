import SwiftUI
import Testing
@testable import MiniBoxApp
@testable import MiniBoxCore

@MainActor
struct VetoBrandAndIconHeaderTests {
    @Test func displayNames() throws {
        let commands = AppCommands()
        let app = try #require(NSMenu.main(commands: commands).items.first?.submenu)
        #expect(app.title == "Veto")
        #expect(app.items.last?.title == "Sair do Veto")

        let registry = MiniAppRegistry(registerSystemHotkeys: false)
        let entries = MenuEntry.all(registry: registry, commands: commands, update: .idle, version: "v5.2.0", captures: [])
        let titles = entries.map { ActionMenuItem($0).title }
        #expect(titles.contains("Abrir o Veto"))
        #expect(titles.last == "Sair do Veto")

        let data = Data(#"{"tag_name":"v5.2.0","name":"MiniBox v5.2.0","html_url":"https://example.org"}"#.utf8)
        let release = try #require(try GitHubReleaseParser.parseRelease(data: data))
        #expect(release.title == "Veto v5.2.0")
    }

    @Test func headerIconsKeepSquareTargets() throws {
        let tools = HStack(spacing: 4) {
            MiniBoxBarButton(icon: "archivebox", "Arquivar card", keycap: "E") {}
            MiniBoxBarButton(icon: MiniBoxTheaterEntry.symbol, MiniBoxTheaterEntry.title, keycap: MiniBoxTheaterEntry.keycap) {}
            MiniBoxBarButton(icon: "arrow.up.left.and.arrow.down.right", "Maximizar janela do Veto") {}
            MiniBoxBarButton(icon: "pip.fill", "Esconder a janela flutuante", isOn: true) {}
        }
        for scale in [1.0, 1.25, 1.44] {
            let metrics = MiniBoxScaleMetrics(text: scale, density: scale == 1.44 ? .xl : .balanced)
            let renderer = ImageRenderer(content: tools.fixedSize().environment(\.miniboxScale, metrics))
            let image = try #require(renderer.cgImage)
            let side = scale == 1.44 ? 32 : 28
            #expect(image.height == side)
            #expect(image.width == 4 * side + 3 * 4)
        }
    }

    @Test func obsidianInksPassWCAGOnEverySurface() {
        typealias RGB = MiniBoxTheme.Obsidian.RGB
        for ink in RGB.inks {
            for surface in RGB.surfaces {
                let ratio = MiniBoxTheme.wcagContrastRatio(ink.color, surface.color)
                #expect(ratio >= 4.5, "\(ink.name) on \(surface.name) is \(ratio):1")
            }
        }
        #expect(MiniBoxTheme.wcagContrastRatio(RGB.faint, RGB.raised) >= 6.6)
    }

    @Test func obsidianTiersStepUpInLuminance() {
        typealias RGB = MiniBoxTheme.Obsidian.RGB
        let ladder = [RGB.void, RGB.canvas, RGB.elevated, RGB.raised].map(\.relativeLuminance)
        #expect(ladder == ladder.sorted())
        #expect(Set(ladder).count == ladder.count)
        #expect(RGB.void.hex == "#07080B")
        #expect(RGB.canvas.hex == "#0B0D12")
        #expect(RGB.elevated.hex == "#12151C")
        #expect(RGB.raised.hex == "#191D26")
        #expect(RGB.glass.hex == "#0F1117")
        #expect(RGB.faint.hex == "#9AA3B2")
        // The glass sits between the canvas and the cards, so it reads as neutral chrome.
        #expect(RGB.glass.relativeLuminance > RGB.canvas.relativeLuminance)
        #expect(RGB.glass.relativeLuminance < RGB.elevated.relativeLuminance)
        #expect(ObsidianTier.canvas.hasRim == false)
        #expect(ObsidianTier.allCases.filter(\.hasRim).count == 3)
    }

    @Test func spaceAndRadiusScales() {
        #expect([MiniBoxTheme.Space.s1, MiniBoxTheme.Space.s2, MiniBoxTheme.Space.s3,
                 MiniBoxTheme.Space.s4, MiniBoxTheme.Space.s5, MiniBoxTheme.Space.s6] == [4, 8, 12, 16, 24, 32])
        #expect([MiniBoxTheme.Radius.small, MiniBoxTheme.Radius.control, MiniBoxTheme.Radius.card,
                 MiniBoxTheme.Radius.panel, MiniBoxTheme.Radius.floating] == [6, 8, 12, 16, 22])
    }

    @Test func ghostHeaderButtonsDrawNoBoxAtRest() throws {
        let metrics = MiniBoxScaleMetrics()
        let renderer = ImageRenderer(content:
            MiniBoxBarButton(icon: "archivebox", "Arquivar card") {}
                .fixedSize()
                .environment(\.miniboxScale, metrics)
        )
        renderer.scale = 1
        let image = try #require(renderer.cgImage)
        #expect(image.width == 28 && image.height == 28)
        // The corners sit outside the icon: a ghost button leaves them fully transparent.
        let alpha = try #require(Self.alpha(of: image, at: [(1, 1), (26, 1), (1, 26), (26, 26), (14, 1), (1, 14)]))
        #expect(alpha.allSatisfy { $0 == 0 }, "corner alpha \(alpha)")
    }

    @Test func surfacesAndDividersRender() throws {
        let view = VStack(spacing: 8) {
            HStack(spacing: 8) { MiniBoxUnreadDot(); MiniBoxBarDivider() }
            ForEach(ObsidianTier.allCases, id: \.self) { tier in
                Text("Obsidian").padding(12).obsidianSurface(tier)
            }
        }
        .padding(16)
        let image = try #require(ImageRenderer(content: view).cgImage)
        #expect(image.width > 0 && image.height > 0)
        let dot = try #require(ImageRenderer(content: MiniBoxUnreadDot()).cgImage)
        #expect(dot.width == 6 && dot.height == 6)
        let divider = try #require(ImageRenderer(content: MiniBoxBarDivider()).cgImage)
        #expect(divider.width == 1 && divider.height == 16)
    }

    private static func alpha(of image: CGImage, at points: [(Int, Int)]) -> [UInt8]? {
        let width = image.width, height = image.height
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        let drawn: Bool = pixels.withUnsafeMutableBytes { buffer in
            guard let context = CGContext(
                data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8,
                bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            ) else { return false }
            context.clear(CGRect(x: 0, y: 0, width: width, height: height))
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        guard drawn else { return nil }
        return points.map { pixels[($0.1 * width + $0.0) * 4 + 3] }
    }
}
