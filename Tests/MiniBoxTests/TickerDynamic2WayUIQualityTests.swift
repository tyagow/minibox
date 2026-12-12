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

    @Test func nativeDiagramResolvesLabelsAndRejectsPartialGraphs() {
        let flow = TickerFlowGraph("flowchart LR\nA[Teste] --> B{Revisão} --> C\nB --> D[Pausa]")
        #expect(flow?.paths == [["Teste", "Revisão", "C"], ["Revisão", "Pausa"]])
        #expect(TickerFlowGraph("graph TD; A --> B; click B callback") == nil)
        #expect(TickerFlowGraph("graph LR; " + String(repeating: "A --> ", count: 33) + "B") == nil)
    }

    @Test func receiptSaysReceivedOnlyWhenTheAgentDeclaresIt() {
        func line(_ receipt: TickerAgentReceipt? = nil, delivered: Bool = true) -> TickerReceiptLine {
            .evaluate(for: TickerInteractionState(
                status: .responded, actions: [TickerCardAction(id: "ok", label: "OK", style: .primary)],
                agentReceipt: receipt, deliveredToAgentAt: delivered ? Date() : nil))
        }
        #expect(line(delivered: false).text == "Resposta salva. A IA ainda não buscou")
        #expect(line().tone == .waiting)
        #expect(line(TickerAgentReceipt(phase: .received, declaredByAgent: false)).tone == .waiting)
        #expect(line(TickerAgentReceipt(phase: .received, declaredByAgent: true)).tone == .received)
        #expect(line(TickerAgentReceipt(phase: .completed, declaredByAgent: true)).tone == .done)
        let failed = line(TickerAgentReceipt(phase: .failed, declaredByAgent: true, detail: "Timeout"))
        #expect(failed.tone == .failed && failed.text == "Falhou: Timeout")
    }
}
