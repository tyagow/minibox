import Foundation
import Testing
@testable import MiniBoxCore
@testable import TickerTool

/// Theater wears the one window glass (Ajustes › Estilo e tema). Its words stay readable at every step,
/// over the worst desktops: white for light ink, black for the other end.
@Suite("Theater follows the transparency setting")
struct TheaterThemeTests {
    typealias SRGB = MiniBoxTheme.SRGB

    static let light: [(name: String, color: SRGB)] = [
        ("primary", SRGB(r: 1, g: 1, b: 1)),
        ("secondary", MiniBoxTheme.VetoGlass.secondarySRGB),
        ("tertiary", MiniBoxTheaterGlass.stageMuted),
        ("amber number", SRGB(r: 1, g: 0.82, b: 0.55)),
        ("mint metric", SRGB(r: 0.75, g: 0.95, b: 0.92)),
    ]
    /// Coral marks "precisa de você". It sits only on cards, bands and the decision dock, never on the bare window.
    static let coral = ("coral precisa de você", MiniBoxTheme.PlaceAccent.radar)

    @Test("Every Theater ink stays at 4.5:1 or more where it is placed, at every step",
          arguments: MiniBoxTransparency.allCases)
    func contrast(_ step: MiniBoxTransparency) {
        for desktop in [SRGB(r: 1, g: 1, b: 1), SRGB(r: 0, g: 0, b: 0)] {
            for (index, stop) in MiniBoxTheme.VetoGlass.paneStops.enumerated() {
                let window = MiniBoxAppearanceMath.seen(stop.color, opacity: stop.opacity, level: step.level, over: desktop)
                let band = MiniBoxAppearanceMath.blend(MiniBoxTheaterGlass.bandSRGB, over: window, opacity: MiniBoxTheaterGlass.bandOpacity)
                let placements: [(surface: String, seen: SRGB, inks: [(name: String, color: SRGB)])] = [
                    ("window \(index)", window, Self.light),
                    ("card on window \(index)", MiniBoxAppearanceMath.blend(MiniBoxTheaterGlass.cardSRGB, over: window,
                                                                            opacity: MiniBoxTheaterGlass.cardOpacity), Self.light + [Self.coral]),
                    ("band on window \(index)", band, Self.light + [Self.coral]),
                    ("decision dock on window \(index)", MiniBoxAppearanceMath.blend(MiniBoxTheme.PlaceAccent.radar, over: band,
                                                                                     opacity: TheaterDockTint.coral), Self.light + [Self.coral]),
                ]
                for placement in placements {
                    for ink in placement.inks {
                        let ratio = MiniBoxTheme.wcagContrastRatio(ink.color, placement.seen)
                        #expect(ratio >= 4.5, "\(step.title): \(ink.name) on \(placement.surface) over \(desktop.hex) is \(ratio)")
                    }
                }
            }
        }
    }
}
