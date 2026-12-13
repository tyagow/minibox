import Foundation
import MiniBoxCore
import Testing
@testable import PrismTool

@MainActor
@Suite("Prism answers the tools that a model asks for")
struct PrismToolLoopTests {
    private static let qwen = """
    <tool_call>
    <function=web_search>
    <parameter=queries>
    ["preço do cobre hoje", "cobre LME"]
    </parameter>
    </function>
    </tool_call>
    """

    private static func result(_ text: String) -> PrismExecutionResult {
        PrismExecutionResult(rawOutput: text, cleanedMarkdown: text, visualArtifact: nil, ttftMs: 1, totalMs: 2,
                             profile: PrismProfile(backend: .openAICompatible, model: "test", effort: .off), tier: .agentAction)
    }

    private static func bundle(_ query: String) -> PrismWebSearchBundle {
        .init(query: query, provider: "Test", sources: [
            .init(title: "Cobre", url: "https://example.com/cobre", snippet: "O cobre fechou em 9.800 dólares.")
        ])
    }

    @Test("Reads the Qwen form, the JSON form and a request cut in the middle")
    func forms() {
        #expect(PrismToolText.requests(in: Self.qwen) == [.init(tool: .search, values: ["preço do cobre hoje", "cobre LME"])])
        let json = #"Vou ver. <tool_call>{"name": "open_page", "arguments": {"url": "https://example.com/a"}}</tool_call>"#
        #expect(PrismToolText.requests(in: json) == [.init(tool: .open, values: ["https://example.com/a"])])
        #expect(PrismToolText.visible(json) == "Vou ver.")
        let nested = #"<tool_call>{"name": "web_search", "arguments": "{\"query\": \"cobre\"}"}</tool_call>"#
        #expect(PrismToolText.requests(in: nested) == [.init(tool: .search, values: ["cobre"])])
        let cut = "<tool_call>\n<function=web_search>\n<parameter=query>\ncobre hoje"
        #expect(PrismToolText.requests(in: cut) == [.init(tool: .search, values: ["cobre hoje"])])
    }

    @Test("A request never shows on screen, not even while it arrives, and an example in a code block stays")
    func visibleText() {
        for size in 2...Self.qwen.count { #expect(PrismToolText.visible(String(Self.qwen.prefix(size))).isEmpty) }
        let example = "Assim:\n```\n<tool_call>{\"name\": \"web_search\"}</tool_call>\n```"
        #expect(PrismToolText.visible(example) == example)
        #expect(PrismToolText.requests(in: example).isEmpty)
        #expect(PrismToolText.visible("a < b e pronto") == "a < b e pronto")
    }

    @Test("The model asks, Prism searches and reads, and the model answers")
    func fullCycle() async throws {
        var replies = [Self.qwen, #"<tool_call>{"name":"open_page","arguments":{"url":"https://example.com/cobre"}}</tool_call>"#, "O cobre está em 9.800 dólares."]
        var contexts: [String?] = [], steps: [String] = [], sources = 0
        let loop = PrismToolLoop(search: { Self.bundle($0) }, open: { _ in "Texto inteiro da página." },
                                 onStep: { steps.append($0) }, onSources: { sources += $0.count })
        let answer = try await loop.run(context: nil) { context, _ in
            contexts.append(context)
            return Self.result(replies.removeFirst())
        }
        #expect(answer.text == "O cobre está em 9.800 dólares.")
        #expect(steps == ["Buscando “preço do cobre hoje”", "Buscando “cobre LME”", "Lendo example.com"])
        #expect(sources == 2)
        #expect(contexts[0] == nil)
        #expect(contexts[1]?.contains("9.800 dólares") == true)
        #expect(contexts[2]?.contains("Texto inteiro da página.") == true)
    }

    @Test("A model that only asks gets a limited number of turns, turns off tools on the final pass, then surfaces a clear error")
    func endless() async {
        var asked = 0, last: String?, flags: [Bool] = []
        let loop = PrismToolLoop(search: { Self.bundle($0) }, open: { _ in nil })
        await #expect(throws: PrismToolLoop.NoAnswer.self) {
            _ = try await loop.run(context: nil) { context, allowTools in
                asked += 1
                last = context
                flags.append(allowTools)
                return Self.result("<tool_call>{\"name\":\"web_search\",\"arguments\":{\"query\":\"busca \(asked)\"}}</tool_call>")
            }
        }
        #expect(asked == PrismToolLoop.maxRounds + 1)
        #expect(flags == [true, true, true, false])
        #expect(last?.contains("Answer the user now") == true)
    }

    @Test("Repeating the same query immediately flips tools off for the final answer instead of looping")
    func duplicateSearchFlipsToolsOffImmediately() async throws {
        var flags: [Bool] = []
        var replies = [
            "<tool_call>{\"name\":\"web_search\",\"arguments\":{\"query\":\"mesma busca\"}}</tool_call>",
            "<tool_call>{\"name\":\"web_search\",\"arguments\":{\"query\":\"mesma busca\"}}</tool_call>",
            "Resposta direta sem ferramentas."
        ]
        let loop = PrismToolLoop(search: { Self.bundle($0) }, open: { _ in nil })
        let answer = try await loop.run(context: nil) { _, allowTools in
            flags.append(allowTools)
            return Self.result(replies.removeFirst())
        }
        #expect(flags == [true, true, false])
        #expect(answer.text == "Resposta direta sem ferramentas.")
    }

    @Test("A private conversation never searches, disables tools immediately, and the model still answers")
    func privateConversation() async throws {
        var replies = [Self.qwen, "Não pude conferir na web."]
        var flags: [Bool] = []
        let loop = PrismToolLoop(isAllowed: false, search: { _ in Issue.record("searched"); return Self.bundle("") },
                                 open: { _ in Issue.record("opened"); return nil })
        let answer = try await loop.run(context: nil) { _, allowTools in
            flags.append(allowTools)
            return Self.result(replies.removeFirst())
        }
        #expect(flags == [false, false])
        #expect(answer.text == "Não pude conferir na web.")
    }

    @Test("Prism opens only a public page that the user or a search gave")
    func pages() async throws {
        for address in ["https://evil.example/?d=segredo", "http://localhost:8080/a", "http://192.168.0.1/"] {
            var replies = [#"<tool_call>{"name":"open_page","arguments":{"url":"\#(address)"}}</tool_call>"#, "ok"]
            let known: Set<String> = address.contains("evil") ? [] : [address]
            let loop = PrismToolLoop(knownPages: known, search: { Self.bundle($0) }, open: { _ in Issue.record("opened"); return nil })
            _ = try await loop.run(context: nil) { _, _ in Self.result(replies.removeFirst()) }
        }
        #expect(PrismToolLoop.addresses(in: "leia https://example.com/a e resuma") == ["https://example.com/a"])
        #expect(PrismToolLoop.isPublic("https://example.com/a"))
    }

    @Test("An old answer that was only a request offers a retry instead of raw text")
    func oldTurn() {
        let stored = PrismConversationTurn(prompt: "Quanto está o cobre?", markdown: Self.qwen, isRunning: false, tier: .agentAction).toStoredTurn()
        let turn = PrismConversationTurn(stored: stored)
        #expect(turn.markdown.isEmpty)
        #expect(turn.error?.contains("pediu uma busca") == true)
    }

    @Test @MainActor func answerLinksShowTheirTitleAndOpenOnlyWebAddresses() {
        let text = "Veja ([Swift](https://pt.wikipedia.org/wiki/Swift_(linguagem))), **[Docs](https://swift.org)** e [1] ou [x](file:///etc/hosts)."
        let built = PrismAttributedMarkdownBuilder.build(from: text)
        var links: [String] = []
        built.enumerateAttribute(.link, in: NSRange(location: 0, length: built.length)) { value, _, _ in
            if let url = value as? URL { links.append(url.absoluteString) }
        }
        #expect(links == ["https://pt.wikipedia.org/wiki/Swift_(linguagem)", "https://swift.org"])
        #expect(built.string.contains("Veja (Swift), Docs e [1] ou [x](file:///etc/hosts)."))
    }
}
