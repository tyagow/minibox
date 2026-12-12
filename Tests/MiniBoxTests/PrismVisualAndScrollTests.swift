import AppKit
import MiniBoxCore
@testable import PrismTool
import SwiftUI
import Testing
import WebKit

@MainActor
struct PrismVisualAndScrollTests {
    @Test func slashCommandsOnlyMatchLeadingPrefixes() {
        #expect(PrismSlashCommand.matches("/") == PrismSlashCommand.allCases)
        #expect(PrismSlashCommand.matches("/dia") == [.diagrama])
        #expect(PrismSlashCommand.matches("/deep") == [.deep])
        #expect(PrismSlashCommand.matches("/tab") == [.tabela])
        #expect(PrismSlashCommand.matches("/orb").isEmpty)
        #expect(PrismSlashCommand.matches("texto /dia").isEmpty)
        #expect(PrismSlashCommand.matches("/web assunto").isEmpty)
    }

    @Test func studioKeepsTurnAndSegmentOrder() {
        let first = PrismConversationTurn(prompt: "Fluxo", markdown: """
        ## Rede
        ```mermaid
        graph LR; A-->B
        ```
        <svg></svg>
        """, isRunning: false, tier: .quickSummary)
        let next = PrismConversationTurn(prompt: "Dados", markdown: """
        | A | B |
        | --- | --- |
        | x | y |
        ```swift
          let a = 1
        ```
        ```html
        <p>OK</p>
        ```
        ```mermaid
        flowchart LR
        """, tier: .quickSummary)
        let items = PrismChatArtifact.extract([first, next])
        #expect(items.map(\.badge) == ["Diagrama", "SVG", "Tabela", "Código", "Página"])
        #expect(items.map(\.id.turn) == [first.id, first.id, next.id, next.id, next.id])
        #expect(items.map(\.id.index) == [1, 2, 0, 1, 2])
        #expect(items[3].source == "  let a = 1")
        let pasted = PrismConversationTurn(prompt: "```swift\nfoo()\n```", markdown: "```swift\nbar()\n```", tier: .quickSummary)
        let pair = PrismChatArtifact.extract([pasted])
        #expect(pair.map(\.id.inPrompt) == [true, false])
        #expect(pair.map(\.source) == ["foo()", "bar()"])
    }

    @Test func streamedThinkingStaysOutOfMarkdownAndStopsAtFirstAnswer() {
        var stream = PrismStreamText()
        var turn = PrismConversationTurn(prompt: "Teste", tier: .quickSummary)
        let start = ContinuousClock.now
        stream.append(reasoning: "Um ", content: "<thi")
        turn.receiveThinking(stream.thinking, at: start)
        #expect(turn.thinkingText == "Um " && stream.answer.isEmpty)
        stream.append(content: "nk>dois</thi")
        turn.receiveThinking(stream.thinking)
        #expect(turn.thinkingText == "Um dois" && stream.answer.isEmpty)
        stream.append(content: "nk>Fim")
        stream.finish()
        turn.markdown = stream.answer
        turn.finishThinking(at: start + .milliseconds(1260))
        turn.finishThinking(at: start + .seconds(5))
        #expect(turn.thinkingDurationMs == 1260)
        #expect(turn.toStoredTurn().markdown == "Fim")
        #expect(PrismStreamText.decodeSpeed(["timings": ["predicted_per_second": 172.5]]) == 172.5)
        #expect(PrismStreamText.decodeSpeed(["stream_tokens_per_second": 81.0]) == 81)
    }

    @Test("The user's own server is local, has a short name and is found by it")
    func ownServerInModelList() {
        typealias Search = PrismModelSwitcherSearch
        var row = Search.Row(backend: .openAICompatible, model: .init(id: "SC117/Qwen3.8-Flash-Next-GSQ-RCO-abliterated-GGUF:IQ3_S"))
        #expect(row.category == .cloud)
        row.isOwnServer = true
        #expect(row.category == .local)
        #expect(row.name == "Qwen3.8 Flash Next")
        #expect(Search.filter([row], query: "m5").count == 1)
        #expect(Search.filter([row], query: "flash", category: .local).count == 1)
    }

    @Test func modelSwitcherRanksTiersHarnessesAndModels() {
        typealias Search = PrismModelSwitcherSearch
        let rows: [Search.Row] = [
            .init(backend: .openRouter, model: .init(id: "deepseek/deepseek-r1")),
            .init(backend: .openRouter, model: .init(id: "anthropic/claude-haiku-4.5")),
            .init(tier: .fast), .init(tier: .deep),
            .init(backend: .codexCLI, model: .init(id: "gpt-6-luna")),
            .init(backend: .piCLI, model: .init(id: "default")),
            .init(backend: .claudeCLI, model: .init(id: "claude-opus-5-5")),
            .init(backend: .anthropic, model: .init(id: "claude-opus-4-6"))
        ]
        #expect(Search.filter(rows, query: "  ").map(\.id) == rows.map(\.id))
        #expect(Search.filter(rows, query: " Deep ").first?.tier == .deep)
        #expect(Search.filter(rows, query: "qwen").compactMap(\.tier) == [.fast, .deep])
        #expect(Search.filter(rows, query: "codex").map(\.backend) == [.codexCLI])
        #expect(Search.filter(rows, query: "pi").map(\.backend) == [.piCLI])
        #expect(Search.filter(rows, query: "opus").map(\.backend) == [.claudeCLI, .anthropic])
        #expect(Search.filter(rows, query: "opus", category: .cloud).map(\.backend) == [.anthropic])
        #expect(Search.filter(rows, query: "deep", category: .local).map(\.tier) == [.deep])
        #expect(Search.filter(rows, query: "qwen", category: .cli).isEmpty)
    }

    @Test func recentModelsKeepThreeDistinctIDsAndReturnToPrevious() throws {
        typealias Search = PrismModelSwitcherSearch
        let suite = "minibox.prism.tests.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let rows: [Search.Row] = [.init(tier: .fast), .init(tier: .deep),
                                  .init(backend: .codexCLI, model: .init(id: "gpt-6-luna"))]
        let active = PrismProfile(backend: .splashLocal, model: rows[0].model.id)
        Search.remember(.init(backend: .piCLI), defaults: defaults)
        for row in rows + [rows[0]] {
            Search.remember(.init(backend: row.backend, model: row.model.id), defaults: defaults)
        }
        let ids = try #require(defaults.stringArray(forKey: Search.recentKey))
        #expect(ids == [rows[0].id, rows[2].id, rows[1].id])
        let choices = Search.prioritize(rows, recent: ids, active: active)
        #expect(choices.map(\.id) == [rows[2].id, rows[1].id, rows[0].id])
    }

    @Test func stickyFollowSeparatesReaderIntentFromDocumentGrowth() {
        var follow = PrismScrollFollow()
        follow.observe(distance: 180)
        #expect(follow.shouldFollow(enabled: true))
        follow.observe(distance: 12, movementTowardEnd: -12)
        follow.observe(distance: 220)
        #expect(!follow.shouldFollow(enabled: true))
        follow.observe(distance: 47, movementTowardEnd: 173)
        #expect(follow.shouldFollow(enabled: true))
        follow.observe(distance: 120, movementTowardEnd: -73)
        follow.resume()
        #expect(follow.shouldFollow(enabled: true))
        #expect(!follow.shouldFollow(enabled: false))
    }

    @Test func richMarkdownKeepsBlockOrderAndExactCode() {
        let markdown = """
        **Rede**
        | Servidor | Porta | Estado | Teste |
        | :--- | ---: | --- | --- |
        | api | 443 | OK | ping \\| curl |
        | db | 5432 | | `a|b` |

        ```mermaid
        graph LR
          A --> B
        ```
        ```swift
            let a = 1  \n\tprint(a)

        ```
        Fim.
        """
        #expect(PrismRichMarkdownParser.parse(markdown) == [
            .prose("**Rede**"),
            .table(headers: ["Servidor", "Porta", "Estado", "Teste"],
                   rows: [["api", "443", "OK", "ping | curl"], ["db", "5432", "", "`a|b`"]]),
            .visual(.mermaid("graph LR\n  A --> B")),
            .codeBlock(language: "swift", code: "    let a = 1  \n\tprint(a)\n"),
            .prose("Fim.")
        ])
    }

    @Test func streamingDiagramWaitsForFenceOrEndOfTurn() {
        let partial = "Fluxo\n```mermaid\nflowchart LR\nA --> B"
        let complete: [PrismMarkdownSegment] = [.prose("Fluxo"), .visual(.mermaid("flowchart LR\nA --> B"))]
        #expect(PrismRichMarkdownParser.parse(partial) == [.prose("Fluxo"), .pendingMermaid])
        #expect(PrismRichMarkdownParser.parse(partial + "\n```") == complete)
        #expect(PrismRichMarkdownParser.parse(partial, isRunning: false) == complete)
        let fixed = PrismRichMarkdownParser.replacingMermaid("flowchart LR\nA --> B", with: "graph LR; A-->C",
                                                              in: partial + "\n```\nFim")
        #expect(fixed == "Fluxo\n```mermaid\ngraph LR; A-->C\n```\nFim")
    }

    @Test func inlineSVGPreservesSurroundingProseAndCodeExamples() {
        let svg = "<svg viewBox='0 0 80 40'>\n<circle r='20'/></svg>"
        #expect(PrismRichMarkdownParser.parse("Antes \(svg) depois\n```xml\n\(svg)\n```") == [
            .prose("Antes"), .visual(.svg(svg)), .prose("depois"), .codeBlock(language: "xml", code: svg)
        ])
    }

    @Test func nativeMarkdownHasOneAccurateCopyButtonPerFence() throws {
        let source = "```swift\n    let x = 1  \n```\nText\n```python\n\tpass\n\n```\n```\n  a\n```"
        let host = NSHostingView(rootView: SelectableMarkdownView(markdown: source))
        host.frame = CGRect(x: 0, y: 0, width: 420, height: 400)
        host.layoutSubtreeIfNeeded()
        let text = try #require(find(AutoSizingTextView.self, in: host))
        #expect(text.isSelectable)
        #expect(text.subviews.compactMap { ($0 as? NSButton)?.title } == ["Copiar swift", "Copiar python", "Copiar Código"])
        #expect(text.blocks.map(\.code) == ["    let x = 1  ", "\tpass\n", "  a"])
    }

    @Test func visualCanvasFillsItsFrameAndZooms() async throws {
        _ = NSApplication.shared
        let artifact = PrismVisualArtifact.svg("<svg viewBox='0 0 80 40'><circle r='20'/></svg>")
        let host = NSHostingView(rootView: PrismVisualCanvasView(artifact: artifact))
        host.sizingOptions = []
        host.frame = CGRect(x: 0, y: 0, width: 480, height: 232)
        host.layoutSubtreeIfNeeded()
        let canvas = try #require(find(WKWebView.self, in: host))
        #expect(canvas.frame.width > 400 && canvas.frame.height > 100)
        let html = PrismVisualCanvasView.wrappedHTML(for: .mermaid("graph LR; A-->B"))
        #expect(html.contains("#161a24") && html.contains("#7c8cff"))
        for _ in 0..<150 where canvas.isLoading { try await Task.sleep(for: .milliseconds(20)) }
        let zoom = try await canvas.evaluateJavaScript("[window.prismZoom(1.25), window.prismZoom(0)]", contentWorld: .defaultClient)
        #expect(zoom as? [Double] == [1.25, 1])
    }

    private func all<T: NSView>(_ type: T.Type, in view: NSView) -> [T] {
        if let child = view as? T { return [child] }
        return view.subviews.flatMap { all(type, in: $0) }
    }

    private func find<T: NSView>(_ type: T.Type, in view: NSView) -> T? {
        all(type, in: view).first
    }
}
