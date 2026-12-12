import Foundation
import SwiftUI
@testable import MiniBoxCore
import Testing
@testable import TickerTool

@Suite("MiniBox — Dynamic 2-Way Decision UI & Adaptive Layer-2 Quality")
struct TickerDynamic2WayUIQualityTests {

    private let dump = """
    [INFO] inc_98ff999 entity:ab23abcd
    Versão: v4.3.1
    Latência: 42ms
    Testes: 32/32 · 100%
    Alterações: +12/-4
    Host: api.local
    O canário passou pelas verificações de estabilidade.
    Risco baixo para a próxima etapa.
    Rollback disponível em um clique.
    | Serviço | Resultado |
    | --- | --- |
    | API | OK |
    ```diff
    -count = 1
    +count = 2
    ```
    ```mermaid
    flowchart LR
    A[Canário] --> B[Produção]
    ```
    """

    @Test func tablesDiagramsAndDiffsComeOutOfTheOriginalText() {
        let blocks = TickerAILayerEngine.blocks(in: dump)
        #expect(blocks == [.table([["Serviço", "Resultado"], ["API", "OK"]]),
                           .code(language: "diff", text: "-count = 1\n+count = 2"),
                           .flowchart("flowchart LR\nA[Canário] --> B[Produção]")])
        #expect(TickerAILayerEngine.blocks(in: "a | b\nsem separador | x").isEmpty)
        let counts = TickerAILayerEngine.diffLineCounts(in: "--- a/A.swift\n+++ b/A.swift\n-old\n+new1\n+new2\n context")
        #expect(counts.added == 2 && counts.removed == 1)
    }

    @Test func receiptSaysReceivedOnlyWhenTheAgentDeclaresIt() {
        let now = Date()
        func line(_ receipt: TickerAgentReceipt? = nil, read: Double? = 10, listening: Bool = false, action: String = "ok") -> TickerReceiptLine? {
            .evaluate(for: TickerInteractionState(
                status: .responded, actions: [TickerCardAction(id: "ok", label: "OK", style: .primary)],
                response: .init(actionID: action, actionLabel: "OK"), agentReceipt: receipt,
                deliveredToAgentAt: read.map { now.addingTimeInterval(-$0) }), sender: "Codex", isListening: listening, now: now)
        }
        #expect(line(read: nil)?.text == "Salvo. Codex não está ouvindo agora e recebe quando voltar")
        #expect(line(read: nil, listening: true)?.tone == .live)
        #expect(line()?.text == "Codex leu há 10 s. Ainda não confirmou")
        #expect(line(action: "need_more_context")?.text == "Codex leu há 10 s. Esperando a resposta")
        #expect(line(read: 300)?.tone == .waiting)
        #expect(line(TickerAgentReceipt(phase: .received, declaredByAgent: true, updatedAt: now))?.text == "Codex está trabalhando nisso · agora")
        #expect(line(TickerAgentReceipt(phase: .completed, declaredByAgent: true))?.tone == .done)
        let failed = line(TickerAgentReceipt(phase: .failed, declaredByAgent: true, detail: "Timeout"))
        #expect(failed?.tone == .failed && failed?.text == "Falhou: Timeout")
    }
}
