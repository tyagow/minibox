import AppKit
import SwiftUI
import Testing
@testable import MiniBoxApp
@testable import MiniBoxCore
@testable import TickerTool

/// Text the Radar draws straight on the glass (the Foco hint, "Vale saber", section names, empty states, the
/// Caminhos and Filtro labels) keeps 4.5:1 at Vidro, Fosco and Sólido over a white desktop, in both windows (R18).
@MainActor @Suite(.serialized)
struct RadarGlassTextContrastTests {
    /// Every ink the Radar uses for text outside a card.
    static let inks: [(name: String, color: Color)] = [
        ("primary", RadarGlass.primary), ("secondary", RadarGlass.secondary), ("tertiary", RadarGlass.tertiary),
        ("filtered", RadarGlass.filtered), ("amber", RadarGlass.amber), ("orange", RadarGlass.orange),
        ("metric", RadarGlass.metric),
    ]

    /// Top, middle and bottom of the pane gradient, at the left, center and right.
    static let samples = [0.04, 0.5, 0.96].flatMap { y in [0.1, 0.5, 0.9].map { CGPoint(x: $0, y: y) } }

    static func srgb(_ color: Color) throws -> MiniBoxTheme.SRGB {
        let ns = try #require(NSColor(color).usingColorSpace(.sRGB))
        return .init(r: ns.redComponent, g: ns.greenComponent, b: ns.blueComponent)
    }

    /// The worst ratio of each ink over the sampled glass.
    static func worst(_ glass: some View) async throws -> [(name: String, ratio: Double)] {
        let seen = try await RadarGlassBackgroundTests.pixels(ZStack { Color.white; glass },
                                                              size: NSSize(width: 360, height: 360), at: samples)
        return try inks.map { ink in
            let color = try srgb(ink.color)
            return (ink.name, seen.map { MiniBoxTheme.wcagContrastRatio(color, .init(r: $0.r, g: $0.g, b: $0.b)) }.min()!)
        }
    }

    @Test("Radar text on the glass keeps 4.5:1 over a white desktop at every step, in both windows",
          arguments: MiniBoxTransparency.allCases)
    func whiteDesktop(_ step: MiniBoxTransparency) async throws {
        let windows: [(String, AnyView)] = [
            ("destacado", AnyView(Color.clear.miniBoxWindowShell())),
            ("janela principal", AnyView(MainGlassBackdrop(reading: MainGlassBackdrop.readsOnPane(.radar))
                .environment(\.mainGlassNativeBlur, false))),
        ]
        for (name, glass) in windows {
            for ink in try await Self.worst(glass.environment(\.miniboxAppearanceLevel, step.level)) {
                #expect(ink.ratio >= 4.5, "\(step.title), \(name): \(ink.name) is \(ink.ratio):1 over a white desktop")
            }
        }
    }

    @Test("The clear glass drawn for a dark desktop fails over a white one, so the veil must follow the desktop")
    func clearGlassWouldFail() async throws {
        let clear = MainGlassBackdrop().environment(\.mainGlassNativeBlur, false)
            .environment(\.miniboxDesktopLuminance, 0)
            .environment(\.miniboxAppearanceLevel, MiniBoxTransparency.glass.level)
        let secondary = try #require(try await Self.worst(clear).first { $0.name == "secondary" })
        #expect(secondary.ratio < 4.5)
        #expect(MainGlassBackdrop.readsOnPane(.radar))
        #expect(!MainGlassBackdrop.readsOnPane(.chat))
    }
}
