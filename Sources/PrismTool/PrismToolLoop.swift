import Foundation

/// A tool that the model asked for in its own text. Local servers return the request as plain text.
struct PrismToolRequest: Hashable, Sendable {
    enum Tool: Hashable, Sendable { case search, open, unknown(String) }
    let tool: Tool
    let values: [String]
}

enum PrismToolText {
    private static let markers = ["<tool_call>", "<function="]

    /// Reads the Qwen form (`<function=web_search><parameter=queries>`) and the JSON form (`{"name":…,"arguments":…}`).
    static func requests(in text: String) -> [PrismToolRequest] {
        blocks(in: text).flatMap { range -> [PrismToolRequest] in
            let body = String(text[range])
            if let start = body.firstIndex(of: "{"), !body.contains("<function="), let end = body.lastIndex(of: "}"), start < end,
               let call = (try? JSONSerialization.jsonObject(with: Data(body[start...end].utf8))) as? [String: Any] {
                let raw = call["arguments"] ?? call["parameters"]
                let decoded = (raw as? String).flatMap { try? JSONSerialization.jsonObject(with: Data($0.utf8)) }
                return [request(call["name"] as? String ?? "", arguments: (decoded ?? raw) as? [String: Any] ?? [:])]
            }
            return body.components(separatedBy: "<function=").dropFirst().map { part in
                var arguments: [String: Any] = [:]
                for field in part.components(separatedBy: "<parameter=").dropFirst() {
                    guard let close = field.firstIndex(of: ">") else { continue }
                    let rest = field[field.index(after: close)...]
                    let value = rest.components(separatedBy: "</parameter>")[0].trimmingCharacters(in: .whitespacesAndNewlines)
                    arguments[String(field[..<close])] = (try? JSONSerialization.jsonObject(with: Data(value.utf8))) ?? value
                }
                return request(String(part.prefix { $0 != ">" && !$0.isNewline }), arguments: arguments)
            }
        }
    }

    /// The text without tool requests. It also holds back a request that is still arriving.
    static func visible(_ text: String) -> String {
        var result = text
        for range in blocks(in: text).reversed() { result.removeSubrange(range) }
        for marker in markers {
            for size in stride(from: marker.count - 1, to: 1, by: -1) where result.hasSuffix(marker.prefix(size)) {
                result.removeLast(size)
                break
            }
        }
        return result.count == text.count ? text : result.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// A request inside a code block is an example for the reader, not a request.
    private static func blocks(in text: String) -> [Range<String.Index>] {
        var found: [Range<String.Index>] = []
        var cursor = text.startIndex
        while let start = markers.compactMap({ text.range(of: $0, range: cursor..<text.endIndex) }).min(by: { $0.lowerBound < $1.lowerBound }) {
            let fences = text[..<start.lowerBound].components(separatedBy: "```").count - 1
            guard fences.isMultiple(of: 2) else { cursor = start.upperBound; continue }
            let closing = text[start] == "<tool_call>" ? "</tool_call>" : "</function>"
            let end = text.range(of: closing, range: start.upperBound..<text.endIndex)?.upperBound ?? text.endIndex
            found.append(start.lowerBound..<end)
            cursor = end
        }
        return found
    }

    private static func request(_ name: String, arguments: [String: Any]) -> PrismToolRequest {
        let key = name.lowercased()
        let tool: PrismToolRequest.Tool = key.contains("search") ? .search
            : ["open", "fetch", "read", "visit", "browse", "page"].contains(where: key.contains) ? .open : .unknown(name)
        let preferred = arguments.filter { ["query", "queries", "q", "url", "urls", "link"].contains($0.key.lowercased()) }
        let values = (preferred.isEmpty ? arguments : preferred).sorted { $0.key < $1.key }.flatMap { _, value -> [String] in
            (value as? [Any])?.compactMap { $0 as? String } ?? [value as? String].compactMap { $0 }
        }
        return .init(tool: tool, values: values.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty })
    }
}

/// Runs the tools that the model asks for, gives the results back, and asks again until there is an answer.
@MainActor
struct PrismToolLoop {
    struct NoAnswer: LocalizedError {
        var errorDescription: String? { "O modelo só pediu buscas e não respondeu. Tente de novo ou troque o modelo." }
    }

    static let maxRounds = 3
    private static let maxPerRound = 3

    /// Off when the conversation holds private evidence, because a search sends words to the web.
    var isAllowed = true
    /// Pages that the user or a search gave. The model cannot invent an address, so a page cannot pull data out.
    var knownPages: Set<String> = []
    var search: @MainActor (String) async -> PrismWebSearchBundle
    var open: @MainActor (String) async -> String?
    var onStep: @MainActor (String) -> Void = { _ in }
    var onSources: @MainActor ([PrismWebSource]) -> Void = { _ in }

    static func note(today: Date = Date()) -> String {
        """
        Today is \(today.formatted(.iso8601.year().month().day())). You have two tools. Use them ONLY when the answer strictly needs live web facts you do not already have. Do NOT call tools for analysis, writing, coding, or anything already present in the prompt.
        To use a tool, write only this and stop:
        <tool_call>
        {"name": "web_search", "arguments": {"queries": ["first search", "second search"]}}
        </tool_call>
        or
        <tool_call>
        {"name": "open_page", "arguments": {"url": "an address from the results or from the user"}}
        </tool_call>
        The results arrive in the next message. Once results are provided, answer the user directly in clean Markdown with links to the sources you used.
        """
    }

    static func noToolsNote() -> String {
        "Tools are OFF for this response. Answer the user directly in clean Markdown using everything you know and any search results already provided above. NEVER output <tool_call>, <function=...>, or any tool invocation."
    }

    func run(
        context: String?,
        ask: @MainActor (_ context: String?, _ allowTools: Bool) async throws -> PrismExecutionResult
    ) async throws -> (result: PrismExecutionResult, text: String) {
        var parts = [context].compactMap { $0 }
        var pages = Set(knownPages.map(Self.key))
        var done = Set<String>()
        var toolsAllowedThisRound = isAllowed
        var isForcedFinal = false

        for round in 0...Self.maxRounds {
            let result = try await ask(parts.isEmpty ? nil : parts.joined(separator: "\n\n"), toolsAllowedThisRound)
            let requests = PrismToolText.requests(in: result.cleanedMarkdown)
            let text = PrismToolText.visible(result.cleanedMarkdown)
            if requests.isEmpty || isForcedFinal || round == Self.maxRounds {
                guard !text.isEmpty else { throw NoAnswer() }
                return (result, text)
            }
            try Task.checkCancellation()
            var nextFinal = round == Self.maxRounds - 1
            if isAllowed {
                let found = await perform(requests, pages: &pages, done: &done)
                try Task.checkCancellation()
                if found.isEmpty {
                    nextFinal = true
                    parts.append("Those tool calls were already executed or produced no new results.")
                } else {
                    parts += found
                }
            } else {
                nextFinal = true
                parts.append("The tools are off in this conversation because it has private content. Say what you could not check.")
            }
            if nextFinal {
                toolsAllowedThisRound = false
                isForcedFinal = true
                parts.append("No more tools are available. Answer the user now with what you have. Do not write a tool call.")
            }
        }
        throw NoAnswer()
    }

    private func perform(_ requests: [PrismToolRequest], pages: inout Set<String>, done: inout Set<String>) async -> [String] {
        var queries: [String] = [], addresses: [String] = [], output: [String] = []
        for request in requests {
            switch request.tool {
            case .search: queries += request.values
            case .open: addresses += request.values
            case .unknown(let name): output.append("The tool \(name) does not exist. Only web_search and open_page exist.")
            }
        }
        for query in queries.filter({ done.insert("search " + $0.lowercased()).inserted }).prefix(Self.maxPerRound) {
            onStep("Buscando “\(query)”")
            let bundle = await search(query)
            guard !Task.isCancelled else { return output }
            onSources(bundle.sources)
            pages.formUnion(bundle.sources.map { Self.key($0.url) })
            output.append(bundle.sources.isEmpty ? "The search “\(query)” found nothing." : bundle.formattedPromptBlock(maxTotalCharacters: 6_000))
        }
        for address in addresses.filter({ done.insert("open " + Self.key($0)).inserted }).prefix(Self.maxPerRound) {
            guard pages.contains(Self.key(address)), Self.isPublic(address) else {
                output.append("The page \(address) was not opened. Only addresses from the user or from a search can be opened.")
                continue
            }
            onStep("Lendo \(PrismWebSource.extractDomain(from: address))")
            let body = await open(address)
            guard !Task.isCancelled else { return output }
            output.append(body.map { "CONTENT OF \(address):\n\($0)" } ?? "The page \(address) could not be read.")
        }
        return output
    }

    static func addresses(in text: String) -> [String] {
        let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue)
        let matches = detector?.matches(in: text, range: NSRange(text.startIndex..., in: text)) ?? []
        return matches.compactMap { $0.url?.absoluteString }.filter { $0.hasPrefix("http") }
    }

    private static func key(_ address: String) -> String {
        let text = address.lowercased()
        return text.hasSuffix("/") ? String(text.dropLast()) : text
    }

    /// A web page must not send the app to a server inside the user's own network.
    nonisolated static func isPublic(_ address: String) -> Bool {
        guard let url = URL(string: address), ["http", "https"].contains(url.scheme?.lowercased() ?? ""),
              let host = url.host?.lowercased(), host.contains("."), !host.contains(":") else { return false }
        let isNumeric = host.allSatisfy { $0.isNumber || $0 == "." }
        return !isNumeric && ![".local", ".internal", ".lan", ".home", ".ts.net", ".localhost"].contains(where: host.hasSuffix)
    }
}
