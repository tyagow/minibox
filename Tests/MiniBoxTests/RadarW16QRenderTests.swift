import AppKit
import SwiftUI
import Testing
@testable import MiniBoxApp
@testable import MiniBoxCore
@testable import TickerTool

/// Pictures for W16Q: the main window's Radar with invented items only. Lista with an answer in its 4 s undo,
/// Lista scrolled (the edge fades), Foco with the front card in its undo. 1440×900 and 1024×700, text 1.0 and 1.44,
/// drawn at 2×: `W16Q_DIR=/private/tmp/w16q W16Q_STAGE=depois ./scripts/test.sh --filter RadarW16QRender`.
/// Nothing here reads the screen, the real Radar board or the app's data.
@MainActor @Suite(.serialized, .enabled(if: ProcessInfo.processInfo.environment["W16Q_DIR"] != nil))
struct RadarW16QRenderTests {
    static var folder: URL {
        let root = URL(fileURLWithPath: ProcessInfo.processInfo.environment["W16Q_DIR"] ?? NSTemporaryDirectory(), isDirectory: true)
        return root.appendingPathComponent(ProcessInfo.processInfo.environment["W16Q_STAGE"] ?? "depois", isDirectory: true)
    }

    private final class Page: MiniApp {
        let id: String, name = "Exemplo", tagline = "Exemplo", symbolName = "star", accentColor = Color.blue
        let category = MiniAppCategory.productivity, defaultHotkey: HotkeyDescriptor? = nil, menuActions: [MiniAppMenuAction] = []
        init(_ id: String) { self.id = id }
        func triggerPrimaryAction() {}
        func makeMainView() -> AnyView? { nil }
    }

    private struct Rig {
        let main: TickerHUDController
        let floating: TickerHUDController
        let config: TickerConfigStore
        let store: TickerStore
        let navigation: MainNavigation
        let delete: TickerItem
        let publish: TickerItem
        let sending: TickerListAnswer
    }

    @Test func pictures() async throws {
        _ = NSApplication.shared
        let suite = "minibox.test.w16q.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(suite + ".json")
        defer {
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: url)
        }
        let rig = try await Self.rig(defaults: defaults, url: url)
        for text in [1.0, 1.44] {
            for size in [NSSize(width: 1440, height: 900), NSSize(width: 1024, height: 700)] {
                try await Self.shootUndo(rig, text: text, size: size)
            }
        }
        // More invented reports, so the Lista scrolls at every size.
        for index in 1...7 {
            rig.store.post(text: "Relatório inventado número \(index) chegou com dados de teste.", source: "Agente de teste \(index)",
                           category: "report")
        }
        for item in rig.store.activeItems { _ = await rig.main.reader.waitForReading(item, seconds: 5) }
        for text in [1.0, 1.44] {
            for size in [NSSize(width: 1440, height: 900), NSSize(width: 1024, height: 700)] {
                rig.config.displayScale.set(readingScale: text, density: text > 1.2 ? .xl : .balanced, persist: false)
                rig.main.present(.list)
                try await Self.shoot(rig, size: size, name: "lista-rolada-" + Self.suffix(size, text), scroll: 150 * text)
            }
        }
    }

    private static func suffix(_ size: NSSize, _ text: Double) -> String {
        "\(Int(size.width))x\(Int(size.height))-texto\(text == 1 ? "100" : "144")"
    }

    private static func shootUndo(_ rig: Rig, text: Double, size: NSSize) async throws {
        rig.config.displayScale.set(readingScale: text, density: text > 1.2 ? .xl : .balanced, persist: false)
        for (mode, name) in [(TickerHUDPresentation.list, "lista-desfazer"), (.focus, "foco-desfazer")] {
            rig.main.present(mode)
            // A fresh undo window for each picture, so every one says "envia em 4 s".
            rig.main.choiceUndo.cancel(rig.delete.id)
            rig.main.choiceUndo.cancel(rig.publish.id)
            _ = rig.main.answerInline(rig.delete, rig.sending)
            if mode == .focus, let action = rig.publish.interaction?.actions.first {
                // The front card's own answer, so Foco shows its undo bar.
                rig.main.scheduleChoice(action, for: rig.publish, draft: rig.store.decisions.draft(for: rig.publish), confirmed: false)
            }
            try await shoot(rig, size: size, name: name + "-" + suffix(size, text))
        }
    }

    private static func answer(_ verdict: String, _ sentence: String, facts: [(String, String)] = []) -> String {
        let list = facts.map { #"{"nome":"\#($0.0)","valor":"\#($0.1)"}"# }.joined(separator: ",")
        return #"{"veredito":"\#(verdict)","frase":"\#(sentence)","motivo":"inventado","falta":[],"fatos":[\#(list)],"trecho":""}"#
    }

    private static func readings() -> [(String, String)] {
        [("Publicar a versão inventada", answer("precisa", "O salvamento automático de teste passou e protege 38 rascunhos inventados.",
                                                facts: [("Testes", "212/212"), ("Reversão", "1 clique"), ("Pessoas", "38")])),
         ("Qual nome inventado", answer("precisa", "O agente de teste precisa de um nome para a pasta nova.")),
         ("Apagar a tabela inventada", answer("precisa", "A cópia de teste já está no servidor inventado.")),
         ("gasto inventado", answer("saber", "O gasto de teste com IA subiu 40% esta semana.", facts: [("Alta", "40%")])),
         ("galeria inventada", answer("saber", "A galeria de teste abre em menos de um segundo.", facts: [("Abertura", "820 ms")])),
         ("legendas inventadas", answer("saber", "As legendas de teste em português estão sincronizadas.")),
         ("roteiro inventado", answer("saber", "O roteiro de teste ganhou duas cenas novas."))]
    }

    private static func rig(defaults: UserDefaults, url: URL) async throws -> Rig {
        let table = readings()
        let fallback = answer("saber", "Atualização inventada para o teste.")
        let reader = TickerReader(defaults: defaults) { _, prompt in table.first { prompt.contains($0.0) }?.1 ?? fallback }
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
        let publish = try #require(store.post(text: "Publicar a versão inventada 2.4 agora?",
                                              fullContent: "212/212 testes. Reversão em 1 clique. 38 pessoas.",
                                              source: "Claude de teste", priority: .urgent,
                                              interaction: .init(actions: [.init(id: "pub", label: "Publicar", style: .primary),
                                                                           .init(id: "wait", label: "Esperar")])))
        for item in store.activeItems { _ = await reader.waitForReading(item, seconds: 5) }
        let sending = try #require(main.listAnswers(delete).first { $0.kind == .send })
        let registry = MiniAppRegistry(defaults: defaults, registerSystemHotkeys: false)
        for id in ["ticker", "prism", "snapshot"] { registry.register(Page(id)) }
        let navigation = MainNavigation(registry: registry, defaults: defaults, questions: { store.pendingActionItems.count },
                                        problems: { 0 })
        navigation.open(.radar)
        return Rig(main: main, floating: floating, config: config, store: store, navigation: navigation,
                   delete: delete, publish: publish, sending: sending)
    }

    private static func scene(_ rig: Rig, size: NSSize) -> some View {
        let metrics = rig.config.displayScale.metrics
        let main = rig.main, floating = rig.floating
        return ZStack(alignment: .topLeading) {
            LinearGradient(colors: [Color(red: 0.13, green: 0.20, blue: 0.36), Color(red: 0.55, green: 0.42, blue: 0.48)],
                           startPoint: .top, endPoint: .bottom)
            MainWindowView(navigation: rig.navigation, updater: .shared, onSearch: {}, placeView: { place, _ in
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

    /// The tallest scroll view in the window: the Lista's feed.
    private static func feedScroll(in view: NSView) -> NSScrollView? {
        var found: [NSScrollView] = []
        func walk(_ view: NSView) {
            if let scroll = view as? NSScrollView, scroll.hasVerticalScroller || scroll.documentView != nil { found.append(scroll) }
            view.subviews.forEach(walk)
        }
        walk(view)
        return found.filter { ($0.documentView?.frame.height ?? 0) > $0.contentView.bounds.height + 1 }
            .max { $0.frame.height < $1.frame.height }
    }

    private static func shoot(_ rig: Rig, size: NSSize, name: String, scroll: CGFloat = 0) async throws {
        let host = NSHostingView(rootView: scene(rig, size: size))
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        defer { window.contentView = nil; window.close() }
        for _ in 0..<12 {
            host.layoutSubtreeIfNeeded()
            try await Task.sleep(for: .milliseconds(90))
        }
        if scroll > 0 {
            let feed = try #require(feedScroll(in: host), "No scroll view that scrolls")
            let flipped = feed.documentView?.isFlipped ?? true
            let height = feed.documentView?.frame.height ?? 0
            let y = flipped ? scroll : max(0, height - feed.contentView.bounds.height - scroll)
            feed.contentView.scroll(to: NSPoint(x: 0, y: y))
            feed.reflectScrolledClipView(feed.contentView)
            for _ in 0..<8 {
                host.layoutSubtreeIfNeeded()
                try await Task.sleep(for: .milliseconds(90))
            }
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
