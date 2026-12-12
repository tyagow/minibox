import AppKit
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
        state.setRatio(.nan, for: .queue)
        #expect(state.ratio(.queue) == 0.38)
        state.setRatio(4, for: .rail)
        state.setRatio(-1, for: .queue)
        let saved = MiniBoxSurfaceState(defaults: defaults)
        #expect(saved.ratio(.rail) == 0.75 && saved.ratio(.queue) == 0.2)
        #expect(saved.paneWidth(.rail, available: 900, minimum: 360, otherMinimum: 530) == 370)
        #expect(saved.paneWidth(.queue, available: 640, minimum: 230, otherMinimum: 360) == 230)
    }
}
