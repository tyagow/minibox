import Testing
@testable import MiniBoxSharedCore
@testable import TickerTool

/// The brief already says "Nada para fazer."; the Roteiro must not open on "Este relatório não pede nada a você."
struct TheaterOpeningQuestionTests {
    @Test func aReportThatAsksNothingOpensOnWhatHappened() {
        let plain = TheaterDirectorScript.build(title: "Deploy", body: "Subi a versão 2.1 em produção. Tudo verde.")
        let start: Int = TickerTheaterStageView.openingQuestion(plain, requested: 0)
        #expect(plain.decisions.isEmpty)
        #expect(start == 1)
    }

    @Test func aReportWithADecisionOpensOnTheDecision() {
        let asks = TheaterDirectorScript.build(title: TheaterReportFixture.title, body: TheaterReportFixture.body)
        let start: Int = TickerTheaterStageView.openingQuestion(asks, requested: 0)
        #expect(!asks.decisions.isEmpty)
        #expect(start == 0)
    }

    @Test func anExplicitStartIsKept() {
        let plain = TheaterDirectorScript.build(title: "Deploy", body: "Subi a versão 2.1 em produção. Tudo verde.")
        let start: Int = TickerTheaterStageView.openingQuestion(plain, requested: 3)
        #expect(start == 3)
    }
}
