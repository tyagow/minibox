import MiniBoxCore
import SwiftUI
import Testing
@testable import TickerTool

@MainActor
struct TickerReportTests {
    static let title = "App para iPhone pronto para o primeiro teste"
    static let report = """
    # Primeira versão para iPhone

    Relatório sobre a preparação do aplicativo para a equipe de campo.

    **Resumo:** O app já recebe as mensagens do Mac. Falta validar a instalação em um iPhone.

    ## O que mudou
    - **A leitura offline já funciona.**
    - A equipe revisou 20 arquivos e 7.631 linhas de código.

    ## Decisões
    - Escolher entre testar por cabo ou distribuir pelo TestFlight.

    ## Riscos
    A assinatura expira em 12 dias.

    ## Instalação
    | Etapa | Como fazer | Observação |
    | --- | --- | --- |
    | 1 | **Abrir o projeto** | [Guia de instalação](https://example.org/guia) |
    | 2 | `xcodebuild -destination 'generic/platform=iOS' CODE_SIGNING_ALLOWED=NO build` | Sem conta Apple |
    | 3 | Conectar o telefone | **Modo de Desenvolvedor** |
    | 4 | Escolher o perfil | Sem time Apple |
    | 5 | Instalar pelo cabo | Grátis |
    | 6 | Abrir o app | Rede local |

    ## Próximo passo
    Confirmar a instalação com a equipe de campo.
    """

    @Test func longReportStartsWithAnExtractAndUpgradesToPrivateReading() async throws {
        let body = Self.report + String(repeating: "\n\nDetalhes da instalação.", count: 800) + "\n\nFinal do relatório."
        let item = TickerItem(text: Self.title, fullContent: body, messageType: "report")
        // A long ceiling: under the full suite the stub answer can wait 20+ s for the main actor, and the
        // default 20 s reading timeout then dropped the upgrade.
        let reader = TickerReader(timeout: .seconds(600)) { _, prompt in
            guard prompt.contains("Primeira versão"), prompt.contains("Final do relatório") else { return nil }
            return #"{"veredito":"saber","frase":"Falta testar no telefone.","fatos":[{"nome":"Arquivos","valor":"20"}]}"#
        }
        let extract = try #require(reader.digest(for: item))
        #expect(!extract.byAI && extract.sentence.hasPrefix("O app já recebe"))
        #expect(extract.points.map(\.label) == ["Mudou", "Decisão", "Risco"])
        #expect(extract.points.first?.text == "A leitura offline já funciona.")
        #expect(extract.metrics.map(\.value) == ["20", "7.631", "12"])
        let reading = await reader.waitForReading(item, seconds: 600) // returns on arrival; under the full suite the main actor is busy for 20+ s
        let updated = try #require(reader.digest(for: item))
        #expect(reading?.isPartial == true && updated.byAI && updated.sentence == "Falta testar no telefone.")
    }

    @Test func timeoutKeepsNeutralTableAndAllItsCells() async throws {
        let item = TickerItem(text: Self.title, fullContent: Self.report, messageType: "report")
        let reader = TickerReader(timeout: .milliseconds(20)) { _, _ in
            do { try await Task.sleep(for: .seconds(5)) } catch { return nil }
            return #"{"veredito":"saber","frase":"Resposta atrasada."}"#
        }
        reader.read(item, prioritize: true)
        await reader.worker?.value
        #expect(reader.hasFailed(item) && !reader.isReading(item))
        #expect(reader.digest(for: item)?.byAI == false)
        let scene = VisualSceneCompiler.compileTier0(title: item.text, body: item.reportBody)
        #expect(!scene.spec.suggestedLenses.contains { $0.id == .matrix })
        let blocks = MiniBoxMarkdownParser.parse(item.reportBody)
        guard case .table(let headers, let rows) = blocks.first(where: { if case .table = $0 { true } else { false } }) else {
            Issue.record("Missing table")
            return
        }
        #expect(headers.count == 3 && rows.count == 6 && rows.allSatisfy { $0.count == 3 })
        let first = rows[0].map(MiniBoxMarkdownParser.inline)
        #expect(first.map { String($0.characters) } == ["1", "Abrir o projeto", "Guia de instalação"])
        #expect(first[1].runs.first?.inlinePresentationIntent == .stronglyEmphasized)
        #expect(first[2].runs.first?.link?.host == "example.org")
        #expect(MiniBoxMarkdownParser.inline(rows[1][1]).runs.first?.inlinePresentationIntent == .code)
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["MINIBOX_PREVIEW_DIR"] != nil))
    func reportPreview() async throws {
        let suite = "minibox.test.preview.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(suite + ".json")
        defer {
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: url)
        }
        let reader = TickerReader { _, prompt in
            guard prompt.contains("Revisão final") else { return nil }
            return #"{"veredito":"saber","frase":"Falta instalar o app em um telefone para validar o recebimento de mensagens."}"#
        }
        let hud = TickerHUDController(store: TickerStore(storageURL: url), config: .init(defaults: defaults),
                                      urgency: .init(defaults: defaults), place: .main, defaults: defaults, reader: reader)
        let item = try #require(hud.store.post(text: Self.title, fullContent: Self.report, source: "Equipe mobile",
            messageType: "report", interaction: .init(actions: [.init(id: "usb", label: "Testar por cabo", style: .primary),
                                                                .init(id: "beta", label: "Usar TestFlight")])))
        hud.layout.view = .recap
        hud.open(item)
        for (width, height, scale) in [(1240, 800, 1.0), (1240, 800, 1.44), (1440, 900, 1.25)] {
            hud.config.displayScale.set(readingScale: scale, density: scale == 1.44 ? .xl : .balanced, persist: false)
            try await SurfacePreviewTests.write(TickerSurfaceView(controller: hud), NSSize(width: width, height: height),
                                                "report-\(width)-\(scale)")
        }
        let reviewed = try #require(hud.store.post(text: Self.title, fullContent: Self.report, source: "Revisão final", messageType: "report"))
        _ = await reader.waitForReading(reviewed, seconds: 3)
        hud.open(reviewed)
        try await SurfacePreviewTests.write(TickerSurfaceView(controller: hud), NSSize(width: 1440, height: 900), "report-ai")
        hud.open(item)
        hud.handsFree.rememberPerspective(.original, for: item)
        try await SurfacePreviewTests.write(TickerSurfaceView(controller: hud), NSSize(width: 1440, height: 900), "report-open")
        let table = Self.report.components(separatedBy: "## Instalação").last ?? ""
        let detail = ScrollViewReader { proxy in
            ScrollView {
                MiniBoxMarkdownView(markdown: "## Instalação" + table, scrollProxy: proxy)
                    .frame(maxWidth: 760).padding(22)
            }
        }
        .environment(\.miniboxScale, MiniBoxScaleMetrics(text: 1.44, density: .xl))
        .frame(maxWidth: .infinity)
        .background(MiniBoxTheme.Obsidian.canvas)
        try await SurfacePreviewTests.write(detail, NSSize(width: 1240, height: 800), "report-table")
    }

    @Test("A number the reading already shows is not shown again as a second fact")
    func digestDropsAFactThatRepeatsTheReading() {
        let reading = MiniBoxReading(
            verdict: .needsYou,
            sentence: "O domínio da loja de teste vence em 3 dias; renovar custa R$ 89.",
            facts: [.init(name: "Prazo", value: "3 dias"), .init(name: "Custo", value: "R$ 89")]
        )
        let digest = TickerReportDigest(
            body: "O domínio vence em 3 dias. Renovar custa R$ 89 por ano. A fila tem 3 pedidos.",
            reading: reading
        )
        let shown = digest.metrics.map { $0.value + " · " + $0.name }
        #expect(shown == ["3 dias · Prazo", "R$ 89 · Custo", "3 · pedidos"], "\(shown)")
    }

    @Test("A fact repeats another only for the same number and the same words")
    func repeatsComparesNumberAndWords() {
        let prazo = MiniBoxReading.Fact(name: "Prazo", value: "3 dias")
        #expect(TickerReportDigest.repeats(.init(name: "dias", value: "3"), prazo))
        #expect(TickerReportDigest.repeats(.init(name: "Prazo final", value: "3 dias"), prazo))
        #expect(!TickerReportDigest.repeats(.init(name: "Fila", value: "3"), prazo))
        #expect(!TickerReportDigest.repeats(.init(name: "dias", value: "30"), prazo))
    }
}
