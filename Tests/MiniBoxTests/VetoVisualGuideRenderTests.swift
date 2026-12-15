import AppKit
import SwiftUI
import Testing
@testable import MiniBoxApp
@testable import MiniBoxCore
@testable import MiniBoxSharedCore
@testable import TickerTool

/// Pictures for a how-to-test guide of the Veto visual cards, with the invented test report:
/// `VETO_GUIDE_DIR=/tmp/guide ./scripts/test.sh --filter VetoVisualGuideRender`. Reads nothing real.
@MainActor @Suite(.serialized, .enabled(if: ProcessInfo.processInfo.environment["VETO_GUIDE_DIR"] != nil))
struct VetoVisualGuideRenderTests {
    static let title = "Teste dos cards: Placar, Decisão e Passos"
    static let body = """
    Relatório de exemplo pedido pelo Tiago para testar os cards animados do Veto. Os dados são inventados.

    A suíte de testes passou em 38 de 40 casos. Os 2 que falharam são de rede lenta; o build do app ficou pronto em 4 minutos; nenhum erro novo apareceu.

    Comparamos Postgres ou SQLite para o cache local.
    Postgres: aguenta muitos acessos ao mesmo tempo, mas precisa de um servidor rodando.
    SQLite: é um arquivo só, abre na hora, mas trava com muitas escritas juntas.
    Recomendo SQLite, porque o cache é de um usuário só.

    Plano de entrega:
    1. Gerar o build novo
    2. Rodar os testes completos
    3. Instalar no Mac
    4. Abrir o Radar e conferir os cards

    Próximo passo: instalar o build e conferir os cards no Radar.
    """

    static func write(_ view: some View, _ size: NSSize, _ name: String) async throws {
        let dir = URL(fileURLWithPath: ProcessInfo.processInfo.environment["VETO_GUIDE_DIR"]!, isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let scene = ZStack {
            LinearGradient(colors: [Color(red: 0.13, green: 0.20, blue: 0.36), Color(red: 0.55, green: 0.42, blue: 0.48)],
                           startPoint: .top, endPoint: .bottom)
            view.frame(width: size.width, height: size.height)
        }
        .environment(\.miniboxAppearanceLevel, MiniBoxTransparency.glass.level)
        .environment(\.miniboxDesktopLuminance, 0.25)
        .environment(\.miniboxCanvasIntroOverride, 1)
        let rep = try await RadarW16FRenderTests.draw(scene, size)
        try #require(rep.representation(using: .png, properties: [:])).write(to: dir.appendingPathComponent(name + ".png"))
    }

    private final class Page: MiniApp {
        let id: String, name = "Exemplo", tagline = "Exemplo", symbolName = "star", accentColor = Color.blue
        let category = MiniAppCategory.productivity, defaultHotkey: HotkeyDescriptor? = nil, menuActions: [MiniAppMenuAction] = []
        init(_ id: String) { self.id = id }
        func triggerPrimaryAction() {}
        func makeMainView() -> AnyView? { nil }
    }

    @Test func pictures() async throws {
        let compiled = VisualSceneCompiler.compileTier0(title: Self.title, body: Self.body)
        print("GUIDE lens", compiled.activeLens.rawValue, "options", compiled.spec.suggestedLenses.map(\.id.rawValue),
              "gate", compiled.metrics.passesAntiSlopGate)

        let suite = "minibox.test.guide.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(suite + ".json")
        defer { defaults.removePersistentDomain(forName: suite); try? FileManager.default.removeItem(at: url) }
        let reader = TickerReader(defaults: defaults) { _, _ in
            #"{"veredito":"info","frase":"Teste dos cards com dados inventados.","motivo":"inventado","falta":[],"fatos":[],"trecho":""}"#
        }
        let store = TickerStore(storageURL: url)
        let config = TickerConfigStore(defaults: defaults)
        config.isHUDVisible = false
        config.displayScale.set(readingScale: 1.0, density: .balanced, persist: false)
        let floating = TickerHUDController(store: store, config: config, urgency: .init(defaults: defaults),
                                           place: .floating, defaults: defaults, reader: reader)
        let main = TickerHUDController(store: store, config: config, urgency: .init(defaults: defaults),
                                       place: .main, defaults: defaults, reader: reader)
        let item = try #require(store.post(text: Self.title, fullContent: Self.body, source: "Veto visual", messageType: "report"))
        _ = await reader.waitForReading(item, seconds: 5)

        let registry = MiniAppRegistry(defaults: defaults, registerSystemHotkeys: false)
        for id in ["ticker", "prism", "snapshot"] { registry.register(Page(id)) }
        let navigation = MainNavigation(registry: registry, defaults: defaults, questions: { store.pendingActionItems.count }, problems: { 0 })
        navigation.open(.radar)
        let metrics = config.displayScale.metrics
        func window() -> some View {
            MainWindowView(navigation: navigation, updater: .shared, onSearch: {}, placeView: { place, _ in
                place == .radar ? AnyView(TickerSurfaceView(controller: main, floatingRadar: floating)) : nil
            }) { EmptyView() }
                .environment(\.mainGlassNativeBlur, false)
                .environment(\.miniboxShellNativeBlur, false)
                .environment(\.miniboxScale, metrics).font(metrics.font(.body))
        }
        for host in [floating, main] { host.present(.list) }
        try await Self.write(window(), NSSize(width: 1440, height: 900), "1-radar-lista")
        for host in [floating, main] { host.open(item) }
        try await Self.write(window(), NSSize(width: 1440, height: 900), "2-relatorio-aberto")

        for lens in [VisualLensID.score, .choice, .steps] {
            var history = VisualSceneReframeHistory(current: compiled)
            history.selectLens(lens)
            let r = history.current
            let view = MiniBoxVisualCanvasView(spec: r.spec, document: r.document, activeLens: r.activeLens,
                                               canUndoReframe: false, isTheaterMode: false,
                                               accent: MiniBoxTheme.PlaceAccent.radar.color,
                                               onSelectLens: { _ in }, onUndoReframe: {})
                .padding(16).background(MiniBoxVisualCanvasPalette.card.color)
                .environment(\.miniboxScale, metrics)
            try await Self.write(view, NSSize(width: 760, height: 480), "3-lente-\(lens.rawValue)")
        }

        // The Decisão lens in its three modes: a report, a card whose answers are the options, a card with other answers.
        var history = VisualSceneReframeHistory(current: compiled)
        history.selectLens(.choice)
        let r = history.current
        let modes: [(String, VisualCanvasAnswer?)] = [
            ("4a-decisao-relatorio", nil),
            ("4b-decisao-opcoes-clicaveis", VisualCanvasAnswer(choices: [.init(id: "pg", label: "Postgres"), .init(id: "lite", label: "SQLite")]) { _ in }),
            ("4c-decisao-botoes-do-card", VisualCanvasAnswer(choices: [.init(id: "ok", label: "Aprovar o plano"), .init(id: "no", label: "Pedir outra opção")]) { _ in }),
        ]
        for (name, answer) in modes {
            let view = MiniBoxVisualCanvasView(spec: r.spec, document: r.document, activeLens: r.activeLens,
                                               canUndoReframe: false, isTheaterMode: false,
                                               accent: MiniBoxTheme.PlaceAccent.radar.color,
                                               onSelectLens: { _ in }, onUndoReframe: {})
                .padding(16).background(MiniBoxVisualCanvasPalette.card.color)
                .environment(\.miniboxScale, metrics)
                .environment(\.miniboxCanvasAnswer, answer)
            try await Self.write(view, NSSize(width: 760, height: name.hasSuffix("botoes-do-card") ? 600 : 540), name)
        }
    }
}
