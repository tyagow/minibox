import Testing
@testable import MiniBoxSharedCore
@testable import TickerTool

/// The Teatro said "Na tela: 1 de 1 trechos". One piece reads in the singular.
struct TheaterCutLineTests {
    private func cut(shown: Int, total: Int, byAI: Bool) -> TheaterDirectorScript.Cut {
        TheaterDirectorScript.Cut(shown: shown, total: total, reasons: "", firstQuestion: "", byAI: byAI)
    }

    @Test func onePieceIsSingular() {
        let line: String = cut(shown: 1, total: 1, byAI: false).line
        #expect(line == "Na tela: 1 de 1 trecho")
    }

    @Test func manyPiecesArePlural() {
        let shown: String = cut(shown: 3, total: 7, byAI: false).line
        let byAI: String = cut(shown: 3, total: 7, byAI: true).line
        #expect(shown == "Na tela: 3 de 7 trechos")
        #expect(byAI == "Sua IA cortou 4 de 7 trechos")
    }
}
