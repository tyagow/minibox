import XCTest
@testable import MiniBoxMobile

/// Locks how much agent text reaches the Radar list and the card header.
/// `card.summary` is the Mac item's `details` (TickerMobileOperatorServer.summary → "details"), which agents
/// fill with whole Markdown reports. The list must show a short plain sentence and leave the rest to "Ler tudo".
final class MobileTextDensityTests: XCTestCase {
    static let agentReport = """
        ## Resumo da execução
        **Status:** concluído com sucesso ✅ — todos os 212 testes passaram e o build `v2.4.0-rc3` foi assinado.

        ### O que mudou
        - Salvamento automático com persistência local (`DraftStore.swift`, `AutosaveCoordinator.swift`)
        - Ajuste de desempenho na galeria: **820 ms → 310 ms** no primeiro quadro
        - Correção do vazamento de memória no `ThumbnailCache`

        ### Riscos
        1. Baixo. A migração de rascunhos roda uma vez e tem rollback.
        2. Usuários com mais de 5.000 rascunhos podem ver 2 s de espera na primeira abertura.

        ### Próximos passos
        Publicar a versão 2.4 e monitorar erros e uso nas próximas 24 horas. Se a taxa de falhas passar de 0,5%, \
        reverter com um clique pelo painel de releases. Também recomendo avisar o time de suporte antes.
        """

    private func card(summary: String?) -> MobileRadarCard {
        MobileRadarCard(id: UUID(), revision: "1", source: "Claude Code", title: "Publicar a versão 2.4 agora?",
                        summary: summary, createdAt: .now, updatedAt: .now, isPendingDecision: true,
                        interactionID: "i", roundID: nil, expiresAt: nil, actions: [], bodyDigest: nil,
                        decisionSheet: nil, visualMock: nil, receiptPhase: nil, canArchive: false,
                        isArchived: false, isRead: false)
    }

    // Green: the curated fixture format keeps working.
    func testLabeledMetricsBecomeTheMetricStrip() {
        let reading = MobileCardReading(card: card(summary: """
            O salvamento automático passou nos testes.
            Testes: 212/212 · Reversão: 1 clique · Pessoas: 38
            """))
        XCTAssertEqual(reading.metrics.map(\.label), ["Testes", "Reversão", "Pessoas"])
        XCTAssertEqual(reading.summary, "O salvamento automático passou nos testes.")
    }

    /// Today the whole report (about 900 characters, 15 lines) becomes the row summary under the title.
    func testListSummaryIsShortForAnAgentReport_vermelhoEsperado() {
        let summary = MobileCardReading(card: card(summary: Self.agentReport)).summary
        XCTAssertLessThanOrEqual(summary.count, 160, "Row summary has \(summary.count) characters")
        XCTAssertLessThanOrEqual(summary.split(separator: "\n").count, 2, "Row summary has many lines")
    }

    /// `Text(String)` does not parse Markdown, so "##", "**" and backticks are drawn literally.
    func testSummaryHasNoRawMarkdownSymbols_vermelhoEsperado() {
        let summary = MobileCardReading(card: card(summary: Self.agentReport)).summary
        for symbol in ["##", "**", "`", "- "] {
            XCTAssertFalse(summary.contains(symbol), "Raw Markdown \"\(symbol)\" reaches the screen")
        }
    }
}
