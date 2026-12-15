import Testing
@testable import MiniBoxSharedCore

/// Score, decision and steps views found in plain prose, with every shown word cut from the source.
struct VisualStoryLensTests {
    private enum TestFailure: Error { case unexpected(String) }

    static let status = "Deploy do build 412 concluído às 14:05. 38 de 40 testes passaram; 2 falharam no módulo Radar por timeout de rede (8 s). Rollback não foi necessário. Próximo passo: subir o timeout para 15 s e rodar de novo amanhã cedo."
    static let choice = "Decisão pendente: cache dos cards em SQLite ou Postgres. SQLite: zero servidor, leitura de 3 ms, 1 arquivo. Postgres: sincroniza entre 2 Macs, mas exige 1 processo a mais e 120 MB de RAM. Recomendação do agente: SQLite agora, migrar só se houver segundo Mac."
    static let flow = "Novo fluxo de resumo: o agente envia o relatório completo; a IA local remove repetição e ruído; o Radar mostra 1 linha; se Tiago tocar, abre o detalhe com números e riscos; a resposta dele volta para o agente."

    @Test func scoreReadsPartWholeFactsAndNextStep() throws {
        let result = VisualSceneCompiler.compileTier0(title: "Deploy", body: Self.status)
        #expect(result.activeLens == .score)
        #expect(result.metrics.passesAntiSlopGate)
        guard case .scoreRing(let ring) = result.spec.blocks.first?.kind else { throw TestFailure.unexpected("no score") }
        #expect(ring.part == 38 && ring.total == 40 && ring.token == "38 de 40" && ring.subject == "testes passaram")
        #expect(ring.facts.map(\.tone) == [.positive, .negative, .positive])
        #expect(ring.facts[1].text == "2 falharam no módulo Radar por timeout de rede (8 s)")
        #expect(ring.next?.text == "subir o timeout para 15 s e rodar de novo amanhã cedo")
    }

    @Test func choiceFindsOptionsAndTheRecommendedOne() throws {
        let result = VisualSceneCompiler.compileTier0(title: "Cache", body: Self.choice)
        #expect(result.activeLens == .choice)
        guard case .choiceCards(let spec) = result.spec.blocks.first?.kind else { throw TestFailure.unexpected("no choice") }
        #expect(spec.options.map(\.name) == ["SQLite", "Postgres"])
        #expect(spec.options[0].facts == ["zero servidor", "leitura de 3 ms", "1 arquivo"])
        #expect(spec.options[1].facts == ["sincroniza entre 2 Macs", "exige 1 processo a mais e 120 MB de RAM"])
        #expect(spec.recommended == "SQLite")
        #expect(spec.rationale?.text == "SQLite agora, migrar só se houver segundo Mac")
    }

    @Test func stepsKeepTheOrderAndTheWords() throws {
        let result = VisualSceneCompiler.compileTier0(title: "Fluxo", body: Self.flow)
        #expect(result.activeLens == .steps)
        guard case .stepTrack(let track) = result.spec.blocks.first?.kind else { throw TestFailure.unexpected("no steps") }
        #expect(track.steps.count == 5)
        #expect(track.steps.first?.text == "o agente envia o relatório completo")
        #expect(track.steps.last?.text == "a resposta dele volta para o agente")
    }

    @Test func numberedLinesAreSteps() throws {
        let doc = IndexedSourceDocument(text: "Plano:\n1. Baixar o modelo\n2. Rodar o teste\n3. Medir o tempo")
        let track = try #require(ProseStory.steps(doc))
        #expect(track.steps.map(\.text) == ["Baixar o modelo", "Rodar o teste", "Medir o tempo"])
        #expect(track.steps.map(\.span.startLine) == [2, 3, 4])
    }

    @Test func invertedAndForeignWordsAreRejected() {
        let doc = IndexedSourceDocument(text: Self.status)
        let span = SpanRef(msg: 0, startLine: 1)
        // A score the text does not say, or a fact it does not contain, never survives verification.
        let fake = ScoreRingSpec(part: 39, total: 40, token: "39 de 40", subject: "", span: span, facts: [], next: nil)
        #expect(VisualSceneVerifier.verify(.init(headline: "", blocks: [.init(kind: .scoreRing(fake))]), against: doc) == nil)
        let invented = StepTrackSpec(steps: ["Deploy", "rodar tudo de novo", "Rollback"].map { .init(text: $0, span: span) })
        #expect(VisualSceneVerifier.verify(.init(headline: "", blocks: [.init(kind: .stepTrack(invented))]), against: doc) == nil)
        let choice = ChoiceSpec(options: [.init(name: "SQLite", facts: ["mais rápido"], span: span),
                                          .init(name: "Postgres", facts: ["2 falharam"], span: span)],
                                recommended: "SQLite", rationale: nil)
        #expect(VisualSceneVerifier.verify(.init(headline: "", blocks: [.init(kind: .choiceCards(choice))]), against: doc) == nil)
    }

    @Test func plainProseStaysSentences() {
        let result = VisualSceneCompiler.compileTier0(title: "Nota", body: "Hoje choveu. Amanhã talvez faça sol.")
        #expect(result.activeLens == .claims)
    }

    @Test func datesAreNotScores() {
        #expect(ProseStory.score(IndexedSourceDocument(text: "Entrega em 14/12.")) == nil)
    }

    @Test("A sentence that says no error happened reads as good news, not as an alert")
    func negatedErrorsArePositive() {
        #expect(ProseStory.tone("nenhum erro novo apareceu") == .positive)
        #expect(ProseStory.tone("sem falhas no deploy") == .positive)
        #expect(ProseStory.tone("2 testes falharam") == .negative)
    }
}
