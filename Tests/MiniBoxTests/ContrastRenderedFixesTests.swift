import Testing
@testable import MiniBoxCore

/// Deterministic checks for the tokens the rendered-pixel audit (W15K, `RenderedContrastAuditTests`) changed. No rendering.
struct ContrastRenderedFixesTests {
    typealias SRGB = MiniBoxTheme.SRGB

    /// The idle send button: dark ink on the mint at `sendIdleOpacity`, over the composer's darkest ground (the composer
    /// color opaque, as Sólido draws it) and over the composer seen against a white desktop at Vidro.
    @Test func idleSendKeepsContrast() {
        let shell = MiniBoxTheme.GlassShell.self
        let ink = MiniBoxTheme.Obsidian.RGB.darkInk
        let darkest = shell.selectedSRGB
        let overWhite = MiniBoxAppearanceMath.blend(shell.selectedSRGB, over: .gray(1), opacity: shell.composerOpacity)
        for ground in [darkest, overWhite] {
            let plate = MiniBoxAppearanceMath.blend(shell.sendSRGB, over: ground, opacity: shell.sendIdleOpacity)
            #expect(MiniBoxTheme.wcagContrastRatio(ink, plate) >= 5.0, "idle send on \(ground.hex) is \(MiniBoxTheme.wcagContrastRatio(ink, plate)):1")
        }
    }

    /// The selected tool of a dock (the diagram's lens pill): its accent title keeps 4.5:1 on the card-backed wash over the
    /// lightest grounds it meets: the Sólido stage, the Theater card and a white desktop seen through Vidro.
    @Test func selectedDockToolKeepsContrast() {
        let accents: [SRGB] = [MiniBoxTheme.PlaceAccent.chat, .init(r: 0.82, g: 0.66, b: 1.0), MiniBoxTheme.PlaceAccent.snapshot,
                               MiniBoxTheme.PlaceAccent.radar]
        let behind: [SRGB] = [MiniBoxTheaterGlass.stageTop, MiniBoxTheaterGlass.stageMiddle, .gray(1)]
        for accent in accents {
            for ground in behind {
                let ratio = MiniBoxTheme.wcagContrastRatio(accent, MiniBoxToolDock.selectedGround(accent: accent, behind: ground))
                #expect(ratio >= 4.5, "accent \(accent.hex) over \(ground.hex): \(ratio):1")
            }
        }
    }
}
