import Foundation
import Testing
@testable import MiniBoxCore

/// The Diretor reading: five answers built from the report alone, then a checked private-AI pass.
struct TheaterDirectorTests {
    private var script: TheaterDirectorScript {
        .build(title: TheaterReportFixture.title, body: TheaterReportFixture.body)
    }

    @Test func fiveQuestionsInTheOrderAttentionNeedsThem() {
        #expect(script.questions.map(\.kind) == [.decide, .happened, .matters, .proof, .risk])
        #expect(script.questions.allSatisfy { !$0.gist.isEmpty && !$0.answer.isEmpty })
        #expect(script.title == "Tooltips: causa, correção e prova")
    }

    @Test func answersComeFromTheReportsOwnStructure() throws {
        let s = script
        let happened = try #require(s.question(.happened))
        #expect(happened.answer == "As dicas apareciam no canto do cartão, não no ícone.")
        #expect(happened.detail == "Corrigi a âncora e testei em 3 telas.")
        #expect(happened.tag == "Observado no relatório")
        let matters = try #require(s.question(.matters))
        #expect(matters.answer == "Você pediu isso 2 vezes.")
        #expect(matters.gist == "Você pediu 2 vezes. Com texto em 1,44× o erro passava de 40 pt.")
        let proof = try #require(s.question(.proof))
        #expect(proof.answer == "3 provas, cada uma com a linha de origem.")
        #expect(proof.items.map(\.number) == [24, 25, 26, 30])
        #expect(proof.items.last?.isOpen == true)
        let risk = try #require(s.question(.risk))
        #expect(risk.answer == "Nada foi testado no monitor vertical.")
        #expect(risk.tagIsOpen)
    }

    @Test func decisionsBecomeButtonsWithTheReportsWords() {
        let d = script.decisions
        #expect(d.count == 2)
        #expect(d[0].question == "Aprovar o atraso de 350 ms?")
        #expect(d[0].options == ["Aprovar", "Outro valor"])
        #expect(d[1].question == "A dica pode cobrir o texto ao lado?")
        #expect(d[1].options == ["Pode", "Não pode"])
        #expect(d.map(\.line) == [33, 34])
    }

    @Test func tableAndMeasuresStayStructured() throws {
        let table = try #require(script.table)
        #expect(table.header == ["Medida", "Antes", "Depois"])
        #expect(table.rows.count == 3)
        let first = try #require(script.measures.first)
        #expect(first.label == "Distância da dica ao ícone" && first.before == "46 pt" && first.after == "6 pt")
        #expect(first.change == "−87%")
        #expect(first.line == 19)
        #expect(script.measures[1].change == "−61%")
    }

    @Test func theCutCountsReadableLines() {
        let cut = script.cut
        #expect(cut.total == 26)
        #expect(cut.shown > 0 && cut.shown < cut.total)
        #expect(!cut.byAI)
        // In the reader's voice, to the agent: no "Ponto sem prova:" heading, no button name.
        #expect(cut.firstQuestion == "O que você vai fazer sobre isto: Nada foi testado no monitor vertical?")
    }

    @Test func noAnswerCarriesMarkdown() {
        for q in script.questions {
            for text in [q.gist, q.answer, q.detail, q.caption] + q.items.map(\.text) {
                #expect(!text.contains("**") && !text.contains("`") && !text.hasPrefix("#") && !text.hasPrefix(">"), "\(text)")
            }
        }
    }

    @Test func aiPassReplacesOnlyGroundedFields() throws {
        let pass = TheaterDirectorScript.AIPass(
            respostas: [
                .init(tipo: "happened", resumo: "A dica saía 46 pt longe do ícone. Agora fica a 6 pt.",
                      resposta: "As dicas apareciam a 46 pt do ícone. Agora ficam a 6 pt, coladas nele."),
                // 99 is not in the report: this answer must be dropped.
                .init(tipo: "proof", resposta: "99 testes passaram."),
                .init(tipo: "risk", resposta: "**Monitor vertical** não foi testado."),
            ],
            cortes: "11 repetiam o pedido, 6 eram log.",
            mostrados: 9,
            primeira_pergunta: "Você usa monitor vertical. Peço teste nele antes de você aprovar?",
            acao: "Pedir teste",
            decisoes: [.init(pergunta: "Aprovar o atraso de 350 ms?", opcoes: ["Aprovar", "Outro valor"]),
                       .init(pergunta: "A dica pode cobrir o texto ao lado?", opcoes: ["Pode", "Não pode"])]
        )
        let applied = script.applying(pass, source: TheaterReportFixture.body)
        #expect(applied.question(.happened)?.answer == "As dicas apareciam a 46 pt do ícone. Agora ficam a 6 pt, coladas nele.")
        #expect(applied.question(.proof)?.answer == script.question(.proof)?.answer)
        #expect(applied.question(.risk)?.answer == "Monitor vertical não foi testado.")
        #expect(applied.cut.byAI && applied.cut.shown == 9)
        #expect(applied.cut.firstQuestion == "Você usa monitor vertical. Peço teste nele antes de você aprovar?")
    }

    @Test func oldStagingWithAButtonNameStillDecodesAndTheNameIsIgnored() throws {
        let raw = #"{"respostas":[{"tipo":"risk","resposta":"Nada foi testado no monitor vertical."}],"#
            + #""primeira_pergunta":"Como eu testo isso no monitor vertical?","acao":"Instalar"}"#
        let pass = try #require(TheaterDirectorScript.AIPass.decode(raw))
        #expect(pass.acao == "Instalar")
        let applied = script.applying(pass, source: TheaterReportFixture.body)
        #expect(applied.cut.firstQuestion == "Como eu testo isso no monitor vertical?")
        #expect(TheaterDirectorScript.Cut.askLabel == "Perguntar ao agente")
        #expect(!String(describing: applied.cut).contains("Instalar"), "the AI's button name is kept nowhere")
    }

    @Test func thePromptAsksForTheReadersQuestionAndNoButtonName() {
        let prompt = TheaterDirectorScript.instructions
        #expect(!prompt.contains("\"acao\""))
        #expect(prompt.contains("na voz do leitor"))
        #expect(prompt.contains("ao agente"))
        #expect(!prompt.contains("faria ao leitor"))
    }

    @Test func aLongOpenRiskStillMakesAShortQuestion() {
        #expect(TheaterDirectorScript.askAbout(open: "") == "")
        let long = String(repeating: "risco aberto ", count: 12)
        #expect(TheaterDirectorScript.askAbout(open: long) == "O que você vai fazer sobre o risco que ficou aberto?")
    }

    @Test func aiPassDecodesThroughProseAndFences() {
        let raw = "Claro!\n```json\n{\"respostas\":[{\"tipo\":\"risk\",\"resposta\":\"Nada foi testado no monitor vertical.\"}]}\n```"
        let pass = TheaterDirectorScript.AIPass.decode(raw)
        #expect(pass?.respostas.first?.tipo == "risk")
        #expect(TheaterDirectorScript.AIPass.decode("sem json") == nil)
    }

    @Test func highlightsFindNumbersWithUnits() {
        let text = "As dicas apareciam a 46 pt do ícone. Agora ficam a 6 pt, em 1,44×."
        let found = TheaterDirectorScript.highlightRanges(in: text).map { String(text[$0]) }
        #expect(found == ["46 pt", "6 pt", "1,44×"])
    }

    @Test func aReportWithoutSectionsStillHasFiveAnswers() {
        let plain = TheaterDirectorScript.build(title: "Deploy", body: "Subi a versão 2.1 em produção. Tudo verde.")
        #expect(plain.questions.count == 5)
        #expect(plain.question(.happened)?.answer == "Subi a versão 2.1 em produção.")
        #expect(plain.decisions.isEmpty)
        #expect(plain.question(.decide)?.answer == "Este relatório não pede nada a você.")
    }

    @Test func tableCellsKeepColumns() {
        #expect(MiniBoxPlainText.tableCells("| **Medida** | Antes | |") == ["Medida", "Antes", ""])
        #expect(MiniBoxPlainText.tableCells("|---|:--:|---|") == [])
        #expect(MiniBoxPlainText.tableCells("Texto comum") == nil)
    }
}
