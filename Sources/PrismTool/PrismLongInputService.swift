import Foundation
import MiniBoxCore
import UniformTypeIdentifiers

// MARK: - YouTube URL Detection & Native Transcript Fetcher (Zero Dependencies)

public struct PrismYouTubeTranscript: Equatable, Codable, Sendable {
    public let videoID: String
    public let title: String
    public let author: String?
    public let durationSeconds: Int?
    public let languageCode: String?
    public let transcriptText: String
    public let watchURL: URL

    public init(
        videoID: String,
        title: String,
        author: String? = nil,
        durationSeconds: Int? = nil,
        languageCode: String? = nil,
        transcriptText: String,
        watchURL: URL? = nil
    ) {
        self.videoID = videoID
        self.title = title
        self.author = author
        self.durationSeconds = durationSeconds
        self.languageCode = languageCode
        self.transcriptText = transcriptText
        self.watchURL = watchURL ?? URL(string: "https://www.youtube.com/watch?v=\(videoID)")!
    }

    public var formattedDuration: String? {
        guard let durationSeconds, durationSeconds > 0 else { return nil }
        let hours = durationSeconds / 3600
        let mins = (durationSeconds % 3600) / 60
        let secs = durationSeconds % 60
        if hours > 0 {
            return String(format: "%d:%02d:%02d", hours, mins, secs)
        }
        return String(format: "%d:%02d", mins, secs)
    }

    public var formattedForPrism: String {
        var meta: [String] = []
        if let author, !author.isEmpty { meta.append("Channel: \(author)") }
        if let dur = formattedDuration { meta.append("Duration: \(dur)") }
        if let lang = languageCode, !lang.isEmpty { meta.append("Captions: \(lang)") }
        meta.append("URL: \(watchURL.absoluteString)")

        return """
        # \(title)
        \(meta.joined(separator: " | "))

        \(transcriptText)
        """
    }
}

public enum PrismYouTubeError: Error, LocalizedError, Sendable {
    case invalidURL
    case fetchFailed(String)
    case noCaptionsAvailable

    public var errorDescription: String? {
        switch self {
        case .invalidURL:
            return "Not a valid YouTube URL."
        case .fetchFailed(let detail):
            return "Could not load YouTube video: \(detail)"
        case .noCaptionsAvailable:
            return "No transcript/captions were found for this YouTube video."
        }
    }
}

public actor PrismYouTubeTranscriptCache {
    public static let shared = PrismYouTubeTranscriptCache()
    public nonisolated static let maxEntries = 32

    private struct Entry: Codable, Sendable {
        let transcript: PrismYouTubeTranscript
        let updatedAt: Date
    }

    private let fileURL: URL
    private var entries: [String: Entry] = [:]
    private var didLoad = false

    public init(
        fileURL: URL = PrismSessionStore.defaultRootDirectory
            .appendingPathComponent("youtube-transcript-cache.json", isDirectory: false)
    ) {
        self.fileURL = fileURL
    }

    public func transcript(for videoID: String) -> PrismYouTubeTranscript? {
        guard !videoID.isEmpty else { return nil }
        loadIfNeeded()
        return entries[videoID]?.transcript
    }

    public func store(_ transcript: PrismYouTubeTranscript) {
        guard !transcript.videoID.isEmpty else { return }
        loadIfNeeded()
        entries[transcript.videoID] = Entry(transcript: transcript, updatedAt: Date())
        if entries.count > Self.maxEntries {
            let keepIDs = Set(
                entries
                    .sorted { $0.value.updatedAt > $1.value.updatedAt }
                    .prefix(Self.maxEntries)
                    .map(\.key)
            )
            entries = entries.filter { keepIDs.contains($0.key) }
        }
        persist()
    }

    public func remove(videoID: String) {
        guard !videoID.isEmpty else { return }
        loadIfNeeded()
        if entries.removeValue(forKey: videoID) != nil {
            persist()
        }
    }

    public func clear() {
        didLoad = true
        entries.removeAll()
        try? FileManager.default.removeItem(at: fileURL)
    }

    private func loadIfNeeded() {
        guard !didLoad else { return }
        didLoad = true
        guard let data = try? Data(contentsOf: fileURL) else {
            entries = [:]
            return
        }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        entries = (try? decoder.decode([String: Entry].self, from: data)) ?? [:]
    }

    private func persist() {
        let parent = fileURL.deletingLastPathComponent()
        try? FileManager.default.createDirectory(at: parent, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        if let data = try? encoder.encode(entries) {
            try? data.write(to: fileURL, options: .atomic)
        }
    }
}

public enum PrismYouTubeTranscriptFetcher {
    /// Returns the 11-char YouTube video ID if `raw` is a standalone YouTube URL (or URL with brief surrounding whitespace/quotes).
    public static func extractVideoID(from raw: String) -> String? {
        let trimmed = raw
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: "<>\"'"))
        guard !trimmed.isEmpty, trimmed.count <= 260, !trimmed.contains("\n") else {
            return nil
        }

        let normalized = trimmed.hasPrefix("http://") || trimmed.hasPrefix("https://")
            ? trimmed
            : (trimmed.contains("youtube.com/") || trimmed.contains("youtu.be/") ? "https://\(trimmed)" : "")
        guard !normalized.isEmpty,
              let url = URL(string: normalized),
              let host = url.host?.lowercased() else {
            return nil
        }

        let candidateID: String?
        if host == "youtu.be" || host == "www.youtu.be" {
            candidateID = url.pathComponents.dropFirst().first
        } else if host.hasSuffix("youtube.com") || host.hasSuffix("youtube-nocookie.com") {
            let parts = url.pathComponents.filter { $0 != "/" }
            if parts.first == "watch",
               let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems,
               let v = items.first(where: { $0.name == "v" })?.value {
                candidateID = v
            } else if let first = parts.first, ["live", "shorts", "embed", "v"].contains(first), parts.count >= 2 {
                candidateID = parts[1]
            } else {
                candidateID = nil
            }
        } else {
            candidateID = nil
        }

        guard let id = candidateID, isValidVideoID(id) else { return nil }
        return id
    }

    private static func isValidVideoID(_ id: String) -> Bool {
        guard id.count == 11 else { return false }
        return id.allSatisfy { ch in
            ch.isASCII && (ch.isLetter || ch.isNumber || ch == "-" || ch == "_")
        }
    }

    /// Fetches title, metadata, and timestamped transcript for a YouTube video (disk cache first, then native HTTP, then `yt-dlp` fallback if installed).
    public static func fetchTranscript(for videoID: String, isSaved: Bool = true) async throws -> PrismYouTubeTranscript {
        guard isValidVideoID(videoID) else { throw PrismYouTubeError.invalidURL }

        if let cached = await PrismYouTubeTranscriptCache.shared.transcript(for: videoID) {
            return cached
        }

        let fetched: PrismYouTubeTranscript
        do {
            fetched = try await fetchNative(videoID: videoID)
        } catch let nativeError {
            if let ytdlpResult = try? await fetchViaYTDLP(videoID: videoID) {
                fetched = ytdlpResult
            } else {
                throw nativeError
            }
        }
        if isSaved { await PrismYouTubeTranscriptCache.shared.store(fetched) }
        return fetched
    }

    // MARK: - Stage 1: Native Swift Watch Page + Innertube IOS/ANDROID Player + Caption Parser

    private static func fetchNative(videoID: String) async throws -> PrismYouTubeTranscript {
        guard let watchURL = URL(string: "https://www.youtube.com/watch?v=\(videoID)") else {
            throw PrismYouTubeError.invalidURL
        }

        var req = URLRequest(url: watchURL, cachePolicy: .reloadIgnoringLocalAndRemoteCacheData, timeoutInterval: 15)
        req.setValue("Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36", forHTTPHeaderField: "User-Agent")
        req.setValue("en-US,en;q=0.9,pt-BR;q=0.8", forHTTPHeaderField: "Accept-Language")
        req.setValue("CONSENT=YES+cb.20210328-17-p0.en+FX+417", forHTTPHeaderField: "Cookie")

        let (data, response) = try await URLSession.shared.data(for: req)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode),
              let html = String(data: data, encoding: .utf8) else {
            throw PrismYouTubeError.fetchFailed("HTTP error loading watch page")
        }

        // Primary: YouTube Innertube Player API (IOS client returns reliable non-empty timedtext captions)
        if let apiKey = extractInnertubeAPIKey(from: html) {
            let clients: [(name: String, version: String, ua: String)] = [
                ("IOS", "20.10.4", "com.google.ios.youtube/20.10.4 (iPhone16,2; U; CPU iOS 18_3_2 like Mac OS X)"),
                ("ANDROID", "20.10.38", "com.google.android.youtube/20.10.38 (Linux; U; Android 14)")
            ]
            for client in clients {
                if let result = try? await fetchViaInnertube(
                    videoID: videoID,
                    apiKey: apiKey,
                    clientName: client.name,
                    clientVersion: client.version,
                    userAgent: client.ua,
                    watchURL: watchURL
                ) {
                    return result
                }
            }
        }

        // Fallback: Embedded watch-page ytInitialPlayerResponse
        guard let playerJSON = extractBalancedJSON(in: html, afterMarker: "ytInitialPlayerResponse = ")
            ?? extractBalancedJSON(in: html, afterMarker: "var ytInitialPlayerResponse = "),
              let jsonData = playerJSON.data(using: .utf8),
              let root = try? JSONSerialization.jsonObject(with: jsonData) as? [String: Any] else {
            throw PrismYouTubeError.fetchFailed("Could not locate player metadata")
        }

        return try await fetchCaptionTrack(
            fromPlayerRoot: root,
            videoID: videoID,
            watchURL: watchURL,
            userAgent: "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7)"
        )
    }

    public static func extractInnertubeAPIKey(from html: String) -> String? {
        guard let regex = try? NSRegularExpression(pattern: #""INNERTUBE_API_KEY"\s*:\s*"([^"]+)""#) else {
            return nil
        }
        let ns = html as NSString
        guard let match = regex.firstMatch(in: html, range: NSRange(location: 0, length: ns.length)),
              match.numberOfRanges >= 2 else {
            return nil
        }
        let key = ns.substring(with: match.range(at: 1)).trimmingCharacters(in: .whitespacesAndNewlines)
        return key.isEmpty ? nil : key
    }

    private static func fetchViaInnertube(
        videoID: String,
        apiKey: String,
        clientName: String,
        clientVersion: String,
        userAgent: String,
        watchURL: URL
    ) async throws -> PrismYouTubeTranscript {
        guard let endpoint = URL(string: "https://www.youtube.com/youtubei/v1/player?key=\(apiKey)") else {
            throw PrismYouTubeError.invalidURL
        }
        let payload: [String: Any] = [
            "videoId": videoID,
            "context": [
                "client": [
                    "clientName": clientName,
                    "clientVersion": clientVersion,
                    "hl": "en",
                    "gl": "US"
                ]
            ]
        ]

        var req = URLRequest(url: endpoint, cachePolicy: .reloadIgnoringLocalAndRemoteCacheData, timeoutInterval: 15)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        req.httpBody = try JSONSerialization.data(withJSONObject: payload)

        let (data, response) = try await URLSession.shared.data(for: req)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode),
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw PrismYouTubeError.fetchFailed("Innertube \(clientName) returned error")
        }

        return try await fetchCaptionTrack(
            fromPlayerRoot: root,
            videoID: videoID,
            watchURL: watchURL,
            userAgent: userAgent
        )
    }

    private static func fetchCaptionTrack(
        fromPlayerRoot root: [String: Any],
        videoID: String,
        watchURL: URL,
        userAgent: String
    ) async throws -> PrismYouTubeTranscript {
        let details = root["videoDetails"] as? [String: Any]
        let title = (details?["title"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "YouTube Video \(videoID)"
        let author = details?["author"] as? String
        let lengthSec = (details?["lengthSeconds"] as? String).flatMap(Int.init)

        guard let captions = root["captions"] as? [String: Any],
              let renderer = captions["playerCaptionsTracklistRenderer"] as? [String: Any],
              let tracks = renderer["captionTracks"] as? [[String: Any]],
              !tracks.isEmpty else {
            throw PrismYouTubeError.noCaptionsAvailable
        }

        let bestTrack = pickBestCaptionTrack(tracks)
        guard let baseURLString = bestTrack?["baseUrl"] as? String,
              let baseURL = URL(string: baseURLString) else {
            throw PrismYouTubeError.noCaptionsAvailable
        }
        let langCode = bestTrack?["languageCode"] as? String

        // 1. Try direct XML timedtext first (IOS Innertube URLs return full XML reliably)
        var xmlReq = URLRequest(url: baseURL, cachePolicy: .reloadIgnoringLocalAndRemoteCacheData, timeoutInterval: 15)
        xmlReq.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        if let (xmlData, xmlResp) = try? await URLSession.shared.data(for: xmlReq),
           let xmlHTTP = xmlResp as? HTTPURLResponse,
           (200..<300).contains(xmlHTTP.statusCode),
           let xmlString = String(data: xmlData, encoding: .utf8) {
            let parsedXML = parseTimedTextXML(xmlString)
            if !parsedXML.isEmpty {
                return PrismYouTubeTranscript(
                    videoID: videoID,
                    title: title,
                    author: author,
                    durationSeconds: lengthSec,
                    languageCode: langCode,
                    transcriptText: parsedXML,
                    watchURL: watchURL
                )
            }
        }

        // 2. Fallback to fmt=json3
        var json3Components = URLComponents(url: baseURL, resolvingAgainstBaseURL: false)
        var qItems = json3Components?.queryItems ?? []
        qItems.removeAll { $0.name == "fmt" }
        qItems.append(URLQueryItem(name: "fmt", value: "json3"))
        json3Components?.queryItems = qItems

        if let json3URL = json3Components?.url {
            var capReq = URLRequest(url: json3URL, cachePolicy: .reloadIgnoringLocalAndRemoteCacheData, timeoutInterval: 15)
            capReq.setValue(userAgent, forHTTPHeaderField: "User-Agent")
            if let (capData, capResp) = try? await URLSession.shared.data(for: capReq),
               let capHTTP = capResp as? HTTPURLResponse,
               (200..<300).contains(capHTTP.statusCode),
               let parsed = parseJSON3Transcript(data: capData),
               !parsed.isEmpty {
                return PrismYouTubeTranscript(
                    videoID: videoID,
                    title: title,
                    author: author,
                    durationSeconds: lengthSec,
                    languageCode: langCode,
                    transcriptText: parsed,
                    watchURL: watchURL
                )
            }
        }

        throw PrismYouTubeError.noCaptionsAvailable
    }

    private static func pickBestCaptionTrack(_ tracks: [[String: Any]]) -> [String: Any]? {
        // Prefer manual captions over auto-generated ASR, and prefer pt/en when multiple exist
        let scored = tracks.map { track -> ([String: Any], Int) in
            let kind = (track["kind"] as? String)?.lowercased() ?? ""
            let lang = (track["languageCode"] as? String)?.lowercased() ?? ""
            var score = 0
            if kind != "asr" { score += 50 }
            if lang == "pt-br" || lang == "pt" { score += 25 }
            else if lang.hasPrefix("en") { score += 20 }
            return (track, score)
        }
        return scored.max(by: { $0.1 < $1.1 })?.0
    }

    /// Extracts a balanced JSON object `{...}` starting right after `marker` in an HTML string.
    public static func extractBalancedJSON(in text: String, afterMarker marker: String) -> String? {
        guard let markerRange = text.range(of: marker) else { return nil }
        var idx = markerRange.upperBound
        while idx < text.endIndex && text[idx] != "{" {
            idx = text.index(after: idx)
        }
        guard idx < text.endIndex else { return nil }

        let start = idx
        var depth = 0
        var inString = false
        var escaped = false

        while idx < text.endIndex {
            let ch = text[idx]
            if inString {
                if escaped {
                    escaped = false
                } else if ch == "\\" {
                    escaped = true
                } else if ch == "\"" {
                    inString = false
                }
            } else {
                if ch == "\"" {
                    inString = true
                } else if ch == "{" {
                    depth += 1
                } else if ch == "}" {
                    depth -= 1
                    if depth == 0 {
                        return String(text[start...idx])
                    }
                }
            }
            idx = text.index(after: idx)
        }
        return nil
    }

    /// Parses YouTube's `fmt=json3` timed-text JSON into clean paragraphs with periodic `[MM:SS]` markers.
    public static func parseJSON3Transcript(data: Data) -> String? {
        struct Wire: Decodable {
            struct Event: Decodable {
                struct Seg: Decodable { let utf8: String? }
                let tStartMs: Int?
                let segs: [Seg]?
            }
            let events: [Event]?
        }

        guard let wire = try? JSONDecoder().decode(Wire.self, from: data),
              let events = wire.events else { return nil }

        var paragraphs: [String] = []
        var currentWords: [String] = []
        var lastMarkerSecond = -999

        for ev in events {
            guard let segs = ev.segs else { continue }
            let joined = segs.compactMap(\.utf8).joined()
                .replacingOccurrences(of: "\n", with: " ")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            guard !joined.isEmpty else { continue }

            let sec = max(0, (ev.tStartMs ?? 0) / 1000)
            if sec - lastMarkerSecond >= 60 {
                if !currentWords.isEmpty {
                    paragraphs.append(currentWords.joined(separator: " "))
                    currentWords.removeAll(keepingCapacity: true)
                }
                currentWords.append("[\(formatTimestamp(seconds: sec))]")
                lastMarkerSecond = sec
            }
            currentWords.append(joined)
        }

        if !currentWords.isEmpty {
            paragraphs.append(currentWords.joined(separator: " "))
        }
        let result = paragraphs.joined(separator: "\n\n").trimmingCharacters(in: .whitespacesAndNewlines)
        return result.isEmpty ? nil : result
    }

    /// Parses YouTube's XML caption track (`<text start="12.3">...</text>`) into timestamped paragraphs.
    public static func parseTimedTextXML(_ xml: String) -> String {
        guard let regex = try? NSRegularExpression(pattern: #"<text[^>]*start="([0-9.]+)"[^>]*>(.*?)</text>"#, options: [.dotMatchesLineSeparators]) else {
            return ""
        }
        let ns = xml as NSString
        let matches = regex.matches(in: xml, range: NSRange(location: 0, length: ns.length))

        var paragraphs: [String] = []
        var currentWords: [String] = []
        var lastMarkerSecond = -999

        for m in matches {
            guard m.numberOfRanges >= 3 else { continue }
            let sec = Int(Double(ns.substring(with: m.range(at: 1))) ?? 0)
            let rawBody = decodeHTMLEntities(ns.substring(with: m.range(at: 2)))
                .replacingOccurrences(of: #"<[^>]+>"#, with: "", options: .regularExpression)
                .replacingOccurrences(of: "\n", with: " ")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            guard !rawBody.isEmpty else { continue }

            if sec - lastMarkerSecond >= 60 {
                if !currentWords.isEmpty {
                    paragraphs.append(currentWords.joined(separator: " "))
                    currentWords.removeAll(keepingCapacity: true)
                }
                currentWords.append("[\(formatTimestamp(seconds: sec))]")
                lastMarkerSecond = sec
            }
            currentWords.append(rawBody)
        }

        if !currentWords.isEmpty {
            paragraphs.append(currentWords.joined(separator: " "))
        }
        return paragraphs.joined(separator: "\n\n").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    // MARK: - Stage 2: Optional `yt-dlp` Fallback (if installed on the user's Mac)

    private static func fetchViaYTDLP(videoID: String) async throws -> PrismYouTubeTranscript {
        let candidates = [
            "/opt/homebrew/bin/yt-dlp",
            "/usr/local/bin/yt-dlp",
            FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".local/bin/yt-dlp").path
        ]
        guard let binary = candidates.first(where: { FileManager.default.isExecutableFile(atPath: $0) }) else {
            throw PrismYouTubeError.noCaptionsAvailable
        }

        let watchURL = URL(string: "https://www.youtube.com/watch?v=\(videoID)")!
        let tmpDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("minibox-yt-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }

        return try await Task.detached(priority: .userInitiated) {
            let proc = Process()
            proc.executableURL = URL(fileURLWithPath: binary)
            proc.currentDirectoryURL = tmpDir
            proc.arguments = [
                "--skip-download",
                "--write-sub",
                "--write-auto-sub",
                "--sub-lang", "pt,pt-BR,en,en-US",
                "--sub-format", "vtt",
                "--print", "%(title)s\t%(uploader)s\t%(duration)s",
                "-o", "video.%(ext)s",
                watchURL.absoluteString
            ]
            let outPipe = Pipe()
            proc.standardOutput = outPipe
            proc.standardError = Pipe()
            try proc.run()
            proc.waitUntilExit()

            let metaOut = String(data: outPipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
            let metaParts = metaOut.trimmingCharacters(in: .whitespacesAndNewlines).components(separatedBy: "\t")
            let title = metaParts.first.flatMap { $0.isEmpty ? nil : $0 } ?? "YouTube Video \(videoID)"
            let author = metaParts.count > 1 && !metaParts[1].isEmpty ? metaParts[1] : nil
            let duration = metaParts.count > 2 ? Int(metaParts[2]) : nil

            let files = (try? FileManager.default.contentsOfDirectory(at: tmpDir, includingPropertiesForKeys: nil)) ?? []
            guard let vttURL = files.first(where: { $0.pathExtension.lowercased() == "vtt" }),
                  let rawVTT = try? String(contentsOf: vttURL, encoding: .utf8) else {
                throw PrismYouTubeError.noCaptionsAvailable
            }

            let clean = PrismSubtitleParser.parse(rawVTT)
            guard !clean.isEmpty else { throw PrismYouTubeError.noCaptionsAvailable }

            return PrismYouTubeTranscript(
                videoID: videoID,
                title: title,
                author: author,
                durationSeconds: duration,
                languageCode: nil,
                transcriptText: clean,
                watchURL: watchURL
            )
        }.value
    }

    public static func formatTimestamp(seconds: Int) -> String {
        let clamped = max(0, seconds)
        let h = clamped / 3600
        let m = (clamped % 3600) / 60
        let s = clamped % 60
        if h > 0 {
            return String(format: "%d:%02d:%02d", h, m, s)
        }
        return String(format: "%02d:%02d", m, s)
    }

    private static func decodeHTMLEntities(_ text: String) -> String {
        // YouTube timedtext XML frequently double-escapes entities (e.g. `It&amp;#39;s`), so decode in two passes.
        var s = text
        for _ in 0..<2 {
            s = s
                .replacingOccurrences(of: "&amp;", with: "&")
                .replacingOccurrences(of: "&lt;", with: "<")
                .replacingOccurrences(of: "&gt;", with: ">")
                .replacingOccurrences(of: "&quot;", with: "\"")
                .replacingOccurrences(of: "&#39;", with: "'")
                .replacingOccurrences(of: "&apos;", with: "'")
                .replacingOccurrences(of: "&nbsp;", with: " ")
                .replacingOccurrences(of: "&#x27;", with: "'")
        }
        return s
    }
}

// MARK: - Subtitle (.srt / .vtt) & Document Loader

public enum PrismSubtitleParser {
    /// Cleans `.srt` or `.vtt` subtitle transcripts into readable prose with periodic `[MM:SS]` markers,
    /// deduplicating rolling YouTube VTT cue lines.
    public static func parse(_ raw: String) -> String {
        let lines = raw
            .replacingOccurrences(of: "\r\n", with: "\n")
            .components(separatedBy: "\n")

        var paragraphs: [String] = []
        var currentWords: [String] = []
        var lastLineNormalized = ""
        var lastMarkerSecond = -999
        var currentCueSecond = 0

        for rawLine in lines {
            let trimmed = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.isEmpty { continue }

            // Skip WEBVTT headers, Kind/Language metadata, NOTE blocks, and SRT numeric indices
            if trimmed.hasPrefix("WEBVTT") || trimmed.hasPrefix("Kind:") || trimmed.hasPrefix("Language:") || trimmed.hasPrefix("NOTE") {
                continue
            }
            if Int(trimmed) != nil { continue }

            // Timestamp cue line: `00:01:23.450 --> 00:01:26.000` or `00:01:23,450 --> ...`
            if trimmed.contains("-->") {
                if let sec = parseCueStartSeconds(trimmed) {
                    currentCueSecond = sec
                }
                continue
            }

            // Strip inline VTT tags (`<00:01:23.000>`, `<c>`, `<i>`, etc.)
            let cleaned = trimmed
                .replacingOccurrences(of: #"<[^>]+>"#, with: "", options: .regularExpression)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            guard !cleaned.isEmpty else { continue }

            // Deduplicate rolling YouTube auto-caption lines
            let norm = cleaned.lowercased()
            if norm == lastLineNormalized { continue }
            lastLineNormalized = norm

            if currentCueSecond - lastMarkerSecond >= 60 {
                if !currentWords.isEmpty {
                    paragraphs.append(currentWords.joined(separator: " "))
                    currentWords.removeAll(keepingCapacity: true)
                }
                currentWords.append("[\(PrismYouTubeTranscriptFetcher.formatTimestamp(seconds: currentCueSecond))]")
                lastMarkerSecond = currentCueSecond
            }
            currentWords.append(cleaned)
        }

        if !currentWords.isEmpty {
            paragraphs.append(currentWords.joined(separator: " "))
        }
        return paragraphs.joined(separator: "\n\n").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func parseCueStartSeconds(_ line: String) -> Int? {
        guard let startToken = line.components(separatedBy: "-->").first?.trimmingCharacters(in: .whitespaces) else {
            return nil
        }
        let base = startToken
            .replacingOccurrences(of: ",", with: ".")
            .components(separatedBy: ".").first ?? startToken
        let parts = base.split(separator: ":").compactMap { Int($0) }
        if parts.count == 3 {
            return parts[0] * 3600 + parts[1] * 60 + parts[2]
        } else if parts.count == 2 {
            return parts[0] * 60 + parts[1]
        }
        return nil
    }
}

public enum PrismDocumentLoader {
    public static let supportedExtensions: Set<String> = [
        "txt", "md", "markdown", "srt", "vtt", "json", "csv", "log",
        "swift", "py", "ts", "tsx", "js", "jsx", "go", "rs", "sql", "yaml", "yml", "xml", "html"
    ]

    public static var allowedContentTypes: [UTType] {
        var types: [UTType] = [.plainText, .utf8PlainText, .text, .json, .sourceCode]
        for ext in ["md", "srt", "vtt", "csv", "log", "yaml"] {
            if let t = UTType(filenameExtension: ext) {
                types.append(t)
            }
        }
        return types
    }

    public static func loadIngestedText(from url: URL) throws -> IngestedText {
        let ext = url.pathExtension.lowercased()
        let raw = try String(contentsOf: url, encoding: .utf8)
        let content: String
        if ext == "srt" || ext == "vtt" {
            let parsed = PrismSubtitleParser.parse(raw)
            content = "# \(url.deletingPathExtension().lastPathComponent)\nSource file: \(url.lastPathComponent)\n\n\(parsed)"
        } else {
            content = raw
        }
        let trimmed = content.trimmingCharacters(in: .whitespacesAndNewlines)
        return IngestedText(
            text: trimmed,
            sourceAppName: url.lastPathComponent,
            method: (ext == "srt" || ext == "vtt") ? "Transcript File" : "File"
        )
    }
}

// MARK: - Smart Long-Text Chunker & Keyword Window Retriever (Zero Lost Middle!)

public struct PrismTextChunk: Equatable, Sendable {
    public let index: Int
    public let total: Int
    public let text: String
}

public enum PrismLongTextChunker {
    public static let maxChunkCount = 10

    /// Splits a large document or podcast transcript into balanced paragraph-aligned chunks
    /// so Map-Reduce covers 100% of the content without silently dropping the middle.
    public static func splitIntoChunks(
        _ text: String,
        targetChunkChars: Int,
        maxChunks: Int = maxChunkCount
    ) -> [PrismTextChunk] {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }
        let safeTarget = max(1_000, targetChunkChars)

        // If the document is huge, widen chunk target slightly to respect `maxChunks` while covering everything.
        let effectiveTarget = max(safeTarget, (trimmed.count + maxChunks - 1) / max(1, maxChunks))

        let paragraphs = trimmed.components(separatedBy: "\n\n")
        var rawChunks: [String] = []
        var current = ""

        for para in paragraphs {
            let p = para.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !p.isEmpty else { continue }

            if current.isEmpty {
                if p.count <= effectiveTarget {
                    current = p
                } else {
                    // Split oversized single paragraph along sentence/whitespace boundaries
                    for piece in splitOversizedBlock(p, maxChars: effectiveTarget) {
                        rawChunks.append(piece)
                    }
                }
            } else if current.count + 2 + p.count <= effectiveTarget {
                current += "\n\n" + p
            } else {
                rawChunks.append(current)
                if p.count <= effectiveTarget {
                    current = p
                } else {
                    current = ""
                    for piece in splitOversizedBlock(p, maxChars: effectiveTarget) {
                        rawChunks.append(piece)
                    }
                }
            }
        }
        if !current.isEmpty {
            rawChunks.append(current)
        }

        // Coalesce if slightly over maxChunks
        while rawChunks.count > maxChunks && rawChunks.count >= 2 {
            let tail = rawChunks.removeLast()
            rawChunks[rawChunks.count - 1] += "\n\n" + tail
        }

        let total = rawChunks.count
        return rawChunks.enumerated().map { idx, body in
            PrismTextChunk(index: idx + 1, total: total, text: body)
        }
    }

    private static func splitOversizedBlock(_ block: String, maxChars: Int) -> [String] {
        var pieces: [String] = []
        var remaining = block[...]
        while remaining.count > maxChars {
            let cutIdx = remaining.index(remaining.startIndex, offsetBy: maxChars)
            let slice = remaining[..<cutIdx]
            if let lastSpace = slice.lastIndex(where: { $0.isWhitespace }) {
                pieces.append(String(remaining[..<lastSpace]).trimmingCharacters(in: .whitespacesAndNewlines))
                remaining = remaining[remaining.index(after: lastSpace)...]
            } else {
                pieces.append(String(slice))
                remaining = remaining[cutIdx...]
            }
        }
        let tail = String(remaining).trimmingCharacters(in: .whitespacesAndNewlines)
        if !tail.isEmpty { pieces.append(tail) }
        return pieces
    }

    /// For follow-up questions on a huge document/transcript that exceeds `maxCharacters`:
    /// keeps the title/intro header plus the highest-scoring keyword excerpts from ANYWHERE in the document (including the middle!).
    public static func relevantContext(
        from fullText: String,
        query: String,
        maxCharacters: Int
    ) -> (text: String, wasFiltered: Bool) {
        guard fullText.count > maxCharacters, maxCharacters > 2_000 else {
            return (fullText, false)
        }

        let keywords = extractQueryKeywords(query)
        guard !keywords.isEmpty else {
            let windowed = PrismContextBudget.windowedText(fullText, maxCharacters: maxCharacters)
            return (windowed.text, windowed.wasTruncated)
        }

        // Preserve top header (title/metadata/intro ~15% of budget, capped at 3000 chars)
        let headerLimit = min(3_000, maxCharacters / 6)
        let header = String(fullText.prefix(headerLimit))

        // Slice entire document into ~2,200-char windows and rank by keyword match frequency + diversity
        let windows = splitIntoChunks(fullText, targetChunkChars: 2_200, maxChunks: 200)
        let scored: [(PrismTextChunk, Int)] = windows.map { win in
            let lower = win.text.lowercased()
            var score = 0
            var matchedUnique = 0
            for kw in keywords {
                if lower.contains(kw) {
                    matchedUnique += 1
                    score += 3
                }
            }
            score += matchedUnique * 2
            return (win, score)
        }

        let positive = scored.filter { $0.1 > 0 }.sorted { lhs, rhs in
            if lhs.1 != rhs.1 { return lhs.1 > rhs.1 }
            return lhs.0.index < rhs.0.index
        }

        guard !positive.isEmpty else {
            let windowed = PrismContextBudget.windowedText(fullText, maxCharacters: maxCharacters)
            return (windowed.text, windowed.wasTruncated)
        }

        var budgetLeft = maxCharacters - header.count - 300
        var chosen: [PrismTextChunk] = []
        for (chunk, _) in positive {
            if chunk.text.count + 40 <= budgetLeft {
                chosen.append(chunk)
                budgetLeft -= (chunk.text.count + 40)
            }
            if budgetLeft < 800 { break }
        }

        // Restore chronological document order for clean reading
        chosen.sort { $0.index < $1.index }

        let excerpts = chosen.map { chunk in
            "[Excerpt \(chunk.index)/\(chunk.total)]\n\(chunk.text)"
        }.joined(separator: "\n\n---\n\n")

        let combined = """
        \(header)

        [... Retrieved \(chosen.count) most relevant sections from \(fullText.count)-char source matching your question ...]

        \(excerpts)
        """
        return (combined, true)
    }

    private static func extractQueryKeywords(_ query: String) -> [String] {
        let stopWords: Set<String> = [
            "the", "and", "for", "that", "this", "with", "from", "what", "about", "they", "have", "were",
            "como", "para", "sobre", "quais", "qual", "isso", "esse", "essa", "eles", "elas", "disse", "fala", "falou", "mais", "muito"
        ]
        let tokens = query.lowercased().components(separatedBy: CharacterSet.alphanumerics.inverted)
        var seen: Set<String> = []
        return tokens.filter { token in
            token.count >= 3 && !stopWords.contains(token) && seen.insert(token).inserted
        }
    }
}

// MARK: - Prism → Ticker Stream Distiller (⌃⇧T)

public struct PrismTickerDistillation: Equatable, Sendable {
    public let headline: String
    public let details: String
    public let priority: String
    public let channel: String

    public init(headline: String, details: String, priority: String = "normal", channel: String = "prism-radar") {
        self.headline = headline
        self.details = details
        self.priority = priority
        self.channel = channel
    }
}

public enum PrismTickerDistiller {
    public static func distill(
        text: String,
        sourceAppName: String,
        profile: PrismProfile
    ) async -> PrismTickerDistillation {
        let budgeted = PrismContextBudget.windowedText(
            text,
            maxCharacters: profile.backend.isLocal ? 24_000 : 80_000
        ).text

        let system = """
        Distill the user's selected text into a crisp desktop Ticker HUD item in the SAME language as the input.
        Return ONLY valid JSON (no markdown fences, no commentary):
        {
          "headline": "Single razor-sharp 1-line headline <= 115 characters capturing the core fact/action",
          "details": "2 to 4 concise bullet points (starting with '- ') with concrete numbers, decisions, or context",
          "priority": "normal | urgent | breaking",
          "channel": "short-kebab-topic (e.g. prism-radar, incident, deploy, decision, podcast)"
        }
        Use "breaking" only for active outages/security incidents/critical blockers; "urgent" for time-sensitive actions; otherwise "normal".
        """

        let user = "SOURCE APP: \(sourceAppName)\n\nCONTENT:\n\"\"\"\n\(budgeted)\n\"\"\""
        if let result = try? await MiniBoxAIRunner.shared.complete(
            profile: profile,
            systemPrompt: system,
            userPrompt: user,
            temperature: 0.2,
            disableThinking: true,
            allowFallback: true
        ), let parsed = parse(raw: result.text, fallbackSource: text) {
            return parsed
        }
        return fallback(from: text)
    }

    public static func parse(raw: String, fallbackSource: String) -> PrismTickerDistillation? {
        var cleaned = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        // Strip <think> blocks if present
        if let start = cleaned.range(of: "<think>"),
           let end = cleaned.range(of: "</think>", range: start.upperBound..<cleaned.endIndex) {
            cleaned.removeSubrange(start.lowerBound..<end.upperBound)
        }
        guard let firstBrace = cleaned.firstIndex(of: "{"),
              let lastBrace = cleaned.lastIndex(of: "}"),
              firstBrace < lastBrace else {
            return nil
        }

        struct Wire: Decodable {
            let headline: String?
            let details: String?
            let priority: String?
            let channel: String?
        }

        let jsonSlice = String(cleaned[firstBrace...lastBrace])
        guard let data = jsonSlice.data(using: .utf8),
              let wire = try? JSONDecoder().decode(Wire.self, from: data) else {
            return nil
        }

        let rawHeadline = (wire.headline ?? "")
            .replacingOccurrences(of: "\n", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !rawHeadline.isEmpty else { return nil }
        let headline = rawHeadline.count > 130 ? String(rawHeadline.prefix(127)) + "…" : rawHeadline

        let rawDetails = (wire.details ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let details = rawDetails.isEmpty ? String(fallbackSource.prefix(500)).trimmingCharacters(in: .whitespacesAndNewlines) : rawDetails

        let normPriority: String = {
            switch (wire.priority ?? "normal").trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
            case "breaking", "critical": return "breaking"
            case "urgent", "high": return "urgent"
            default: return "normal"
            }
        }()

        let rawChannel = (wire.channel ?? "prism-radar")
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
            .replacingOccurrences(of: " ", with: "-")
        let channel = rawChannel.isEmpty ? "prism-radar" : rawChannel

        return PrismTickerDistillation(
            headline: headline,
            details: details,
            priority: normPriority,
            channel: channel
        )
    }

    public static func fallback(from text: String) -> PrismTickerDistillation {
        let lines = text
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        let first = lines.first ?? text.trimmingCharacters(in: .whitespacesAndNewlines)
        let headline = first.count > 120 ? String(first.prefix(117)) + "…" : first
        let details = String(text.trimmingCharacters(in: .whitespacesAndNewlines).prefix(600))
        return PrismTickerDistillation(
            headline: headline,
            details: details,
            priority: "normal",
            channel: "prism-radar"
        )
    }
}
