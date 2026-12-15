import AppKit
import SwiftUI
import Testing
@testable import MiniBoxApp
@testable import MiniBoxCore
@testable import TickerTool

/// W16L pictures of the Teatro: a decision card before, during and after its answer, a report with its own
/// answers, and the Radar's items beside the stage. Invented cards only; the private AI is a stub.
/// Runs only with `MINIBOX_W16L_DIR` set (and `MINIBOX_W16L_LABEL` = before | after).
@MainActor @Suite(.serialized)
struct TeatroW16LRenderTests {
    static let decisionStaging = """
    {"respostas":[
     {"tipo":"decide","resumo":"Publicar o build 2.1.300 agora ou amanhã.","resposta":"Uma decisão: publicar agora ou adiar.",
      "legenda":"Uma decisão espera por você: publicar agora ou adiar."},
     {"tipo":"happened","resumo":"O build 2.1.300 passou nos testes.","resposta":"O build 2.1.300 está pronto e passou nos testes.",
      "legenda":"O build está pronto."},
     {"tipo":"matters","resumo":"Corrige o atraso do Radar.","resposta":"Corrige o atraso de 2 s ao abrir o Radar.",
      "legenda":"Corrige o atraso do Radar."},
     {"tipo":"proof","resumo":"412 testes, 0 falhas.","resposta":"412 testes passaram, nenhum falhou.","legenda":"412 testes passaram."},
     {"tipo":"risk","resumo":"Sem teste no monitor vertical.","resposta":"Ninguém testou no monitor vertical.","legenda":"Falta o monitor vertical."}],
     "cortes":"Cortei o log do build.","mostrados":5,"primeira_pergunta":"","acao":"",
     "decisoes":[{"pergunta":"Publicar o build 2.1.300 agora?","opcoes":["Publicar","Adiar"]}]}
    """

    /// A plain report with nothing to answer: the cut card's one suggested question. The old staging asked the
    /// reader something and named a button ("Instalar"); the new one writes what the reader would ask the agent.
    static var cutStaging: String {
        let old = ProcessInfo.processInfo.environment["MINIBOX_W16L_LABEL"] == "before"
        let first = old ? "Quer que eu instale o build 2.1.301 no seu Mac agora?" : "Como eu confiro que o Radar abre em 0,4 s?"
        return """
        {"respostas":[
         {"tipo":"happened","resumo":"O build 2.1.301 foi instalado.","resposta":"O build 2.1.301 está instalado e o Radar abre em 0,4 s.",
          "legenda":"O build está instalado."},
         {"tipo":"proof","resumo":"412 testes, 0 falhas.","resposta":"412 testes passaram, nenhum falhou.","legenda":"412 testes passaram."}],
         "cortes":"Cortei o log do build.","mostrados":3,"primeira_pergunta":"\(first)","acao":"Instalar"}
        """
    }

    struct Rig {
        let hud: TickerHUDController
        let decision: TickerItem
        let report: TickerItem
        let plain: TickerItem
        let cleanup: () -> Void
    }

    static func rig() async throws -> Rig {
        let suite = "minibox.test.w16l.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(suite + ".json")
        let decisionStaging = Self.decisionStaging, reportStaging = TheaterDirectorRenderTests.staging, cutStaging = Self.cutStaging
        let reader = TickerReader(infer: { _, prompt in
            prompt.contains("2.1.300") ? decisionStaging : prompt.contains("2.1.301") ? cutStaging : reportStaging
        })
        let hud = TickerHUDController(store: TickerStore(storageURL: url), config: .init(defaults: defaults),
                                      urgency: .init(defaults: defaults), defaults: defaults, reader: reader)
        hud.choiceUndo.sleep = { _ in try? await Task.sleep(for: .seconds(3600)) }
        let store = hud.store
        func reachable(_ item: TickerItem?) throws -> TickerItem {
            var item = try #require(item)
            item.authenticatedPrincipalID = "local:agente-teste"
            store.restore(item)
            return item
        }
        // Four invented neighbours for the Radar's item list.
        _ = try reachable(store.post(text: "Backup noturno concluído: 18 GB em 6 min", source: "Agente Backup", messageType: "report"))
        _ = try reachable(store.post(text: "Teste de carga: 3 de 41 cenários falharam", source: "Agente Carga", messageType: "report"))
        _ = try #require(store.post(text: "Revisar o contrato do fornecedor de selos?", source: "Agente Compras",
                                    interaction: TickerInteractionState(templateID: "decision", ownerPrincipalID: "agente-compras",
                                                                        actions: [.init(id: "ok", label: "Aprovar", style: .primary),
                                                                                  .init(id: "no", label: "Recusar")])))
        let colour = try #require(store.post(text: "Escolher a cor do selo da loja", source: "Agente Design",
                                             interaction: TickerInteractionState(templateID: "decision", ownerPrincipalID: "agente-design",
                                                                                 actions: [.init(id: "terra", label: "Terra", style: .primary),
                                                                                           .init(id: "musgo", label: "Musgo")])))
        if let id = colour.interaction?.interactionID {
            _ = store.updateInteraction(interactionID: id) { state in
                state.status = .responded
                state.response = TickerUserResponse(actionID: "terra", actionLabel: "Terra", respondedAt: Date().addingTimeInterval(-600))
            }
        }
        let report = try reachable(store.post(text: TheaterReportFixture.title, fullContent: TheaterReportFixture.body,
                                              source: "Opus driver", messageType: "report"))
        let decision = try #require(store.post(
            text: "Publicar o build 2.1.300 agora?",
            fullContent: """
            # Build 2.1.300 pronto
            O build 2.1.300 passou em 412 testes e corrige o atraso de 2 s ao abrir o Radar.
            ## O que preciso de você
            1. Publicar o build 2.1.300 agora ou adiar para amanhã.
            """,
            source: "Agente Build",
            interaction: TickerInteractionState(templateID: "decision", ownerPrincipalID: "agente-build",
                                                actions: [.init(id: "publish", label: "Publicar", style: .primary),
                                                          .init(id: "later", label: "Adiar")])))
        let plain = try reachable(store.post(
            text: "Build 2.1.301 instalado: o Radar abre em 0,4 s",
            fullContent: """
            # Build 2.1.301 instalado
            O build 2.1.301 está instalado. O Radar abre em 0,4 s, antes levava 2 s.
            ## Prova
            - 412 testes passaram, nenhum falhou.
            - Build conferido no Mac.
            """,
            source: "Agente Build", messageType: "report"))
        for item in store.items { await hud.reader.direct(item) }
        return Rig(hud: hud, decision: decision, report: report, plain: plain, cleanup: {
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: url)
        })
    }

    static let sizes: [(name: String, size: NSSize)] = [("1440x900", NSSize(width: 1440, height: 900)),
                                                         ("1024x700", NSSize(width: 1024, height: 700))]
    static let texts: [CGFloat] = [1.0, 1.44]

    @Test(.enabled(if: ProcessInfo.processInfo.environment["MINIBOX_W16L_DIR"] != nil))
    func pictures() async throws {
        let folder = URL(fileURLWithPath: try #require(ProcessInfo.processInfo.environment["MINIBOX_W16L_DIR"]))
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        for (sizeName, size) in Self.sizes {
            for text in Self.texts {
                let suffix = "\(sizeName)-t\(text == 1 ? "100" : "144")"
                let only = ProcessInfo.processInfo.environment["MINIBOX_W16L_SCENES"]
                for scene in Scene.allCases where only.map({ $0.contains(scene.rawValue) }) ?? true {
                    let rig = try await Self.rig()
                    defer { rig.cleanup() }
                    let stage = try await scene.stage(rig)
                    let png = try await Self.render(stage, size: size, text: text)
                    try png.write(to: folder.appendingPathComponent("\(scene.rawValue)-\(suffix).png"))
                }
            }
        }
    }

    @MainActor enum Scene: String, CaseIterable {
        case decisionIdle = "1-decisao-antes-do-clique"
        case decisionDuring = "2-decisao-durante-4s"
        case decisionAnswered = "3-decisao-respondida"
        case reportIdle = "4-relatorio"
        case reportDock = "5-relatorio-pergunta-durante-4s"
        case reportOK = "5b-relatorio-ok"
        case mapOpen = "6-itens-abertos"
        case mapCollapsed = "7-itens-recolhidos"
        case cutSuggestion = "8-relatorio-simples-sugestao"

        func stage(_ rig: Rig) async throws -> AnyView {
            let hud = rig.hud
            let decision = rig.decision
            let draft = hud.store.decisions.draft(for: decision)
            let publish = try #require(decision.interaction?.actions.first)
            switch self {
            case .decisionIdle:
                return AnyView(TickerTheaterStageView(itemID: decision.id, controller: hud, onToggleNativeFullScreen: {}, onClose: {}))
            case .decisionDuring:
                // The click on "Publicar": the Radar's own undo window.
                hud.scheduleChoice(publish, for: decision, draft: draft, confirmed: false)
                return AnyView(TickerTheaterStageView(itemID: decision.id, controller: hud, onToggleNativeFullScreen: {}, onClose: {}))
            case .decisionAnswered:
                hud.scheduleChoice(publish, for: decision, draft: draft, confirmed: false)
                hud.choiceUndo.fire(decision.id)
                return AnyView(TickerTheaterStageView(itemID: decision.id, controller: hud, onToggleNativeFullScreen: {}, onClose: {}))
            case .reportIdle:
                return AnyView(TickerTheaterStageView(itemID: rig.report.id, controller: hud, onToggleNativeFullScreen: {}, onClose: {}))
            case .reportDock:
                Self.clickDockSend(hud, rig.report)
                return AnyView(TickerTheaterStageView(itemID: rig.report.id, controller: hud, onToggleNativeFullScreen: {}, onClose: {}))
            case .reportOK:
                let navigator = TickerTheaterNavigator(itemID: rig.report.id)
                hud.theaterOK(rig.report, navigator: navigator)
                return AnyView(TickerTheaterStageView(itemID: rig.report.id, controller: hud, onToggleNativeFullScreen: {}, onClose: {},
                                                      navigator: navigator))
            case .cutSuggestion:
                return AnyView(TickerTheaterStageView(itemID: rig.plain.id, controller: hud, onToggleNativeFullScreen: {}, onClose: {}))
            case .mapOpen, .mapCollapsed:
                Self.setMap(hud, open: self == .mapOpen)
                return AnyView(TickerTheaterStageView(itemID: rig.report.id, controller: hud, onToggleNativeFullScreen: {}, onClose: {},
                                                      startDepth: .gist, startQuestion: 1))
            }
        }

        /// What the dock's "Enviar" does with "Aprovar" chosen.
        static func clickDockSend(_ hud: TickerHUDController, _ report: TickerItem) {
            hud.scheduleWords("1. Aprovar o atraso de 350 ms? Aprovar", label: "Aprovar", actionID: TickerTheaterWords.decisions,
                              about: report)
        }

        static func setMap(_ hud: TickerHUDController, open: Bool) { TickerTheaterMap.setOpen(open, in: hud.defaults) }
    }

    static func render(_ view: some View, size: NSSize, text: CGFloat) async throws -> Data {
        _ = NSApplication.shared
        let root = view.environment(\.miniboxScale, MiniBoxScaleMetrics(text: text)).environment(\.colorScheme, .dark)
        let host = NSHostingView(rootView: root.frame(width: size.width, height: size.height))
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        for _ in 0..<30 {
            host.layoutSubtreeIfNeeded()
            try await Task.sleep(for: .milliseconds(80))
        }
        let rep = try #require(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size.width * 2), pixelsHigh: Int(size.height * 2),
                                                bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                                colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
        rep.size = size
        host.cacheDisplay(in: host.bounds, to: rep)
        defer {
            window.contentView = nil
            window.close()
        }
        return try #require(rep.representation(using: .png, properties: [:]))
    }
}
