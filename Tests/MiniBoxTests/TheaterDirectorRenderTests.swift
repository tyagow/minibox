import AppKit
import SwiftUI
import Testing
@testable import MiniBoxApp
@testable import MiniBoxCore
@testable import TickerTool

/// Pictures of the real Theater stage with the invented tooltip report, the same one the A · Diretor mock uses.
/// The private AI is a stub that returns an invented staging: no model is reached. Runs only with
/// `MINIBOX_DIRECTOR_RENDER_DIR` set; with `MINIBOX_DIRECTOR_MOCK_DIR` it also writes `mock | built` pairs.
@MainActor
struct TheaterDirectorRenderTests {
    static let staging = """
    {"respostas":[
     {"tipo":"decide","resumo":"Aprovar 350 ms e a dica sobre o texto.","resposta":"Duas decisões, as duas sobre a dica.",
      "detalhe":"Ficam fixas embaixo até você responder.","legenda":"Duas decisões esperam por você: o atraso e se a dica pode cobrir o texto."},
     {"tipo":"happened","resumo":"A dica saía 46 pt longe do ícone. Agora fica a 6 pt.",
      "resposta":"As dicas apareciam a 46 pt do ícone. Agora ficam a 6 pt, coladas nele.",
      "detalhe":"O hover media o cartão inteiro, não o botão. O agente trocou a âncora e conferiu em 3 telas.",
      "legenda":"As dicas saíam longe do ícone. Agora ficam coladas nele, a seis pontos."},
     {"tipo":"matters","resumo":"Você pediu 2 vezes. Em 1,44× o erro passava de 40 pt.",
      "resposta":"Você pediu isso 2 vezes, e com texto grande a dica fugia da tela.",
      "legenda":"Você pediu duas vezes. Com texto grande a dica fugia da tela."},
     {"tipo":"proof","resumo":"858 testes, build conferido, 3 escalas.","resposta":"Três provas, nenhuma é opinião do agente.",
      "nota":"As 3 provas são fatos que dá para conferir. A falta de teste no monitor vertical é o único ponto aberto, e é a sua tela.",
      "legenda":"Três provas conferidas. Só falta testar no monitor vertical."},
     {"tipo":"risk","resumo":"Monitor vertical não foi testado.","resposta":"O monitor vertical não foi testado, e é a sua tela.",
      "detalhe":"Em janelas com menos de 420 pt a dica abre para baixo.","legenda":"O risco é o monitor vertical: ninguém testou nele."}],
     "cortes":"Cortei títulos, o pedido repetido e linhas de log.","mostrados":9,
     "primeira_pergunta":"Você usa monitor vertical. Peço teste nele antes de você aprovar?","acao":"Pedir teste",
     "decisoes":[{"pergunta":"Aprovar o atraso de 350 ms?","opcoes":["Aprovar","Outro valor"]},
                 {"pergunta":"A dica pode cobrir o texto ao lado?","opcoes":["Pode","Não pode"]}]}
    """

    struct Rig {
        let hud: TickerHUDController
        let item: TickerItem
        let cleanup: () -> Void
    }

    func rig(ai: Bool, answered: Bool = false) async throws -> Rig {
        let suite = "minibox.test.director.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(suite + ".json")
        let staging = Self.staging
        let reader = TickerReader(infer: { _, _ in ai ? staging : nil })
        let hud = TickerHUDController(store: TickerStore(storageURL: url), config: .init(defaults: defaults),
                                      urgency: .init(defaults: defaults), defaults: defaults, reader: reader)
        let answeredAt = Date().addingTimeInterval(-180)
        let interaction = TickerInteractionState(
            ownerPrincipalID: "agent-opus",
            actions: [.init(id: "reply", label: "Responder")],
            response: answered ? TickerUserResponse(actionID: "reply", actionLabel: "Responder",
                                                    inputText: "1. Aprovar o atraso de 350 ms? Aprovar", respondedAt: answeredAt) : nil,
            agentReceipt: answered ? TickerAgentReceipt(phase: .received, declaredByAgent: true, updatedAt: answeredAt.addingTimeInterval(40)) : nil,
            multiTurn: true,
            threadMessages: answered ? [
                .init(role: .human, author: "Tiago", text: "1. Aprovar o atraso de 350 ms? Aprovar", timestamp: answeredAt),
                .init(role: .agent, author: "Opus driver", text: "Recebido. Sigo com 350 ms e testo no monitor vertical antes do build.",
                      timestamp: answeredAt.addingTimeInterval(90)),
            ] : []
        )
        var posted = try #require(hud.store.postWithOutcome(
            text: TheaterReportFixture.title, fullContent: TheaterReportFixture.body, source: "Opus driver",
            interaction: interaction)?.item)
        // The mock's report is 12 minutes old; age the invented one the same way.
        var fields = try #require(try JSONSerialization.jsonObject(with: JSONEncoder().encode(posted)) as? [String: Any])
        fields["createdAt"] = Date().addingTimeInterval(-12 * 60).timeIntervalSinceReferenceDate
        posted = try JSONDecoder().decode(TickerItem.self, from: JSONSerialization.data(withJSONObject: fields))
        hud.store.restore(posted)
        if answered, let id = posted.interaction?.interactionID {
            // The store opens every new card as pending; record the answer the way the Radar does.
            posted = try #require(hud.store.updateInteraction(interactionID: id) { state in
                state.status = .responded
                state.response = interaction.response
                state.agentReceipt = interaction.agentReceipt
                state.threadMessages = interaction.threadMessages
            })
        }
        if ai { await hud.reader.direct(posted) }
        return Rig(hud: hud, item: posted, cleanup: {
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: url)
        })
    }

    @Test func theLocalStagingReachesTheScript() async throws {
        let rig = try await rig(ai: true)
        defer { rig.cleanup() }
        let pass = try #require(rig.hud.reader.director(rig.item))
        let base = TheaterDirectorScript.build(title: TheaterReportFixture.title, body: rig.item.reportBody)
        let applied = base.applying(pass, source: rig.item.reportBody)
        #expect(applied.question(.happened)?.answer == "As dicas apareciam a 46 pt do ícone. Agora ficam a 6 pt, coladas nele.")
        #expect(applied.cut.byAI && applied.cut.total - applied.cut.shown == 17)
    }

    @Test func noModelMeansTheReportsOwnScript() async throws {
        let rig = try await rig(ai: false)
        defer { rig.cleanup() }
        await rig.hud.reader.direct(rig.item)
        #expect(rig.hud.reader.director(rig.item) == nil)
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["MINIBOX_DIRECTOR_RENDER_DIR"] != nil))
    func pictures() async throws {
        let folder = URL(fileURLWithPath: try #require(ProcessInfo.processInfo.environment["MINIBOX_DIRECTOR_RENDER_DIR"]))
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let mocks = ProcessInfo.processInfo.environment["MINIBOX_DIRECTOR_MOCK_DIR"].map { URL(fileURLWithPath: $0) }
        let shots: [(name: String, size: NSSize, depth: TheaterReadingDepth, question: Int, ai: Bool, answered: Bool, mock: String?)] = [
            ("built-1440", NSSize(width: 1440, height: 900), .gist, 1, true, false, "A-1440.png"),
            ("built-1000", NSSize(width: 1000, height: 1600), .deep, 3, true, false, "A-1000.png"),
            ("built-1440-no-ai", NSSize(width: 1440, height: 900), .gist, 1, false, false, nil),
            ("built-1440-tudo", NSSize(width: 1440, height: 900), .all, 0, true, false, nil),
            ("built-1440-answered", NSSize(width: 1440, height: 900), .gist, 1, true, true, nil),
        ]
        for shot in shots {
            let rig = try await rig(ai: shot.ai, answered: shot.answered)
            defer { rig.cleanup() }
            let stage = TickerTheaterStageView(itemID: rig.item.id, controller: rig.hud, onToggleNativeFullScreen: {}, onClose: {},
                                               startDepth: shot.depth, startQuestion: shot.question)
            let png = try await Self.render(stage, size: shot.size)
            try png.write(to: folder.appendingPathComponent(shot.name + ".png"))
            if let mocks, let mock = shot.mock, let mockImage = NSImage(contentsOf: mocks.appendingPathComponent(mock)),
               let built = NSImage(data: png) {
                try Self.sideBySide(mockImage, built, size: shot.size).write(to: folder.appendingPathComponent("mock-vs-" + shot.name + ".png"))
            }
        }
    }

    /// Theater A over an invented desktop at one transparency step. Offscreen windows cannot sample the desktop,
    /// so a blurred copy of the invented one stands for the system blur while some desktop can show.
    static func themed(_ stage: some View, step: MiniBoxTransparency, desktop: some View) -> some View {
        ZStack {
            desktop
            if MiniBoxAppearanceMath.usesBlur(step.level) { desktop.blur(radius: 18) }
            stage
        }
        .environment(\.miniboxShellNativeBlur, false)
        .environment(\.miniboxAppearanceLevel, step.level)
    }

    /// How much of a magenta desktop reaches the eye, averaged over a grid of points.
    static func magenta(in png: Data) throws -> Double {
        let rep = try #require(NSBitmapImageRep(data: png))
        var total = 0.0, count = 0.0
        for y in stride(from: 10, to: rep.pixelsHigh - 10, by: rep.pixelsHigh / 24) {
            for x in stride(from: 10, to: rep.pixelsWide - 10, by: rep.pixelsWide / 24) {
                guard let c = rep.colorAt(x: x, y: y)?.usingColorSpace(.sRGB) else { continue }
                total += max(0, min(c.redComponent, c.blueComponent) - c.greenComponent)
                count += 1
            }
        }
        return total / max(count, 1)
    }

    @Test func theTheaterWindowFollowsTheTransparencyStep() async throws {
        let rig = try await rig(ai: false)
        defer { rig.cleanup() }
        var shown: [Double] = []
        for step in MiniBoxTransparency.allCases {
            let stage = TickerTheaterStageView(itemID: rig.item.id, controller: rig.hud, onToggleNativeFullScreen: {}, onClose: {})
            let scene = Self.themed(stage, step: step, desktop: Color(red: 1, green: 0, blue: 1))
            shown.append(try Self.magenta(in: try await Self.render(scene, size: NSSize(width: 1000, height: 700))))
        }
        // The pane is nearly opaque so text keeps 4.5:1 over a white desktop: Vidro shows about twice Fosco's desktop.
        #expect(shown[0] > shown[1] * 1.5 && shown[1] > shown[2], "Vidro, Fosco, Sólido: \(shown)")
        #expect(shown[2] < 0.01, "Sólido still shows the desktop: \(shown)")
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["MINIBOX_THEATER_THEME_DIR"] != nil))
    func themePictures() async throws {
        let folder = URL(fileURLWithPath: try #require(ProcessInfo.processInfo.environment["MINIBOX_THEATER_THEME_DIR"]))
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        for step in MiniBoxTransparency.allCases {
            let rig = try await rig(ai: true)
            defer { rig.cleanup() }
            let stage = TickerTheaterStageView(itemID: rig.item.id, controller: rig.hud, onToggleNativeFullScreen: {}, onClose: {},
                                               startDepth: .gist, startQuestion: 1)
            let png = try await Self.render(Self.themed(stage, step: step, desktop: StyleSampleDesktop()),
                                            size: NSSize(width: 1440, height: 900))
            try png.write(to: folder.appendingPathComponent("theater-A-\(step.rawValue).png"))
        }
    }

    static func render(_ view: some View, size: NSSize) async throws -> Data {
        _ = NSApplication.shared
        let root = view.environment(\.miniboxScale, MiniBoxScaleMetrics(text: 1)).environment(\.colorScheme, .dark)
        let host = NSHostingView(rootView: root.frame(width: size.width, height: size.height))
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        // Long enough for the count-up and the cross-fade to settle on their final frame.
        for _ in 0..<30 {
            host.layoutSubtreeIfNeeded()
            try await Task.sleep(for: .milliseconds(80))
        }
        let rep = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: rep)
        defer {
            window.contentView = nil
            window.close()
        }
        return try #require(rep.representation(using: .png, properties: [:]))
    }

    /// Mock on the left, built on the right, at the same point size, with a label over each.
    static func sideBySide(_ mock: NSImage, _ built: NSImage, size: NSSize) throws -> Data {
        let gap: CGFloat = 24, label: CGFloat = 44
        let canvas = NSSize(width: size.width * 2 + gap, height: size.height + label)
        let rep = try #require(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(canvas.width), pixelsHigh: Int(canvas.height),
                                                bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                                colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        NSColor(white: 0.08, alpha: 1).setFill()
        NSRect(origin: .zero, size: canvas).fill()
        mock.draw(in: NSRect(x: 0, y: 0, width: size.width, height: size.height))
        built.draw(in: NSRect(x: size.width + gap, y: 0, width: size.width, height: size.height))
        let attributes: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 22, weight: .semibold), .foregroundColor: NSColor.white]
        NSAttributedString(string: "Mock A · Diretor", attributes: attributes).draw(at: NSPoint(x: 16, y: size.height + 10))
        NSAttributedString(string: "Construído", attributes: attributes).draw(at: NSPoint(x: size.width + gap + 16, y: size.height + 10))
        NSGraphicsContext.restoreGraphicsState()
        return try #require(rep.representation(using: .png, properties: [:]))
    }
}
