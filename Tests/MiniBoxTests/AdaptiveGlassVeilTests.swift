import AppKit
import ImageIO
import SwiftUI
import Testing
@testable import MiniBoxApp
@testable import MiniBoxCore

/// Option C (Tiago, 2026-12-14): Vidro is clear over a dark desktop and darkens over a light one only as far as text
/// needs 4.5:1. Fosco and Sólido keep their look.
@MainActor @Suite(.serialized)
struct AdaptiveGlassVeilTests {
    static let luminances = [0, 0.25, 0.5, 0.75, 1.0]
    typealias Glass = MiniBoxAdaptiveGlass

    @Test("Every ink keeps 4.5:1 on every glass, at every desktop luminance and step",
          arguments: MiniBoxGlassSurface.allCases)
    func everyInkPasses(_ surface: MiniBoxGlassSurface) {
        for luminance in Self.luminances {
            for step in MiniBoxTransparency.allCases {
                let glass = Glass.veil(desktopLuminance: luminance, level: step.level, surface: surface)
                let grounds = Glass.backgrounds(glass, surface: surface, desktop: Glass.gray(luminance: luminance))
                for ink in Glass.inks(surface) {
                    let worst = grounds.map { MiniBoxTheme.wcagContrastRatio(ink.color, $0) }.min()!
                    #expect(worst >= 4.5, "\(surface) \(step.title) L=\(luminance): \(ink.name) is \(worst):1")
                }
            }
        }
    }

    @Test("Vidro over a black desktop is the glass before bd36c5c")
    func blackDesktopIsTheOldGlass() {
        let window = Glass.veil(desktopLuminance: 0, level: 0, surface: .window)
        #expect(window == MiniBoxGlassVeil(veil: 0, pane: 0))
        #expect(window.paneOpacities(.window) == [0.88, 0.825, 0.79])

        let radar = Glass.veil(desktopLuminance: 0, level: 0, surface: .mainReading)
        #expect(radar == MiniBoxGlassVeil(veil: 0, pane: 0))
        #expect(radar.paneOpacities(.mainReading) == [0, 0, 0])
        #expect(radar.clearLayerOpacity(.mainReading) == 1)

        #expect(Glass.veil(desktopLuminance: 0, level: 0, surface: .mainClear) == MiniBoxGlassVeil(veil: 0, pane: 0))
    }

    @Test("Vidro over a white desktop reads at least as well as today's opaque pane", arguments: MiniBoxGlassSurface.allCases)
    func whiteDesktopBeatsToday(_ surface: MiniBoxGlassSurface) {
        let white = Glass.gray(luminance: 1)
        let today = MiniBoxGlassVeil(veil: 0, pane: surface == .mainClear ? 0 : 1)
        let adaptive = Glass.veil(desktopLuminance: 1, level: 0, surface: surface)
        #expect(Glass.worstRatio(adaptive, surface: surface, desktop: white) >= min(Glass.worstRatio(today, surface: surface, desktop: white), Glass.targetRatio))
        #expect(Glass.worstRatio(adaptive, surface: surface, desktop: white) >= Glass.targetRatio)
    }

    @Test("Fosco and Sólido keep their fixed look over every desktop")
    func frostedAndSolidDoNotMove() {
        for surface in [MiniBoxGlassSurface.window, .mainReading] {
            for luminance in Self.luminances {
                #expect(Glass.veil(desktopLuminance: luminance, level: 0.6, surface: surface) == MiniBoxGlassVeil(veil: 0.6, pane: 1))
                #expect(Glass.veil(desktopLuminance: luminance, level: 1, surface: surface) == MiniBoxGlassVeil(veil: 1, pane: 1))
            }
        }
        for luminance in Self.luminances {
            #expect(Glass.veil(desktopLuminance: luminance, level: 1, surface: .mainClear).veil == 1)
        }
    }

    @Test("A lighter desktop never gets a lighter glass", arguments: MiniBoxGlassSurface.allCases)
    func monotonic(_ surface: MiniBoxGlassSurface) {
        var last = MiniBoxGlassVeil(veil: 0, pane: 0)
        for index in 0...100 {
            let glass = Glass.veil(desktopLuminance: Double(index) / 100, level: 0, surface: surface)
            #expect(glass.veil >= last.veil - 1e-9 && glass.pane >= last.pane - 1e-9, "\(surface) at \(index)%")
            last = glass
        }
    }

    @Test("The veil is no darker than the text needs")
    func leastDarkening() {
        for surface in MiniBoxGlassSurface.allCases {
            for luminance in [0.5, 0.75, 1] {
                let glass = Glass.veil(desktopLuminance: luminance, level: 0, surface: surface)
                guard glass != Glass.base(level: 0, surface: surface) else { continue }
                let lighter = MiniBoxGlassVeil(veil: max(glass.veil - 0.02, 0), pane: glass.veil > 0.02 ? glass.pane : max(glass.pane - 0.02, 0))
                #expect(Glass.worstRatio(lighter, surface: surface, desktop: Glass.gray(luminance: luminance)) < Glass.targetRatio,
                        "\(surface) L=\(luminance) could be lighter than \(glass)")
            }
        }
    }

    @Test("Hysteresis: a wavering luminance never moves the veil; a brighter desktop is taken at once")
    func hysteresis() {
        var gate = MiniBoxGlassHysteresis()
        #expect(gate.accept(0.50) == 0.50)
        for sample in [0.52, 0.48, 0.51, 0.45, 0.42, 0.52] { #expect(gate.accept(sample) == 0.50, "\(sample)") }
        #expect(gate.accept(0.54) == 0.54)
        for sample in [0.50, 0.46, 0.53] { #expect(gate.accept(sample) == 0.54, "\(sample)") }
        #expect(gate.accept(0.40) == 0.40)
        #expect(gate.accept(1.2) == 1)
    }

    // MARK: Wallpaper sampling (synthetic pictures only)

    /// A 16×10 picture: black on the left half, white on the right half.
    static let halves = MiniBoxLuminanceImage(width: 16, height: 10, values: (0..<160).map { $0 % 16 < 8 ? 0 : 1 })

    @Test("The sampler reads only the part of the wallpaper under the window")
    func samplerFollowsTheWindow() {
        let screen = CGSize(width: 1600, height: 1000)
        #expect(MiniBoxWallpaperTone.luminance(of: Self.halves, placement: .fill, screen: screen,
                                               window: CGRect(x: 40, y: 100, width: 600, height: 700)) == 0)
        #expect(MiniBoxWallpaperTone.luminance(of: Self.halves, placement: .fill, screen: screen,
                                               window: CGRect(x: 900, y: 100, width: 600, height: 700)) == 1)
        // Across the seam the bright tenth of the window decides, so white text never sits on an unseen white half.
        #expect(MiniBoxWallpaperTone.luminance(of: Self.halves, placement: .fill, screen: screen,
                                               window: CGRect(x: 400, y: 100, width: 800, height: 700)) == 1)
    }

    @Test("Fit to screen paints the fill color around the picture; fill crops it")
    func placements() {
        let tall = MiniBoxLuminanceImage(width: 10, height: 20, values: Array(repeating: 1, count: 200))
        let screen = CGSize(width: 2000, height: 1000)
        let corner = CGRect(x: 0, y: 0, width: 400, height: 1000)
        #expect(MiniBoxWallpaperTone.luminance(of: tall, placement: .fit(fillLuminance: 0), screen: screen, window: corner) == 0)
        #expect(MiniBoxWallpaperTone.luminance(of: tall, placement: .fill, screen: screen, window: corner) == 1)
        #expect(MiniBoxWallpaperTone.drawnRect(image: tall, placement: .fit(fillLuminance: 0), screen: screen)
                    == CGRect(x: 750, y: 0, width: 500, height: 1000))
        #expect(MiniBoxWallpaperTone.windowRect(CGRect(x: 100, y: 200, width: 300, height: 400),
                                                in: CGRect(x: 0, y: 0, width: 1000, height: 900))
                    == CGRect(x: 100, y: 300, width: 300, height: 400))
    }

    @Test("Appearance wallpapers read the frame of the current look; time-of-day ones read every frame")
    func frames() {
        #expect(MiniBoxWallpaperTone.frameIndexes(count: 1, dark: true) == [0])
        #expect(MiniBoxWallpaperTone.frameIndexes(count: 2, dark: false) == [0])
        #expect(MiniBoxWallpaperTone.frameIndexes(count: 2, dark: true) == [1])
        #expect(MiniBoxWallpaperTone.frameIndexes(count: 16, dark: true) == Array(0..<16))
        #expect(MiniBoxWallpaperTone.fallback(dark: false) == 1)
    }

    @Test("A synthetic picture file is read off disk into luminances")
    func readsAFile() throws {
        let size = 64
        let space = try #require(CGColorSpace(name: CGColorSpace.sRGB))
        let context = try #require(CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                                             bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        context.setFillColor(CGColor(srgbRed: 0, green: 0, blue: 0, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: size / 2, height: size))
        context.setFillColor(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1))
        context.fill(CGRect(x: size / 2, y: 0, width: size / 2, height: size))
        let picture = try #require(context.makeImage())
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("minibox.test.wallpaper.\(UUID()).png")
        let file = try #require(CGImageDestinationCreateWithURL(url as CFURL, "public.png" as CFString, 1, nil))
        CGImageDestinationAddImage(file, picture, nil)
        #expect(CGImageDestinationFinalize(file))
        defer { try? FileManager.default.removeItem(at: url) }
        let images = try #require(MiniBoxWallpaperTone.load(url, dark: false))
        #expect(images.count == 1)
        let screen = CGSize(width: 1000, height: 1000)
        #expect(MiniBoxWallpaperTone.luminance(of: images[0], placement: .fill, screen: screen,
                                               window: CGRect(x: 20, y: 20, width: 400, height: 900)) < 0.01)
        #expect(MiniBoxWallpaperTone.luminance(of: images[0], placement: .fill, screen: screen,
                                               window: CGRect(x: 580, y: 20, width: 400, height: 900)) > 0.99)
    }

    // MARK: Rendered pixels

    /// The model against the real compositor: each glass drawn over a gray desktop of each luminance, with the veil the
    /// math chose for it, keeps every ink at 4.5:1 in the rendered pixels.
    @Test("Rendered glass keeps 4.5:1 over gray desktops of every luminance", arguments: MiniBoxGlassSurface.allCases)
    func renderedPixels(_ surface: MiniBoxGlassSurface) async throws {
        for luminance in Self.luminances {
            let desktop = Glass.gray(luminance: luminance)
            let glass: AnyView = switch surface {
            case .window: AnyView(Color.clear.miniBoxWindowShell())
            case .mainReading: AnyView(MainGlassBackdrop(reading: true).environment(\.mainGlassNativeBlur, false))
            // Chat and Replay text sits on its own cards: the 85% column is the most see-through of them.
            case .mainClear: AnyView(ZStack { MainGlassBackdrop(); MiniBoxTheme.GlassShell.column }.environment(\.mainGlassNativeBlur, false))
            }
            let scene = ZStack { desktop.color; glass }
                .environment(\.miniboxDesktopLuminance, luminance)
                .environment(\.miniboxAppearanceLevel, 0)
            let seen = try await RadarGlassBackgroundTests.pixels(scene, size: NSSize(width: 360, height: 360),
                                                                  at: RadarGlassTextContrastTests.samples)
            for ink in Glass.inks(surface) {
                let worst = seen.map { MiniBoxTheme.wcagContrastRatio(ink.color, .init(r: $0.r, g: $0.g, b: $0.b)) }.min()!
                #expect(worst >= 4.5, "\(surface) L=\(luminance): \(ink.name) is \(worst):1 in rendered pixels")
            }
        }
    }
}
