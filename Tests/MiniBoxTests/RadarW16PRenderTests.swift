import AppKit
import SwiftUI
import Testing
@testable import MiniBoxApp
@testable import MiniBoxCore
@testable import TickerTool

/// Pictures for W16P: the main window's Radar in Lista and Foco, with 7 invented items (a question with buttons,
/// a question that asks for words, one answer waiting in its 4 s undo, 4 reports), at 1440×900 and 1024×700,
/// text 1.0 and 1.44, drawn at 2×:
/// `W16P_DIR=/private/tmp/w16p W16P_STAGE=depois ./scripts/test.sh --filter RadarW16PRender`.
/// Nothing here reads the screen, the real Radar board or the app's data.
@MainActor @Suite(.serialized, .enabled(if: ProcessInfo.processInfo.environment["W16P_DIR"] != nil))
struct RadarW16PRenderTests {
    static var folder: URL {
        let root = URL(fileURLWithPath: ProcessInfo.processInfo.environment["W16P_DIR"] ?? NSTemporaryDirectory(), isDirectory: true)
        return root.appendingPathComponent(ProcessInfo.processInfo.environment["W16P_STAGE"] ?? "depois", isDirectory: true)
    }

    private final class Page: MiniApp {
        let id: String, name = "Exemplo", tagline = "Exemplo", symbolName = "star", accentColor = Color.blue
        let category = MiniAppCategory.productivity, defaultHotkey: HotkeyDescriptor? = nil, menuActions: [MiniAppMenuAction] = []
        init(_ id: String) { self.id = id }
        func triggerPrimaryAction() {}
        func makeMainView() -> AnyView? { nil }
    }

    private nonisolated static func answer(_ verdict: String, _ sentence: String, facts: [(String, String)] = [],
                                           missing: [String] = []) -> String {
        let list = facts.map { #"{"nome":"\#($0.0)","valor":"\#($0.1)"}"# }.joined(separator: ",")
        let lack = missing.map { #""\#($0)""# }.joined(separator: ",")
        return #"{"veredito":"\#(verdict)","frase":"\#(sentence)","motivo":"inventado","falta":[\#(lack)],"fatos":[\#(list)],"trecho":""}"#
    }

    nonisolated static let readings: [(String, String)] = [
        ("Publicar a versão inventada", answer("precisa", "O salvamento automático de teste passou e protege 38 rascunhos inventados.",
                                               facts: [("Testes", "212/212"), ("Reversão", "1 clique"), ("Pessoas", "38")])),
        ("Qual nome inventado", answer("precisa", "O agente de teste precisa de um nome para a pasta nova.")),
        ("Apagar a tabela inventada", answer("precisa", "A cópia de teste já está no servidor inventado.")),
        ("gasto inventado", answer("saber", "O gasto de teste com IA subiu 40% esta semana.", facts: [("Alta", "40%")])),
        ("galeria inventada", answer("saber", "A galeria de teste abre em menos de um segundo.", facts: [("Abertura", "820 ms")])),
        ("legendas inventadas", answer("saber", "As legendas de teste em português estão sincronizadas.")),
        ("roteiro inventado", answer("saber", "O roteiro de teste ganhou duas cenas novas.")),
    ]

    @Test func pictures() async throws {
        _ = NSApplication.shared
        let suite = "minibox.test.w16p.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(suite + ".json")
        defer {
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: url)
        }
        let reader = TickerReader(defaults: defaults) { _, prompt in
            Self.readings.first { prompt.contains($0.0) }?.1 ?? Self.answer("saber", "Atualização inventada para o teste.")
        }
        let store = TickerStore(storageURL: url)
        let config = TickerConfigStore(defaults: defaults)
        config.isHUDVisible = false
        config.displayScale.set(readingScale: 1.0, density: .balanced, persist: false)
        let floating = TickerHUDController(store: store, config: config, urgency: .init(defaults: defaults),
                                           place: .floating, defaults: defaults, reader: reader)
        let main = TickerHUDController(store: store, config: config, urgency: .init(defaults: defaults),
                                       place: .main, defaults: defaults, reader: reader)
        // The undo window never ends in a picture.
        main.choiceUndo.sleep = { _ in try? await Task.sleep(for: .seconds(3600)) }

        let reports: [(String, String)] = [
            ("O roteiro inventado ganhou duas cenas.", "Estúdio de teste"),
            ("As legendas inventadas estão sincronizadas.", "Claude de teste"),
            ("A galeria inventada abre em menos de um segundo.", "Codex de teste"),
            ("O gasto inventado com IA subiu 40% esta semana.", "Gemini de teste"),
        ]
        for (text, source) in reports { store.post(text: text, source: source, category: "report") }
        let delete = try #require(store.post(text: "Apagar a tabela inventada de pedidos?", source: "Codex de teste",
                                             interaction: .init(actions: [.init(id: "y", label: "Apagar", style: .primary),
                                                                          .init(id: "n", label: "Manter")])))
        store.post(text: "Qual nome inventado fica para a pasta nova?", source: "Agente de teste",
                   interaction: .init(actions: [.init(id: "send", label: "Enviar", style: .primary)],
                                      input: .init(placeholder: "Escreva o nome", submitLabel: "Enviar")))
        store.post(text: "Publicar a versão inventada 2.4 agora?", fullContent: "212/212 testes. Reversão em 1 clique. 38 pessoas.",
                   source: "Claude de teste", priority: .urgent,
                   interaction: .init(actions: [.init(id: "pub", label: "Publicar", style: .primary), .init(id: "wait", label: "Esperar")]))
        for item in store.activeItems { _ = await reader.waitForReading(item, seconds: 5) }
        let sending = try #require(main.listAnswers(delete).first { $0.kind == .send })
        _ = main.answerInline(delete, sending)

        let registry = MiniAppRegistry(defaults: defaults, registerSystemHotkeys: false)
        for id in ["ticker", "prism", "snapshot"] { registry.register(Page(id)) }
        let navigation = MainNavigation(registry: registry, defaults: defaults, questions: { store.pendingActionItems.count }, problems: { 0 })
        navigation.open(.radar)

        for text in [1.0, 1.44] {
            config.displayScale.set(readingScale: text, density: text > 1.2 ? .xl : .balanced, persist: false)
            for size in [NSSize(width: 1440, height: 900), NSSize(width: 1024, height: 700)] {
                for (mode, name) in [(TickerHUDPresentation.list, "lista"), (.focus, "foco")] {
                    main.present(mode)
                    // A fresh undo window for each picture, so every one says "envia em 4 s".
                    main.choiceUndo.cancel(delete.id)
                    _ = main.answerInline(delete, sending)
                    let label = "\(name)-\(Int(size.width))x\(Int(size.height))-texto\(text == 1 ? "100" : "144")"
                    try await Self.shoot(navigation: navigation, main: main, floating: floating,
                                         metrics: config.displayScale.metrics, size: size, name: label)
                }
            }
        }
    }

    private static func scene(navigation: MainNavigation, main: TickerHUDController, floating: TickerHUDController,
                              metrics: MiniBoxScaleMetrics, size: NSSize) -> some View {
        ZStack(alignment: .topLeading) {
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

    private static func shoot(navigation: MainNavigation, main: TickerHUDController, floating: TickerHUDController,
                              metrics: MiniBoxScaleMetrics, size: NSSize, name: String) async throws {
        let host = NSHostingView(rootView: scene(navigation: navigation, main: main, floating: floating, metrics: metrics, size: size))
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        defer { window.contentView = nil; window.close() }
        for _ in 0..<12 {
            host.layoutSubtreeIfNeeded()
            try await Task.sleep(for: .milliseconds(90))
        }
        let rep = try #require(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size.width * 2), pixelsHigh: Int(size.height * 2),
                                                bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                                colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
        rep.size = size
        host.cacheDisplay(in: host.bounds, to: rep)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try #require(rep.representation(using: .png, properties: [:])).write(to: folder.appendingPathComponent(name + ".png"))
    }
}
