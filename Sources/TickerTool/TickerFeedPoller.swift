import Foundation
import Observation

// MARK: - Parsed Feed Entry

public struct ParsedFeedEntry: Equatable, Sendable {
    public let title: String
    public let summary: String?
    public let link: String?
    public let guid: String
    public let publishedAt: Date?

    public init(
        title: String,
        summary: String? = nil,
        link: String? = nil,
        guid: String,
        publishedAt: Date? = nil
    ) {
        self.title = title
        self.summary = summary
        self.link = link
        self.guid = guid
        self.publishedAt = publishedAt
    }
}

// MARK: - Native RSS 2.0 & Atom XML Parser

public enum TickerFeedXMLParser {
    /// Parses RSS 2.0 (`<item>`) and Atom (`<entry>`) XML feeds into clean, deduplicated entries.
    public static func parse(data: Data) -> [ParsedFeedEntry] {
        guard !data.isEmpty else { return [] }
        let delegate = FeedXMLParserDelegate()
        let parser = XMLParser(data: data)
        parser.shouldProcessNamespaces = false
        parser.shouldReportNamespacePrefixes = false
        parser.shouldResolveExternalEntities = false
        parser.delegate = delegate
        _ = parser.parse()
        return delegate.entries
    }

    /// Strips HTML markup, decodes named and numeric HTML entities, and collapses whitespace.
    static func cleanHTMLText(_ raw: String) -> String {
        guard !raw.isEmpty else { return "" }

        var text = raw

        // Remove <script> and <style> blocks completely.
        text = text.replacingOccurrences(
            of: #"(?is)<(script|style)\b[^>]*>.*?</\1>"#,
            with: " ",
            options: .regularExpression
        )

        // Remove HTML comments.
        text = text.replacingOccurrences(
            of: #"(?s)<!--.*?-->"#,
            with: " ",
            options: .regularExpression
        )

        // Replace block/break tags with a space so adjacent words stay separated.
        text = text.replacingOccurrences(
            of: #"(?i)</?(br|p|div|li|tr|td|th|h[1-6]|blockquote|hr)\b[^>]*>"#,
            with: " ",
            options: .regularExpression
        )

        // Strip remaining HTML tags (matching valid tag openings so literal `<5` is preserved).
        text = text.replacingOccurrences(
            of: #"</?[A-Za-z][A-Za-z0-9:_-]*(?:\s[^>]*)?/?>"#,
            with: "",
            options: .regularExpression
        )

        // Decode HTML entities in a single pass.
        text = decodeHTMLEntities(text)

        // Collapse whitespace (including NBSP and newlines) cleanly.
        text = text.replacingOccurrences(of: "\u{00A0}", with: " ")
        text = text.replacingOccurrences(
            of: #"\s+"#,
            with: " ",
            options: .regularExpression
        )
        return text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func decodeHTMLEntities(_ input: String) -> String {
        guard input.contains("&") else { return input }
        guard let regex = try? NSRegularExpression(
            pattern: #"&(#[xX][0-9A-Fa-f]+|#[0-9]+|[A-Za-z][A-Za-z0-9]+);"#
        ) else {
            return input
        }

        let nsInput = input as NSString
        let matches = regex.matches(in: input, range: NSRange(location: 0, length: nsInput.length))
        guard !matches.isEmpty else { return input }

        var result = ""
        result.reserveCapacity(input.count)
        var lastIndex = 0

        for match in matches {
            let fullRange = match.range(at: 0)
            let tokenRange = match.range(at: 1)

            if fullRange.location > lastIndex {
                result += nsInput.substring(with: NSRange(location: lastIndex, length: fullRange.location - lastIndex))
            }

            let token = nsInput.substring(with: tokenRange)
            if let decoded = decodeSingleEntity(token) {
                result += decoded
            } else {
                result += nsInput.substring(with: fullRange)
            }

            lastIndex = fullRange.location + fullRange.length
        }

        if lastIndex < nsInput.length {
            result += nsInput.substring(from: lastIndex)
        }
        return result
    }

    private static func decodeSingleEntity(_ token: String) -> String? {
        if token.hasPrefix("#x") || token.hasPrefix("#X") {
            let hex = String(token.dropFirst(2))
            if let codePoint = UInt32(hex, radix: 16), let scalar = UnicodeScalar(codePoint) {
                return String(scalar)
            }
            return nil
        }
        if token.hasPrefix("#") {
            let decimal = String(token.dropFirst(1))
            if let codePoint = UInt32(decimal, radix: 10), let scalar = UnicodeScalar(codePoint) {
                return String(scalar)
            }
            return nil
        }

        switch token.lowercased() {
        case "amp": return "&"
        case "lt": return "<"
        case "gt": return ">"
        case "quot": return "\""
        case "apos": return "'"
        case "nbsp": return " "
        case "mdash": return "—"
        case "ndash": return "–"
        case "hellip": return "…"
        case "lsquo": return "‘"
        case "rsquo": return "’"
        case "ldquo": return "“"
        case "rdquo": return "”"
        case "bull": return "•"
        case "middot": return "·"
        case "copy": return "©"
        case "reg": return "®"
        case "trade": return "™"
        default: return nil
        }
    }

    static func parseFeedDate(_ raw: String) -> Date? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        // ISO 8601 (Atom updated/published, dc:date)
        let isoFractional = ISO8601DateFormatter()
        isoFractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = isoFractional.date(from: trimmed) {
            return date
        }

        let isoStandard = ISO8601DateFormatter()
        isoStandard.formatOptions = [.withInternetDateTime]
        if let date = isoStandard.date(from: trimmed) {
            return date
        }

        // RFC 822 / RFC 2822 (RSS pubDate)
        let rfcFormats = [
            "EEE, dd MMM yyyy HH:mm:ss Z",
            "EEE, d MMM yyyy HH:mm:ss Z",
            "EEE, dd MMM yyyy HH:mm:ss zzz",
            "EEE, d MMM yyyy HH:mm:ss zzz",
            "EEE, dd MMM yyyy HH:mm Z",
            "EEE, dd MMM yyyy HH:mm zzz",
            "dd MMM yyyy HH:mm:ss Z",
            "d MMM yyyy HH:mm:ss Z",
            "dd MMM yyyy HH:mm:ss zzz",
            "yyyy-MM-dd'T'HH:mm:ssZ",
            "yyyy-MM-dd HH:mm:ss Z",
            "yyyy-MM-dd"
        ]

        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)

        for format in rfcFormats {
            formatter.dateFormat = format
            if let date = formatter.date(from: trimmed) {
                return date
            }
        }
        return nil
    }
}

private final class FeedXMLParserDelegate: NSObject, XMLParserDelegate {
    private enum EntryKind {
        case rssItem
        case atomEntry
    }

    private(set) var entries: [ParsedFeedEntry] = []
    private var seenGUIDs: Set<String> = []

    private var currentKind: EntryKind?
    private var depthInsideEntry: Int = 0
    private var activeField: String?
    private var buffer: String = ""

    // Current entry accumulators
    private var rawTitle: String = ""
    private var rawSummary: String = ""
    private var rawContent: String = ""
    private var rawLink: String = ""
    private var linkHasAlternateRel: Bool = false
    private var rawGUID: String = ""
    private var rawDate: String = ""
    private var rawPublishedDate: String = ""

    func parser(
        _ parser: XMLParser,
        didStartElement elementName: String,
        namespaceURI: String?,
        qualifiedName qName: String?,
        attributes attributeDict: [String: String]
    ) {
        let tag = elementName.lowercased()

        if currentKind == nil {
            if tag == "item" {
                beginEntry(kind: .rssItem)
            } else if tag == "entry" {
                beginEntry(kind: .atomEntry)
            }
            return
        }

        depthInsideEntry += 1
        guard depthInsideEntry == 1 else { return }

        buffer = ""

        switch currentKind {
        case .rssItem:
            switch tag {
            case "title", "description", "content:encoded", "link", "guid", "pubdate", "dc:date":
                activeField = tag
            default:
                activeField = nil
            }

        case .atomEntry:
            switch tag {
            case "title", "summary", "content", "id", "updated", "published":
                activeField = tag
            case "link":
                activeField = "link"
                if let href = attributeDict["href"]?.trimmingCharacters(in: .whitespacesAndNewlines),
                   !href.isEmpty {
                    let rel = attributeDict["rel"]?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                    let isAlternate = (rel == nil || rel?.isEmpty == true || rel == "alternate")
                    if isAlternate && (!linkHasAlternateRel || rawLink.isEmpty) {
                        rawLink = href
                        linkHasAlternateRel = true
                    } else if rawLink.isEmpty {
                        rawLink = href
                    }
                }
            default:
                activeField = nil
            }

        case .none:
            break
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        guard currentKind != nil, depthInsideEntry == 1, activeField != nil else { return }
        buffer.append(string)
    }

    func parser(_ parser: XMLParser, foundCDATA CDATABlock: Data) {
        guard currentKind != nil, depthInsideEntry == 1, activeField != nil else { return }
        if let str = String(data: CDATABlock, encoding: .utf8) {
            buffer.append(str)
        }
    }

    func parser(
        _ parser: XMLParser,
        didEndElement elementName: String,
        namespaceURI: String?,
        qualifiedName qName: String?
    ) {
        guard let kind = currentKind else { return }
        let tag = elementName.lowercased()

        if depthInsideEntry == 0 {
            if (kind == .rssItem && tag == "item") || (kind == .atomEntry && tag == "entry") {
                finishEntry()
            }
            return
        }

        if depthInsideEntry == 1, let field = activeField, field == tag {
            let value = buffer
            switch field {
            case "title":
                if rawTitle.isEmpty { rawTitle = value }
            case "description", "summary":
                if rawSummary.isEmpty { rawSummary = value }
            case "content", "content:encoded":
                if rawContent.isEmpty { rawContent = value }
            case "link":
                let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
                if rawLink.isEmpty && !trimmed.isEmpty {
                    rawLink = trimmed
                }
            case "guid", "id":
                if rawGUID.isEmpty { rawGUID = value }
            case "pubdate", "updated", "dc:date":
                if rawDate.isEmpty { rawDate = value }
            case "published":
                if rawPublishedDate.isEmpty { rawPublishedDate = value }
            default:
                break
            }
            activeField = nil
            buffer = ""
        }

        depthInsideEntry = max(0, depthInsideEntry - 1)
    }

    private func beginEntry(kind: EntryKind) {
        currentKind = kind
        depthInsideEntry = 0
        activeField = nil
        buffer = ""
        rawTitle = ""
        rawSummary = ""
        rawContent = ""
        rawLink = ""
        linkHasAlternateRel = false
        rawGUID = ""
        rawDate = ""
        rawPublishedDate = ""
    }

    private func finishEntry() {
        defer {
            currentKind = nil
            depthInsideEntry = 0
            activeField = nil
            buffer = ""
        }

        let cleanedTitle = TickerFeedXMLParser.cleanHTMLText(rawTitle)
        guard !cleanedTitle.isEmpty else { return }

        let chosenSummaryRaw = !rawSummary.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? rawSummary
            : rawContent
        let cleanedSummary = TickerFeedXMLParser.cleanHTMLText(chosenSummaryRaw)
        let summary: String? = cleanedSummary.isEmpty ? nil : cleanedSummary

        let cleanedLinkRaw = rawLink.trimmingCharacters(in: .whitespacesAndNewlines)
        let link: String? = cleanedLinkRaw.isEmpty ? nil : cleanedLinkRaw

        let cleanedGUIDRaw = rawGUID.trimmingCharacters(in: .whitespacesAndNewlines)
        let guid: String
        if !cleanedGUIDRaw.isEmpty {
            guid = cleanedGUIDRaw
        } else if let link {
            guid = link
        } else {
            guid = cleanedTitle
        }

        let normalizedGUID = guid.lowercased()
        guard seenGUIDs.insert(normalizedGUID).inserted else { return }

        let dateCandidate = !rawDate.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? rawDate
            : rawPublishedDate
        let publishedAt = TickerFeedXMLParser.parseFeedDate(dateCandidate)

        entries.append(
            ParsedFeedEntry(
                title: cleanedTitle,
                summary: summary,
                link: link,
                guid: guid,
                publishedAt: publishedAt
            )
        )
    }
}

// MARK: - Periodic RSS/Atom Feed Poller

@MainActor
@Observable
public final class TickerFeedPoller {
    public private(set) var isRefreshing: Bool = false
    public private(set) var lastRefreshAt: Date?

    private let store: TickerStore
    private var pollTask: Task<Void, Never>?

    public init(store: TickerStore) {
        self.store = store
    }

    public func start() {
        guard pollTask == nil else { return }
        pollTask = Task { [weak self] in
            // Startup grace delay before initial feed fetch
            try? await Task.sleep(for: .seconds(3))
            guard !Task.isCancelled, let self else { return }

            if self.store.feeds.contains(where: \.isEnabled) {
                await self.refreshAllFeeds()
            }

            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(60))
                guard !Task.isCancelled else { break }
                await self.refreshDueFeeds()
            }
        }
    }

    public func stop() {
        pollTask?.cancel()
        pollTask = nil
    }

    public func refreshAllFeeds() async {
        let enabledFeeds = store.feeds.filter(\.isEnabled)
        guard !enabledFeeds.isEmpty, !isRefreshing else { return }

        isRefreshing = true
        defer { isRefreshing = false }

        for feed in enabledFeeds {
            if Task.isCancelled { break }
            await refreshFeed(feed)
        }
        lastRefreshAt = Date()
    }

    public func refreshFeed(_ feed: TickerFeedSubscription) async {
        guard let url = URL(string: feed.urlString),
              let scheme = url.scheme?.lowercased(),
              ["http", "https"].contains(scheme) else {
            store.updateFeedFetchStatus(id: feed.id, itemCount: 0, error: "Invalid feed URL")
            return
        }

        var request = URLRequest(
            url: url,
            cachePolicy: .reloadIgnoringLocalCacheData,
            timeoutInterval: 15
        )
        request.setValue("MiniBox-Ticker/1.0", forHTTPHeaderField: "User-Agent")
        request.setValue(
            "application/rss+xml, application/atom+xml, application/xml, text/xml;q=0.9, */*;q=0.1",
            forHTTPHeaderField: "Accept"
        )

        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
                store.updateFeedFetchStatus(
                    id: feed.id,
                    itemCount: 0,
                    error: "HTTP \(http.statusCode)"
                )
                return
            }

            let parsed = await Task.detached(priority: .utility) { TickerFeedXMLParser.parse(data: data) }.value
            guard !Task.isCancelled else { return }
            let selected = Array(parsed.prefix(feed.maxItems))
            let ttlMinutes = max(feed.refreshMinutes * 4, 180)

            // Post oldest-of-batch first so newest entry keeps the latest timestamp on the HUD.
            for entry in selected.reversed() {
                store.postWithOutcome(
                    text: entry.title,
                    details: entry.summary,
                    source: feed.name,
                    channel: feed.channel,
                    priority: .normal,
                    urlString: entry.link,
                    dedupeKey: "feed:\(feed.id.uuidString):\(entry.guid)",
                    ttlMinutes: ttlMinutes
                )
            }

            store.updateFeedFetchStatus(
                id: feed.id,
                itemCount: selected.count,
                error: selected.isEmpty ? "No feed entries found" : nil
            )
            lastRefreshAt = Date()
        } catch {
            store.updateFeedFetchStatus(
                id: feed.id,
                itemCount: 0,
                error: error.localizedDescription
            )
        }
    }

    private func refreshDueFeeds() async {
        let now = Date()
        let dueFeeds = store.feeds.filter { feed in
            guard feed.isEnabled else { return false }
            guard let lastFetched = feed.lastFetchedAt else { return true }
            return now.timeIntervalSince(lastFetched) >= TimeInterval(feed.refreshMinutes * 60)
        }
        guard !dueFeeds.isEmpty, !isRefreshing else { return }

        isRefreshing = true
        defer { isRefreshing = false }

        for feed in dueFeeds {
            if Task.isCancelled { break }
            await refreshFeed(feed)
        }
        lastRefreshAt = Date()
    }
}
