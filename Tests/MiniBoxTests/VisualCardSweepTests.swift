import AppKit
import SwiftUI
import Testing
@testable import MiniBoxCore
@testable import MiniBoxSharedCore

/// Draws the visual canvas for three invented reports, so a change to the visual cards can be judged by eye:
/// `MINIBOX_SWEEP_DIR=/tmp/x ./scripts/test.sh --filter VisualCardSweep`. Add `MINIBOX_SWEEP_FRAMES=24` to also
/// export that many frames of the intro motion per card.
@MainActor @Suite(.serialized, .enabled(if: ProcessInfo.processInfo.environment["MINIBOX_SWEEP_DIR"] != nil))
struct VisualCardSweepTests {
    static let samples: [(String, String, String)] = [
        ("status", "Deploy do build 412",
         "Deploy do build 412 concluído às 14:05. 38 de 40 testes passaram; 2 falharam no módulo Radar por timeout de rede (8 s). Rollback não foi necessário. Próximo passo: subir o timeout para 15 s e rodar de novo amanhã cedo."),
        ("compare", "Cache dos cards",
         "Decisão pendente: cache dos cards em SQLite ou Postgres. SQLite: zero servidor, leitura de 3 ms, 1 arquivo. Postgres: sincroniza entre 2 Macs, mas exige 1 processo a mais e 120 MB de RAM. Recomendação do agente: SQLite agora, migrar só se houver segundo Mac."),
        ("flow", "Novo fluxo de resumo",
         "Novo fluxo de resumo: o agente envia o relatório completo; a IA local remove repetição e ruído; o Radar mostra 1 linha; se Tiago tocar, abre o detalhe com números e riscos; a resposta dele volta para o agente."),
    ]

    static func canvas(_ result: VisualSceneCompilationResult) -> some View {
        MiniBoxVisualCanvasView(spec: result.spec, document: result.document, activeLens: result.activeLens,
                                canUndoReframe: false, isTheaterMode: false,
                                accent: MiniBoxTheme.PlaceAccent.radar.color,
                                onSelectLens: { _ in }, onUndoReframe: {})
            .padding(16)
            .background(MiniBoxVisualCanvasPalette.card.color)
    }

    @Test func drawsCanvasForInventedReports() async throws {
        let frames = Int(ProcessInfo.processInfo.environment["MINIBOX_SWEEP_FRAMES"] ?? "") ?? 0
        for (id, title, body) in Self.samples {
            let result = VisualSceneCompiler.compileTier0(title: title, body: body)
            print("CARD", id, "lens", result.activeLens.rawValue, "blocks", result.spec.blocks.count,
                  "options", result.spec.suggestedLenses.map(\.id.rawValue), "gate", result.metrics.passesAntiSlopGate)
            for (scale, suffix) in [(1.0, ""), (1.44, "-xl")] {
                let view = Self.canvas(result)
                    .environment(\.miniboxCanvasIntroOverride, 1)
                    .environment(\.miniboxScale, MiniBoxScaleMetrics(text: scale, density: .balanced))
                try await StyleSweepPreviewTests.write(view, NSSize(width: 720 * scale, height: 460 * scale),
                                                       "visual-card-\(id)\(suffix)")
            }
            for f in 0..<frames {
                let view = Self.canvas(result).environment(\.miniboxCanvasIntroOverride, Double(f) / Double(max(frames - 1, 1)))
                try await StyleSweepPreviewTests.write(view, NSSize(width: 720, height: 460),
                                                       String(format: "frames-\(id)-%03d", f))
            }
        }
    }
}
