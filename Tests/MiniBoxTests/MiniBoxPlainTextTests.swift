import Testing
@testable import MiniBoxSharedCore

/// The lines come from the shape of a real agent report: headings, quoted requests, tables, proofs.
struct MiniBoxPlainTextTests {
    @Test func everyInlinePatternCompiles() {
        #expect(MiniBoxPlainText.ruleCount == 15)
    }

    @Test func headingsLoseTheirMarkersButKeepNumbers() {
        #expect(MiniBoxPlainText.line("# Tooltips: causa e correção") == "Tooltips: causa e correção")
        #expect(MiniBoxPlainText.line("## 1. Tooltips no lugar errado ##") == "1. Tooltips no lugar errado")
        #expect(MiniBoxPlainText.role("### Riscos") == .heading(level: 3))
        #expect(MiniBoxPlainText.line("#hashtag") == "#hashtag")
    }

    @Test func listBulletsAndTasksBecomePlainSentences() {
        #expect(MiniBoxPlainText.line("- \"TOOLTIPS AINDA no lugar errado\"") == "\"TOOLTIPS AINDA no lugar errado\"")
        #expect(MiniBoxPlainText.line("  * item com **negrito**") == "item com negrito")
        #expect(MiniBoxPlainText.line("- [x] testes passaram") == "testes passaram")
        #expect(MiniBoxPlainText.role("+ outro") == .bullet)
        #expect(MiniBoxPlainText.line("2. Rodar a suíte") == "2. Rodar a suíte")
        #expect(MiniBoxPlainText.role("2. Rodar a suíte") == .numbered)
    }

    @Test func emphasisCodeAndLinksKeepOnlyTheWords() {
        #expect(MiniBoxPlainText.line("**Causa, tirada do log do app.** O hover usa o frame errado.")
            == "Causa, tirada do log do app. O hover usa o frame errado.")
        #expect(MiniBoxPlainText.line("Arquivo `TickerFocusDeck.swift` e _foco_ ~~velho~~") == "Arquivo TickerFocusDeck.swift e foco velho")
        #expect(MiniBoxPlainText.line("Veja [o PR](https://example.com/pr/1) e ![print](a.png)") == "Veja o PR e print")
        #expect(MiniBoxPlainText.line("***muito*** importante") == "muito importante")
    }

    @Test func identifiersAndArithmeticStayIntact() {
        #expect(MiniBoxPlainText.line("snake_case_name fica") == "snake_case_name fica")
        #expect(MiniBoxPlainText.line("2 * 3 * 4 = 24") == "2 * 3 * 4 = 24")
        #expect(MiniBoxPlainText.line("custo \\*estimado\\*") == "custo *estimado*")
        #expect(MiniBoxPlainText.line("Sem marcação nenhuma.") == "Sem marcação nenhuma.")
    }

    @Test func tablesReadAsCellsAndSeparatorsDisappear() {
        #expect(MiniBoxPlainText.line("| Antes | Depois |") == "Antes · Depois")
        #expect(MiniBoxPlainText.line("|---|:---:|") == "")
        #expect(MiniBoxPlainText.role("| --- | --- |") == .decoration)
        #expect(MiniBoxPlainText.line("| Tooltip | **no ícone** |") == "Tooltip · no ícone")
        #expect(MiniBoxPlainText.role("| a | b |") == .tableRow)
    }

    @Test func fencesRulesAndQuotesAreHandled() {
        #expect(MiniBoxPlainText.isDecorative("```swift"))
        #expect(MiniBoxPlainText.isDecorative("---"))
        #expect(MiniBoxPlainText.isDecorative("* * *"))
        #expect(MiniBoxPlainText.line("> > \"quero ler fácil\"") == "\"quero ler fácil\"")
        #expect(MiniBoxPlainText.role("> citação") == .quote)
        #expect(!MiniBoxPlainText.isDecorative("- texto"))
    }

    @Test func wholeTextKeepsParagraphsAndCode() {
        let raw = """
        # Título

        **Resumo:** tudo certo.

        | a | b |
        |---|---|
        | 1 | 2 |

        ```
        let x = **y**
        ```
        """
        #expect(MiniBoxPlainText.text(raw) == "Título\n\nResumo: tudo certo.\n\na · b\n1 · 2\n\nlet x = **y**")
    }
}
