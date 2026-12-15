import AppKit
import SwiftUI
import Testing
@testable import MiniBoxApp
@testable import MiniBoxCore

/// Tiago: "uma option easy de trocar de estilo do transparente para algo menos e que propague por todas telas".
/// One stored level, three named steps, and every surface reads it live.
@MainActor @Suite("Estilo e tema: one transparency for every window", .serialized)
struct MiniBoxAppearanceTests {
    typealias SRGB = MiniBoxTheme.SRGB

    private static func store(_ prepare: (UserDefaults) -> Void = { _ in }) throws -> (MiniBoxAppearance, UserDefaults, () -> Void) {
        let suite = "minibox.test.appearance.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        prepare(defaults)
        let store = MiniBoxAppearance(defaults: defaults, reducesTransparency: false)
        return (store, defaults, { defaults.removePersistentDomain(forName: suite) })
    }

    // MARK: The setting

    @Test("Vidro, Fosco and Sólido are steps of one slider, and the quick switch cycles them")
    func steps() throws {
        #expect(MiniBoxTransparency.allCases.map(\.title) == ["Vidro", "Fosco", "Sólido"])
        #expect(MiniBoxTransparency.allCases.map(\.level) == [0, 0.6, 1])
        #expect(MiniBoxTransparency.nearest(to: 0.2) == .glass && MiniBoxTransparency.nearest(to: 0.7) == .frosted)
        #expect(MiniBoxTransparency.nearest(to: 0.95) == .solid)
        let (store, _, cleanup) = try Self.store()
        defer { cleanup() }
        #expect(store.preset == .glass)
        store.cycle(); #expect(store.preset == .frosted)
        store.cycle(); #expect(store.preset == .solid)
        store.cycle(); #expect(store.preset == .glass)
    }

    @Test("The level is stored under one key, clamped, and read back by the next launch")
    func persists() throws {
        let (store, defaults, cleanup) = try Self.store()
        defer { cleanup() }
        store.level = 0.2
        #expect(defaults.double(forKey: MiniBoxAppearance.levelKey) == 0.2)
        #expect(store.isFineTuned && store.preset == .glass)
        store.level = 1.7
        #expect(store.level == 1 && defaults.double(forKey: MiniBoxAppearance.levelKey) == 1)
        let next = MiniBoxAppearance(defaults: defaults, reducesTransparency: false)
        #expect(next.level == 1 && next.preset == .solid)
    }

    @Test("The Chat's old \"Fundo transparente\" off becomes Sólido once, and the replaced keys are removed")
    func migratesOnce() throws {
        let (store, defaults, cleanup) = try Self.store {
            $0.set(false, forKey: "minibox.prism.glassMode")
            $0.set("obsidian_glass", forKey: "minibox.ticker.appearanceTheme")
            $0.set(1.0, forKey: "minibox.ticker.opacity")
        }
        defer { cleanup() }
        #expect(store.preset == .solid)
        for key in MiniBoxAppearance.replacedKeys { #expect(defaults.object(forKey: key) == nil, "\(key) is still stored") }
        store.preset = .frosted
        // A second launch, even with the old key written again by an old build, keeps the user's choice.
        defaults.set(false, forKey: "minibox.prism.glassMode")
        #expect(MiniBoxAppearance(defaults: defaults, reducesTransparency: false).preset == .frosted)
        #expect(defaults.object(forKey: "minibox.prism.glassMode") == nil)
    }

    @Test("Reduzir transparência on the Mac makes everything Sólido, whatever the choice")
    func systemWins() throws {
        let suite = "minibox.test.appearance.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = MiniBoxAppearance(defaults: defaults, reducesTransparency: true)
        store.preset = .glass
        #expect(store.effectiveLevel == 1)
    }

    // MARK: Contrast at every step

    /// The worst desktop for light ink is white; black is the other end.
    static let desktops = [SRGB(r: 1, g: 1, b: 1), SRGB(r: 0, g: 0, b: 0)]
    static let inks: [(name: String, color: SRGB)] = [
        ("primary", SRGB(r: 1, g: 1, b: 1)), ("secondary", MiniBoxTheme.VetoGlass.secondarySRGB),
        ("tertiary", MiniBoxTheaterGlass.stageMuted), ("filtered", MiniBoxTheme.VetoGlass.filteredSRGB),
    ]

    @Test("Every ink stays at 4.5:1 or more on every pane, popover and main-window card, at every step",
          arguments: MiniBoxTransparency.allCases)
    func contrast(_ step: MiniBoxTransparency) {
        let level = step.level
        var fills: [(name: String, color: SRGB, opacity: Double)] = MiniBoxTheme.VetoGlass.paneStops.enumerated().map {
            ("pane \($0.offset)", $0.element.color, $0.element.opacity)
        }
        fills += MiniBoxTheme.VetoGlass.popoverStops.enumerated().map { ("popover \($0.offset)", $0.element, MiniBoxAppearanceMath.popoverOpacity(level)) }
        fills.append(("main card", MiniBoxTheme.GlassShell.cardSRGB, MiniBoxTheme.GlassShell.cardOpacity))
        for desktop in Self.desktops {
            for fill in fills {
                let seen = MiniBoxAppearanceMath.seen(fill.color, opacity: fill.opacity, level: level, over: desktop)
                for ink in Self.inks {
                    let ratio = MiniBoxTheme.wcagContrastRatio(ink.color, seen)
                    #expect(ratio >= 4.5, "\(step.title): \(ink.name) on \(fill.name) over \(desktop.hex) is \(ratio)")
                }
            }
        }
    }

    @Test("Each step shows less desktop than the one before, and Sólido shows none")
    func lessEachStep() {
        let pane = MiniBoxTheme.VetoGlass.paneStops.map(\.opacity).min()!
        let shares = MiniBoxTransparency.allCases.map { MiniBoxAppearanceMath.desktopShare(fillOpacity: pane, level: $0.level) }
        #expect(shares[0] > shares[1] && shares[1] > shares[2] && shares[2] == 0, "\(shares)")
        #expect(!MiniBoxAppearanceMath.usesBlur(1) && MiniBoxAppearanceMath.usesBlur(0.6))
        #expect(MiniBoxAppearanceMath.popoverOpacity(1) == 1)
    }

    // MARK: Pictures

    /// How much magenta shows: red and blue above green.
    static func magenta(_ c: (r: Double, g: Double, b: Double)) -> Double { max(0, min(c.r, c.b) - c.g) }

    /// Drawn with the veil of a black desktop: there Vidro is clear, so each step must show less than the one before.
    /// Over a light desktop Vidro darkens toward Fosco on purpose (AdaptiveGlassVeilTests).
    static func seen(_ view: some View, level: Double) async throws -> Double {
        let colors = try await RadarGlassBackgroundTests.pixels(view.environment(\.miniboxAppearanceLevel, level)
                                                                    .environment(\.miniboxDesktopLuminance, 0),
                                                                size: NSSize(width: 320, height: 220), at: RadarGlassBackgroundTests.samples)
        return colors.map(Self.magenta).reduce(0, +) / Double(colors.count)
    }

    @Test("A window shell, a popover and the main window each show less desktop at each step")
    func surfacesFollowTheStep() async throws {
        let surfaces: [(String, AnyView)] = [
            ("window shell", AnyView(Color.clear.miniBoxWindowShell())),
            ("popover", AnyView(Color.clear.miniBoxPopoverGlass())),
            ("main window", AnyView(MainGlassBackdrop().environment(\.mainGlassNativeBlur, false))),
        ]
        for (name, view) in surfaces {
            var shown: [Double] = []
            for step in MiniBoxTransparency.allCases { shown.append(try await Self.seen(view, level: step.level)) }
            #expect(shown[0] >= shown[1] && shown[1] >= shown[2], "\(name): \(shown)")
            #expect(shown[2] < 0.01, "\(name) still shows the desktop at Sólido: \(shown)")
            if name != "popover" { #expect(shown[0] > shown[1] + 0.01, "\(name) looks the same at Vidro and Fosco: \(shown)") }
        }
    }

    @Test("An open window changes when the setting changes, without reopening it")
    func liveChange() async throws {
        let (store, _, cleanup) = try Self.store()
        defer { cleanup() }
        _ = NSApplication.shared
        let size = NSSize(width: 320, height: 220)
        let scene = ZStack { Color(red: 1, green: 0, blue: 1); Color.clear.miniBoxWindowShell() }
            .frame(width: size.width, height: size.height)
            .environment(\.miniboxShellNativeBlur, false)
            .environment(\.miniboxAppearanceStore, store)
        let host = NSHostingView(rootView: scene)
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        defer { window.contentView = nil; window.close() }
        func magenta() async throws -> Double {
            for _ in 0..<3 { host.layoutSubtreeIfNeeded(); try await Task.sleep(for: .milliseconds(40)) }
            let rep = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
            host.cacheDisplay(in: host.bounds, to: rep)
            let color = try #require(rep.colorAt(x: rep.pixelsWide / 2, y: rep.pixelsHigh / 2)?.usingColorSpace(.sRGB))
            return Self.magenta((color.redComponent, color.greenComponent, color.blueComponent))
        }
        // Poll instead of a fixed wait: under a loaded Mac the SwiftUI update can land after 120 ms.
        func settle(until done: (Double) -> Bool) async throws -> Double {
            var value = try await magenta()
            let deadline = Date().addingTimeInterval(10)
            while !done(value), Date() < deadline { value = try await magenta() }
            return value
        }
        let glass = try await settle { $0 > 0.05 }
        store.preset = .solid
        let solid = try await settle { $0 < 0.01 }
        #expect(glass > 0.05 && solid < 0.01, "glass \(glass), solid \(solid)")
    }
}
