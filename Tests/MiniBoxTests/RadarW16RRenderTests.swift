import AppKit
import SwiftUI
import Testing
@testable import MiniBoxApp
@testable import MiniBoxCore
@testable import TickerTool

/// Pictures for W16R: the main window's Radar with invented items only. Lista scrolled (the mode toolbar over the
/// list), Foco scrolled, and the tool rail with every optional icon shown. 1440×900 and 1024×700, text 1.0 and 1.44,
/// drawn at 2×: `W16R_DIR=/private/tmp/w16r W16R_STAGE=depois ./scripts/test.sh --filter RadarW16RRender`.
/// Nothing here reads the screen, the real Radar board or the app's data.
@MainActor @Suite(.serialized, .enabled(if: ProcessInfo.processInfo.environment["W16R_DIR"] != nil))
struct RadarW16RRenderTests {
    static var folder: URL {
        let root = URL(fileURLWithPath: ProcessInfo.processInfo.environment["W16R_DIR"] ?? NSTemporaryDirectory(), isDirectory: true)
        return root.appendingPathComponent(ProcessInfo.processInfo.environment["W16R_STAGE"] ?? "depois", isDirectory: true)
    }

    static let sizes = [NSSize(width: 1440, height: 900), NSSize(width: 1024, height: 700)]

    @Test func pictures() async throws {
        let rig = try await RadarW16RRig.make()
        defer { rig.tearDown() }
        for text in [1.0, 1.44] {
            for size in Self.sizes {
                rig.setText(text)
                rig.main.present(.list)
                try await rig.shoot(size: size, scroll: 150 * text, to: Self.folder, name: "lista-rolada-" + RadarW16RRig.suffix(size, text))
                rig.main.present(.focus)
                try await rig.shoot(size: size, scroll: 120 * text, to: Self.folder, name: "foco-rolado-" + RadarW16RRig.suffix(size, text))
            }
        }
        // Every optional rail icon at once: a pinned filter, silence on, the floating window out. Foco is the shortest
        // rail, because its composer spans the whole window under it.
        rig.main.present(.focus)
        rig.showOptionalRailIcons(true)
        defer { rig.showOptionalRailIcons(false) }
        for text in [1.0, 1.44] {
            for size in Self.sizes {
                rig.setText(text)
                try await rig.shoot(size: size, to: Self.folder, name: "trilho-" + RadarW16RRig.suffix(size, text))
            }
        }
    }
}

/// The invented Radar of the W16R pictures and geometry tests: three decisions and eleven reports, all made up.
@MainActor final class RadarW16RRig {
    private final class Page: MiniApp {
        let id: String, name = "Exemplo", tagline = "Exemplo", symbolName = "star", accentColor = Color.blue
        let category = MiniAppCategory.productivity, defaultHotkey: HotkeyDescriptor? = nil, menuActions: [MiniAppMenuAction] = []
        init(_ id: String) { self.id = id }
        func triggerPrimaryAction() {}
        func makeMainView() -> AnyView? { nil }
    }

    let main: TickerHUDController
    let floating: TickerHUDController
    let config: TickerConfigStore
    let store: TickerStore
    let navigation: MainNavigation
    private let suite: String
    private let url: URL

    private init(main: TickerHUDController, floating: TickerHUDController, config: TickerConfigStore, store: TickerStore,
                 navigation: MainNavigation, suite: String, url: URL) {
        self.main = main
        self.floating = floating
        self.config = config
        self.store = store
        self.navigation = navigation
        self.suite = suite
        self.url = url
    }

    static func suffix(_ size: NSSize, _ text: Double) -> String {
        "\(Int(size.width))x\(Int(size.height))-texto\(text == 1 ? "100" : "144")"
    }

    func setText(_ text: Double) {
        config.displayScale.set(readingScale: text, density: text > 1.2 ? .xl : .balanced, persist: false)
    }

    /// A pinned filter (its notice), silence on (its notice) and the floating window out: every optional rail icon.
    func showOptionalRailIcons(_ on: Bool) {
        main.changeFilters(on ? [.pending] : [])
        main.urgency.dndEnabled = on
        config.isHUDVisible = on
    }

    func tearDown() {
        UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite)
        try? FileManager.default.removeItem(at: url)
    }

    private static func answer(_ verdict: String, _ sentence: String, facts: [(String, String)] = []) -> String {
        let list = facts.map { #"{"nome":"\#($0.0)","valor":"\#($0.1)"}"# }.joined(separator: ",")
        return #"{"veredito":"\#(verdict)","frase":"\#(sentence)","motivo":"inventado","falta":[],"fatos":[\#(list)],"trecho":""}"#
    }

    private static func readings() -> [(String, String)] {
        [("Publicar a versão inventada", answer("precisa", "O salvamento automático de teste passou e protege 38 rascunhos inventados.",
                                                facts: [("Testes", "212/212"), ("Reversão", "1 clique"), ("Pessoas", "38")])),
         ("Qual nome inventado", answer("precisa", "O agente de teste precisa de um nome para a pasta nova.")),
         ("Apagar a tabela inventada", answer("precisa", "A cópia de teste já está no servidor inventado."))]
    }

    /// `posts` replaces the invented items below with the caller's own (W16Z); nil keeps the W16R set.
    /// `answers` gives the private reading's JSON for a prompt before the W16R table does (W16Z).
    static func make(posts: (@MainActor (TickerStore) throws -> Void)? = nil,
                     answers: (@Sendable (String) -> String?)? = nil) async throws -> RadarW16RRig {
        _ = NSApplication.shared
        let suite = "minibox.test.w16r.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(suite + ".json")
        let table = readings()
        let fallback = answer("saber", "Atualização inventada para o teste.")
        let reader = TickerReader(defaults: defaults) { _, prompt in
            answers?(prompt) ?? table.first { prompt.contains($0.0) }?.1 ?? fallback
        }
        let store = TickerStore(storageURL: url)
        let config = TickerConfigStore(defaults: defaults)
        config.isHUDVisible = false
        config.displayScale.set(readingScale: 1.0, density: .balanced, persist: false)
        let floating = TickerHUDController(store: store, config: config, urgency: .init(defaults: defaults),
                                           place: .floating, defaults: defaults, reader: reader)
        let main = TickerHUDController(store: store, config: config, urgency: .init(defaults: defaults),
                                       place: .main, defaults: defaults, reader: reader)
        if let posts { try posts(store) } else { postDefaults(store) }
        for item in store.activeItems { _ = await reader.waitForReading(item, seconds: 30) }
        let registry = MiniAppRegistry(defaults: defaults, registerSystemHotkeys: false)
        for id in ["ticker", "prism", "snapshot"] { registry.register(Page(id)) }
        let navigation = MainNavigation(registry: registry, defaults: defaults, questions: { store.pendingActionItems.count },
                                        problems: { 0 })
        navigation.open(.radar)
        return RadarW16RRig(main: main, floating: floating, config: config, store: store, navigation: navigation, suite: suite, url: url)
    }

    private static func postDefaults(_ store: TickerStore) {
        for index in 1...11 {
            store.post(text: "Relatório inventado número \(index) chegou com dados de teste.", source: "Agente de teste \(index)",
                       category: "report")
        }
        store.post(text: "Apagar a tabela inventada de pedidos?", source: "Codex de teste",
                   interaction: .init(actions: [.init(id: "y", label: "Apagar", style: .primary), .init(id: "n", label: "Manter")]))
        store.post(text: "Qual nome inventado fica para a pasta nova?", source: "Agente de teste",
                   interaction: .init(actions: [.init(id: "send", label: "Enviar", style: .primary)],
                                      input: .init(placeholder: "Escreva o nome", submitLabel: "Enviar")))
        store.post(text: "Publicar a versão inventada 2.4 agora?", fullContent: "212/212 testes. Reversão em 1 clique. 38 pessoas.",
                   source: "Claude de teste", priority: .urgent,
                   interaction: .init(actions: [.init(id: "pub", label: "Publicar", style: .primary), .init(id: "wait", label: "Esperar")]))
    }

    func scene(size: NSSize) -> some View {
        let metrics = config.displayScale.metrics
        let main = main, floating = floating
        return ZStack(alignment: .topLeading) {
            LinearGradient(colors: [Color(red: 0.13, green: 0.20, blue: 0.36), Color(red: 0.55, green: 0.42, blue: 0.48)],
                           startPoint: .top, endPoint: .bottom)
            MainWindowView(navigation: navigation, updater: .shared, onSearch: {}, placeView: { place, _ in
                place == .radar ? AnyView(TickerSurfaceView(controller: main, floatingRadar: floating)) : nil
            }) { EmptyView() }
                .environment(\.mainGlassNativeBlur, false)
                .environment(\.miniboxShellNativeBlur, false)
        }
        .frame(width: size.width, height: size.height)
        .environment(\.colorScheme, .dark)
        .environment(\.miniboxAppearanceLevel, MiniBoxTransparency.glass.level)
        .environment(\.miniboxDesktopLuminance, 0.25)
        .environment(\.miniboxScale, metrics).font(metrics.font(.body))
    }

    /// The tallest scroll view in the window that has more content than it shows: the Lista feed or the Foco deck.
    static func contentScroll(in view: NSView) -> NSScrollView? {
        var found: [NSScrollView] = []
        func walk(_ view: NSView) {
            if let scroll = view as? NSScrollView { found.append(scroll) }
            view.subviews.forEach(walk)
        }
        walk(view)
        return found.filter { ($0.documentView?.frame.height ?? 0) > $0.contentView.bounds.height + 1 }
            .max { $0.frame.height < $1.frame.height }
    }

    /// A window with the scene, laid out; `scroll` moves the content's scroll view down by that many points.
    func host(size: NSSize, scroll: CGFloat = 0, wrap: (AnyView) -> AnyView = { $0 }) async throws -> (NSWindow, NSHostingView<AnyView>) {
        let host = NSHostingView(rootView: wrap(AnyView(scene(size: size))))
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        for _ in 0..<12 {
            host.layoutSubtreeIfNeeded()
            try await Task.sleep(for: .milliseconds(90))
        }
        // A view whose content fits (Foco in a tall window) has nothing to scroll and is drawn as it is.
        if scroll > 0, let feed = Self.contentScroll(in: host) {
            let flipped = feed.documentView?.isFlipped ?? true
            let height = feed.documentView?.frame.height ?? 0
            let room = max(0, height - feed.contentView.bounds.height)
            let y = flipped ? min(scroll, room) : max(0, room - scroll)
            feed.contentView.scroll(to: NSPoint(x: 0, y: y))
            feed.reflectScrolledClipView(feed.contentView)
            for _ in 0..<8 {
                host.layoutSubtreeIfNeeded()
                try await Task.sleep(for: .milliseconds(90))
            }
        }
        return (window, host)
    }

    static func bitmap(_ host: NSView, size: NSSize) throws -> NSBitmapImageRep {
        let rep = try #require(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size.width * 2), pixelsHigh: Int(size.height * 2),
                                                bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                                colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
        rep.size = size
        host.cacheDisplay(in: host.bounds, to: rep)
        return rep
    }

    func shoot(size: NSSize, scroll: CGFloat = 0, to folder: URL, name: String) async throws {
        let (window, host) = try await host(size: size, scroll: scroll)
        defer { window.contentView = nil; window.close() }
        let rep = try Self.bitmap(host, size: size)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try #require(rep.representation(using: .png, properties: [:])).write(to: folder.appendingPathComponent(name + ".png"))
    }
}
