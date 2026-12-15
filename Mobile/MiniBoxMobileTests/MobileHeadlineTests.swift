import Foundation
import Testing
@testable import MiniBoxMobile

// A · Manchete: the open card's questions, numbers and bottom band. Invented content only.

private let now = Date(timeIntervalSince1970: 1_800_000_000)

private func card(_ title: String, summary: String? = nil, actions: [MobileRadarAction] = [],
                  canArchive: Bool? = nil) -> MobileRadarCard {
    let pending = !actions.isEmpty
    let id = UUID()
    return MobileRadarCard(id: id, revision: "1", source: "Claude Code", title: title, summary: summary,
                           createdAt: now, updatedAt: now, isPendingDecision: pending,
                           interactionID: pending ? id.uuidString : nil, roundID: nil, expiresAt: nil, actions: actions,
                           bodyDigest: nil, decisionSheet: nil, visualMock: nil, receiptPhase: nil,
                           canArchive: canArchive ?? !pending, isArchived: false, isRead: false)
}

private func evidence(for card: MobileRadarCard, _ body: String) -> MobileEvidence {
    MobileEvidence(itemID: card.id, revision: "1", digest: "d", body: body, sourceLabel: card.source,
                   capturedAt: now, conversation: [])
}

private let publish = MobileRadarAction(id: "publish", label: "Publicar", role: .primary, requiresHold: true,
                                        requiresEvidence: false, requiresInput: false)
private let wait = MobileRadarAction(id: "wait", label: "Esperar", role: .secondary, requiresHold: false,
                                     requiresEvidence: false, requiresInput: false)

private let report = """
    Mudou: Salvamento automático e persistência local.
    Risco: Baixo. Passou em 212 de 212 testes.
    Próximo passo: Publicar e monitorar por 24 horas.
    """

@Suite("A · Manchete questions")
struct MobileHeadlineQuestionTests {
    @Test func threeQuestionsInReadingOrderWithTheSummaryFirst() {
        let item = card("Publicar a versão 2.4 agora?", summary: "O salvamento passou nos testes.\nTestes: 212/212",
                        actions: [publish, wait])
        let reading = MobileCardReading(card: item, evidence: evidence(for: item, report))
        #expect(reading.questions.map(\.title) == ["O que mudou?", "Qual o risco?", "E depois?"])
        #expect(reading.questions.map(\.answer) == ["O salvamento passou nos testes.",
                                                    "Baixo. Passou em 212 de 212 testes.",
                                                    "Publicar e monitorar por 24 horas."])
        #expect(reading.questions.map(\.id) == [0, 1, 2])
    }

    @Test func withoutASummaryTheChangedRowAnswersWhatChanged() {
        let item = card("A galeria abre em menos de um segundo.", summary: "Tempo: 820 ms")
        let reading = MobileCardReading(card: item, evidence: evidence(for: item, report))
        #expect(reading.questions.first?.answer == "Salvamento automático e persistência local.")
        #expect(reading.metrics.map(\.value) == ["820 ms"])
    }

    @Test func aBareUpdateAsksNothing() {
        let reading = MobileCardReading(card: card("O gasto com IA subiu 40% esta semana."))
        #expect(reading.questions.isEmpty)
    }

    @Test func onlyQuestionsTheCardAnswersAreAsked() {
        let item = card("Publicar?", actions: [publish])
        let reading = MobileCardReading(card: item, evidence: evidence(for: item, "Risco: Nenhum."))
        #expect(reading.questions.map(\.title) == ["Qual o risco?"])
    }
}

@Suite("A · Manchete numbers")
struct MobileHeadlineNumberTests {
    @Test func aPartOfAWholeDrawsARing() {
        #expect(MobileCardReading.ratio("212/212").map { [$0.done, $0.total] } == [212, 212])
        #expect(MobileCardReading.ratio(" 148 / 212 ").map { [$0.done, $0.total] } == [148, 212])
    }

    @Test func otherNumbersDoNotDrawARing() {
        for value in ["1 clique", "820 ms", "3/0", "5/3", "2.4", "a/b", "1/2/3"] {
            #expect(MobileCardReading.ratio(value) == nil, "\(value)")
        }
    }

    @Test func numberPhrasesAreTintedWithoutTheSentencePeriod() {
        let text = "Passou em 212 de 212 testes e protege 38 pessoas. Reverte em 1 clique, abre em 820 ms."
        let phrases = MobileCardReading.numberPhrases(in: text).map { String(text[$0]) }
        #expect(phrases == ["212 de 212 testes", "38 pessoas", "1 clique", "820 ms"])
    }

    @Test func wordsThatStartLikeAUnitAreNotSwallowed() {
        let text = "Em 2 semanas, 40% a mais e versão 2.4."
        let phrases = MobileCardReading.numberPhrases(in: text).map { String(text[$0]) }
        #expect(phrases == ["2", "40%", "2.4"])
    }
}

@Suite("A · Manchete bottom band")
struct MobileReaderBandTests {
    @Test func aDecisionLeadsWithItsChoices() {
        #expect(MobileThumbActions.band(for: card("Publicar?", actions: [publish, wait])) == .decision)
    }

    @Test func aPlainUpdateMakesArquivarTheMainButton() {
        #expect(MobileThumbActions.band(for: card("A galeria abre rápido.")) == .archive)
    }

    @Test func anUpdateTheMacWillNotArchiveShowsToolsOnly() {
        #expect(MobileThumbActions.band(for: card("Fixado pelo Mac.", canArchive: false)) == .tools)
    }

    @Test func anExpiredRoundMakesArquivarTheMainButton() {
        let id = UUID()
        let expired = MobileRadarCard(id: id, revision: "1", source: "Codex", title: "Rodada antiga?", summary: nil,
                                      createdAt: now, updatedAt: now, isPendingDecision: true,
                                      interactionID: id.uuidString, roundID: nil,
                                      expiresAt: Date().addingTimeInterval(-60), actions: [publish],
                                      bodyDigest: nil, decisionSheet: nil, visualMock: nil, receiptPhase: nil,
                                      canArchive: true, isArchived: false, isRead: false)
        #expect(MobileThumbActions.band(for: expired) == .archive, "Nothing to decide any more: Arquivar leads")
        #expect(MobileThumbActions.archive(for: expired) != nil)
        #expect(MobileThumbActions.archiveVerdict(for: expired) == .archive, "No confirmation for an expired round")
    }
}
