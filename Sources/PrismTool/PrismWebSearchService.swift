import Foundation
import MiniBoxCore

/// A single grounded web result returned by `PrismWebSearchService`.
public struct PrismWebSource: Identifiable, Codable, Equatable, Sendable {
    public let id: String
    public let title: String
    public let url: String
    public let domain: String
    public let snippet: String
    public let excerpt: String

    public init(
        id: String? = nil,
        title: String,
        url: String,
        domain: String? = nil,
        snippet: String = "",
        excerpt: String = ""
    ) {
        self.id = id ?? url
        self.title = title
        self.url = url
        self.domain = domain ?? Self.extractDomain(from: url)
        self.snippet = snippet
        self.excerpt = excerpt
    }

    public static func extractDomain(from urlString: String) -> String {
        guard let host = URL(string: urlString)?.host?.lowercased() else {
            return urlString
        }
        return host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
    }
}

/// Complete live search result bundle ready for prompt injection and UI source pills.
public struct PrismWebSearchBundle: Equatable, Sendable {
    public let query: String
    public let provider: String
    public let sources: [PrismWebSource]
    public let fetchedAt: Date
    public let elapsedMs: Int

    public init(
        query: String,
        provider: String,
        sources: [PrismWebSource],
        fetchedAt: Date = Date(),
        elapsedMs: Int = 0
    ) {
        self.query = query
        self.provider = provider
        self.sources = sources
        self.fetchedAt = fetchedAt
        self.elapsedMs = elapsedMs
    }

    /// Formats grounded web excerpts into a crisp, token-efficient context block for local or cloud LLMs.
    public func formattedPromptBlock(maxTotalCharacters: Int = 7_500) -> String {
        guard !sources.isEmpty else { return "" }

        let df = DateFormatter()
        df.locale = Locale(identifier: "en_US_POSIX")
        df.dateFormat = "yyyy-MM-dd"
        let dateStr = df.string(from: fetchedAt)

        var lines: [String] = [
            "LIVE WEB SEARCH RESULTS (fetched \(dateStr) via \(provider) for query: \"\(query)\"):",
            "Use these up-to-date sources to answer accurately. Cite relevant facts with inline Markdown links like [Source Title](url). If the sources don't cover a detail, say so clearly instead of guessing."
        ]

        var usedChars = lines.joined(separator: "\n").count
        for (idx, source) in sources.enumerated() {
            let body = source.excerpt.isEmpty ? source.snippet : source.excerpt
            let trimmedBody = body.trimmingCharacters(in: .whitespacesAndNewlines)
            var entry = "\n[\(idx + 1)] \(source.title) (\(source.domain))\nURL: \(source.url)"
            if !trimmedBody.isEmpty {
                let remaining = max(0, maxTotalCharacters - usedChars - entry.count - 32)
                guard remaining > 120 else { break }
                let clipped = trimmedBody.count > remaining
                    ? String(trimmedBody.prefix(remaining)).trimmingCharacters(in: .whitespacesAndNewlines) + "…"
                    : trimmedBody
                entry += "\nContent: \(clipped)"
            }
            lines.append(entry)
            usedChars += entry.count
            if usedChars >= maxTotalCharacters { break }
        }

        return lines.joined(separator: "\n")
    }
}

/// Zero-dependency native Swift web search + parallel page-text extractor so local models
/// (Splash/Qwen, Ollama, LM Studio) and cloud HTTP models can perform live web research in <1s.
public actor PrismWebSearchService {
    public static let shared = PrismWebSearchService()

    private struct CacheEntry {
        let bundle: PrismWebSearchBundle
        let storedAt: Date
    }

    private var cache: [String: CacheEntry] = [:]
    private let cacheTTLSeconds: TimeInterval = 300
    private let maxCacheEntries = 24
    private static let browserUserAgent = "Mozilla/5.0 (Macintosh; Intel Mac OS X 14_0) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Safari/605.1.15"

    private let session: URLSession

    public init() {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 4.5
        config.timeoutIntervalForResource = 7.0
        config.httpAdditionalHeaders = [
            "Accept-Language": "pt-BR,pt;q=0.9,en-US;q=0.8,en;q=0.7"
        ]
        self.session = URLSession(configuration: config)
    }

    /// Searches the web, fetches clean text excerpts from the top pages in parallel, and returns a grounded bundle.
    public func search(
        query: String,
        maxResults: Int = 5,
        enrichTopPages: Int = 3,
        onStatus: (@Sendable (String) -> Void)? = nil
    ) async -> PrismWebSearchBundle {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return PrismWebSearchBundle(query: "", provider: "none", sources: [])
        }

        let cacheKey = trimmed.lowercased()
        if let entry = cache[cacheKey], Date().timeIntervalSince(entry.storedAt) < cacheTTLSeconds {
            onStatus?("🌐 Fontes em cache (\(entry.bundle.sources.count))…")
            return entry.bundle
        }

        let start = ContinuousClock.now
        onStatus?("🌐 Buscando na web…")

        var provider = "DuckDuckGo"
        var rawSources: [PrismWebSource] = []

        // 1. Optional Exa API (highest quality neural search if user exported EXA_API_KEY)
        if let exaKey = ProcessInfo.processInfo.environment["EXA_API_KEY"]?.trimmingCharacters(in: .whitespacesAndNewlines),
           !exaKey.isEmpty,
           let exaResults = try? await searchExa(query: trimmed, apiKey: exaKey, maxResults: maxResults),
           !exaResults.isEmpty {
            provider = "Exa"
            rawSources = exaResults
        }

        // 2. Optional Brave Search API (if user exported BRAVE_API_KEY)
        if rawSources.isEmpty,
           let braveKey = ProcessInfo.processInfo.environment["BRAVE_API_KEY"]?.trimmingCharacters(in: .whitespacesAndNewlines),
           !braveKey.isEmpty,
           let braveResults = try? await searchBrave(query: trimmed, apiKey: braveKey, maxResults: maxResults),
           !braveResults.isEmpty {
            provider = "Brave"
            rawSources = braveResults
        }

        // 3. Zero-key DuckDuckGo HTML search (fast, works out of the box)
        if rawSources.isEmpty,
           let ddgResults = try? await searchDuckDuckGoHTML(query: trimmed, maxResults: maxResults),
           !ddgResults.isEmpty {
            provider = "DuckDuckGo"
            rawSources = ddgResults
        }

        // 4. Wikipedia OpenSearch fallback (only if primary web search yielded nothing)
        if rawSources.isEmpty,
           let wikiResults = try? await searchWikipedia(query: trimmed, maxResults: min(3, maxResults)),
           !wikiResults.isEmpty {
            provider = "Wikipedia"
            rawSources = wikiResults
        }

        guard !rawSources.isEmpty else {
            let elapsed = Self.elapsedMs(since: start)
            return PrismWebSearchBundle(query: trimmed, provider: provider, sources: [], elapsedMs: elapsed)
        }

        // Parallel page content fetch for top results that don't already carry rich excerpts
        let enriched: [PrismWebSource]
        if enrichTopPages > 0 && provider != "Exa" {
            onStatus?("🌐 Lendo \(min(enrichTopPages, rawSources.count)) fontes…")
            enriched = await enrichSourcesInParallel(rawSources, limit: enrichTopPages)
        } else {
            enriched = rawSources
        }

        let elapsed = Self.elapsedMs(since: start)
        let bundle = PrismWebSearchBundle(
            query: trimmed,
            provider: provider,
            sources: enriched,
            fetchedAt: Date(),
            elapsedMs: elapsed
        )

        if cache.count >= maxCacheEntries,
           let oldestKey = cache.min(by: { $0.value.storedAt < $1.value.storedAt })?.key {
            cache.removeValue(forKey: oldestKey)
        }
        cache[cacheKey] = CacheEntry(bundle: bundle, storedAt: Date())
        return bundle
    }

    // MARK: - Providers

    private func searchExa(query: String, apiKey: String, maxResults: Int) async throws -> [PrismWebSource] {
        guard let url = URL(string: "https://api.exa.ai/search") else { return [] }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.timeoutInterval = 4.5
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue(apiKey, forHTTPHeaderField: "x-api-key")
        let body: [String: Any] = [
            "query": query,
            "numResults": maxResults,
            "type": "auto",
            "contents": [
                "text": ["maxCharacters": 2200]
            ]
        ]
        req.httpBody = try JSONSerialization.data(withJSONObject: body)

        let (data, resp) = try await session.data(for: req)
        guard let http = resp as? HTTPURLResponse, http.statusCode == 200,
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let items = json["results"] as? [[String: Any]] else {
            return []
        }

        var results: [PrismWebSource] = []
        for item in items.prefix(maxResults) {
            guard let link = item["url"] as? String, !link.isEmpty else { continue }
            let title = (item["title"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? PrismWebSource.extractDomain(from: link)
            let text = (item["text"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let snippet = String(text.prefix(260))
            results.append(PrismWebSource(title: title, url: link, snippet: snippet, excerpt: text))
        }
        return results
    }

    private func searchBrave(query: String, apiKey: String, maxResults: Int) async throws -> [PrismWebSource] {
        var comps = URLComponents(string: "https://api.search.brave.com/res/v1/web/search")
        comps?.queryItems = [
            URLQueryItem(name: "q", value: query),
            URLQueryItem(name: "count", value: "\(maxResults)")
        ]
        guard let url = comps?.url else { return [] }
        var req = URLRequest(url: url)
        req.timeoutInterval = 4.5
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        req.setValue(apiKey, forHTTPHeaderField: "X-Subscription-Token")

        let (data, resp) = try await session.data(for: req)
        guard let http = resp as? HTTPURLResponse, http.statusCode == 200,
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let web = json["web"] as? [String: Any],
              let items = web["results"] as? [[String: Any]] else {
            return []
        }

        var results: [PrismWebSource] = []
        for item in items.prefix(maxResults) {
            guard let link = item["url"] as? String, !link.isEmpty else { continue }
            let title = (item["title"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? PrismWebSource.extractDomain(from: link)
            let desc = (item["description"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            results.append(PrismWebSource(title: title, url: link, snippet: Self.decodeHTMLEntities(desc)))
        }
        return results
    }

    private func searchDuckDuckGoHTML(query: String, maxResults: Int) async throws -> [PrismWebSource] {
        var comps = URLComponents(string: "https://html.duckduckgo.com/html/")
        comps?.queryItems = [URLQueryItem(name: "q", value: query)]
        guard let url = comps?.url else { return [] }

        var req = URLRequest(url: url)
        req.timeoutInterval = 4.5
        req.setValue(Self.browserUserAgent, forHTTPHeaderField: "User-Agent")
        req.setValue("text/html,application/xhtml+xml", forHTTPHeaderField: "Accept")

        let (data, resp) = try await session.data(for: req)
        guard let http = resp as? HTTPURLResponse, http.statusCode == 200,
              let html = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1) else {
            return []
        }
        return Self.parseDuckDuckGoHTML(html, limit: maxResults)
    }

    private func searchWikipedia(query: String, maxResults: Int) async throws -> [PrismWebSource] {
        var comps = URLComponents(string: "https://en.wikipedia.org/w/api.php")
        comps?.queryItems = [
            URLQueryItem(name: "action", value: "opensearch"),
            URLQueryItem(name: "search", value: query),
            URLQueryItem(name: "limit", value: "\(maxResults)"),
            URLQueryItem(name: "format", value: "json")
        ]
        guard let url = comps?.url else { return [] }
        var req = URLRequest(url: url)
        req.timeoutInterval = 3.5
        req.setValue("MiniBoxPrism/1.0", forHTTPHeaderField: "User-Agent")

        let (data, resp) = try await session.data(for: req)
        guard let http = resp as? HTTPURLResponse, http.statusCode == 200,
              let arr = try? JSONSerialization.jsonObject(with: data) as? [Any],
              arr.count >= 4,
              let titles = arr[1] as? [String],
              let descs = arr[2] as? [String],
              let links = arr[3] as? [String] else {
            return []
        }

        var results: [PrismWebSource] = []
        for idx in 0..<min(titles.count, links.count) {
            let link = links[idx]
            let title = titles[idx]
            let desc = idx < descs.count ? descs[idx] : ""
            results.append(PrismWebSource(title: title, url: link, snippet: desc))
        }
        return results
    }

    // MARK: - Parallel Page Enrichment

    private func enrichSourcesInParallel(_ sources: [PrismWebSource], limit: Int) async -> [PrismWebSource] {
        let toFetchIndices = Array(sources.indices.prefix(limit))
        let urlSession = self.session

        let fetchedExcerpts: [Int: String] = await withTaskGroup(of: (Int, String?).self) { group in
            for idx in toFetchIndices {
                let urlString = sources[idx].url
                group.addTask {
                    let excerpt = await Self.fetchPageExcerpt(urlString: urlString, session: urlSession, maxCharacters: 2_100)
                    return (idx, excerpt)
                }
            }
            var map: [Int: String] = [:]
            for await (idx, text) in group {
                if let text, !text.isEmpty {
                    map[idx] = text
                }
            }
            return map
        }

        return sources.enumerated().map { idx, source in
            if let excerpt = fetchedExcerpts[idx], excerpt.count > source.snippet.count {
                return PrismWebSource(
                    id: source.id,
                    title: source.title,
                    url: source.url,
                    domain: source.domain,
                    snippet: source.snippet,
                    excerpt: excerpt
                )
            }
            return source
        }
    }

    /// The readable text of one page, for a model that asks to read more than the search excerpt.
    func page(_ address: String) async -> String? {
        await Self.fetchPageExcerpt(urlString: address, session: session, maxCharacters: 8_000, timeout: 6)
    }

    private nonisolated static func fetchPageExcerpt(
        urlString: String,
        session: URLSession,
        maxCharacters: Int,
        timeout: TimeInterval = 2.6
    ) async -> String? {
        guard let url = URL(string: urlString),
              let scheme = url.scheme?.lowercased(),
              scheme == "https" || scheme == "http" else {
            return nil
        }

        // Skip binary/heavy extensions that aren't readable web pages
        let lowerPath = url.path.lowercased()
        if lowerPath.hasSuffix(".pdf") || lowerPath.hasSuffix(".zip") || lowerPath.hasSuffix(".dmg") || lowerPath.hasSuffix(".mp4") {
            return nil
        }

        var req = URLRequest(url: url)
        req.timeoutInterval = timeout
        req.setValue(browserUserAgent, forHTTPHeaderField: "User-Agent")
        req.setValue("text/html,application/xhtml+xml,text/plain;q=0.9", forHTTPHeaderField: "Accept")

        guard let (data, resp) = try? await session.data(for: req),
              let http = resp as? HTTPURLResponse,
              (200...299).contains(http.statusCode),
              // A public page can redirect to a private address. That content never reaches the model.
              let final = http.url?.absoluteString, PrismToolLoop.isPublic(final),
              !data.isEmpty else {
            return nil
        }

        let contentType = (http.value(forHTTPHeaderField: "Content-Type") ?? "").lowercased()
        guard contentType.isEmpty || contentType.contains("text/") || contentType.contains("html") || contentType.contains("xml") else {
            return nil
        }

        let cappedData = data.count > 260_000 ? data.prefix(260_000) : data[...]
        guard let rawHTML = String(data: cappedData, encoding: .utf8) ?? String(data: cappedData, encoding: .isoLatin1) else {
            return nil
        }

        let text = extractReadableText(fromHTML: rawHTML, maxCharacters: maxCharacters)
        return text.count >= 80 ? text : nil
    }

    // MARK: - Pure HTML Parsers (Unit-Tested & Deterministic)

    /// Parses `html.duckduckgo.com/html/` result anchors and snippets into deduplicated `PrismWebSource` items.
    public nonisolated static func parseDuckDuckGoHTML(_ html: String, limit: Int = 5) -> [PrismWebSource] {
        guard !html.isEmpty else { return [] }

        let anchorPattern = #"<a[^>]*class="[^"]*result__a[^"]*"[^>]*href="([^"]+)"[^>]*>([\s\S]*?)</a>"#
        let snippetPattern = #"class="[^"]*result__snippet[^"]*"[^>]*>([\s\S]*?)</(?:a|div|span)>"#

        guard let anchorRegex = try? NSRegularExpression(pattern: anchorPattern, options: [.caseInsensitive]),
              let snippetRegex = try? NSRegularExpression(pattern: snippetPattern, options: [.caseInsensitive]) else {
            return []
        }

        let nsHTML = html as NSString
        let fullRange = NSRange(location: 0, length: nsHTML.length)
        let anchorMatches = anchorRegex.matches(in: html, options: [], range: fullRange)
        let snippetMatches = snippetRegex.matches(in: html, options: [], range: fullRange)

        var sources: [PrismWebSource] = []
        var seenURLs: Set<String> = []
        var seenDomains: [String: Int] = [:]

        for (idx, match) in anchorMatches.enumerated() {
            guard match.numberOfRanges >= 3 else { continue }
            let rawHref = decodeHTMLEntities(nsHTML.substring(with: match.range(at: 1)))
            let rawTitle = nsHTML.substring(with: match.range(at: 2))

            guard let resolvedURL = unwrapDuckDuckGoURL(rawHref) else { continue }
            // Filter out DuckDuckGo ad redirects
            if resolvedURL.contains("duckduckgo.com/y.js") || resolvedURL.contains("ad_provider=") {
                continue
            }
            guard seenURLs.insert(resolvedURL).inserted else { continue }

            let domain = PrismWebSource.extractDomain(from: resolvedURL)
            if seenDomains[domain, default: 0] >= 2 { continue }
            seenDomains[domain, default: 0] += 1

            let cleanTitle = stripHTMLTags(rawTitle)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            guard !cleanTitle.isEmpty else { continue }

            // Find the closest snippet appearing after this anchor (before the next anchor)
            let anchorEnd = match.range.location + match.range.length
            let nextAnchorStart = (idx + 1 < anchorMatches.count)
                ? anchorMatches[idx + 1].range.location
                : nsHTML.length

            var snippetText = ""
            if let snippetMatch = snippetMatches.first(where: {
                $0.range.location >= anchorEnd && $0.range.location < nextAnchorStart
            }), snippetMatch.numberOfRanges >= 2 {
                snippetText = stripHTMLTags(nsHTML.substring(with: snippetMatch.range(at: 1)))
                    .trimmingCharacters(in: .whitespacesAndNewlines)
            }

            sources.append(
                PrismWebSource(
                    title: cleanTitle,
                    url: resolvedURL,
                    domain: domain,
                    snippet: snippetText
                )
            )
            if sources.count >= limit { break }
        }

        return sources
    }

    /// Unwraps DuckDuckGo's `//duckduckgo.com/l/?uddg=...` redirect wrapper into a clean HTTPS URL.
    public nonisolated static func unwrapDuckDuckGoURL(_ rawHref: String) -> String? {
        var href = rawHref.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !href.isEmpty else { return nil }
        if href.hasPrefix("//") {
            href = "https:" + href
        }
        if let comps = URLComponents(string: href),
           let uddg = comps.queryItems?.first(where: { $0.name == "uddg" })?.value,
           !uddg.isEmpty {
            return uddg
        }
        if href.hasPrefix("https://") || href.hasPrefix("http://") {
            return href
        }
        return nil
    }

    /// Extracts clean readable prose from an HTML document, stripping scripts, styles, nav chrome, and tags.
    public nonisolated static func extractReadableText(fromHTML html: String, maxCharacters: Int = 2_100) -> String {
        var working = html

        // Prefer <article> or <main> content if clearly present and substantial
        for tag in ["article", "main"] {
            if let regex = try? NSRegularExpression(pattern: "<\(tag)[^>]*>([\\s\\S]*?)</\(tag)>", options: [.caseInsensitive]) {
                let ns = working as NSString
                if let match = regex.firstMatch(in: working, options: [], range: NSRange(location: 0, length: ns.length)),
                   match.numberOfRanges >= 2 {
                    let inner = ns.substring(with: match.range(at: 1))
                    if inner.count >= 400 {
                        working = inner
                        break
                    }
                }
            }
        }

        // Remove non-content blocks
        let stripBlockPatterns = [
            #"<script[^>]*>[\s\S]*?</script>"#,
            #"<style[^>]*>[\s\S]*?</style>"#,
            #"<noscript[^>]*>[\s\S]*?</noscript>"#,
            #"<svg[^>]*>[\s\S]*?</svg>"#,
            #"<nav[^>]*>[\s\S]*?</nav>"#,
            #"<footer[^>]*>[\s\S]*?</footer>"#,
            #"<header[^>]*>[\s\S]*?</header>"#,
            #"<!--[\s\S]*?-->"#
        ]
        for pattern in stripBlockPatterns {
            if let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) {
                let ns = working as NSString
                working = regex.stringByReplacingMatches(
                    in: working,
                    options: [],
                    range: NSRange(location: 0, length: ns.length),
                    withTemplate: " "
                )
            }
        }

        // Replace block boundaries with newlines before stripping remaining tags
        if let blockRegex = try? NSRegularExpression(pattern: #"</(?:p|div|li|h[1-6]|tr|section|br)\s*>"#, options: [.caseInsensitive]) {
            let ns = working as NSString
            working = blockRegex.stringByReplacingMatches(
                in: working,
                options: [],
                range: NSRange(location: 0, length: ns.length),
                withTemplate: "\n"
            )
        }

        let plain = stripHTMLTags(working)
        let lines = plain
            .components(separatedBy: .newlines)
            .map { line in
                line.replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
                    .trimmingCharacters(in: .whitespacesAndNewlines)
            }
            .filter { $0.count >= 25 }

        let joined = lines.joined(separator: "\n")
        if joined.count <= maxCharacters {
            return joined
        }
        return String(joined.prefix(maxCharacters)).trimmingCharacters(in: .whitespacesAndNewlines) + "…"
    }

    public nonisolated static func stripHTMLTags(_ raw: String) -> String {
        guard !raw.isEmpty else { return "" }
        let stripped: String
        if let tagRegex = try? NSRegularExpression(pattern: #"<[^>]+>"#, options: []) {
            let ns = raw as NSString
            stripped = tagRegex.stringByReplacingMatches(
                in: raw,
                options: [],
                range: NSRange(location: 0, length: ns.length),
                withTemplate: " "
            )
        } else {
            stripped = raw
        }
        return decodeHTMLEntities(stripped)
            .replacingOccurrences(of: #"[ \t]+"#, with: " ", options: .regularExpression)
    }

    public nonisolated static func decodeHTMLEntities(_ text: String) -> String {
        text
            .replacingOccurrences(of: "&amp;", with: "&")
            .replacingOccurrences(of: "&quot;", with: "\"")
            .replacingOccurrences(of: "&#x27;", with: "'")
            .replacingOccurrences(of: "&#39;", with: "'")
            .replacingOccurrences(of: "&apos;", with: "'")
            .replacingOccurrences(of: "&lt;", with: "<")
            .replacingOccurrences(of: "&gt;", with: ">")
            .replacingOccurrences(of: "&nbsp;", with: " ")
            .replacingOccurrences(of: "&mdash;", with: "—")
            .replacingOccurrences(of: "&ndash;", with: "–")
            .replacingOccurrences(of: "&hellip;", with: "…")
    }

    private nonisolated static func elapsedMs(since start: ContinuousClock.Instant) -> Int {
        let elapsed = ContinuousClock.now - start
        let secs = Double(elapsed.components.seconds)
        let attos = Double(elapsed.components.attoseconds) / 1e18
        return max(1, Int(((secs + attos) * 1000).rounded()))
    }
}
