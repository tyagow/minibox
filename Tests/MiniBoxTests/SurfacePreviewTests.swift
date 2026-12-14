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

    @Test func connectedConversations() async throws {
        let desk = SettingsDesk()
        let file = desk.home.appendingPathComponent("history.json")
        let board = TickerStore(storageURL: file)
        let owner = "local:demo"
        let origin = TickerReplyOrigin(["app": "t3code", "environment_id": "desk", "thread_id": "demo"])
        let item = try #require(board.postWithOutcome(text: "Configurar o iPhone em quatro etapas", source: "Norte",
            interaction: .init(provenance: "Norte", ownerPrincipalID: owner, multiTurn: true), origin: origin)).item
        let pilot = TickerAILayerEngine { _, _ in "Confira a data da última **cópia de segurança** antes de transferir os dados." }
        await pilot.chatDirect("O que faço primeiro?", about: item, context: "", consent: .init(store: board))
        let broker = TickerResponseBroker()
        guard case .committed(let reply) = broker.say("A cópia é de hoje. Confira se está completa.", itemID: item.id, store: board) else {
            throw CocoaError(.fileWriteUnknown)
        }
        let interaction = try #require(item.interaction?.interactionID)
        broker.markDeliveredToAgent(interactionID: interaction, expectedResponseID: reply.id, via: "mcp_inbox", store: board)
        let answered = try #require(board.items.first)
        let inbox = TickerResponseInboxStore(board: board)
        try inbox.acknowledge(item: answered, phase: "received", detail: nil, date: Date())
        try inbox.acknowledge(item: answered, phase: "completed", detail: "Cópia conferida", date: Date())
        _ = broker.appendAgentReply(interactionID: interaction, principalID: owner, expectedResponseID: reply.id.uuidString,
            author: "Norte", message: "Está completa. Quando quer fazer a transferência?", resolve: true, store: board)
        _ = broker.say("Pode agendar para amanhã de manhã.", itemID: item.id, store: board)
        board.post(text: "Qual intervalo devo reservar para o teste?", source: "Norte",
                   interaction: .init(ownerPrincipalID: owner, actions: [.init(id: "a", label: "30 minutos")]))
        let restored = TickerStore(storageURL: file)
        let current = try #require(restored.items.first { $0.id == item.id })
        let reader = TickerReader { _, _ in
            Self.answer("saber", "Confira a cópia, transfira os dados, ative a linha e teste as chamadas.", "Quatro etapas")
        }
        _ = await reader.waitForReading(current, seconds: 3)
        let hud = TickerHUDController(store: restored, config: desk.context.ticker, urgency: desk.context.urgency,
                                      defaults: desk.defaults, reader: reader)
        func surface(_ view: some View) -> some View {
            view.padding(26).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .foregroundStyle(MiniBoxTheme.Obsidian.ink).background(MiniBoxTheme.Obsidian.canvas)
                .environment(\.miniboxScale, MiniBoxScaleMetrics(text: 1.12))
        }
        let reading = TickerDesktopReading(item: current, controller: hud, palette: TickerHUDPalette(accent: TickerTheme.radar))
        try await Self.write(surface(reading), NSSize(width: 720, height: 680), "card")
        await restored.askAboutAgent(current.conversationAgent, question: "O que decidi esta semana?") { _, _ in
            "Você pediu a transferência para amanhã de manhã. A cópia foi conferida. O horário ainda depende de confirmação."
        }
        let notebook = TickerAgentSpace(controller: hud, agent: current.conversationAgent)
        try await Self.write(surface(notebook), NSSize(width: 640, height: 560), "agent")
        let machines = desk.context.computers
        machines.beginPairing(name: "Mac do escritório", host: "estudio.exemplo.ts.net")
        let offer = try #require(machines.pairing)
        let token = try #require(machines.redeem(code: offer.code, host: "estudio.exemplo.ts.net"))
        _ = machines.authenticate(bearerToken: token)
        machines.beginPairing(name: "Mac da sala", host: "estudio.exemplo.ts.net")
        desk.navigation.opened = "agents-pair"
        let computers = desk.context.agentEntries.filter { $0.group == "Outros computadores" }
        let pairing = VStack(alignment: .leading, spacing: 12) {
            Text("Ajustes  ·  Agentes").font(.title2.bold()).padding(.horizontal, 16)
            ForEach(computers) { entry in
                Divider()
                SettingRow(entry: entry, navigation: desk.navigation)
            }
        }
        try await Self.write(surface(pairing), NSSize(width: 630, height: 460), "pairing")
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

    @Test func window() async throws { try await renderWindow(maximized: false) }
    @Test func desktop() async throws { try await renderWindow(maximized: true) }

    private func renderWindow(maximized: Bool) async throws {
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
            if prompt.contains("Publicar") {
                return Self.answer("precisa", "O salvamento automático passou nos testes e já protege os rascunhos de 38 pessoas.", "espera você",
                                   facts: [("Testes", "212/212"), ("Reversão", "1 clique"), ("Pessoas", "38")])
            }
            if prompt.contains("Apagar") {
                return Self.answer("precisa", "O arquivo já está no servidor. Ainda falta confirmar a cópia de segurança.", "espera você", missing: ["cópia"])
            }
            if prompt.contains("capa") { return Self.answer("precisa", "As quatro versões da foto estão prontas para comparar.", "espera você") }
            if prompt.contains("Roteiro") { return Self.answer("saber", "O roteiro do curta ganhou duas cenas ao amanhecer.", "edição") }
            if prompt.contains("Legendas") { return Self.answer("saber", "As legendas em português estão sincronizadas.", "revisão") }
            if prompt.contains("Galeria") { return Self.answer("saber", "A galeria abre em menos de um segundo.", "velocidade") }
            return Self.answer("saber", "O gasto com IA subiu 40% esta semana.", "gasto mudou")
        }
        let config = TickerConfigStore(defaults: defaults), store = TickerStore(storageURL: folder.appendingPathComponent("radar.json"))
        let radar = TickerHUDController(store: store, config: config, urgency: .init(defaults: defaults), place: .main, defaults: defaults, reader: reader)
        config.isHUDVisible = false
        let no = TickerCardAction(id: "no", label: "Esperar")
        store.post(text: "Roteiro", fullContent: "Confira a sequência da abertura.", source: "Estúdio")
        store.post(text: "Legendas", fullContent: "A revisão terminou.", source: "Claude Code")
        store.post(text: "Galeria", fullContent: "A primeira imagem aparece em 820 ms.", source: "Codex")
        store.post(text: "Gasto com IA da semana", fullContent: "subiu 40%", source: "Gemini")
        store.post(text: "Escolher a capa do filme?", fullContent: "Há quatro versões da foto.", source: "Estúdio",
                   interaction: .init(actions: [.init(id: "open", label: "Revisar"), no]))
        store.post(text: "Apagar a tabela antiga de pedidos?", source: "Codex", interaction: .init(actions: [.init(id: "go", label: "Apagar", style: .destructive), no]))
        let full = try #require(store.post(text: "Publicar a versão 2.4 agora?", fullContent: """
        ## O que mudou
        As edições ficam no dispositivo até a conexão voltar. Os 38 participantes recuperaram os rascunhos depois de fechar a janela.

        ## Risco
        Uma edição em dois dispositivos ainda pode exigir revisão manual.

        ## Próximo passo
        Liberar primeiro para 10% da equipe e conferir os erros após uma hora.

        | Verificação | Resultado |
        | --- | --- |
        | Testes | 212/212 |
        | Reversão | 1 clique |
        """, source: "Claude Code",
                                           interaction: .init(actions: [.init(id: "yes", label: "Publicar", style: .primary), no])))
        for item in store.activeItems { _ = await reader.waitForReading(item, seconds: 5) }

        let storage = SnapShotStorage(defaults: defaults, customFolder: folder)
        let nothing = SnapShotStorage(defaults: defaults, customFolder: folder.appendingPathComponent("vazio"))
        func captures(_ storage: SnapShotStorage, opened: String? = nil, canSee: Bool = true) -> SnapShotPage {
            SnapShotPage(storage: storage, shortcut: "⌘⇧X", onCapture: {}, onCaptureScreen: {}, onAnnotate: { _ in }, canSeeScreen: { canSee },
                         selectedID: opened, openedID: opened)
        }
        let chat = ChatCoordinator()
        let sampleChat = ChatCoordinator.blank()
        sampleChat.setExplicitTitle("Onde hospedar o site")
        sampleChat.turns = [
            PrismConversationTurn(prompt: "Qual hospedagem é melhor para um site pequeno?", markdown: "Use hospedagem estática. É grátis e não cai.",
                                  metrics: "Qwen · 1ª palavra em 310 ms", isRunning: false, tier: .quickSummary)
        ]
        chat.show(sampleChat, in: chat.main)
        let settingsDesk = SettingsDesk(denied: [.screen])
        let registry = MiniAppRegistry(defaults: defaults, registerSystemHotkeys: false)
        registry.register(PreviewApp("ticker", TickerSurfaceView(controller: radar, floatingRadar: radar)))
        registry.register(PreviewApp("prism", ChatHome(chat: chat, onFloat: {})))
        registry.register(PreviewApp("snapshot", captures(storage)))
        let navigation = MainNavigation(registry: registry, defaults: defaults, questions: { store.pendingActionItems.count },
                                        problems: { settingsDesk.navigation.problemCount })

        let sizes = [("janela", NSSize(width: 1240, height: 800)), ("minima", MainWindowController.minimum)]
        for (name, text, density) in [("100", 1.0, MiniBoxVisualDensity.balanced), ("125", 1.25, .balanced), ("144xl", 1.44, .xl)] where !maximized {
            let scale = config.displayScale
            scale.set(readingScale: text, density: density, persist: false)
            for (label, size) in sizes {
                for place in MainPlace.allCases {
                    navigation.open(place)
                    if place == .radar, label == "janela" { radar.open(full) } else { radar.closeDetail() }
                    let view = MainWindowView(navigation: navigation, updater: .shared, onSearch: {}) { SettingsHome(navigation: settingsDesk.navigation) }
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

        // Crystal glass shell (Mock A): every place over an invented dusk desktop, so the frosted glass can be judged.
        // A borderless test window cannot draw the native blur, so `GlassPreviewDesktop` stands for the blurred desktop
        // seen through the light material. The tint, sheen and rim on top are the real ones.
        let glassScale = config.displayScale
        glassScale.set(readingScale: 1.25, density: .balanced, persist: false)
        let provider = MiniBoxImageProviderStore(defaults: defaults, secretStorage: InMemoryMiniBoxImageSecretStorage(), environmentProvider: { [:] })
        let studio = ChatImageStudioState(store: provider, defaults: defaults)
        studio.load(imageData: try Data(contentsOf: folder.appendingPathComponent("captura-1.png")), sourceLabel: "SnapShot · agora")
        let replay = ReplayScrubberViewModel(isReplayEnabled: false, isRecording: false, recordingStatusLabel: "Replay desativado")
        let placeView: @MainActor (MainPlace, MiniApp) -> AnyView? = { place, app in
            switch place {
            case .studio: AnyView(ChatImageStudioView(state: studio, session: nil))
            case .replay: AnyView(ReplayScrubberStageView(viewModel: replay).background(.miniboxPageCanvas).environment(\.colorScheme, .dark))
            default: app.makeMainView()
            }
        }
        func preview(_ size: NSSize, name: String, screen: NSSize? = nil, panel: NSImage? = nil) async throws {
            let shape = RoundedRectangle(cornerRadius: MiniBoxTheme.GlassShell.windowRadius, style: .continuous)
            let desktop = screen ?? NSSize(width: size.width + 360, height: size.height + 200)
            let view = MainWindowView(navigation: navigation, updater: .shared, onSearch: {}, placeView: placeView) {
                SettingsHome(navigation: settingsDesk.navigation)
            }
            .environment(\.mainGlassNativeBlur, false)
            .overlay(alignment: .topLeading) {
                HStack(spacing: 8) { ForEach([Color.red, .yellow, .green], id: \.self) { Circle().fill($0).frame(width: 12) } }
                    .frame(height: 12).padding(.leading, 14).padding(.top, MainGlassPalette.barHeight(glassScale.metrics) / 2 - 6)
            }
            .environment(\.miniboxScale, glassScale.metrics).font(glassScale.metrics.font(.body))
            .frame(width: size.width, height: size.height)
            .background {
                // Only the wallpaper is blurred. The borderless test window also lacks AppKit's outer shadow.
                GlassPreviewDesktop(frosted: true).frame(width: desktop.width, height: desktop.height)
                    .frame(width: size.width, height: size.height).clipShape(shape)
                    .shadow(color: .black.opacity(0.48), radius: 28, y: 18)
            }
            .frame(width: desktop.width, height: desktop.height)
            .background { GlassPreviewDesktop() }
            .overlay(alignment: .trailing) {
                if let panel {
                    Image(nsImage: panel).shadow(color: .black.opacity(0.58), radius: 24, y: 12)
                        .padding(.trailing, 24)
                }
            }
            try await Self.write(view, desktop, "vidro-125-\(name)")
        }
        if !maximized {
            for (label, size) in sizes {
                for place in MainPlace.allCases {
                    navigation.open(place)
                    if place == .radar, label == "janela" { radar.open(full) } else { radar.closeDetail() }
                    try await preview(size, name: "\(label)-\(place.rawValue)")
                }
            }
            radar.closeDetail()
            navigation.open(.radar)
            try await preview(sizes[0].1, name: "janela-radar-lista")
            return
        }

        // Use a bundled macOS landscape when available. Never read the user's desktop or capture a screen.
        func picture(_ name: String) throws -> CGImage {
            let path = "/System/Library/Desktop Pictures/.thumbnails/" + name + ".heic"
            let image = NSImage(contentsOfFile: path) ?? NSImage(contentsOf: folder.appendingPathComponent("captura-1.png"))
            let cg = try #require(image?.cgImage(forProposedRect: nil, context: nil, hints: nil))
            let h = min(cg.height, cg.width * 9 / 16)
            return try #require(cg.cropping(to: CGRect(x: 0, y: (cg.height - h) / 2, width: cg.width, height: h)))
        }
        studio.load(imageData: try #require(ChatImageStudioState.pngData(from: picture("Dome Light"))), sourceLabel: "Original")
        let model = try #require(MiniBoxImageModel.model(id: "higgsfield/soul/v1.0/text-to-image"))
        studio.selectedModelID = model.id
        for name in ["Valley Light", "Valley Dark", "Dome Dark"] {
            let png = try #require(ChatImageStudioState.pngData(from: picture(name)))
            studio.appendVersion(imageData: png, prompt: "Anoitecer", model: model, parentID: studio.original?.id)
        }
        studio.lens = .anamorphic85
        studio.light = .goldenRim
        studio.prompt = "Luz de cinema ao anoitecer, com reflexos dourados na pedra"
        let now = Date(timeIntervalSince1970: 1_760_000_900)
        let segment = ReplayTimelineSegment(id: "preview", displayID: 1, url: folder.appendingPathComponent("exemplo.mov"),
                                            start: now.addingTimeInterval(-900), end: now)
        replay.displays = [ReplayTimelineDisplay(id: 1, name: "Monitor", width: 1920, height: 1080)]
        replay.selectedDisplayID = 1
        replay.isReplayEnabled = true
        replay.isRecording = true
        replay.recordingStatusLabel = "Gravando"
        replay.segmentsByDisplay = [1: [segment]]
        replay.selectedTimestamp = now.addingTimeInterval(-165)
        replay.referenceNow = now
        replay.previewImage = try picture("Valley Dark")

        let card = TickerDesktopReading.show(item: full, controller: radar, palette: .init(accent: TickerTheme.radar), scale: glassScale.metrics)
        defer { card.close() }
        #expect(card.styleMask.contains([.nonactivatingPanel, .resizable]))
        let host = try #require(card.contentView)
        for desktop in [CGSize(width: 1512, height: 982), CGSize(width: 2560, height: 1080)] {
            let width = MiniBoxDesktopCard.initialWidth(on: desktop.width, scale: glassScale.metrics)
            card.setContentSize(CGSize(width: width, height: card.frame.height))
            for _ in 0..<5 {
                host.layoutSubtreeIfNeeded()
                try await Task.sleep(for: .milliseconds(60))
            }
            #expect(card.frame.height > 300)
            let rep = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
            host.cacheDisplay(in: host.bounds, to: rep)
            let panel = NSImage(size: host.bounds.size)
            panel.addRepresentation(rep)
            #expect(card.frame.height <= desktop.height)
            let label = "\(Int(desktop.width))"
            for place in [MainPlace.radar, .studio, .replay, .chat] {
                navigation.open(place)
                try await preview(desktop, name: "\(label)-\(place.rawValue)", screen: desktop)
            }
            navigation.open(.radar)
            radar.open(full)
            try await preview(desktop, name: "\(label)-reading", screen: desktop)
            radar.closeDetail()
            try await preview(desktop, name: "\(label)-card", screen: desktop, panel: panel)
            let smaller = CGSize(width: desktop.width * 0.76, height: desktop.height * 0.80)
            try await preview(smaller, name: "\(label)-spill", screen: desktop, panel: panel)
        }
    }

    /// Composite multi-window proof of Modo Livre (Faixa + Leitura + Lente + Resposta) over dark & light desktops at 1.0x, 1.25x, 1.44x XL.
    @Test func fluidMode() async throws {
        let suite = "minibox.test.preview.fluid.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(suite + ".json")
        defer {
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: url)
        }

        let reader = TickerReader { _, _ in
            Self.answer(
                "precisa",
                "Latência caiu 32% no canário 10%. Todos os 389 testes passaram e dá para desfazer em 1 clique.",
                "espera você",
                facts: [("Latência", "184 ms"), ("Testes", "389/389")]
            )
        }
        let store = TickerStore(storageURL: url)
        let hud = TickerHUDController(
            store: store,
            config: .init(defaults: defaults),
            urgency: .init(defaults: defaults),
            defaults: defaults,
            reader: reader
        )
        let visual = TickerVisualPayload(
            metrics: [
                TickerMetricCard(label: "TTFT M5 Max", value: "184 ms", delta: "-32%", tone: .good),
                TickerMetricCard(label: "Testes", value: "389/389", delta: "0 falhas", tone: .good)
            ],
            series: TickerChartSeries(
                title: "Latência p95",
                unit: "ms",
                points: [
                    .init(label: "09h", value: 274),
                    .init(label: "10h", value: 248),
                    .init(label: "11h", value: 212),
                    .init(label: "12h", value: 184)
                ],
                threshold: 250
            )
        )
        let yes = TickerCardAction(id: "deploy", label: "Publicar", style: .primary)
        let wait = TickerCardAction(id: "wait", label: "Esperar")
        let item = try #require(store.post(
            text: "Publicar versão 5.3 com Modo Livre?",
            fullContent: "O canário em 10% estabilizou sem regressões.\n\n| Etapa | Resultado |\n|---|---|\n| Canário 10% | 184 ms p95 |\n| Regressões | 0 |\n\nReversão imediata disponível no painel.",
            source: "Claude Code",
            channel: "releases",
            priority: .breaking,
            visual: visual,
            interaction: TickerInteractionState(interactionID: "ix-fluid-preview", actions: [yes, wait])
        ))
        _ = await reader.waitForReading(item, seconds: 5)
        hud.open(item)
        let lensPayload = try #require(TickerFluidLensPayload.extract(from: item))

        let desktopSize = CGSize(width: 1440, height: 900)
        let visible = CGRect(origin: .zero, size: desktopSize)

        for (label, text, density) in [("100", 1.0, MiniBoxVisualDensity.balanced), ("125", 1.25, .balanced), ("144xl", 1.44, .xl)] {
            hud.config.displayScale.set(readingScale: text, density: density, persist: false)
            let metrics = hud.config.displayScale.metrics
            let stripSize = FluidSpatialLayout.preferredSize(for: .strip, scale: metrics)
            let stripRect = FluidSpatialLayout.clamp(
                CGRect(x: visible.midX - stripSize.width / 2, y: visible.maxY - stripSize.height - 16,
                       width: stripSize.width, height: stripSize.height),
                to: visible
            )
            let profile = FluidContentProfile(
                shape: .standardDecision,
                estimatedBodyHeight: 210,
                hasActionBar: true
            )
            let readingRect = FluidSpatialLayout.solveReadingFrame(
                anchor: stripRect,
                preferredSize: FluidSpatialLayout.preferredReadingSize(profile: profile, scale: metrics, in: visible),
                in: visible
            )
            let lensRect = FluidSpatialLayout.solveLensFrame(
                reading: readingRect,
                anchor: stripRect,
                preferredSize: FluidSpatialLayout.preferredSize(for: .lens, lensKind: lensPayload.kind, scale: metrics),
                in: visible
            )
            let answerRect = FluidSpatialLayout.solveAnswerFrame(
                anchor: readingRect,
                occupied: [stripRect, readingRect] + (lensRect.map { [$0] } ?? []),
                preferredSize: FluidSpatialLayout.preferredSize(for: .answer, scale: metrics),
                in: visible
            )

            for (backdropName, isLight) in [("dark", false), ("light", true)] {
                let composite = ZStack(alignment: .topLeading) {
                    // Simulated macOS desktop (IDE dark vs bright daylight browser)
                    Group {
                        if isLight {
                            LinearGradient(
                                colors: [Color(red: 0.89, green: 0.92, blue: 0.96), Color(red: 0.80, green: 0.85, blue: 0.91)],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        } else {
                            LinearGradient(
                                colors: [Color(red: 0.05, green: 0.06, blue: 0.09), Color(red: 0.08, green: 0.09, blue: 0.13)],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        }
                    }

                    // Convert AppKit (+Y up) coordinates into SwiftUI (+Y down) canvas positions.
                    let swiftUIPos: (CGRect) -> CGPoint = { rect in
                        CGPoint(x: rect.midX, y: desktopSize.height - rect.midY)
                    }

                    TickerFluidStripView(controller: hud)
                        .frame(width: stripRect.width, height: stripRect.height)
                        .shadow(color: .black.opacity(0.38), radius: 18, y: 10)
                        .position(swiftUIPos(stripRect))

                    TickerFluidReadingView(
                        controller: hud,
                        itemID: item.id,
                        detachedLensKind: lensRect != nil ? lensPayload.kind : nil,
                        canDetachLens: true,
                        onToggleLens: {},
                        onClose: {}
                    )
                    .frame(width: readingRect.width, height: readingRect.height)
                    .shadow(color: .black.opacity(0.42), radius: 24, y: 14)
                    .position(swiftUIPos(readingRect))

                    if let lensRect {
                        TickerFluidLensView(
                            payload: lensPayload,
                            sourceLabel: item.source,
                            displayScale: hud.config.displayScale,
                            accent: hud.config.accentSwatch.color,
                            onDockInline: {}
                        )
                        .frame(width: lensRect.width, height: lensRect.height)
                        .shadow(color: .black.opacity(0.38), radius: 20, y: 12)
                        .position(swiftUIPos(lensRect))
                    }

                    PrismFluidAnswerView(
                        title: "Diferença de performance",
                        preview: "A segunda abordagem reduz a latência em 32% porque evita realocar o buffer da janela durante o movimento de mola a 120 Hz.",
                        modelLabel: "147 tok/s",
                        onOpenConversation: {},
                        onDismiss: {}
                    )
                    .frame(width: answerRect.width, height: answerRect.height)
                    .shadow(color: .black.opacity(0.36), radius: 20, y: 12)
                    .position(swiftUIPos(answerRect))
                }
                .frame(width: desktopSize.width, height: desktopSize.height)
                .environment(\.miniboxScale, metrics)

                try await Self.write(composite, desktopSize, "fluid-\(label)-\(backdropName)")
            }
        }
    }

    @Test func visualMockReviewInReading() async throws {
        let svgVariantA = """
        <svg xmlns="http://www.w3.org/2000/svg" width="840" height="520" viewBox="0 0 840 520">
          <rect width="840" height="520" rx="14" fill="#0B0F17"/>
          <rect x="24" y="24" width="792" height="54" rx="10" fill="#131926" stroke="#263147"/>
          <text x="44" y="57" fill="#F2F5FA" font-family="-apple-system" font-size="18" font-weight="600">A · Praxis CPU &amp; Swap Delta (Contradiction Flagged)</text>
          <rect x="24" y="96" width="384" height="190" rx="12" fill="#111622" stroke="#243049"/>
          <text x="44" y="130" fill="#9FB0C9" font-family="-apple-system" font-size="14">Swap reportado vs calculado</text>
          <text x="44" y="176" fill="#F87171" font-family="-apple-system" font-size="34" font-weight="700">84.4%</text>
          <text x="168" y="176" fill="#FBBF24" font-family="-apple-system" font-size="14">texto dizia 96% (5187/6144 MB)</text>
          <rect x="44" y="204" width="340" height="14" rx="7" fill="#1E293B"/>
          <rect x="44" y="204" width="287" height="14" rx="7" fill="#F87171"/>
          <rect x="432" y="96" width="384" height="190" rx="12" fill="#111622" stroke="#243049"/>
          <text x="452" y="130" fill="#9FB0C9" font-family="-apple-system" font-size="14">VPS Proposto — Evidência faltando</text>
          <text x="452" y="176" fill="#38BDF8" font-family="-apple-system" font-size="28" font-weight="700">desconhecido</text>
          <text x="452" y="212" fill="#CBD5E1" font-family="-apple-system" font-size="14">Memória concorrente não medida no addendum</text>
          <rect x="24" y="308" width="792" height="188" rx="12" fill="#111622" stroke="#243049"/>
          <text x="44" y="346" fill="#F2F5FA" font-family="-apple-system" font-size="16" font-weight="600">Lentes 0ms disponíveis: [Comparar] [Contradições] [Gaps] [Frases]</text>
          <rect x="44" y="370" width="220" height="86" rx="10" fill="#172033" stroke="#38BDF8"/>
          <text x="64" y="405" fill="#38BDF8" font-family="-apple-system" font-size="14" font-weight="600">CPU local medido</text>
          <text x="64" y="438" fill="#F8FAFC" font-family="-apple-system" font-size="22" font-weight="700">106–114%</text>
        </svg>
        """
        let parsed = TickerParsedVisualMock(
            mockID: "preview_visual_mock_q01",
            title: "Preview Ao Vivo · MiniBoxVisualCanvas",
            viewport: TickerParsedVisualMockViewport(width: 840, height: 520),
            allowPins: true,
            variants: [
                TickerParsedVisualMockVariant(
                    id: "A",
                    label: "Praxis Delta",
                    notes: "Contradição aritmética 96% vs 84.4%",
                    payload: .svg(svgVariantA)
                ),
                TickerParsedVisualMockVariant(
                    id: "B",
                    label: "WebACL Coverage",
                    notes: "30 origens desprotegidas",
                    payload: .svg(svgVariantA)
                ),
                TickerParsedVisualMockVariant(
                    id: "C",
                    label: "Benchmark 2D",
                    notes: "Custo x Latência",
                    payload: .svg(svgVariantA)
                )
            ]
        )

        for (label, textScale, density, size) in [
            ("100", 1.0, MiniBoxVisualDensity.balanced, NSSize(width: 820, height: 760)),
            ("125", 1.25, MiniBoxVisualDensity.balanced, NSSize(width: 900, height: 820)),
            ("144xl", 1.44, MiniBoxVisualDensity.xl, NSSize(width: 960, height: 880)),
        ] {
            let suite = "minibox.test.preview.mock.\(UUID())"
            let defaults = try #require(UserDefaults(suiteName: suite))
            let url = FileManager.default.temporaryDirectory.appendingPathComponent(suite + ".json")
            defer {
                defaults.removePersistentDomain(forName: suite)
                try? FileManager.default.removeItem(at: url)
            }
            let reader = TickerReader { _, _ in
                Self.answer("precisa", "Valide o layout visual interativo de 3 variantes antes de aprovar.", "revisão visual")
            }
            let hud = TickerHUDController(
                store: TickerStore(storageURL: url),
                config: .init(defaults: defaults),
                urgency: .init(defaults: defaults),
                defaults: defaults,
                reader: reader
            )
            hud.config.displayScale.set(readingScale: textScale, density: density, persist: false)
            let item = try #require(hud.store.post(
                text: "Preview Ao Vivo · MiniBoxVisualCanvas (3 Variantes)",
                details: "Clique em qualquer ponto do mock para adicionar um pin numerado.",
                source: "Antigravity",
                priority: .urgent,
                visual: TickerVisualPayload(visualMock: parsed),
                interaction: TickerInteractionState(
                    interactionID: "ix_preview_mock_q01",
                    actions: [
                        TickerCardAction(id: "approve", label: "Aprovar variante", style: .primary),
                        TickerCardAction(id: "revise", label: "Pedir ajustes", style: .secondary),
                    ]
                )
            ))
            _ = await reader.waitForReading(item, seconds: 5)
            let view = TickerFluidReadingView(
                controller: hud,
                itemID: item.id,
                detachedLensKind: nil,
                canDetachLens: false,
                onToggleLens: {},
                onClose: {}
            )
            .environment(\.miniboxScale, hud.config.displayScale.metrics)
            try await Self.write(view, size, "visual-mock-reading-\(label)")
        }
    }

    @Test func fluidStripMinimumWidth340() async throws {
        for (label, textScale, density) in [
            ("100", 1.0, MiniBoxVisualDensity.balanced),
            ("125", 1.25, MiniBoxVisualDensity.balanced),
            ("144xl", 1.44, MiniBoxVisualDensity.xl),
        ] {
            let suite = "minibox.test.preview.strip340.\(UUID())"
            let defaults = try #require(UserDefaults(suiteName: suite))
            let url = FileManager.default.temporaryDirectory.appendingPathComponent(suite + ".json")
            defer {
                defaults.removePersistentDomain(forName: suite)
                try? FileManager.default.removeItem(at: url)
            }
            let reader = TickerReader { _, _ in
                Self.answer("precisa", "Publicar plano completo para a equipe hoje?", "espera você")
            }
            let hud = TickerHUDController(
                store: TickerStore(storageURL: url),
                config: .init(defaults: defaults),
                urgency: .init(defaults: defaults),
                defaults: defaults,
                reader: reader
            )
            hud.config.displayScale.set(readingScale: textScale, density: density, persist: false)
            let item = try #require(hud.store.post(
                text: "Publicar plano completo para a equipe hoje?",
                source: "Active Defense",
                priority: .urgent,
                interaction: TickerInteractionState(
                    interactionID: "ix_strip340_\(label)",
                    actions: [
                        TickerCardAction(id: "a1", label: "Publicar plano completo para a equipe", style: .primary),
                        TickerCardAction(id: "a2", label: "Agendar uma revisão para segunda", style: .secondary),
                    ]
                )
            ))
            _ = await reader.waitForReading(item, seconds: 5)
            let strip = TickerFluidStripView(controller: hud)
                .environment(\.miniboxScale, hud.config.displayScale.metrics)
            try await Self.write(strip, NSSize(width: 340, height: 52), "fluid-strip-340-\(label)")
        }
    }

    /// Live Q-04/Q-05 wiring: the real Faixa with Z0 spatial slots, and a story card in Leitura with the ×N badge,
    /// "O que mudou", the branch switcher and the visible `⌘⇧A` whisper button, at 1.0×, 1.25× and 1.44× XL.
    @Test func faixaSlotsAndStoryCard() async throws {
        let suite = "minibox.test.preview.w6b.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(suite + ".json")
        defer {
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: url)
        }
        // Heartbeats and updates are "good to know", so the slots show both the radar dot and the calm one.
        let reader = TickerReader { _, prompt in
            prompt.contains("Midas") || prompt.contains("Vita") || prompt.contains("Fila estável")
                ? Self.answer("saber", "Atualização sem ação.", "informativo")
                : Self.answer("precisa", "A fila Queue.9 voltou a crescer e duas decisões esperam você.", "espera você")
        }
        let store = TickerStore(storageURL: url)
        let hud = TickerHUDController(store: store, config: .init(defaults: defaults), urgency: .init(defaults: defaults),
                                      defaults: defaults, reader: reader)
        let seenKey = "minibox.ticker.storySeenRevisions"

        // Three identical heartbeats fold into one story with a ×3 badge.
        var heartbeats: [TickerItem] = []
        for _ in 0..<3 {
            heartbeats.append(try #require(store.post(text: "Fila estável", details: "inc_XYZ", fullContent: "entity:Queue.9",
                                                      source: "Queue Watch", channel: "ops")))
        }
        await hud.storyController.update(hud.visibleItems)
        let story = try #require(hud.storyController.story(for: heartbeats[0].id))
        hud.storyController.markSeen(story)
        let baseline = defaults.dictionary(forKey: seenKey)

        let report = """
        A fila Queue.9 passou de 120 para 980 mensagens em 10 minutos. O worker 3 reiniciou duas vezes. \
        O consumo de memória subiu 40% desde o deploy das 10h. A reversão leva 2 minutos e não perde mensagens. \
        Pausar o worker evita novas falhas até a análise.
        """
        let pause = try #require(store.post(
            text: "Pausar o worker 3 da fila?", details: "inc_XYZ", fullContent: report,
            source: "Queue Watch", channel: "ops", priority: .urgent,
            interaction: TickerInteractionState(interactionID: "ix-w6b-pause",
                                                actions: [TickerCardAction(id: "yes", label: "Pausar", style: .primary),
                                                          TickerCardAction(id: "no", label: "Manter")])
        ))
        _ = try #require(store.post(
            text: "Reverter o deploy das 10h?", details: "inc_XYZ", source: "Queue Watch", channel: "ops", priority: .urgent,
            interaction: TickerInteractionState(interactionID: "ix-w6b-revert",
                                                actions: [TickerCardAction(id: "yes", label: "Reverter", style: .primary)])
        ))
        _ = try #require(store.post(text: "Carteira +1,8% no fechamento", source: "Midas", channel: "finance"))
        _ = try #require(store.post(text: "Recuperação 88% hoje", source: "Vita", channel: "health"))
        for item in hud.visibleItems { _ = await reader.waitForReading(item, seconds: 5) }
        await hud.storyController.update(hud.visibleItems)
        let live = try #require(hud.storyController.story(for: pause.id))
        #expect(live.noiseFoldBadge != nil)
        #expect(hud.storyController.baselineDiff(for: live.id)?.hasMaterialChange == true)
        hud.open(pause)
        hud.handsFree.reconcileFaixaSlots(items: hud.visibleItems, reader: hud.reader)

        for (label, text, density) in [("100", 1.0, MiniBoxVisualDensity.balanced), ("125", 1.25, .balanced), ("144xl", 1.44, .xl)] {
            hud.config.displayScale.set(readingScale: text, density: density, persist: false)
            let metrics = hud.config.displayScale.metrics
            let strip = TickerFluidStripView(controller: hud).environment(\.miniboxScale, metrics)
            try await Self.write(strip, NSSize(width: 620, height: 52), "w6b-faixa-slots-\(label)")
            try await Self.write(strip, NSSize(width: 360, height: 52), "w6b-faixa-narrow-\(label)")
            let readingSize = NSSize(width: 640 * max(1, text * 0.9), height: 760 * max(1, text * 0.9))
            // Opening the card marks the story seen; restore the older baseline so every scale shows "O que mudou".
            defaults.set(baseline, forKey: seenKey)
            try await Self.write(Self.storyReading(hud, pause.id, metrics), readingSize, "w6b-story-card-\(label)")
            // Seen story: no delta, so the full report and its 6-sentence playhead show.
            try await Self.write(Self.storyReading(hud, pause.id, metrics), readingSize, "w6b-story-playhead-\(label)")
        }
        // Whisper active: the header button turns into a radar-tinted stop.
        hud.toggleAudioWhisper(for: pause)
        #expect(hud.handsFree.whisperPlayer.isActive)
        hud.config.displayScale.set(readingScale: 1.0, density: .balanced, persist: false)
        let metrics = hud.config.displayScale.metrics
        try await Self.write(TickerFluidStripView(controller: hud).environment(\.miniboxScale, metrics),
                             NSSize(width: 620, height: 52), "w6b-faixa-whisper-active-100")
        try await Self.write(Self.storyReading(hud, pause.id, metrics), NSSize(width: 640, height: 300), "w6b-story-compact-whisper-100")
        hud.handsFree.cancelWhisper()
    }

    private static func storyReading(_ hud: TickerHUDController, _ id: UUID, _ metrics: MiniBoxScaleMetrics) -> some View {
        TickerFluidReadingView(controller: hud, itemID: id, detachedLensKind: nil, canDetachLens: false, onToggleLens: {}, onClose: {})
            .environment(\.miniboxScale, metrics)
    }
}

/// Synthetic wallpaper for the offscreen window. The same ridges continue under the blur.
private struct GlassPreviewDesktop: View {
    var frosted = false
    var body: some View {
        GeometryReader { proxy in
            let size = proxy.size
            ZStack {
                LinearGradient(colors: [Color(red: 0.03, green: 0.10, blue: 0.20), Color(red: 0.145, green: 0.21, blue: 0.32),
                                        Color(red: 0.23, green: 0.265, blue: 0.385), Color(red: 0.12, green: 0.20, blue: 0.29)],
                               startPoint: .top, endPoint: UnitPoint(x: 0.49, y: 0.77))
                RadialGradient(colors: [Color(red: 1, green: 0.62, blue: 0.42).opacity(0.38), .clear],
                               center: UnitPoint(x: 0.84, y: 0.48), startRadius: 0, endRadius: size.width * 0.36)
                ForEach(0..<4) { layer in
                    Canvas { context, size in
                        if frosted { context.addFilter(.blur(radius: 5)) }
                        var path = Path()
                        path.move(to: CGPoint(x: 0, y: size.height))
                        for step in 0...240 {
                            let x = Double(step) / 240
                            let phase = Double(layer) * 2.3
                            let ridge = sin(10 * x + phase) * 0.05 + sin(32 * x + phase) * 0.017 + sin(134 * x) * 0.005
                            let y = 0.53 + Double(layer) * 0.084 + ridge
                            path.addLine(to: CGPoint(x: size.width * x, y: size.height * y))
                        }
                        path.addLine(to: CGPoint(x: size.width, y: size.height))
                        path.closeSubpath()
                        context.fill(path, with: .color(Color(hue: 0.585, saturation: 0.72, brightness: 0.31 - Double(layer) * 0.079)))
                    }
                }
            }
        }
    }
}
