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

    @Test("Scopes inherit per field, persist continuous zoom, and preserve independent app baselines")
    func preferences() throws {
        let suite = "minibox.scale.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(suite)
        defer {
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: root)
        }
        defaults.set(1.15, forKey: TickerDefaultsKey.readingScale)
        let config = TickerConfigStore(defaults: defaults)
        let scale = config.displayScale
        #expect(config.readingScale == 1.15)
        scale.set(.global, readingScale: 1.274, density: .spacious, autoScaleWithWindow: true)
        #expect(scale.metrics(.ticker) == .init(text: 1.15, density: .spacious))
        #expect(scale.metrics(.prism).text == 1.274)
        scale.set(.hub, density: .compact)
        config.readingScale = 1.635
        scale.applyEverywhere(from: .ticker)
        #expect(scale.metrics(.hub).density == .spacious)
        #expect(defaults.double(forKey: TickerDefaultsKey.readingScale) == 1.635)
        scale.set(.global, readingScale: 1.25)
        #expect(config.readingScale == 1.25)
        let reloaded = MiniBoxDisplayScale(defaults: defaults)
        #expect(reloaded.metrics(.hub) == .init(text: 1.25, density: .spacious))
        #expect(reloaded.autoScale(.prism))
        #expect(reloaded.metrics(.prism).space(10) == 10 * 1.18)
        #expect(reloaded.metrics(.prism).controlHeight(40) > 40)
        let markdown = PrismAttributedMarkdownBuilder.build(from: "Texto", fontScale: 1.65)
        let font = try #require(markdown.attribute(.font, at: 0, effectiveRange: nil) as? NSFont)
        #expect(abs(font.pointSize - 22.275) < 0.01)

        let state = MiniBoxSurfaceState(defaults: defaults)
        let hud = TickerHUDController(store: .init(storageURL: root.appendingPathComponent("board.json"), defaults: defaults),
                                      config: config, deckStore: .init(defaults: defaults), state: state, defaults: defaults)
        hud.applyProfile(.init(readingScale: 1.8))
        scale.set(.ticker, density: .compact)
        state.isUserEditing = true
        hud.applyProfile(.init(readingScale: 1.5, density: .xl))
        #expect(scale.metrics(.ticker) == .init(text: 1.8, density: .compact))
        hud.finishEditing()
        #expect(scale.metrics(.ticker) == .init(text: 1.5, density: .xl))
        #expect(MiniBoxDisplayScale(defaults: defaults).metrics(.ticker) == .init(text: 1.25, density: .compact))
        hud.applyProfile(.init(density: .xl))
        #expect(config.readingScale == 1.25)
        config.readingScale = 1.44
        hud.applyProfile(nil)
        #expect(scale.metrics(.ticker) == .init(text: 1.44, density: .compact))

        let apps = MiniBoxAppContextStore(defaults: defaults, observeWorkspace: false)
        apps.handleAppActivation(bundleIdentifier: "test.scale", appName: "Scale", appPath: nil)
        let before = MiniBoxSurfaceRule(readingScale: 1.44, density: .compact)
        let after = MiniBoxSurfaceRule(readingScale: 1.65, density: .spacious)
        scale.set(.ticker, readingScale: 1.65, density: .spacious)
        apps.suggestSurface(before: before, after: after)
        apps.acceptSurface()
        #expect(apps.activeProfile?.surfaceRule == after)
        scale.applyProfile(after, restoringExample: apps.suggestion)
        var live = try #require(apps.activeProfile)
        live.density = .xl
        live.notes = "Preservar"
        apps.upsertProfile(live)
        let restored = apps.undoSurface(current: .init(filters: [.pending], readingScale: 1.65, density: .xl))
        #expect(restored == .init(filters: [.pending], readingScale: 1.44, density: .xl))
        #expect(apps.activeProfile?.notes == "Preservar" && apps.activeProfile?.readingScale == nil)
        #expect(apps.activeProfile?.density == .xl)
        scale.applyProfile(nil, restoringExample: nil)
        #expect(scale.metrics(.ticker) == .init(text: 1.44, density: .compact))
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

    @Test("Temporary zoom in one app does not carry over to another app with an identical saved rule")
    func temporaryZoomIsolationAcrossApps() throws {
        let suite = "minibox.scale.temp.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("scale-temp-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }
        let config = TickerConfigStore(defaults: defaults)
        let store = TickerStore(storageURL: tempDir.appendingPathComponent("board.json"), defaults: defaults)
        let hud = TickerHUDController(store: store, config: config, deckStore: .init(defaults: defaults),
                                      state: .init(defaults: defaults), defaults: defaults)
        let sharedRule = MiniBoxSurfaceRule(readingScale: 1.25, density: .spacious)
        hud.applyProfile(sharedRule, forBundleID: "com.apple.dt.xcode")
        #expect(config.displayScale.metrics(.ticker) == .init(text: 1.25, density: .spacious))
        // Unsaved temporary zoom while inside Xcode:
        config.displayScale.set(.ticker, readingScale: 1.55)
        #expect(config.displayScale.metrics(.ticker).text == 1.55)
        // Switch to Terminal, which has the exact same saved rule (1.25): temporary zoom must NOT leak!
        hud.applyProfile(sharedRule, forBundleID: "com.apple.Terminal")
        #expect(config.displayScale.metrics(.ticker) == .init(text: 1.25, density: .spacious))
    }
}
