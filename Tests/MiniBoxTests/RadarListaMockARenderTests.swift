import AppKit
import SwiftUI
import Testing
@testable import MiniBoxApp
@testable import MiniBoxCore
@testable import TickerTool

/// Pictures of the Radar's Lista lens with invented cards only, for comparing with Mock A
/// (`docs/mocks/2026-12-14-radar-polish/A-uma-coluna-fluida.png`):
/// `W15R_DIR=/tmp/w15r W15R_STAGE=after ./scripts/test.sh --filter RadarListaMockARender`.
/// Nothing here reads the real wallpaper, the screen, the real Radar board or the app's own data.
@MainActor @Suite(.serialized, .enabled(if: ProcessInfo.processInfo.environment["W15R_DIR"] != nil))
struct RadarListaMockARenderTests {
    static var folder: URL {
        let root = URL(fileURLWithPath: ProcessInfo.processInfo.environment["W15R_DIR"] ?? NSTemporaryDirectory(), isDirectory: true)
        return root.appendingPathComponent(ProcessInfo.processInfo.environment["W15R_STAGE"] ?? "after", isDirectory: true)
    }

    private nonisolated static func answer(_ verdict: String, _ sentence: String, missing: [String] = [],
                                           facts: [(String, String)] = []) -> String {
        let list = facts.map { #"{"nome":"\#($0.0)","valor":"\#($0.1)"}"# }.joined(separator: ",")
        let gaps = missing.map { "\"\($0)\"" }.joined(separator: ",")
        return #"{"veredito":"\#(verdict)","frase":"\#(sentence)","motivo":"inventado","falta":[\#(gaps)],"fatos":[\#(list)],"trecho":""}"#
    }

    private static func draw(_ view: some View, _ size: NSSize) async throws -> NSBitmapImageRep {
        _ = NSApplication.shared
        let host = NSHostingView(rootView: view.frame(width: size.width, height: size.height).environment(\.colorScheme, .dark))
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        for _ in 0..<8 {
            host.layoutSubtreeIfNeeded()
            try await Task.sleep(for: .milliseconds(90))
        }
        let rep = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: rep)
        window.contentView = nil
        window.close()
        return rep
    }

    /// A window over an invented dusk desktop, with a blurred copy of the desktop under it as the real window would sample.
    private static func shoot(_ window: some View, size: NSSize, name: String) async throws {
        let canvas = size
        let scene = ZStack {
            RadarDuskDesktop()
            RadarDuskDesktop().blur(radius: 18)
            window.frame(width: size.width, height: size.height)
        }
        .environment(\.miniboxAppearanceLevel, MiniBoxTransparency.glass.level)
        .environment(\.miniboxDesktopLuminance, 0.25)
        let rep = try await draw(scene, canvas)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try #require(rep.representation(using: .png, properties: [:])).write(to: folder.appendingPathComponent(name + ".png"))
    }

    private final class Page: MiniApp {
        let id: String, name = "Exemplo", tagline = "Exemplo", symbolName = "star", accentColor = Color.blue
        let category = MiniAppCategory.productivity, defaultHotkey: HotkeyDescriptor? = nil, menuActions: [MiniAppMenuAction] = []
        init(_ id: String) { self.id = id }
        func triggerPrimaryAction() {}
        func makeMainView() -> AnyView? { nil }
    }

    @Test func pictures() async throws {
        let suite = "minibox.test.w15r.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(suite + ".json")
        defer {
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: url)
        }
        // Invented readings, keyed by words of each invented card.
        let readings: [(String, String)] = [
            ("Publicar", Self.answer("precisa", "O salvamento automático passou nos testes e já protege os rascunhos de 38 pessoas.",
                                     facts: [("Testes", "212/212"), ("Reversão", "1 clique"), ("Pessoas", "38")])),
            ("Apagar", Self.answer("precisa", "O arquivo já está no servidor. Ainda falta confirmar a cópia de segurança.", missing: ["cópia"])),
            ("capa", Self.answer("precisa", "As quatro versões da foto estão prontas para comparar.")),
            ("Roteiro", Self.answer("saber", "O roteiro do curta ganhou duas cenas ao amanhecer.")),
            ("Legendas", Self.answer("saber", "As legendas em português estão sincronizadas.")),
            ("Galeria", Self.answer("saber", "A galeria abre em menos de um segundo.", facts: [("ms", "820")])),
        ]
        let reader = TickerReader(defaults: defaults) { _, prompt in
            readings.first { prompt.contains($0.0) }?.1 ?? Self.answer("saber", "O gasto com IA subiu 40% esta semana.")
        }
        let store = TickerStore(storageURL: url)
        let config = TickerConfigStore(defaults: defaults)
        config.isHUDVisible = false
        config.displayScale.set(readingScale: 1.0, density: .balanced, persist: false)
        let floating = TickerHUDController(store: store, config: config, urgency: .init(defaults: defaults),
                                           place: .floating, defaults: defaults, reader: reader)
        let main = TickerHUDController(store: store, config: config, urgency: .init(defaults: defaults),
                                       place: .main, defaults: defaults, reader: reader)
        let wait = TickerCardAction(id: "no", label: "Esperar")
        store.post(text: "Roteiro", fullContent: "Confira a sequência da abertura.", source: "Estúdio")
        store.post(text: "Legendas", fullContent: "A revisão terminou.", source: "Claude Code")
        store.post(text: "Galeria", fullContent: "A primeira imagem aparece em 820 ms.", source: "Codex")
        store.post(text: "Gasto com IA da semana", fullContent: "subiu 40%", source: "Gemini")
        store.post(text: "Escolher a capa do filme?", fullContent: "Há quatro versões da foto.", source: "Estúdio",
                   interaction: .init(actions: [.init(id: "open", label: "Revisar", style: .primary), wait]))
        store.post(text: "Apagar a tabela antiga de pedidos?", fullContent: "O arquivo já está no servidor.", source: "Codex",
                   interaction: .init(actions: [.init(id: "go", label: "Apagar", style: .destructive), wait]))
        store.post(text: "Publicar a versão 2.4 agora?", fullContent: """
        ## O que mudou
        O salvamento automático passou nos testes. Os 38 participantes recuperaram os rascunhos.

        | Verificação | Resultado |
        | --- | --- |
        | Testes | 212/212 |
        | Reversão | 1 clique |
        """, source: "Claude Code", interaction: .init(actions: [.init(id: "yes", label: "Publicar", style: .primary), wait]))
        for item in store.activeItems { _ = await reader.waitForReading(item, seconds: 5) }

        let registry = MiniAppRegistry(defaults: defaults, registerSystemHotkeys: false)
        registry.register(Page("ticker"))
        registry.register(Page("prism"))
        registry.register(Page("snapshot"))
        let navigation = MainNavigation(registry: registry, defaults: defaults, questions: { store.pendingActionItems.count }, problems: { 0 })
        navigation.open(.radar)
        let metrics = config.displayScale.metrics
        for host in [floating, main] { host.present(.list) }
        let mainWindow = MainWindowView(navigation: navigation, updater: .shared, onSearch: {}, placeView: { place, _ in
            place == .radar ? AnyView(TickerSurfaceView(controller: main, floatingRadar: floating)) : nil
        }) { EmptyView() }
            .environment(\.mainGlassNativeBlur, false)
            .environment(\.miniboxShellNativeBlur, false)
            .environment(\.miniboxScale, metrics).font(metrics.font(.body))
        for size in [NSSize(width: 1440, height: 900), NSSize(width: 1280, height: 800)] {
            try await Self.shoot(mainWindow, size: size, name: "main-\(Int(size.width))x\(Int(size.height))")
        }
        let detached = TickerSurfaceView(controller: floating)
            .environment(\.miniboxShellNativeBlur, false)
            .environment(\.miniboxScale, metrics).font(metrics.font(.body))
        try await Self.shoot(detached, size: NSSize(width: 520, height: 700), name: "detached-520x700")
        // Tiago's daily text size: the detached Radar and the smaller main window at 1.44×.
        config.displayScale.set(readingScale: 1.44, density: .xl, persist: false)
        let xl = config.displayScale.metrics
        try await Self.shoot(TickerSurfaceView(controller: floating).environment(\.miniboxShellNativeBlur, false)
            .environment(\.miniboxScale, xl).font(xl.font(.body)), size: NSSize(width: 520, height: 700), name: "detached-520x700-xl")
        try await Self.shoot(MainWindowView(navigation: navigation, updater: .shared, onSearch: {}, placeView: { place, _ in
            place == .radar ? AnyView(TickerSurfaceView(controller: main, floatingRadar: floating)) : nil
        }) { EmptyView() }
            .environment(\.mainGlassNativeBlur, false).environment(\.miniboxShellNativeBlur, false)
            .environment(\.miniboxScale, xl).font(xl.font(.body)), size: NSSize(width: 1280, height: 800), name: "main-1280x800-xl")
        config.displayScale.set(readingScale: 1.0, density: .balanced, persist: false)
        // The same Lista a moment after "Revisar" was clicked on a row: the row confirms in place.
        if ProcessInfo.processInfo.environment["W15R_STAGE"] != "before",
           let cover = store.items.first(where: { $0.text.hasPrefix("Escolher") }) {
            for host in [floating, main] { host.inlineSends.removeAll() }
            let answer = try #require(main.listAnswers(cover).first { $0.label == "Revisar" })
            #expect(main.answerInline(cover, answer) == .pending)
            main.choiceUndo.fire(cover.id)
            #expect(main.inlineSends[cover.id] == .sent)
            try await Self.shoot(mainWindow, size: NSSize(width: 1440, height: 900), name: "main-1440x900-sent")
        }
    }
}

/// An invented dusk desktop: a navy sky warming at the horizon and three blue ridges.
private struct RadarDuskDesktop: View {
    var body: some View {
        GeometryReader { proxy in
            let size = proxy.size
            ZStack {
                LinearGradient(colors: [Color(red: 0.13, green: 0.20, blue: 0.36), Color(red: 0.30, green: 0.32, blue: 0.46),
                                        Color(red: 0.62, green: 0.46, blue: 0.50), Color(red: 0.16, green: 0.22, blue: 0.33)],
                               startPoint: .top, endPoint: .bottom)
                ForEach(0..<3) { layer in
                    Ellipse().fill(Color(hue: 0.6, saturation: 0.45, brightness: 0.30 - Double(layer) * 0.07))
                        .frame(width: size.width * (1.2 - Double(layer) * 0.15), height: size.height * 0.5)
                        .position(x: size.width * (0.3 + Double(layer) * 0.25), y: size.height * (0.78 + Double(layer) * 0.08))
                }
            }
        }
    }
}
