import Foundation
import Testing
@testable import MiniBoxMobile

@Test func shortReadingKeepsExplicitMetricsAndDropsMarkdownNoise() throws {
    let data = Data(#"""
    {"id":"10BE6AA2-84E6-4BD3-95D3-72FCDAA36E16","revision":"1","source":"Mac","text":"# **Publicar?**",
    "summary":"## Resumo\n**Summary:** Os [testes](https://example.invalid) passaram.\n- Sem falhas\n- Outra nota\nTestes: 32/32 · Tempo: 2 min",
    "details":"Texto longo que não substitui o resumo","updated_at":"2026-12-14T12:00:00Z","has_pending_interaction":false}
    """#.utf8)
    let wire = try MobileWireCoding.decoder.decode(MobileRadarItemSnakeWire.self, from: data)
    let reading = MobileCardReading(card: MobileWireBridge.card(from: wire, isArchived: false))
    #expect(reading.headline == "Publicar?")
    #expect(reading.summary == "Os testes passaram.")
    #expect(reading.metrics.map(\.value) == ["32/32", "2 min"])
}

@Test @MainActor func fallbackSkipsFencesAndTablesButReaderRendersThem() {
    let source = """
    ## Summary:
    ```swift
    let secret = 123
    ```

    | Resultado | Tempo |
    |---|---|
    | OK | 2 s |

    - **Pronto** para revisar
    - Mais um item
    """
    #expect(MobileCardReading.lines(source).first == "Pronto para revisar")
    let blocks = MobileMarkdown(source).blocks
    guard blocks.count == 5, case .heading = blocks[0], case .code(let code) = blocks[1],
          case .table(let rows) = blocks[2], case .paragraph(let marker, let text) = blocks[3] else {
        Issue.record("Markdown perdeu a estrutura")
        return
    }
    #expect(code.contains("let secret = 123"))
    #expect(rows.count == 2 && rows.first?.count == 2)
    #expect(marker == "•" && String(text.characters) == "Pronto para revisar")
}

@Test func liveActivityNeverShowsZeroMinutes() {
    let now = Date()
    let state = RadarActivityAttributes.ContentState(pendingDecisions: 1, activeAgents: 2,
        updatedAt: now, staleAt: now.addingTimeInterval(120))
    #expect(state.age(now: now.addingTimeInterval(59)) == "agora")
    #expect(state.age(now: now.addingTimeInterval(60)) == "1 min")
}

@Test @MainActor func settingsExplainKnownPermissionsWithoutHidingNewOnes() {
    #expect(MobileSettingsSheet.permission("decision.respond") == "responder")
    #expect(MobileSettingsSheet.permission("new.permission") == "new.permission")
}
