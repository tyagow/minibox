import AppKit
import SwiftUI
import Testing
import MiniBoxCore
import PrismTool
@testable import TickerTool

@MainActor @Suite("Fluid typography and split layout")
struct MiniBoxDisplayScaleTests {
    @Test("Popover widths grow with text and stop at each size's cap")
    func popoverWidths() {
        for (size, base) in [(MiniBoxPopoverSize.compact, CGFloat(340)), (.standard, 440.0), (.studio, 520.0)] {
            let widths = (75...200).map { size.width(for: .init(text: Double($0) / 100)) }
            #expect(widths == widths.sorted())
            #expect(widths[0] < base && widths[25] == base && widths[26] > base)
            #expect(widths[125] == base + 100)
        }
    }

    @Test("Text follows the reading scale and keeps its design; glyphs follow the density")
    func typeScale() {
        let big = MiniBoxScaleMetrics(text: 1.44, density: .xl)
        #expect(MiniBoxScaleMetrics().font(11, weight: .semibold) == .system(size: 11, weight: .semibold, design: .default))
        #expect(big.font(11, weight: .semibold, design: .monospaced) == .system(size: 11 * 1.44, weight: .semibold, design: .monospaced))
        #expect(big.font(12, design: .rounded) != .system(size: 12, design: .rounded))
        #expect(MiniBoxScaleMetrics(text: 1.44).iconFont(13, weight: .bold) == .system(size: 13, weight: .bold, design: .default))
        #expect(big.iconFont(13, weight: .bold) == .system(size: 13 * 1.35, weight: .bold, design: .default))
    }

    @Test("One preference scales every window and survives a restart")
    func preference() throws {
        let suite = "minibox.scale.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let config = TickerConfigStore(defaults: defaults)
        let scale = config.displayScale
        #expect(scale.metrics == .init())
        scale.set(readingScale: 1.274, density: .spacious, autoScaleWithWindow: true)
        #expect(config.readingScale == 1.274)
        config.readingScale = 1.25
        let reloaded = MiniBoxDisplayScale(defaults: defaults)
        #expect(reloaded.preference == .init(readingScale: 1.25, density: .spacious, autoScaleWithWindow: true))
        #expect(reloaded.metrics(boost: 1.1) == .init(text: 1.25 * 1.1, density: .spacious))
        #expect(reloaded.metrics.space(10) == 10 * 1.18)
        #expect(reloaded.metrics.controlHeight(40) > 40)
        reloaded.set(autoScaleWithWindow: false)
        #expect(reloaded.metrics(boost: 1.1) == reloaded.metrics)
        reloaded.set(readingScale: 1.9, persist: false)
        #expect(MiniBoxDisplayScale(defaults: defaults).preference.readingScale == 1.25)
        let markdown = PrismAttributedMarkdownBuilder.build(from: "Texto", fontScale: 1.65)
        let font = try #require(markdown.attribute(.font, at: 0, effectiveRange: nil) as? NSFont)
        #expect(abs(font.pointSize - 22.275) < 0.01)
    }

    @Test("The first run carries over the old preferences and leaves them in place for a rollback")
    func migration() throws {
        let suite = "minibox.scale.migration.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set(1.15, forKey: "minibox.ticker.readingScale")
        #expect(MiniBoxDisplayScale(defaults: defaults).preference == .init(readingScale: 1.15))
        let scoped = Data(#"["ticker",{"readingScale":1.6,"density":"compact"},"global",{"readingScale":1.25,"autoScaleWithWindow":true}]"#.utf8)
        defaults.set(scoped, forKey: "minibox.core.displayScale")
        let migrated = MiniBoxDisplayScale(defaults: defaults)
        #expect(migrated.preference == .init(readingScale: 1.25, density: .compact, autoScaleWithWindow: true))
        migrated.set(readingScale: 1.4)
        #expect(MiniBoxDisplayScale(defaults: defaults).preference.readingScale == 1.4)
        #expect(defaults.data(forKey: "minibox.core.displayScale") == scoped)
    }

    @Test("Invalid values are bounded and split ratios survive independent resize and reload")
    func bounds() throws {
        let suite = "minibox.scale.bounds.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let config = TickerConfigStore(defaults: defaults)
        for invalid in [Double.nan, .infinity, -.infinity] {
            config.readingScale = invalid
            #expect(config.readingScale == 1)
        }
        config.readingScale = 0.1
        #expect(config.readingScale == 0.75)
        config.readingScale = 3
        #expect(config.readingScale == 2)
        #expect(MiniBoxScaleMetrics.opticalBoost(.init(width: 9000, height: 9000)) == 1.15)
        #expect(MiniBoxVisualDensity.allCases.map(\.factor) == [0.88, 1, 1.18, 1.35])
        let state = MiniBoxSurfaceState(defaults: defaults)
        state.setListRatio(.nan)
        #expect(state.listRatio == 0.38)
        state.setListRatio(4)
        #expect(state.listRatio == 0.75)
        state.setListRatio(-1)
        let saved = MiniBoxSurfaceState(defaults: defaults)
        #expect(saved.listRatio == 0.2)
        #expect(saved.listWidth(available: 640, minimum: 230, otherMinimum: 360) == 230)
    }
}
