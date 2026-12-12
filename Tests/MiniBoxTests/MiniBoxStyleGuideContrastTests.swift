import Foundation
import MiniBoxCore
import Testing

@Suite("MiniBox Style Guide & WCAG 2.1 Contrast (R18 · UI-CONTRAST-001)")
struct MiniBoxStyleGuideContrastTests {
    @Test("Every semantic ActionRole token passes WCAG AA (>= 4.5:1) and high-stakes targets")
    func allActionTokensMeetWCAGContrastFloor() {
        for role in MiniBoxTheme.ActionRole.allCases {
            let token = MiniBoxTheme.actionToken(for: role)
            #expect(
                token.contrastRatio >= 4.5,
                "ActionRole.\(role.rawValue) (\(token.foreground.hex) on \(token.background.hex)) must be >= 4.5:1, got \(token.contrastRatio)"
            )
        }
        #expect(MiniBoxTheme.actionToken(for: .primary).contrastRatio >= 5.3)
        #expect(MiniBoxTheme.actionToken(for: .primaryMint).contrastRatio >= 9.9)
        #expect(MiniBoxTheme.actionToken(for: .destructive).contrastRatio >= 7.0)
        #expect(MiniBoxTheme.actionToken(for: .destructiveSolid).contrastRatio >= 6.4)
        #expect(MiniBoxTheme.actionToken(for: .secondary).contrastRatio >= 11.0)
        #expect(MiniBoxTheme.actionToken(for: .warning).contrastRatio >= 9.5)
        #expect(MiniBoxTheme.actionToken(for: .positive).contrastRatio >= 9.0)
    }

    @Test("Obsidian CSS variables export every contrast-safe surface and ink token")
    func obsidianCSSVariablesAreComplete() {
        let css = MiniBoxTheme.obsidianCSSVariables
        for token in [
            "--mb-bg:",
            "--mb-card:",
            "--mb-fg:",
            "--mb-muted:",
            "--mb-primary-bg: #C7331F;",
            "--mb-primary-fg: #FFFFFF;",
            "--mb-mint-bg: #34D399;",
            "--mb-mint-fg: #071013;",
            "--mb-destructive-bg: #2E1115;",
            "--mb-destructive-fg: #FF8A93;",
            "--mb-destructive-solid-bg: #B91C1C;",
            "--mb-destructive-solid-fg: #FFFFFF;",
            "--mb-warning-bg:",
            "--mb-positive-bg:"
        ] {
            #expect(css.contains(token), "Missing CSS token \(token)")
        }
    }
}
