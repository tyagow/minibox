import SwiftUI
import Testing
@testable import MiniBoxApp
@testable import MiniBoxCore
@testable import PrismTool
@testable import SnapShotTool
@testable import TickerTool

/// Draws the real windows to PNG files with invented data: `MINIBOX_PREVIEW_DIR=/tmp/x ./scripts/test.sh --filter SurfacePreview`.
@MainActor @Suite(.serialized, .enabled(if: ProcessInfo.processInfo.environment["MINIBOX_PREVIEW_DIR"] != nil))
struct SurfacePreviewTests {
    static func write(_ view: some View, _ size: NSSize, _ name: String) async throws {
        let folder = URL(fileURLWithPath: try #require(ProcessInfo.processInfo.environment["MINIBOX_PREVIEW_DIR"]))
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        _ = NSApplication.shared
        let host = NSHostingView(rootView: view.frame(width: size.width, height: size.height).environment(\.colorScheme, .dark))
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        MiniBoxWindowDragInstaller.install(on: window)
        for _ in 0..<4 {
            host.layoutSubtreeIfNeeded()
            try await Task.sleep(for: .milliseconds(60))
        }
        let rep = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: rep)
        try #require(rep.representation(using: .png, properties: [:])).write(to: folder.appendingPathComponent(name + ".png"))
        window.contentView = nil
        window.close()
    }

    private nonisolated static func answer(_ verdict: String, _ sentence: String, _ reason: String,
                                           missing: [String] = [], facts: [(String, String)] = [], quote: String = "") -> String {
        let list = facts.map { #"{"nome":"\#($0.0)","valor":"\#($0.1)"}"# }.joined(separator: ",")
        let gaps = missing.map { "\"\($0)\"" }.joined(separator: ",")
        return #"{"veredito":"\#(verdict)","frase":"\#(sentence)","motivo":"\#(reason)","falta":[\#(gaps)],"fatos":[\#(list)],"trecho":"\#(quote)"}"#
    }

    @Test func diagrams() async throws {
        let sources: [(String, String, CGFloat)] = [
            ("fluxo", MiniBoxDiagramTests.login, 760),
            ("conversa", """
            sequenceDiagram
              participant V as Você
              participant A as Claude Code
              participant S as Servidor
              A->>V: Posso publicar a versão 2.4?
              V-->>A: Sim, publicar
              A->>S: Envia a versão
              alt Testes passam
                S-->>A: No ar
                A-->>V: Publicado, 212 testes
              else
                S-->>A: Volta para a 2.3
              end
            """, 560),
            ("tempo", "timeline\n title Obra da casa\n Janeiro : Projeto aprovado : Licença\n Março : Fundação\n Junho : Telhado : Instalação elétrica", 420),
            ("temas", "mindmap\n  root((Casa))\n    Água\n      Poço\n      Caixa de 5 mil litros\n    Energia\n      Solar\n    Acesso", 620),
            ("partes", "pie title Gasto do mês\n \"Casa\" : 60\n \"Transporte\" : 25\n \"Lazer\" : 15", 300)
        ]
        for (name, source, height) in sources {
            let diagram = try #require(MiniBoxDiagram(mermaid: source))
            for lens in MiniBoxDiagramLens.all(for: diagram) {
                let view = MiniBoxDiagramView(diagram, source: source, accent: PrismChatMode.visual.color, lens: lens, onAsk: { _ in })
                    .padding(20).frame(maxHeight: .infinity, alignment: .top).background(Color(red: 0.07, green: 0.08, blue: 0.11))
                    .environment(\.miniboxScale, MiniBoxScaleMetrics(text: 1.25))
                try await Self.write(view, NSSize(width: 720, height: height), "desenho-\(name)-\(lens.rawValue)")
            }
        }
    }

    @Test func ticker() async throws {
        let readings: [(String, String)] = [
            ("Publicar a versão", Self.answer("precisa", "Corrige a perda de rascunhos. Os 212 testes passaram e dá para desfazer em 1 clique.", "espera você",
                facts: [("Testes", "212/212"), ("Desfazer", "1 clique"), ("Usuários afetados", "38")],
                quote: "A correção resolve a perda de rascunhos relatada por 38 usuários.")),
            ("Apagar a tabela", Self.answer("precisa", "Quer apagar dados de clientes e não diz se há cópia.", "espera você",
                                            missing: ["se existe cópia", "quantos clientes", "como desfazer"])),
            ("gasto", Self.answer("saber", "O gasto com IA subiu 40% esta semana, por causa dos testes noturnos.", "gasto mudou")),
            ("Teste de login", Self.answer("saber", "Um teste de login foi desligado para o resto passar.", "teste desligado"))
        ]
        for (name, text, density) in [("125", 1.25, MiniBoxVisualDensity.balanced), ("144xl", 1.44, .xl)] {
            let suite = "minibox.test.preview.\(UUID())"
            let defaults = try #require(UserDefaults(suiteName: suite))
            let url = FileManager.default.temporaryDirectory.appendingPathComponent(suite + ".json")
            defer {
                defaults.removePersistentDomain(forName: suite)
                try? FileManager.default.removeItem(at: url)
            }
            let reader = TickerReader { _, prompt in
                readings.first { prompt.contains($0.0) }?.1 ?? Self.answer("ruido", "Rotina sem novidade.", "rotina")
            }
            let hud = TickerHUDController(store: TickerStore(storageURL: url), config: .init(defaults: defaults),
                                          urgency: .init(defaults: defaults), defaults: defaults, reader: reader)
            hud.config.displayScale.set(readingScale: text, density: density, persist: false)
            let store = hud.store
            try await Self.write(TickerSurfaceView(controller: hud), NSSize(width: 560, height: 420), "ticker-\(name)-0-vazio")
            try await Self.write(TickerSurfaceView(controller: hud), NSSize(width: 560, height: 56), "ticker-\(name)-0-barra")
            let yes = TickerCardAction(id: "yes", label: "Publicar", style: .primary), no = TickerCardAction(id: "no", label: "Esperar")
            for text in ["Comecei a tarefa de revisão", "Terminei sem problemas", "[BREAKING] Ataque bloqueado pelo WAF"] {
                store.post(text: text, source: "Codex", priority: text.contains("BREAKING") ? .breaking : .normal)
            }
            store.post(text: "Relatório semanal de gasto", fullContent: "gasto subiu 40%", source: "Gemini")
            store.post(text: "Teste de login pulado no CI", fullContent: "skip", source: "Antigravity")
            let bare = try #require(store.post(text: "Apagar a tabela antiga de clientes?", source: "Codex", priority: .urgent,
                                               interaction: .init(actions: [.init(id: "approve", label: "Apagar", style: .destructive), no])))
            let full = try #require(store.post(text: "Publicar a versão 2.4 agora?", fullContent: """
            A correção resolve a perda de rascunhos relatada por 38 usuários.
            Testes: 212/212
            | Etapa | Resultado |
            | --- | --- |
            | Canário 10% | sem erros |
            | Banco | sem mudança |
            Para desfazer: 1 clique no painel.
            """, source: "Claude Code", interaction: .init(actions: [yes, no])))
            for item in store.activeItems { _ = await reader.waitForReading(item, seconds: 5) }

            let surface = TickerSurfaceView(controller: hud)
            let boost = min(1.38, 1 + (text - 1) * 0.85)
            let narrow = NSSize(width: (460 * boost).rounded(), height: (560 * boost).rounded())
            try await Self.write(surface, NSSize(width: 920, height: density == .xl ? 63 : 56), "ticker-\(name)-1-barra")
            try await Self.write(surface, narrow, "ticker-\(name)-2-inbox")
            try await Self.write(surface, NSSize(width: 410, height: 600), "ticker-\(name)-2-estreito")
            hud.showFiltered = true
            try await Self.write(surface, narrow, "ticker-\(name)-3-filtradas")
            hud.showFiltered = false
            hud.open(full)
            try await Self.write(surface, narrow, "ticker-\(name)-4-decisao")
            try await Self.write(surface, NSSize(width: 1180, height: 760), "ticker-\(name)-5-lado-a-lado")
            hud.open(bare)
            try await Self.write(surface, narrow, "ticker-\(name)-6-sem-contexto")
            _ = hud.askForContext(bare)
            try await Self.write(surface, narrow, "ticker-\(name)-7-recibo")
            // Local question, question to the sender, its answer, and a choice that waits for one click.
            hud.engine = TickerAILayerEngine { _, prompt in
                prompt.hasSuffix("voltar atrás?") ? "RESPONDER: Sim. É 1 clique no painel." : prompt.hasSuffix("publicar") ? "ESCOLHER yes" : "PERGUNTAR"
            }
            hud.open(full)
            await hud.talk("Dá para voltar atrás?", about: full)?.value
            try await Self.write(surface, narrow, "ticker-\(name)-8-sua-ia")
            await hud.talk("Quem já testou isso fora do time?", about: full)?.value
            let waiting = try #require(store.items.first { $0.id == full.id }?.interaction)
            let sent = try #require(waiting.response)
            TickerResponseBroker.shared.markDeliveredToAgent(interactionID: waiting.interactionID, expectedResponseID: sent.id, via: "mcp", store: store)
            try await Self.write(surface, narrow, "ticker-\(name)-9-perguntou")
            TickerResponseBroker.shared.appendAgentReply(interactionID: waiting.interactionID, expectedResponseID: sent.id.uuidString,
                message: "Doze clientes usaram por 6 dias, sem erro. Dois pediram um aviso quando o rascunho é salvo.", store: store)
            let answered = try #require(store.items.first { $0.id == full.id })
            hud.refreshAnswered(answered)
            await hud.talk("pode publicar", about: answered)?.value
            try await Self.write(surface, narrow, "ticker-\(name)-10-resposta")
            try await Self.write(surface, NSSize(width: 1180, height: 760), "ticker-\(name)-11-conversa-larga")
            hud.closeDetail()
            for view in TickerHUDPresentation.allCases where view != .bar {
                hud.layout.view = view
                let first = view.firstSize
                let size = NSSize(width: (first.width * boost).rounded(), height: (first.height * boost).rounded())
                try await Self.write(surface, size, "radar-\(name)-\(view.rawValue)")
                try await Self.write(surface, NSSize(width: 410, height: 600), "radar-\(name)-\(view.rawValue)-estreito")
                hud.closeDetail()
            }
            let options = TickerRadarOptions(controller: hud).environment(\.miniboxScale, hud.config.displayScale.metrics)
            hud.layout.view = .columns
            try await Self.write(options, NSSize(width: 440, height: 640), "radar-\(name)-opcoes")
        }
    }

    @Test func prism() async throws {
        let chat = IngestedText(text: "", sourceAppName: "Quick Chat", method: "Quick Chat")
        let empty = PrismCardSession(ingested: chat)
        let talk = PrismCardSession(ingested: chat)
        talk.title = "Onde hospedar o site"
        talk.turns = [
            PrismConversationTurn(prompt: "Qual hospedagem é melhor para um site pequeno?", markdown: "Use hospedagem estática. É grátis e não cai.",
                                  metrics: "Qwen · 1ª palavra em 310 ms · 92 tok/s", isRunning: false, tier: .quickSummary),
            PrismConversationTurn(prompt: "Compare duas opções em uma tabela", markdown: """
            A **opção A** custa menos e basta para você.

            | Critério | Opção A | Opção B |
            | --- | --- | --- |
            | Preço por mês | R$ 0 | R$ 25 |
            | Tempo para publicar | 1 min | 5 min |

            - Troque para a B só se precisar de banco de dados.
            """, webSources: [.init(title: "Preços", url: "https://example.com/a"), .init(title: "Guia", url: "https://docs.example.org/b")],
                                  metrics: PrismConversationTurn.fallbackPrefix + "M5 Max indisponível → usando M4 Qwen4 local", isRunning: false, tier: .quickSummary)
        ]
        let brief = PrismCalmBrief(needsYou: true, statusLabel: "Precisa de você · sexta 16h",
                                   onlyThingThatMatters: "Aprovar o limite de 64 conexões para a memória parar de subir.",
                                   whatYouCanIgnore: "a migração das 6h30, que já deu certo.", suggestedReply: "Aprovado, pode aplicar.",
                                   steps: [.init(label: "Resolvido", sentence: "A migração terminou sem parar o sistema."),
                                           .init(label: "Sua parte", sentence: "Aprovar o limite de 64 conexões até sexta.")])
        let report = PrismCardSession(ingested: IngestedText(text: "Relatório longo da migração do banco.", sourceAppName: "Safari", method: "Teste"))
        report.title = "Migração do banco"
        report.turns = [PrismConversationTurn(prompt: nil, markdown: brief.formattedMarkdown, calmBrief: brief, isRunning: false, tier: .quickSummary)]
        let secret = PrismCardSession(ingested: chat, isEphemeral: true)
        secret.turns = [PrismConversationTurn(prompt: "Diagrama: como funciona a entrada no app",
                                              markdown: "Quem já tem conta só digita a senha.\n\n```mermaid\n\(MiniBoxDiagramTests.login)\n```",
                                              isRunning: false, tier: .visualCanvas)]
        for (name, text, density) in [("125", 1.25, MiniBoxVisualDensity.balanced), ("144xl", 1.44, .xl)] {
            let suite = "minibox.test.preview.\(UUID())"
            let defaults = try #require(UserDefaults(suiteName: suite))
            defer { defaults.removePersistentDomain(forName: suite) }
            let scale = MiniBoxDisplayScale(defaults: defaults)
            scale.set(readingScale: text, density: density, persist: false)
            for (label, session) in [("1-vazio", empty), ("2-conversa", talk), ("3-resumo", report), ("6-anonima", secret)] {
                let view = PrismFloatingCardView(hostState: PrismCardHostState(initialSession: session)).environment(\.miniboxScale, scale.metrics)
                try await Self.write(view, NSSize(width: 900, height: 700), "prism-\(name)-\(label)")
                if label == "1-vazio" {
                    let host = PrismCardHostState(initialSession: session)
                    host.hoveredTool = "mode.web"
                    let hover = PrismFloatingCardView(hostState: host).environment(\.miniboxScale, scale.metrics)
                    try await Self.write(hover, NSSize(width: 900, height: 700), "prism-\(name)-5-mouse")
                }
                if label == "2-conversa" { try await Self.write(view, NSSize(width: 560, height: 700), "prism-\(name)-4-estreito") }
            }
        }
    }

    /// Stands for an app that is in the window, with invented data.
    private final class PreviewApp: MiniApp {
        let id: String, name = "Exemplo", tagline = "Exemplo", symbolName = "star", accentColor = Color.blue
        let category = MiniAppCategory.productivity, defaultHotkey: HotkeyDescriptor? = nil, menuActions: [MiniAppMenuAction] = []
        let page: AnyView
        init(_ id: String, _ page: some View) { self.id = id; self.page = AnyView(page) }
        func triggerPrimaryAction() {}
        func makeMainView() -> AnyView? { page }
    }

    /// Invented captures: soft shapes that look like windows, in several sizes.
    private static func captures(in folder: URL, count: Int) throws {
        for index in 0..<count {
            let size = [(1440, 900), (900, 1100), (1600, 620), (720, 480)][index % 4]
            let space = CGColorSpaceCreateDeviceRGB()
            let context = try #require(CGContext(data: nil, width: size.0, height: size.1, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                                                 bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
            let hue = CGFloat(index) / CGFloat(count)
            context.setFillColor(NSColor(hue: hue, saturation: 0.35, brightness: 0.32, alpha: 1).cgColor)
            context.fill(CGRect(x: 0, y: 0, width: size.0, height: size.1))
            for line in 0..<7 {
                context.setFillColor(NSColor(hue: hue, saturation: 0.25, brightness: line == 0 ? 0.95 : 0.6, alpha: 1).cgColor)
                context.fill(CGRect(x: 80, y: size.1 - 120 - line * 60, width: [520, 380, 460, 300, 420, 360, 240][line], height: line == 0 ? 34 : 18))
            }
            let image = try #require(context.makeImage())
            let url = folder.appendingPathComponent("captura-\(index + 1).png")
            let file = try #require(CGImageDestinationCreateWithURL(url as CFURL, "public.png" as CFString, 1, nil))
            CGImageDestinationAddImage(file, image, nil)
            let isWritten = CGImageDestinationFinalize(file)
            #expect(isWritten)
            try FileManager.default.setAttributes([.creationDate: Date().addingTimeInterval(-3_700 * Double(index * index + 1))], ofItemAtPath: url.path)
        }
    }

    @Test func window() async throws {
        let suite = "minibox.test.preview.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        // Next to the pictures: other runs on the same Mac empty the shared temporary folder.
        let output = try #require(ProcessInfo.processInfo.environment["MINIBOX_PREVIEW_DIR"])
        let folder = URL(fileURLWithPath: output).appendingPathComponent(".\(suite)")
        try FileManager.default.createDirectory(at: folder.appendingPathComponent("vazio"), withIntermediateDirectories: true)
        defer {
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: folder)
        }
        try Self.captures(in: folder, count: 9)
        let reader = TickerReader { _, prompt in
            prompt.contains("Publicar") ? Self.answer("precisa", "Corrige a perda de rascunhos. Os 212 testes passaram e dá para desfazer em 1 clique.", "espera você",
                facts: [("Testes", "212/212"), ("Desfazer", "1 clique"), ("Pessoas afetadas", "38")])
                : prompt.contains("Apagar") ? Self.answer("precisa", "Quer apagar dados antigos e não diz se há cópia.", "espera você", missing: ["se existe cópia"])
                : Self.answer("saber", "O gasto com IA subiu 40% esta semana.", "gasto mudou")
        }
        let config = TickerConfigStore(defaults: defaults), store = TickerStore(storageURL: folder.appendingPathComponent("radar.json"))
        let radar = TickerHUDController(store: store, config: config, urgency: .init(defaults: defaults), place: .main, defaults: defaults, reader: reader)
        config.isHUDVisible = false
        let no = TickerCardAction(id: "no", label: "Esperar")
        store.post(text: "Gasto com IA da semana", fullContent: "subiu 40%", source: "Gemini")
        store.post(text: "Apagar a tabela antiga de pedidos?", source: "Codex", interaction: .init(actions: [.init(id: "go", label: "Apagar", style: .destructive), no]))
        let full = try #require(store.post(text: "Publicar a versão 2.4 agora?", fullContent: "Testes: 212/212", source: "Claude Code",
                                           interaction: .init(actions: [.init(id: "yes", label: "Publicar", style: .primary), no])))
        for item in store.activeItems { _ = await reader.waitForReading(item, seconds: 5) }

        let storage = SnapShotStorage(defaults: defaults, customFolder: folder)
        let nothing = SnapShotStorage(defaults: defaults, customFolder: folder.appendingPathComponent("vazio"))
        func captures(_ storage: SnapShotStorage, opened: String? = nil, canSee: Bool = true) -> SnapShotPage {
            SnapShotPage(storage: storage, shortcut: "⌘⇧X", onCapture: {}, onCaptureScreen: {}, onAnnotate: { _ in }, canSeeScreen: { canSee },
                         selectedID: opened, openedID: opened)
        }
        let registry = MiniAppRegistry(defaults: defaults, registerSystemHotkeys: false)
        registry.register(PreviewApp("ticker", TickerSurfaceView(controller: radar, floatingRadar: radar)))
        registry.register(PreviewApp("prism", MiniBoxTheme.Obsidian.canvas))
        registry.register(PreviewApp("snapshot", captures(storage)))
        let navigation = MainNavigation(registry: registry, defaults: defaults, questions: { store.pendingActionItems.count }, problems: { 2 })

        let sizes = [("janela", NSSize(width: 1240, height: 800)), ("minima", MainWindowController.minimum)]
        for (name, text, density) in [("100", 1.0, MiniBoxVisualDensity.balanced), ("125", 1.25, .balanced), ("144xl", 1.44, .xl)] {
            let scale = config.displayScale
            scale.set(readingScale: text, density: density, persist: false)
            for (label, size) in sizes {
                for place in MainPlace.allCases {
                    navigation.open(place)
                    if place == .radar, label == "janela" { radar.open(full) } else { radar.closeDetail() }
                    let view = MainWindowView(navigation: navigation, updater: .shared, onSearch: {}) { Text("Ajustes") }
                    // The buttons of the window, which a borderless test window does not have.
                        .overlay(alignment: .topLeading) {
                            HStack(spacing: 8) { ForEach([Color.red, .yellow, .green], id: \.self) { Circle().fill($0).frame(width: 12) } }
                                .frame(height: 12).padding(.leading, 13).padding(.top, 13)
                        }
                        .environment(\.miniboxScale, scale.metrics).font(scale.metrics.font(.body))
                    try await Self.write(view, size, "janela-\(name)-\(label)-\(place.rawValue)")
                }
            }
            let page = NSSize(width: 880, height: 640), metrics = scale.metrics
            try await Self.write(captures(nothing, canSee: false).environment(\.miniboxScale, metrics), page, "capturas-\(name)-vazio")
            try await Self.write(captures(storage, opened: storage.items[1].id).environment(\.miniboxScale, metrics), page, "capturas-\(name)-aberta")

            let model = CommandPaletteModel()
            AppSearch.register(registry: registry, navigation: navigation, commands: AppCommands(), captures: storage)
            defer { for id in ["minibox.shell.actions", "minibox.shell.screenshots"] { MiniBoxCommandSearch.shared.unregisterProvider(id: id) } }
            let palette = NSSize(width: 620 * text, height: 460 * text)
            for (label, query) in [("inicio", ""), ("busca", "config"), ("nada", "xyzw")] {
                model.reset()
                model.query = query
                try await Self.write(CommandPaletteView(model: model) { _ in }.environment(\.miniboxScale, metrics), palette, "busca-\(name)-\(label)")
            }
        }
    }
}
