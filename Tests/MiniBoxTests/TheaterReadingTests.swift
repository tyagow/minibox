import AppKit
import SwiftUI
import Testing
@testable import MiniBoxCore
@testable import TickerTool

/// An invented agent report shaped like the long ones the Radar receives:
/// a title, the requester's own words, a "what changed" table, proofs, risks and a request.
enum TheaterReportFixture {
    static let title = "Tooltips: causa, correção e prova"
    static let body = """
    # Tooltips: causa, correção e prova

    Pedido de Tiago, 14/12:
    > "TOOLTIPS AINDA no lugar errado, aparecem longe do ícone"
    > "quero ver a dica colada no botão que eu passo o mouse"

    ## Resumo
    **O que aconteceu.** As dicas apareciam no canto do cartão, não no ícone. Corrigi a âncora e testei em 3 telas.

    ## 1. Tooltips no lugar errado
    **Causa, tirada do log do app.** O hover usava o frame do container (`TickerFocusDeck`), não o do botão.
    - A dica herdava a posição do cartão inteiro.
    - Com texto em 1,44× o erro passava de 40 pt.
    - Em janelas estreitas a dica saía da tela.

    ## 2. O que mudou
    | Medida | Antes | Depois |
    |---|---|---|
    | Distância da dica ao ícone | 46 pt | 6 pt |
    | Atraso para abrir | 900 ms | 350 ms |
    | Telas com erro | 3 | 0 |

    ## Provas
    - 858 testes passaram, 0 falharam.
    - Build 2.1.214 instalado e conferido pelo número da versão.
    - Medido em 1,0×, 1,25× e 1,44×: a dica fica a 6 pt do ícone.

    ## Riscos
    - Em janelas com menos de 420 pt a dica abre para baixo.
    - Nada foi testado no monitor vertical.

    ## O que preciso de você
    1. Aprovar o atraso de 350 ms ou pedir outro valor.
    2. Dizer se a dica pode cobrir o texto ao lado.
    """
}

@MainActor
struct TheaterReadingTests {
    // MARK: Type scale

    @Test func typeGrowsWithTheStage() {
        let wide = MiniBoxTheaterType.make(width: 1_404)
        #expect(wide.title >= 28)
        #expect(wide.body >= 17)
        #expect(wide.boost * MiniBoxScaleMetrics.Style.body.rawValue >= 17)
        let portrait = MiniBoxTheaterType.make(width: 964)
        #expect(portrait.body >= 17 && portrait.title >= 26)
        let huge = MiniBoxTheaterType.make(width: 5_000)
        #expect(huge.title <= 40 && huge.body <= 22)
        #expect(MiniBoxTheaterType.make(width: .nan).body == 17)
    }

    @Test(arguments: [800.0, 1_000, 1_440, 1_920, 2_560, 3_440])
    func readingColumnStaysNarrowOnWideScreens(width: Double) {
        let layout = MiniBoxTheaterType.layout(stage: width, padding: 22, gap: 22, text: 1)
        #expect(layout.column <= MiniBoxTheaterType.readingColumn)
        #expect(layout.column > 0)
        let content = layout.column + (layout.rail.map { $0 + 22 } ?? 0)
        #expect(content <= min(width, MiniBoxTheaterType.maxStageWidth) - 44)
        for body in [17.0, 22, 30] {
            #expect(EvidenceClaimsBlock.readingWidth(body: body) <= MiniBoxTheaterType.readingMeasure)
        }
    }

    @Test func tudoShowsTheTitleOnceAndTheTableAsATable() {
        let claims = EvidenceClaimsSpec.reading(IndexedSourceDocument(text: TheaterReportFixture.body)).claims
        let segments = EvidenceClaimsBlock.readingSegments(claims)
        #expect(segments.first != .sentence(0))
        let tables = segments.compactMap { segment -> ([String], [[String]])? in
            if case let .table(header, rows, _) = segment { return (header, rows) } else { return nil }
        }
        #expect(tables.count == 1)
        #expect(tables.first?.0 == ["Medida", "Antes", "Depois"])
        #expect(tables.first?.1.count == 3)
        #expect(tables.first?.1.first == ["Distância da dica ao ícone", "46 pt", "6 pt"])
    }

    @Test func theaterOpensAsAWindowNotAFullScreenSlab() {
        let screens: [(NSRect, NSSize)] = [
            (NSRect(x: 0, y: 0, width: 3_440, height: 1_415), NSSize(width: 1_320, height: 960)),
            (NSRect(x: 0, y: 0, width: 1_080, height: 1_895), NSSize(width: 976, height: 960)),
            (NSRect(x: 0, y: 0, width: 1_440, height: 875), NSSize(width: 1_296, height: 768)),
        ]
        for (visible, expected) in screens {
            let size = TickerTheaterWindowController.openingSize(in: visible)
            #expect(size == expected)
            #expect(size.width < visible.width && size.height < visible.height)
        }
    }

    @Test func pinnedProofKeepsAThirdOfATallStage() {
        #expect(MiniBoxVisualCanvasView.pinnedRailHeight(stage: 1_500) == 420)
        #expect(MiniBoxVisualCanvasView.pinnedRailHeight(stage: 900) == 288)
        #expect(MiniBoxVisualCanvasView.pinnedRailHeight(stage: 300) == 180)
        #expect(MiniBoxVisualCanvasView.pinnedRailHeight(stage: .infinity) == 220)
    }

    // MARK: R18 contrast on the glass

    @Test func everyInkReadsOnTheGlass() {
        let P = MiniBoxVisualCanvasPalette.self
        let G = MiniBoxTheaterGlass.self
        for ink in P.inks {
            let ratio = MiniBoxTheme.wcagContrastRatio(ink, G.cardOnStage)
            #expect(ratio >= 4.5, "\(ink.hex) on card \(G.cardOnStage.hex): \(ratio)")
        }
        for stop in [G.stageTop, G.stageMiddle, G.stageBottom, G.bandOnStage] {
            for ink in [G.ink, G.stageMuted, P.ink] {
                let ratio = MiniBoxTheme.wcagContrastRatio(ink, stop)
                #expect(ratio >= 7, "\(ink.hex) on \(stop.hex): \(ratio)")
            }
        }
    }

    // MARK: Claims are sentences, not Markdown

    @Test func claimsSkipSyntaxAndShowPlainText() throws {
        let result = VisualSceneCompiler.compileTier0(title: TheaterReportFixture.title, body: TheaterReportFixture.body,
                                                      preferredLens: .claims)
        var history = VisualSceneReframeHistory(current: result)
        history.selectLens(.claims)
        guard case .evidenceClaims(let spec) = history.current.spec.blocks.first?.kind else {
            Issue.record("Missing claims")
            return
        }
        let shown = spec.claims.map(\.displayText)
        #expect(!shown.contains { $0.isEmpty })
        #expect(!shown.contains { $0.hasPrefix("#") || $0.hasPrefix("- ") || $0.hasPrefix(">") || $0.contains("**") || $0.contains("`") })
        #expect(!spec.claims.contains { $0.quote.contains("|---") })
        #expect(shown.contains("Tooltips: causa, correção e prova"))
        #expect(shown.contains("Causa, tirada do log do app. O hover usava o frame do container (TickerFocusDeck), não o do botão."))
        #expect(shown.contains("Distância da dica ao ícone · 46 pt · 6 pt"))
        #expect(spec.claims.first?.role == .heading(level: 1))
        // The proof still points at the raw source line.
        for claim in spec.claims {
            #expect(history.current.document.slice(for: claim.span)?.contains(claim.quote) == true)
        }
    }

    @Test func chartLensKeepsTheReportBelowIt() {
        let auto = Self.scene(nil)
        let reading = MiniBoxVisualCanvasView.trailingReading(for: auto.spec, document: auto.document)
        if auto.activeLens == .claims {
            #expect(reading == nil)
        } else {
            #expect((reading?.claims.count ?? 0) >= 20)
        }
        let frases = Self.scene(.claims)
        #expect(MiniBoxVisualCanvasView.trailingReading(for: frases.spec, document: frases.document) == nil)
    }

    @Test func fencedCodeIsNotASentence() {
        let doc = IndexedSourceDocument(text: "Antes do código.\n```swift\nlet x = 1\n```\n---\nDepois do código.")
        let evidence = EvidenceTable.extract(from: doc)
        guard case .rendered(let scene) = VisualLensReprojector.reproject(document: doc, evidence: evidence, to: .claims),
              case .evidenceClaims(let spec) = scene.blocks.first?.kind else {
            Issue.record("Missing claims")
            return
        }
        #expect(spec.claims.map(\.displayText) == ["Antes do código.", "Depois do código."])
    }

    @Test func sourceProofHidesEmptyContextLines() {
        let lines = ["## Riscos", "|---|---|", "- Nada testado.", "```", "fim"]
        let span = SpanRef(msg: 0, startLine: 3)
        #expect(CanvasSourceProof.readableLines(lines, first: 1, last: 5, span: span) == [1, 3, 5])
        #expect(CanvasSourceProof.readableLines(lines, first: 2, last: 2, span: SpanRef(msg: 0, startLine: 2)) == [2])
    }

    // MARK: Pictures

    static func scene(_ lens: VisualLensID?) -> VisualSceneCompilationResult {
        let base = VisualSceneCompiler.compileTier0(title: TheaterReportFixture.title, body: TheaterReportFixture.body)
        guard let lens else { return base }
        var history = VisualSceneReframeHistory(current: base)
        history.selectLens(lens)
        return history.current
    }

    /// The Theater window around the stage: title band, the stage, the dock with the one field.
    static func window(_ result: VisualSceneCompilationResult) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Color.clear.frame(width: 66, height: 1)
                Circle().fill(Color(red: 1, green: 0.54, blue: 0.39)).frame(width: 8, height: 8)
                Text("Teatro · Opus driver").font(.system(size: 13, weight: .semibold)).foregroundStyle(.white.opacity(0.9))
                Spacer()
            }
            .padding(.horizontal, 16).frame(height: 44).background(MiniBoxTheaterGlass.band)
            Rectangle().fill(MiniBoxTheaterGlass.hairline).frame(height: 1)
            MiniBoxVisualCanvasView(spec: result.spec, document: result.document, activeLens: result.activeLens,
                                    canUndoReframe: false, isTheaterMode: true, accent: Color(red: 1, green: 0.54, blue: 0.39),
                                    onSelectLens: { _ in }, onUndoReframe: {}, onAskFollowUp: { _ in })
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            Rectangle().fill(MiniBoxTheaterGlass.hairline).frame(height: 1)
            HStack {
                Text("Pergunte sobre este card…").font(.system(size: 15)).foregroundStyle(.white.opacity(0.7))
                Spacer()
            }
            .padding(.horizontal, 18).frame(height: 46)
            .background(Capsule().fill(MiniBoxTheme.GlassShell.composer))
            .padding(.horizontal, 22).padding(.vertical, 12)
            .background(MiniBoxTheaterGlass.band)
        }
        .background(MiniBoxTheaterGlass.stage)
    }

    /// Writes the Phase 1 pictures. Runs only with `MINIBOX_THEATER_RENDER_DIR` set.
    @Test(.enabled(if: ProcessInfo.processInfo.environment["MINIBOX_THEATER_RENDER_DIR"] != nil))
    func pictures() async throws {
        let dir = try #require(ProcessInfo.processInfo.environment["MINIBOX_THEATER_RENDER_DIR"])
        setenv("MINIBOX_PREVIEW_DIR", dir, 1)
        for (lens, tag) in [(VisualLensID?.some(.claims), "frases"), (nil, "auto")] {
            let result = Self.scene(lens)
            for (size, name) in [(NSSize(width: 1440, height: 900), "1440x900"), (NSSize(width: 1000, height: 1600), "1000x1600")] {
                try await VisualCanvasRenderTests.write(Self.window(result), size, .init(text: 1), "after-\(tag)-\(name)")
            }
        }
    }
}
