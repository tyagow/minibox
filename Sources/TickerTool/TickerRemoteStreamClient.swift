import Foundation
import MiniBoxCore
import Observation

// MARK: - Remote Stream Models & Security Policy

public struct TickerRemoteChannelInfo: Identifiable, Codable, Equatable, Hashable, Sendable {
    public let id: String
    public var name: String
    public var description: String?
    public var category: String?
    public var activeCount: Int?

    public init(
        id: String,
        name: String? = nil,
        description: String? = nil,
        category: String? = nil,
        activeCount: Int? = nil
    ) {
        let norm = TickerItem.normalizeChannel(id)
        self.id = norm
        self.name = (name?.trimmingCharacters(in: .whitespacesAndNewlines)).flatMap { $0.isEmpty ? nil : $0 } ?? norm
        self.description = description
        self.category = category
        self.activeCount = activeCount
    }

    private enum CodingKeys: String, CodingKey {
        case id, name, description, category
        case activeCount, active_count
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let rawID = try c.decode(String.self, forKey: .id)
        let norm = TickerItem.normalizeChannel(rawID)
        self.id = norm
        self.name = try c.decodeIfPresent(String.self, forKey: .name) ?? norm
        self.description = try c.decodeIfPresent(String.self, forKey: .description)
        self.category = try c.decodeIfPresent(String.self, forKey: .category)
        self.activeCount = try c.decodeIfPresent(Int.self, forKey: .activeCount)
            ?? c.decodeIfPresent(Int.self, forKey: .active_count)
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(name, forKey: .name)
        try c.encodeIfPresent(description, forKey: .description)
        try c.encodeIfPresent(category, forKey: .category)
        try c.encodeIfPresent(activeCount, forKey: .activeCount)
    }
}

public enum TickerStreamConnectionState: Equatable, Sendable {
    case disconnected
    case connecting
    case connected(since: Date)
    case reconnecting(attempt: Int, lastError: String)
    case authError(String)
    case configError(String)

    public var label: String {
        switch self {
        case .disconnected: return "Disconnected"
        case .connecting: return "Connecting…"
        case .connected: return "Live"
        case .reconnecting(let attempt, _): return "Reconnecting (#\(attempt))…"
        case .authError: return "Auth Error"
        case .configError: return "Invalid URL"
        }
    }

    public var detailMessage: String? {
        switch self {
        case .reconnecting(_, let err), .authError(let err), .configError(let err):
            return err
        default:
            return nil
        }
    }
}

public struct TickerRemoteStream: Identifiable, Codable, Equatable, Sendable {
    public let id: UUID
    public var name: String
    public var baseURL: String
    public var subscribeAllChannels: Bool
    public var subscribedChannels: [String]
    public var availableChannels: [TickerRemoteChannelInfo]
    public var minPriority: TickerPriority
    public var allowInsecureLocalhost: Bool
    public var isEnabled: Bool
    public var lastEventID: String?
    public var lastConnectedAt: Date?

    public init(
        id: UUID = UUID(),
        name: String,
        baseURL: String,
        subscribeAllChannels: Bool = true,
        subscribedChannels: [String] = [],
        availableChannels: [TickerRemoteChannelInfo] = [],
        minPriority: TickerPriority = .normal,
        allowInsecureLocalhost: Bool = false,
        isEnabled: Bool = true,
        lastEventID: String? = nil,
        lastConnectedAt: Date? = nil
    ) {
        self.id = id
        self.name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        self.baseURL = baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        self.subscribeAllChannels = subscribeAllChannels
        self.subscribedChannels = Array(Set(subscribedChannels.map { TickerItem.normalizeChannel($0) })).sorted()
        self.availableChannels = availableChannels
        self.minPriority = minPriority
        self.allowInsecureLocalhost = allowInsecureLocalhost
        self.isEnabled = isEnabled
        self.lastEventID = lastEventID
        self.lastConnectedAt = lastConnectedAt
    }

    /// Checks whether an incoming event matches this engineer's opt-in channel + severity filter.
    public func accepts(channel: String, priority: TickerPriority) -> Bool {
        guard priority.sortRank <= minPriority.sortRank else { return false }
        if subscribeAllChannels { return true }
        let norm = TickerItem.normalizeChannel(channel)
        return subscribedChannels.contains(norm)
    }

    public var channelQueryValue: String? {
        guard !subscribeAllChannels, !subscribedChannels.isEmpty else { return nil }
        return subscribedChannels.joined(separator: ",")
    }
}

// MARK: - Strict Transport & Token Security Helpers

public enum TickerRemoteStreamSecurity {
    public enum ValidationError: Error, LocalizedError, Equatable, Sendable {
        case malformedURL
        case httpsRequired
        case insecureNonLocalhostHost(String)

        public var errorDescription: String? {
            switch self {
            case .malformedURL:
                return "Invalid stream base URL."
            case .httpsRequired:
                return "HTTPS is required for private defense streams (enable Localhost Dev only for 127.0.0.1/localhost)."
            case .insecureNonLocalhostHost(let host):
                return "Refusing cleartext HTTP to remote host '\(host)'. Use HTTPS."
            }
        }
    }

    public static func validateBaseURL(_ raw: String, allowInsecureLocalhost: Bool = false) throws -> URL {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard let url = URL(string: trimmed),
              let scheme = url.scheme?.lowercased(),
              let host = url.host?.lowercased(),
              !host.isEmpty else {
            throw ValidationError.malformedURL
        }

        if scheme == "https" {
            return url
        }

        if scheme == "http" {
            guard allowInsecureLocalhost else {
                throw ValidationError.httpsRequired
            }
            let allowedLocalHosts: Set<String> = ["127.0.0.1", "localhost", "::1"]
            guard allowedLocalHosts.contains(host) else {
                throw ValidationError.insecureNonLocalhostHost(host)
            }
            return url
        }

        throw ValidationError.httpsRequired
    }

    /// Ensures subscriber Bearer tokens are NEVER attached to third-party image hosts (same scheme + host + port only).
    public static func shouldAttachBearerToken(imageURL: URL, streamBaseURL: URL) -> Bool {
        guard imageURL.scheme?.lowercased() == "https" || imageURL.scheme?.lowercased() == streamBaseURL.scheme?.lowercased() else {
            return false
        }
        return imageURL.scheme?.lowercased() == streamBaseURL.scheme?.lowercased()
            && imageURL.host?.lowercased() == streamBaseURL.host?.lowercased()
            && imageURL.port == streamBaseURL.port
    }
}

// MARK: - Stream Token Store

public protocol TickerTokenStoring: Sendable {
    func token(forStreamID id: UUID) -> String?
    func setToken(_ token: String, forStreamID id: UUID)
    func removeToken(forStreamID id: UUID)
}

public final class TickerKeychainTokenStore: TickerTokenStoring {
    public static let shared = TickerKeychainTokenStore()
    private let storage = TickerSecretStorage(service: "com.tiago.minibox.ticker.streams")

    public init() {}

    public func token(forStreamID id: UUID) -> String? {
        storage.read(id.uuidString)
    }

    public func setToken(_ token: String, forStreamID id: UUID) {
        storage.set(token, account: id.uuidString)
    }

    public func removeToken(forStreamID id: UUID) {
        storage.remove(id.uuidString)
    }
}

// MARK: - Incremental Server-Sent Events (SSE) Parser

public struct TickerSSEFrame: Equatable, Sendable {
    public let event: String
    public let id: String?
    public let data: String

    public init(event: String = "message", id: String? = nil, data: String) {
        self.event = event
        self.id = id
        self.data = data
    }
}

public struct TickerSSEParser: Sendable {
    private var currentEvent: String = "message"
    private var currentID: String?
    private var dataLines: [String] = []

    public init() {}

    /// Feeds one line (without trailing `\n`/`\r`) and emits a complete `TickerSSEFrame` on blank-line boundary.
    public mutating func feedLine(_ rawLine: String) -> TickerSSEFrame? {
        let line = rawLine.hasSuffix("\r") ? String(rawLine.dropLast()) : rawLine

        if line.isEmpty {
            guard !dataLines.isEmpty else {
                currentEvent = "message"
                return nil
            }
            let frame = TickerSSEFrame(
                event: currentEvent,
                id: currentID,
                data: dataLines.joined(separator: "\n")
            )
            currentEvent = "message"
            dataLines.removeAll(keepingCapacity: true)
            return frame
        }

        // Comment / heartbeat line (`: ping`)
        if line.hasPrefix(":") {
            return nil
        }

        let field: String
        let value: String
        if let colon = line.firstIndex(of: ":") {
            field = String(line[..<colon])
            var rest = String(line[line.index(after: colon)...])
            if rest.hasPrefix(" ") { rest.removeFirst() }
            value = rest
        } else {
            field = line
            value = ""
        }

        switch field {
        case "event":
            currentEvent = value.isEmpty ? "message" : value
        case "data":
            dataLines.append(value)
        case "id":
            if !value.contains("\0") {
                currentID = value
            }
        default:
            break
        }
        return nil
    }
}

/// Byte-level UTF-8 SSE line splitter that preserves blank lines (`""`).
/// `URLSession.AsyncBytes.lines` drops empty lines, which breaks SSE frame termination.
public struct TickerSSEByteLineReader: Sendable {
    private var buffer: [UInt8] = []
    private var sawCR: Bool = false
    private let maxLineBytes: Int

    public init(maxLineBytes: Int = 512 * 1024) {
        self.maxLineBytes = maxLineBytes
    }

    /// Feeds one byte and returns a completed line (without CR/LF), including `""` for blank lines.
    public mutating func feed(_ byte: UInt8) -> String? {
        if sawCR {
            sawCR = false
            if byte == 0x0A {
                return nil
            }
        }
        if byte == 0x0A {
            let line = String(decoding: buffer, as: UTF8.self)
            buffer.removeAll(keepingCapacity: true)
            return line
        }
        if byte == 0x0D {
            sawCR = true
            let line = String(decoding: buffer, as: UTF8.self)
            buffer.removeAll(keepingCapacity: true)
            return line
        }
        if buffer.count < maxLineBytes {
            buffer.append(byte)
        }
        return nil
    }
}

// MARK: - Wire Event Payloads (Safe Strict JSON Decoding)

/// Optional 2-way interactive decision payload from a trusted same-origin remote stream.
/// Security invariant: NEVER accepts or decodes `callback_url` or arbitrary outbound hosts;
/// responses are sent strictly to `<stream.baseURL>/interactions/<id>/respond` with Keychain Bearer + no redirects.
public struct TickerRemoteInteractionPayload: Decodable, Equatable, Sendable {
    public let interactionID: String
    public let status: TickerInteractionStatus
    public let provenance: String?
    public let expiresAt: Date?
    public let actions: [TickerCardAction]
    public let input: TickerCardInputSpec?
    public let blocks: [TickerWidgetBlock]

    private enum CodingKeys: String, CodingKey {
        case interactionID, interaction_id, id
        case status
        case provenance
        case expiresAt, expires_at
        case actions
        case input
        case blocks
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let rawID = (try c.decodeIfPresent(String.self, forKey: .interaction_id)
            ?? c.decodeIfPresent(String.self, forKey: .interactionID)
            ?? c.decodeIfPresent(String.self, forKey: .id)
            ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        self.interactionID = rawID
        let rawStatus = (try c.decodeIfPresent(String.self, forKey: .status) ?? "pending")
            .trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        self.status = TickerInteractionStatus(rawValue: rawStatus) ?? .pending
        self.provenance = try c.decodeIfPresent(String.self, forKey: .provenance)
        let rawExpires = try c.decodeIfPresent(String.self, forKey: .expires_at)
            ?? c.decodeIfPresent(String.self, forKey: .expiresAt)
        self.expiresAt = rawExpires.flatMap(Self.parseISO8601)
        self.actions = (try? c.decodeIfPresent([TickerCardAction].self, forKey: .actions)) ?? []
        self.input = try? c.decodeIfPresent(TickerCardInputSpec.self, forKey: .input)
        let decodedBlocks = (try? c.decodeIfPresent([TickerWidgetBlock].self, forKey: .blocks)) ?? []
        self.blocks = decodedBlocks.filter { block in
            switch block {
            case .callout, .keyValue, .codeDiff, .progress:
                return true
            case .checklist, .choiceGroup, .textInput:
                return false
            }
        }
    }

    private static func parseISO8601(_ raw: String) -> Date? {
        let frac = ISO8601DateFormatter()
        frac.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let d = frac.date(from: raw) { return d }
        let plain = ISO8601DateFormatter()
        plain.formatOptions = [.withInternetDateTime]
        return plain.date(from: raw)
    }
}

public struct TickerRemoteStreamResponseReceipt: Equatable, Sendable {
    public let interactionID: String
    public let responseID: String
    public let actionID: String
    public let status: String
    public let detail: String?

    public init(interactionID: String, responseID: String, actionID: String, status: String, detail: String?) {
        self.interactionID = interactionID
        self.responseID = responseID
        self.actionID = actionID
        self.status = status
        self.detail = detail
    }
}

public enum TickerRemoteStreamRespondError: Error, LocalizedError, Equatable, Sendable {
    case missingStream
    case missingInteraction
    case invalidAction
    case missingToken
    case unsafeOrigin
    case serverRejected(statusCode: Int, message: String)
    case networkFailed(String)

    public var errorDescription: String? {
        switch self {
        case .missingStream:
            return "Stream remoto não encontrado."
        case .missingInteraction:
            return "Esta decisão não está mais aberta."
        case .invalidAction:
            return "Ação inválida para esta decisão."
        case .missingToken:
            return "Token do stream ausente no Keychain. Reconecte em Ajustes → Radar."
        case .unsafeOrigin:
            return "Destino bloqueado: resposta só pode ir para a mesma origem HTTPS do stream."
        case .serverRejected(let code, let message):
            return message.isEmpty ? "Servidor recusou a resposta (HTTP \(code))." : "\(message) (HTTP \(code))"
        case .networkFailed(let reason):
            return "Falha de rede ao enviar resposta: \(reason)"
        }
    }
}

/// Blocks HTTP redirects on remote 2-way respond calls so Bearer tokens and decisions can never leak cross-origin.
private final class TickerRemoteNoRedirectDelegate: NSObject, URLSessionTaskDelegate, Sendable {
    static let shared = TickerRemoteNoRedirectDelegate()

    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest,
        completionHandler: @escaping (URLRequest?) -> Void
    ) {
        completionHandler(nil)
    }
}

public struct TickerRemoteEventPayload: Decodable, Equatable, Sendable {
    public let text: String
    public let details: String?
    public let source: String?
    public let channel: String?
    public let category: String?
    public let priority: TickerPriority
    public let status: TickerIncidentStatus?
    public let dedupeKey: String?
    public let urlString: String?
    public let symbolName: String?
    public let ttlMinutes: Int?
    public let pinned: Bool
    public let visual: TickerVisualPayload?
    public let fullContent: String?
    /// Read-only informational blocks only (`callout`, `key_value`, `code_diff`, `progress`).
    /// Security: remote streams are never permitted to inject outbound webhooks or interactive exfiltration forms.
    public let blocks: [TickerWidgetBlock]
    /// Optional same-origin 2-way approval interaction (strictly no `callback_url`).
    public let interaction: TickerRemoteInteractionPayload?
    /// Optional upstream event timestamp for deterministic newest-revision resolution across oldest-first or newest-first snapshots.
    public let eventDate: Date?
    /// Optional upstream event id/sequence string.
    public let eventSequenceID: String?

    private enum CodingKeys: String, CodingKey {
        case text, title, headline
        case details, summary, body
        case fullContent, full_content, raw_dump, markdown
        case source, channel, category
        case priority, severity
        case status
        case dedupeKey, dedupe_key
        case url, urlString
        case symbol, symbolName
        case ttlMinutes, ttl_minutes
        case pinned
        case visual
        case blocks
        case interaction
        case timestamp, updatedAt, updated_at, createdAt, created_at, ts
        case eventID, event_id, id
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let rawText = try c.decodeIfPresent(String.self, forKey: .text)
            ?? c.decodeIfPresent(String.self, forKey: .title)
            ?? c.decodeIfPresent(String.self, forKey: .headline)
            ?? ""
        self.text = rawText.trimmingCharacters(in: .whitespacesAndNewlines)
        self.details = try c.decodeIfPresent(String.self, forKey: .details)
            ?? c.decodeIfPresent(String.self, forKey: .summary)
            ?? c.decodeIfPresent(String.self, forKey: .body)
        let rawFull = try c.decodeIfPresent(String.self, forKey: .fullContent)
            ?? c.decodeIfPresent(String.self, forKey: .full_content)
            ?? c.decodeIfPresent(String.self, forKey: .raw_dump)
            ?? c.decodeIfPresent(String.self, forKey: .markdown)
        self.fullContent = TickerItem.sanitizeFullContent(rawFull)
        self.source = try c.decodeIfPresent(String.self, forKey: .source)
        self.channel = try c.decodeIfPresent(String.self, forKey: .channel)
        self.category = try c.decodeIfPresent(String.self, forKey: .category)

        let rawPriority = try c.decodeIfPresent(String.self, forKey: .priority)
            ?? c.decodeIfPresent(String.self, forKey: .severity)
        self.priority = Self.mapPriority(rawPriority)

        let rawStatus = try c.decodeIfPresent(String.self, forKey: .status)
        self.status = TickerIncidentStatus.normalized(from: rawStatus)

        self.dedupeKey = try c.decodeIfPresent(String.self, forKey: .dedupeKey)
            ?? c.decodeIfPresent(String.self, forKey: .dedupe_key)
        self.urlString = try c.decodeIfPresent(String.self, forKey: .url)
            ?? c.decodeIfPresent(String.self, forKey: .urlString)
        self.symbolName = try c.decodeIfPresent(String.self, forKey: .symbol)
            ?? c.decodeIfPresent(String.self, forKey: .symbolName)
        self.ttlMinutes = try c.decodeIfPresent(Int.self, forKey: .ttlMinutes)
            ?? c.decodeIfPresent(Int.self, forKey: .ttl_minutes)
        self.pinned = try c.decodeIfPresent(Bool.self, forKey: .pinned) ?? false
        self.visual = try c.decodeIfPresent(TickerVisualPayload.self, forKey: .visual)
        let decodedBlocks = (try? c.decodeIfPresent([TickerWidgetBlock].self, forKey: .blocks)) ?? []
        self.blocks = decodedBlocks.filter { block in
            switch block {
            case .callout, .keyValue, .codeDiff, .progress:
                return true
            case .checklist, .choiceGroup, .textInput:
                return false
            }
        }
        self.interaction = try? c.decodeIfPresent(TickerRemoteInteractionPayload.self, forKey: .interaction)
        let dateKeys: [CodingKeys] = [.updated_at, .updatedAt, .timestamp, .created_at, .createdAt, .ts]
        var parsedDate: Date?
        for key in dateKeys {
            if let str = try? c.decodeIfPresent(String.self, forKey: key), let date = Self.parseEventDate(str) {
                parsedDate = date
                break
            }
            if let epoch = try? c.decodeIfPresent(Double.self, forKey: key) {
                parsedDate = Date(timeIntervalSince1970: epoch > 10_000_000_000 ? epoch / 1000.0 : epoch)
                break
            }
        }
        self.eventDate = parsedDate
        var parsedSeq: String?
        for key in [CodingKeys.event_id, .eventID, .id] {
            if let seq = try? c.decodeIfPresent(String.self, forKey: key), !seq.isEmpty {
                parsedSeq = seq
                break
            }
        }
        self.eventSequenceID = parsedSeq
    }

    private static func parseEventDate(_ raw: String) -> Date? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let frac = ISO8601DateFormatter()
        frac.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let d = frac.date(from: trimmed) { return d }
        let plain = ISO8601DateFormatter()
        plain.formatOptions = [.withInternetDateTime]
        return plain.date(from: trimmed)
    }

    private static func mapPriority(_ raw: String?) -> TickerPriority {
        guard let raw else { return .normal }
        switch raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
        case "breaking", "critical", "sev0", "sev1", "p0", "p1":
            return .breaking
        case "urgent", "high", "warning", "warn", "alert", "sev2", "p2":
            return .urgent
        default:
            return .normal
        }
    }
}

public struct TickerRemoteDismissPayload: Decodable, Sendable {
    public let dedupeKey: String?
    public let id: String?

    private enum CodingKeys: String, CodingKey {
        case dedupeKey, dedupe_key, id
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.dedupeKey = try c.decodeIfPresent(String.self, forKey: .dedupeKey)
            ?? c.decodeIfPresent(String.self, forKey: .dedupe_key)
        self.id = try c.decodeIfPresent(String.self, forKey: .id)
    }
}

// MARK: - 1-Click Team Stream Invite & Optional AWS Secrets Manager Helper

public struct TickerRemoteStreamInvite: Equatable, Sendable {
    public var name: String?
    public var baseURL: String?
    public var token: String?
    public var channels: [String]?
    public var minPriority: TickerPriority?
    public var awsSecretID: String?
    public var awsRegion: String?
    public var subscriberName: String?
    public var allowInsecureLocalhost: Bool

    public init(
        name: String? = nil,
        baseURL: String? = nil,
        token: String? = nil,
        channels: [String]? = nil,
        minPriority: TickerPriority? = nil,
        awsSecretID: String? = nil,
        awsRegion: String? = nil,
        subscriberName: String? = nil,
        allowInsecureLocalhost: Bool = false
    ) {
        self.name = name
        self.baseURL = baseURL
        self.token = token
        self.channels = channels
        self.minPriority = minPriority
        self.awsSecretID = awsSecretID
        self.awsRegion = awsRegion
        self.subscriberName = subscriberName
        self.allowInsecureLocalhost = allowInsecureLocalhost
    }

    /// Builds a token-free `minibox://stream/add?...` link safe to share with teammates in Slack/chat.
    public static func shareSetupURI(
        for stream: TickerRemoteStream,
        awsSecretID: String? = nil,
        awsRegion: String? = nil
    ) -> String {
        var comps = URLComponents()
        comps.scheme = "minibox"
        comps.host = "stream"
        comps.path = "/add"
        var items: [URLQueryItem] = [
            URLQueryItem(name: "name", value: stream.name),
            URLQueryItem(name: "url", value: stream.baseURL),
            URLQueryItem(name: "min_priority", value: stream.minPriority.rawValue)
        ]
        if !stream.subscribeAllChannels, !stream.subscribedChannels.isEmpty {
            items.append(URLQueryItem(name: "channels", value: stream.subscribedChannels.sorted().joined(separator: ",")))
        }
        if let secret = awsSecretID?.trimmingCharacters(in: .whitespacesAndNewlines), !secret.isEmpty {
            items.append(URLQueryItem(name: "aws_secret", value: secret))
        }
        if let region = awsRegion?.trimmingCharacters(in: .whitespacesAndNewlines), !region.isEmpty {
            items.append(URLQueryItem(name: "aws_region", value: region))
        }
        if stream.allowInsecureLocalhost {
            items.append(URLQueryItem(name: "localhost", value: "1"))
        }
        comps.queryItems = items
        return comps.string ?? "minibox://stream/add"
    }

    /// Parses a `minibox://stream/add?...` URI, a JSON invite object, a bare stream URL, or a bare token.
    public static func parse(_ rawInput: String) -> TickerRemoteStreamInvite? {
        let trimmed = rawInput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        // 1. Deep link: minibox://stream/add?name=...&url=...&token=...&aws_secret=...
        if trimmed.lowercased().hasPrefix("minibox://"),
           let comps = URLComponents(string: trimmed),
           comps.host?.lowercased() == "stream" {
            let queryMap = Dictionary(
                (comps.queryItems ?? []).compactMap { item -> (String, String)? in
                    guard let val = item.value?.trimmingCharacters(in: .whitespacesAndNewlines), !val.isEmpty else {
                        return nil
                    }
                    return (item.name.lowercased(), val)
                },
                uniquingKeysWith: { _, latest in latest }
            )
            let urlVal = queryMap["url"] ?? queryMap["base_url"] ?? queryMap["endpoint"]
            let tokenVal = queryMap["token"] ?? queryMap["bearer"]
            let secretVal = queryMap["aws_secret"] ?? queryMap["secret_id"]
            guard urlVal != nil || tokenVal != nil || secretVal != nil else { return nil }
            let channels = queryMap["channels"]?
                .split(separator: ",")
                .map { TickerItem.normalizeChannel(String($0)) }
                .filter { !$0.isEmpty }
            let priority = queryMap["min_priority"].flatMap { TickerPriority(rawValue: $0.lowercased()) }
            let allowLocal = ["1", "true", "yes"].contains((queryMap["localhost"] ?? "").lowercased())
            return TickerRemoteStreamInvite(
                name: queryMap["name"],
                baseURL: urlVal,
                token: tokenVal,
                channels: channels,
                minPriority: priority,
                awsSecretID: secretVal,
                awsRegion: queryMap["aws_region"] ?? queryMap["region"],
                subscriberName: queryMap["subscriber"] ?? queryMap["user"],
                allowInsecureLocalhost: allowLocal
            )
        }

        // 2. JSON invite payload
        if trimmed.hasPrefix("{"), let data = trimmed.data(using: .utf8) {
            struct JSONInvite: Decodable {
                let name: String?
                let url: String?
                let base_url: String?
                let token: String?
                let channels: [String]?
                let min_priority: String?
                let aws_secret: String?
                let aws_region: String?
                let subscriber: String?
                let localhost: Bool?
            }
            if let decoded = try? JSONDecoder().decode(JSONInvite.self, from: data) {
                let urlVal = decoded.url ?? decoded.base_url
                if urlVal != nil || decoded.token != nil || decoded.aws_secret != nil {
                    return TickerRemoteStreamInvite(
                        name: decoded.name,
                        baseURL: urlVal,
                        token: decoded.token,
                        channels: decoded.channels?.map { TickerItem.normalizeChannel($0) },
                        minPriority: decoded.min_priority.flatMap { TickerPriority(rawValue: $0.lowercased()) },
                        awsSecretID: decoded.aws_secret,
                        awsRegion: decoded.aws_region,
                        subscriberName: decoded.subscriber,
                        allowInsecureLocalhost: decoded.localhost ?? false
                    )
                }
            }
        }

        // 3. Bare stream URL (https://... or http://127.0.0.1...)
        if trimmed.lowercased().hasPrefix("https://") || trimmed.lowercased().hasPrefix("http://") {
            let isLocal = trimmed.lowercased().hasPrefix("http://127.0.0.1")
                || trimmed.lowercased().hasPrefix("http://localhost")
            return TickerRemoteStreamInvite(baseURL: trimmed, allowInsecureLocalhost: isLocal)
        }

        // 4. Bare Bearer token or single `name:token` entry pasted from clipboard
        let stripped = trimmed.hasPrefix("Bearer ") ? String(trimmed.dropFirst(7)).trimmingCharacters(in: .whitespacesAndNewlines) : trimmed
        if !stripped.contains(where: { $0.isWhitespace }) && stripped.count >= 16 {
            if let colon = stripped.firstIndex(of: ":") {
                let sub = String(stripped[..<colon]).trimmingCharacters(in: .whitespacesAndNewlines)
                let tok = String(stripped[stripped.index(after: colon)...]).trimmingCharacters(in: .whitespacesAndNewlines)
                if !tok.isEmpty && !tok.contains(",") {
                    return TickerRemoteStreamInvite(token: tok, subscriberName: sub.isEmpty ? nil : sub)
                }
            }
            if !stripped.contains(",") {
                return TickerRemoteStreamInvite(token: stripped)
            }
        }

        return nil
    }

    public enum AWSSecretError: LocalizedError {
        case invalidInput(String)
        case cliNotFound
        case cliFailed(String)
        case subscriberNotFound(available: [String])

        public var errorDescription: String? {
            switch self {
            case .invalidInput(let msg): return msg
            case .cliNotFound: return "AWS CLI (`aws`) not found in PATH (/opt/homebrew/bin or /usr/local/bin)."
            case .cliFailed(let msg): return "AWS Secrets Manager error: \(msg)"
            case .subscriberNotFound(let names):
                if names.isEmpty { return "Secret is empty or did not contain a valid token." }
                return "Specify your subscriber name (available: \(names.joined(separator: ", ")))."
            }
        }
    }

    /// Parses a raw Secrets Manager string (`tiago:<tok>,gabriel:<tok>` or single raw token).
    public static func extractSubscriberToken(from rawSecret: String, subscriberName: String?) throws -> String {
        let trimmed = rawSecret.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            throw AWSSecretError.subscriberNotFound(available: [])
        }
        let entries = trimmed
            .split(separator: ",")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }

        if entries.count == 1, !entries[0].contains(":") {
            return entries[0]
        }

        var byName: [(name: String, token: String)] = []
        for entry in entries {
            if let colon = entry.firstIndex(of: ":") {
                let name = String(entry[..<colon]).trimmingCharacters(in: .whitespacesAndNewlines)
                let tok = String(entry[entry.index(after: colon)...]).trimmingCharacters(in: .whitespacesAndNewlines)
                if !name.isEmpty, !tok.isEmpty {
                    byName.append((name, tok))
                }
            }
        }

        if let wanted = subscriberName?.trimmingCharacters(in: .whitespacesAndNewlines), !wanted.isEmpty {
            if let match = byName.first(where: { $0.name.caseInsensitiveCompare(wanted) == .orderedSame }) {
                return match.token
            }
            throw AWSSecretError.subscriberNotFound(available: byName.map(\.name))
        }

        if byName.count == 1 {
            return byName[0].token
        }
        throw AWSSecretError.subscriberNotFound(available: byName.map(\.name))
    }

    /// Runs the user's local `aws` CLI (no shell interpolation) to fetch their read-only token.
    public static func fetchTokenFromAWSSecretsManager(
        secretID: String,
        region: String,
        subscriberName: String?
    ) async throws -> String {
        let cleanSecret = secretID.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanRegion = region.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanSecret.isEmpty else {
            throw AWSSecretError.invalidInput("Secret ID is required.")
        }
        guard !cleanRegion.isEmpty else {
            throw AWSSecretError.invalidInput("AWS region is required (e.g. us-east-1).")
        }

        return try await Task.detached(priority: .userInitiated) {
            let candidates = [
                "/opt/homebrew/bin/aws",
                "/usr/local/bin/aws",
                "\(NSHomeDirectory())/.local/bin/aws",
                "/usr/bin/aws"
            ]
            guard let awsPath = candidates.first(where: { FileManager.default.isExecutableFile(atPath: $0) }) else {
                throw AWSSecretError.cliNotFound
            }

            let proc = Process()
            proc.executableURL = URL(fileURLWithPath: awsPath)
            proc.arguments = [
                "secretsmanager", "get-secret-value",
                "--secret-id", cleanSecret,
                "--region", cleanRegion,
                "--query", "SecretString",
                "--output", "text"
            ]
            let outPipe = Pipe()
            let errPipe = Pipe()
            proc.standardOutput = outPipe
            proc.standardError = errPipe

            try proc.run()
            proc.waitUntilExit()

            let outData = outPipe.fileHandleForReading.readDataToEndOfFile()
            let errData = errPipe.fileHandleForReading.readDataToEndOfFile()
            guard proc.terminationStatus == 0 else {
                let errText = String(decoding: errData, as: UTF8.self)
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                throw AWSSecretError.cliFailed(errText.isEmpty ? "exit \(proc.terminationStatus)" : String(errText.prefix(200)))
            }

            let secretString = String(decoding: outData, as: UTF8.self)
            return try Self.extractSubscriberToken(from: secretString, subscriberName: subscriberName)
        }.value
    }
}

// MARK: - Remote Stream Manager (SSE + Snapshot + Opt-In Channels)

@MainActor
@Observable
public final class TickerRemoteStreamManager {
    public static let shared = TickerRemoteStreamManager()

    public private(set) var streams: [TickerRemoteStream] = []
    public private(set) var connectionStates: [UUID: TickerStreamConnectionState] = [:]
    public private(set) var lastHeartbeatByStream: [UUID: Date] = [:]
    public private(set) var receivedCountByStream: [UUID: Int] = [:]
    public var pendingInvite: TickerRemoteStreamInvite?

    private let store: TickerStore
    private let tokenStore: any TickerTokenStoring
    private let storageURL: URL
    private var activeTasks: [UUID: Task<Void, Never>] = [:]

    public init(
        store: TickerStore = .shared,
        tokenStore: any TickerTokenStoring = TickerKeychainTokenStore.shared,
        storageURL: URL = TickerRemoteStreamManager.defaultStorageURL
    ) {
        self.store = store
        self.tokenStore = tokenStore
        self.storageURL = storageURL
        load()
    }

    public static var defaultStorageURL: URL {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support")
        return appSupport
            .appendingPathComponent("MiniBox", isDirectory: true)
            .appendingPathComponent("ticker-remote-streams.json")
    }

    public func connectionState(for streamID: UUID) -> TickerStreamConnectionState {
        connectionStates[streamID] ?? .disconnected
    }

    public func hasToken(for streamID: UUID) -> Bool {
        !(tokenStore.token(forStreamID: streamID)?.isEmpty ?? true)
    }

    // MARK: - CRUD & Lifecycle

    public func startAllEnabled() {
        for stream in streams where stream.isEnabled {
            connect(streamID: stream.id)
        }
    }

    public func stopAll() {
        for (_, task) in activeTasks {
            task.cancel()
        }
        activeTasks.removeAll()
        for stream in streams {
            connectionStates[stream.id] = .disconnected
        }
    }

    @discardableResult
    public func addStream(
        name: String,
        baseURL: String,
        subscriberToken: String,
        subscribeAllChannels: Bool = true,
        subscribedChannels: [String] = [],
        minPriority: TickerPriority = .normal,
        allowInsecureLocalhost: Bool = false
    ) throws -> TickerRemoteStream {
        let validatedURL = try TickerRemoteStreamSecurity.validateBaseURL(
            baseURL,
            allowInsecureLocalhost: allowInsecureLocalhost
        )
        let stream = TickerRemoteStream(
            name: name.isEmpty ? (validatedURL.host ?? "Defense Stream") : name,
            baseURL: validatedURL.absoluteString,
            subscribeAllChannels: subscribeAllChannels,
            subscribedChannels: subscribedChannels,
            minPriority: minPriority,
            allowInsecureLocalhost: allowInsecureLocalhost,
            isEnabled: true
        )
        streams.append(stream)
        tokenStore.setToken(subscriberToken, forStreamID: stream.id)
        save()
        connect(streamID: stream.id)
        return stream
    }

    public func updateStream(_ updated: TickerRemoteStream, newToken: String? = nil) throws {
        _ = try TickerRemoteStreamSecurity.validateBaseURL(
            updated.baseURL,
            allowInsecureLocalhost: updated.allowInsecureLocalhost
        )
        guard let idx = streams.firstIndex(where: { $0.id == updated.id }) else { return }
        streams[idx] = updated
        if let newToken {
            tokenStore.setToken(newToken, forStreamID: updated.id)
        }
        save()
        if updated.isEnabled {
            connect(streamID: updated.id)
        } else {
            disconnect(streamID: updated.id)
        }
    }

    public func setChannelOptIn(streamID: UUID, channel: String, optedIn: Bool) {
        guard let idx = streams.firstIndex(where: { $0.id == streamID }) else { return }
        let norm = TickerItem.normalizeChannel(channel)
        var stream = streams[idx]

        // Transition from "all channels" to explicit opt-in set cleanly when user unchecks a single channel
        if stream.subscribeAllChannels && !optedIn {
            stream.subscribeAllChannels = false
            let allIDs = Set(stream.availableChannels.map(\.id)).union(stream.subscribedChannels)
            stream.subscribedChannels = allIDs.subtracting([norm]).sorted()
        } else {
            var set = Set(stream.subscribedChannels)
            if optedIn {
                set.insert(norm)
            } else {
                set.remove(norm)
            }
            stream.subscribedChannels = set.sorted()
        }

        streams[idx] = stream
        save()
        if stream.isEnabled {
            connect(streamID: stream.id)
        }
    }

    public func removeStream(id: UUID) {
        disconnect(streamID: id)
        streams.removeAll { $0.id == id }
        tokenStore.removeToken(forStreamID: id)
        connectionStates.removeValue(forKey: id)
        lastHeartbeatByStream.removeValue(forKey: id)
        receivedCountByStream.removeValue(forKey: id)
        save()
    }

    public func disconnect(streamID: UUID) {
        activeTasks[streamID]?.cancel()
        activeTasks.removeValue(forKey: streamID)
        connectionStates[streamID] = .disconnected
    }

    public func connect(streamID: UUID) {
        activeTasks[streamID]?.cancel()
        guard let stream = streams.first(where: { $0.id == streamID }), stream.isEnabled else {
            connectionStates[streamID] = .disconnected
            return
        }

        do {
            _ = try TickerRemoteStreamSecurity.validateBaseURL(
                stream.baseURL,
                allowInsecureLocalhost: stream.allowInsecureLocalhost
            )
        } catch {
            connectionStates[streamID] = .configError(error.localizedDescription)
            return
        }

        connectionStates[streamID] = .connecting
        activeTasks[streamID] = Task { [weak self] in
            await self?.runStreamLoop(streamID: streamID)
        }
    }

    /// Probes `/channels` on a candidate or existing server to test auth & discover available opt-in categories.
    public func discoverChannels(
        baseURL: String,
        token: String,
        allowInsecureLocalhost: Bool
    ) async throws -> [TickerRemoteChannelInfo] {
        let validBase = try TickerRemoteStreamSecurity.validateBaseURL(
            baseURL,
            allowInsecureLocalhost: allowInsecureLocalhost
        )
        guard let url = URL(string: "\(validBase.absoluteString)/channels") else {
            throw TickerRemoteStreamSecurity.ValidationError.malformedURL
        }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalAndRemoteCacheData, timeoutInterval: 10)
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        let trimmedToken = token.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedToken.isEmpty {
            request.setValue("Bearer \(trimmedToken)", forHTTPHeaderField: "Authorization")
        }

        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw TickerRemoteStreamSecurity.ValidationError.malformedURL
        }
        if http.statusCode == 401 || http.statusCode == 403 {
            throw NSError(domain: "TickerRemoteStream", code: http.statusCode, userInfo: [NSLocalizedDescriptionKey: "Unauthorized (HTTP \(http.statusCode)) — check your read-only subscriber token."])
        }
        guard (200..<300).contains(http.statusCode) else {
            throw NSError(domain: "TickerRemoteStream", code: http.statusCode, userInfo: [NSLocalizedDescriptionKey: "Server returned HTTP \(http.statusCode) on /channels"])
        }
        return Self.decodeChannelList(from: data)
    }

    // MARK: - SSE Connection Loop with Exponential Backoff

    private func runStreamLoop(streamID: UUID) async {
        var attempt = 0

        while !Task.isCancelled {
            guard let stream = streams.first(where: { $0.id == streamID }), stream.isEnabled else {
                connectionStates[streamID] = .disconnected
                return
            }
            let store = tokenStore
            let token = await Task.detached(priority: .utility) {
                store.token(forStreamID: streamID)
            }.value ?? ""

            do {
                let validBase = try TickerRemoteStreamSecurity.validateBaseURL(
                    stream.baseURL,
                    allowInsecureLocalhost: stream.allowInsecureLocalhost
                )

                // 1. Discover channels (non-fatal if backend only implements /stream)
                if let channels = try? await discoverChannels(
                    baseURL: validBase.absoluteString,
                    token: token,
                    allowInsecureLocalhost: stream.allowInsecureLocalhost
                ), !channels.isEmpty {
                    if let idx = streams.firstIndex(where: { $0.id == streamID }) {
                        streams[idx].availableChannels = channels
                        save()
                    }
                }

                // 2. Fetch initial snapshot (/events) before opening live SSE
                try await fetchInitialSnapshot(stream: stream, baseURL: validBase, token: token)

                // 3. Open live SSE connection (/stream)
                var components = URLComponents(string: "\(validBase.absoluteString)/stream")
                if let channelsParam = stream.channelQueryValue {
                    components?.queryItems = [URLQueryItem(name: "channels", value: channelsParam)]
                }
                guard let streamURL = components?.url else {
                    throw TickerRemoteStreamSecurity.ValidationError.malformedURL
                }

                var req = URLRequest(url: streamURL, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 3600)
                req.setValue("text/event-stream", forHTTPHeaderField: "Accept")
                req.setValue("no-cache", forHTTPHeaderField: "Cache-Control")
                if !token.isEmpty {
                    req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
                }
                let effectiveLastID = streams.first(where: { $0.id == streamID })?.lastEventID ?? stream.lastEventID
                if let lastID = effectiveLastID, !lastID.isEmpty {
                    req.setValue(lastID, forHTTPHeaderField: "Last-Event-ID")
                }

                let (bytes, response) = try await URLSession.shared.bytes(for: req)
                guard let http = response as? HTTPURLResponse else {
                    throw TickerRemoteStreamSecurity.ValidationError.malformedURL
                }

                if http.statusCode == 401 || http.statusCode == 403 {
                    connectionStates[streamID] = .authError("HTTP \(http.statusCode) — Subscriber token rejected or revoked.")
                    return
                }
                guard (200..<300).contains(http.statusCode) else {
                    throw NSError(domain: "TickerRemoteStream", code: http.statusCode, userInfo: [NSLocalizedDescriptionKey: "Stream HTTP \(http.statusCode)"])
                }

                attempt = 0
                let connectedAt = Date()
                connectionStates[streamID] = .connected(since: connectedAt)
                if let idx = streams.firstIndex(where: { $0.id == streamID }) {
                    streams[idx].lastConnectedAt = connectedAt
                    save()
                }

                var parser = TickerSSEParser()
                var lineReader = TickerSSEByteLineReader()
                for try await byte in bytes {
                    try Task.checkCancellation()
                    guard let line = lineReader.feed(byte) else { continue }
                    if line.hasPrefix(":") {
                        lastHeartbeatByStream[streamID] = Date()
                        continue
                    }
                    if let frame = parser.feedLine(line) {
                        await handleSSEFrame(frame, streamID: streamID)
                    }
                }

                // Clean EOF from server — reconnect with backoff
                attempt += 1
                connectionStates[streamID] = .reconnecting(attempt: attempt, lastError: "Stream closed by server")
            } catch is CancellationError {
                connectionStates[streamID] = .disconnected
                return
            } catch {
                attempt += 1
                connectionStates[streamID] = .reconnecting(attempt: attempt, lastError: error.localizedDescription)
            }

            let delaySeconds = min(30, Int(pow(2.0, Double(min(attempt, 5)))))
            try? await Task.sleep(nanoseconds: UInt64(delaySeconds) * 1_000_000_000)
        }
    }

    private func fetchInitialSnapshot(stream: TickerRemoteStream, baseURL: URL, token: String) async throws {
        var components = URLComponents(string: "\(baseURL.absoluteString)/events")
        var items = [URLQueryItem(name: "limit", value: "30")]
        if let channelsParam = stream.channelQueryValue {
            items.append(URLQueryItem(name: "channels", value: channelsParam))
        }
        components?.queryItems = items
        guard let url = components?.url else { return }

        var req = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalAndRemoteCacheData, timeoutInterval: 10)
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        if !token.isEmpty {
            req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }

        let (data, response) = try await URLSession.shared.data(for: req)
        guard let http = response as? HTTPURLResponse else { return }
        if http.statusCode == 401 || http.statusCode == 403 {
            throw NSError(domain: "TickerRemoteStream", code: http.statusCode, userInfo: [NSLocalizedDescriptionKey: "HTTP \(http.statusCode) Unauthorized"])
        }
        guard (200..<300).contains(http.statusCode) else { return }

        let snapshot = await Task.detached(priority: .utility) { Self.decodeSnapshotPayload(from: data) }.value
        try Task.checkCancellation()
        ingestSnapshot(events: snapshot.events, streamID: stream.id)
        if let cursor = snapshot.cursor, !cursor.isEmpty,
           let idx = streams.firstIndex(where: { $0.id == stream.id }),
           streams[idx].lastEventID != cursor {
            streams[idx].lastEventID = cursor
            save()
        }
    }

    /// Collapses a snapshot batch by dedupe key keeping only the latest revision per key,
    /// handling both oldest-first and newest-first server orderings so stale revisions never resurrect an archived incident.
    public func ingestSnapshot(events: [TickerRemoteEventPayload], streamID: UUID) {
        guard !events.isEmpty else { return }
        let stream = streams.first(where: { $0.id == streamID })
        let datedIndices = events.enumerated().compactMap { idx, ev in ev.eventDate.map { (idx, $0) } }
        let isSnapshotNewestFirst: Bool
        if let first = datedIndices.first, let last = datedIndices.last, first.0 != last.0 {
            isSnapshotNewestFirst = first.1 > last.1
        } else {
            isSnapshotNewestFirst = false
        }

        var groupedIndicesByKey: [String: [Int]] = [:]
        for (idx, event) in events.enumerated() {
            if let key = event.dedupeKey?.trimmingCharacters(in: .whitespacesAndNewlines), !key.isEmpty {
                groupedIndicesByKey[key, default: []].append(idx)
            }
        }

        var winningIndexByKey: [String: Int] = [:]
        for (key, indices) in groupedIndicesByKey {
            if indices.count == 1 {
                winningIndexByKey[key] = indices[0]
                continue
            }
            let withDates = indices.compactMap { idx in events[idx].eventDate.map { (idx, $0) } }
            if let newest = withDates.max(by: { lhs, rhs in
                if lhs.1 != rhs.1 { return lhs.1 < rhs.1 }
                return isSnapshotNewestFirst ? lhs.0 > rhs.0 : lhs.0 < rhs.0
            }) {
                winningIndexByKey[key] = newest.0
                continue
            }
            // Untimestamped multi-revision group: if one revision already matches the persisted archive fingerprint,
            // do not let an untimestamped sibling revision resurrect the archived incident.
            if let stream, let archivedIdx = indices.first(where: { idx in
                let ev = events[idx]
                let scopedKey = "stream:\(streamID.uuidString):\(key)"
                let resolvedIx = resolveInteraction(for: ev, stream: stream, streamID: streamID)
                return store.matchesArchivedRemoteFingerprint(
                    streamID: streamID,
                    dedupeKey: scopedKey,
                    channel: TickerItem.normalizeChannel(ev.channel),
                    source: ev.source ?? stream.name,
                    text: ev.text,
                    details: ev.details,
                    fullContent: ev.fullContent,
                    priority: ev.priority,
                    incidentStatus: ev.status,
                    urlString: ev.urlString,
                    visual: ev.visual,
                    interaction: resolvedIx
                )
            }) {
                winningIndexByKey[key] = archivedIdx
            } else {
                winningIndexByKey[key] = isSnapshotNewestFirst ? indices.first! : indices.last!
            }
        }

        for (idx, event) in events.enumerated() {
            if let key = event.dedupeKey?.trimmingCharacters(in: .whitespacesAndNewlines), !key.isEmpty,
               winningIndexByKey[key] != idx {
                continue
            }
            ingest(event: event, streamID: streamID)
        }
    }

    private func resolveInteraction(
        for event: TickerRemoteEventPayload,
        stream: TickerRemoteStream,
        streamID: UUID
    ) -> TickerInteractionState? {
        let streamOwner = "stream:\(streamID.uuidString)"
        if let remoteIx = event.interaction, !remoteIx.interactionID.isEmpty, !remoteIx.actions.isEmpty {
            let mergedBlocks = remoteIx.blocks.isEmpty ? event.blocks : remoteIx.blocks
            return TickerInteractionState(
                interactionID: remoteIx.interactionID,
                status: remoteIx.status,
                provenance: remoteIx.provenance ?? stream.name,
                ownerPrincipalID: streamOwner,
                expiresAt: remoteIx.expiresAt,
                actions: remoteIx.actions,
                blocks: mergedBlocks,
                input: remoteIx.input,
                callbackURL: nil
            )
        } else if !event.blocks.isEmpty {
            return TickerInteractionState(
                status: .pending,
                provenance: stream.name,
                ownerPrincipalID: streamOwner,
                expiresAt: nil,
                actions: [],
                blocks: event.blocks,
                callbackURL: nil
            )
        }
        return nil
    }

    public func handleSSEFrame(_ frame: TickerSSEFrame, streamID: UUID) async {
        lastHeartbeatByStream[streamID] = Date()
        let data = Data(frame.data.utf8)
        let eventName = frame.event.lowercased()

        switch eventName {
        case "heartbeat", "ping":
            advanceCursorIfChanged(frame.id, for: streamID)
            return
        case "dismiss", "delete", "resolve":
            // Strict stream isolation: a remote stream may ONLY dismiss items belonging to its own streamID
            // (and never an agent-owned interaction).
            let streamOwner = "stream:\(streamID.uuidString)"
            if let payload = try? JSONDecoder().decode(TickerRemoteDismissPayload.self, from: data) {
                if let key = payload.dedupeKey, !key.isEmpty {
                    let scoped = "\(streamOwner):\(key)"
                    if let target = store.items.first(where: {
                        $0.streamID == streamID
                            && $0.dedupeKey == scoped
                            && ($0.interaction == nil || $0.interaction?.ownerPrincipalID == streamOwner)
                    }) {
                        _ = store.dismiss(id: target.id)
                    }
                } else if let idStr = payload.id, let uuid = UUID(uuidString: idStr),
                          store.items.contains(where: {
                              $0.id == uuid
                                  && $0.streamID == streamID
                                  && ($0.interaction == nil || $0.interaction?.ownerPrincipalID == streamOwner)
                          }) {
                    _ = store.dismiss(id: uuid)
                }
            }
        case "snapshot":
            let events = await Task.detached { Self.decodeEventArray(from: data) }.value
            guard !Task.isCancelled else { return }
            ingestSnapshot(events: events, streamID: streamID)
        default:
            let event = await Task.detached { try? JSONDecoder().decode(TickerRemoteEventPayload.self, from: data) }.value
            guard !Task.isCancelled else { return }
            if let event {
                ingest(event: event, streamID: streamID)
            }
        }
        if store.lastPersistenceError == nil {
            advanceCursorIfChanged(frame.id, for: streamID)
        }
    }

    private func advanceCursorIfChanged(_ eventID: String?, for streamID: UUID) {
        guard let eventID, !eventID.isEmpty,
              let idx = streams.firstIndex(where: { $0.id == streamID }),
              streams[idx].lastEventID != eventID else { return }
        streams[idx].lastEventID = eventID
        save()
    }

    @discardableResult
    public func ingest(event: TickerRemoteEventPayload, streamID: UUID) -> TickerItem? {
        guard !event.text.isEmpty else { return nil }
        guard let stream = streams.first(where: { $0.id == streamID }) else { return nil }
        let channel = TickerItem.normalizeChannel(event.channel)
        guard stream.accepts(channel: channel, priority: event.priority) else { return nil }

        let scopedDedupeKey = event.dedupeKey.map { "stream:\(streamID.uuidString):\($0)" }
        let resolvedInteraction = resolveInteraction(for: event, stream: stream, streamID: streamID)

        let item = store.post(
            text: event.text,
            details: event.details,
            fullContent: event.fullContent,
            source: event.source ?? stream.name,
            channel: channel,
            category: event.category,
            priority: event.priority,
            incidentStatus: event.status,
            visual: event.visual,
            streamID: streamID,
            urlString: event.urlString,
            dedupeKey: scopedDedupeKey,
            symbolName: event.symbolName ?? event.status?.symbolName ?? "shield.lefthalf.filled",
            ttlMinutes: event.ttlMinutes,
            pinned: event.pinned,
            interaction: resolvedInteraction
        )

        if item != nil {
            receivedCountByStream[streamID, default: 0] += 1
        }
        return item
    }

    // MARK: - Secure Same-Origin 2-Way Response Delivery

    /// Sends a user's explicit decision strictly to the stream's own validated origin
    /// (`POST <stream.baseURL>/interactions/<interactionID>/respond`) with Keychain Bearer auth and no redirects.
    /// Zero fake success: local store is updated ONLY when the origin returns HTTP 2xx with `ok != false`.
    public func respond(
        to item: TickerItem,
        actionID: String,
        actionLabel: String? = nil,
        inputText: String? = nil,
        selectedVariantID: String? = nil,
        visualPins: [TickerParsedVisualPin] = [],
        decisionAnswers: [String: TickerDecisionItemAnswer] = [:],
        responder: String = "Tiago",
        session customSession: URLSession? = nil
    ) async -> Result<TickerRemoteStreamResponseReceipt, TickerRemoteStreamRespondError> {
        guard let streamID = item.streamID,
              let stream = streams.first(where: { $0.id == streamID }) else {
            return .failure(.missingStream)
        }
        guard let interaction = item.interaction,
              interaction.ownerPrincipalID == "stream:\(streamID.uuidString)",
              interaction.effectiveStatus.isOpen,
              !interaction.actions.isEmpty else {
            return .failure(.missingInteraction)
        }
        guard let action = interaction.action(id: actionID) else {
            return .failure(.invalidAction)
        }
        guard let token = tokenStore.token(forStreamID: streamID),
              !token.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return .failure(.missingToken)
        }
        guard let baseURL = try? TickerRemoteStreamSecurity.validateBaseURL(
            stream.baseURL,
            allowInsecureLocalhost: stream.allowInsecureLocalhost
        ) else {
            return .failure(.unsafeOrigin)
        }
        let encodedID = interaction.interactionID.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? interaction.interactionID
        guard !encodedID.isEmpty,
              !interaction.interactionID.contains("/"),
              !interaction.interactionID.contains(".."),
              let url = URL(string: "\(baseURL.absoluteString)/interactions/\(encodedID)/respond"),
              TickerRemoteStreamSecurity.shouldAttachBearerToken(imageURL: url, streamBaseURL: baseURL) else {
            return .failure(.unsafeOrigin)
        }

        let responseUUID = UUID()
        let cleanedInput = inputText?.trimmingCharacters(in: .whitespacesAndNewlines)
        let resolvedLabel = (actionLabel?.isEmpty == false ? actionLabel! : action.label)
        let respondedAt = Date()
        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withInternetDateTime]

        var body: [String: Any] = [
            "interaction_id": interaction.interactionID,
            "response_id": responseUUID.uuidString,
            "action_id": action.id,
            "action_label": resolvedLabel,
            "responder": responder,
            "responded_at": iso.string(from: respondedAt)
        ]
        if let cleanedInput, !cleanedInput.isEmpty {
            body["input_text"] = String(cleanedInput.prefix(500))
        }
        if let selectedVariantID = selectedVariantID?.trimmingCharacters(in: .whitespacesAndNewlines),
           !selectedVariantID.isEmpty {
            body["selected_variant_id"] = selectedVariantID
        }
        if !visualPins.isEmpty {
            body["visual_pins"] = visualPins.map { $0.toDictionary() }
        }
        if !decisionAnswers.isEmpty {
            body["decision_answers"] = TickerDecisionSheetIngestion.serializeAnswers(decisionAnswers)
        }
        guard let payloadData = try? JSONSerialization.data(withJSONObject: body, options: [.sortedKeys]) else {
            return .failure(.networkFailed("Falha ao serializar resposta."))
        }

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = 15
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.httpBody = payloadData

        let session: URLSession
        if let customSession {
            session = customSession
        } else {
            let cfg = URLSessionConfiguration.ephemeral
            cfg.httpShouldSetCookies = false
            cfg.timeoutIntervalForRequest = 15
            session = URLSession(configuration: cfg, delegate: TickerRemoteNoRedirectDelegate.shared, delegateQueue: nil)
        }
        defer {
            if customSession == nil {
                session.finishTasksAndInvalidate()
            }
        }

        do {
            let (data, response) = try await session.data(for: request)
            guard let http = response as? HTTPURLResponse else {
                return .failure(.networkFailed("Resposta HTTP inválida."))
            }
            let json = (try? JSONSerialization.jsonObject(with: data) as? [String: Any]) ?? [:]
            let serverMessage = (json["detail"] as? String)
                ?? (json["error"] as? String)
                ?? (json["message"] as? String)
                ?? ""

            guard (200..<300).contains(http.statusCode) else {
                let fallbackMsg: String
                switch http.statusCode {
                case 401: fallbackMsg = "Token do stream recusado."
                case 403: fallbackMsg = "Sua conta não está autorizada a aprovar pelo MiniBox."
                case 404: fallbackMsg = "Servidor ainda não suporta 2-Way neste endpoint."
                case 409: fallbackMsg = "Esta decisão já foi resolvida ou expirou no servidor."
                default: fallbackMsg = "Servidor recusou a resposta."
                }
                return .failure(.serverRejected(
                    statusCode: http.statusCode,
                    message: serverMessage.isEmpty ? fallbackMsg : serverMessage
                ))
            }

            if let ok = json["ok"] as? Bool, ok == false {
                return .failure(.serverRejected(
                    statusCode: http.statusCode,
                    message: serverMessage.isEmpty ? "Servidor não confirmou a ação." : serverMessage
                ))
            }

            let status = (json["status"] as? String) ?? "completed"
            let receipt = TickerRemoteStreamResponseReceipt(
                interactionID: interaction.interactionID,
                responseID: responseUUID.uuidString,
                actionID: action.id,
                status: status,
                detail: serverMessage.isEmpty ? nil : serverMessage
            )
            let userResponse = TickerUserResponse(
                id: responseUUID,
                actionID: action.id,
                actionLabel: resolvedLabel,
                inputText: (cleanedInput?.isEmpty == false ? cleanedInput : nil),
                selectedVariantID: selectedVariantID,
                visualPins: visualPins,
                decisionAnswers: decisionAnswers,
                respondedAt: respondedAt
            )
            store.recordRemoteStreamResponse(
                itemID: item.id,
                streamID: streamID,
                interactionID: interaction.interactionID,
                response: userResponse,
                detail: receipt.detail ?? "\(resolvedLabel) confirmado"
            )
            return .success(receipt)
        } catch {
            return .failure(.networkFailed(error.localizedDescription))
        }
    }

    // MARK: - Decoding Helpers

    public nonisolated static func decodeChannelList(from data: Data) -> [TickerRemoteChannelInfo] {
        struct Wrapper: Decodable {
            let channels: [TickerRemoteChannelInfo]
        }
        if let wrapped = try? JSONDecoder().decode(Wrapper.self, from: data) {
            return wrapped.channels
        }
        if let direct = try? JSONDecoder().decode([TickerRemoteChannelInfo].self, from: data) {
            return direct
        }
        return []
    }

    public nonisolated static func decodeSnapshotPayload(from data: Data) -> (events: [TickerRemoteEventPayload], cursor: String?) {
        struct Wrapper: Decodable {
            let events: [TickerRemoteEventPayload]?
            let items: [TickerRemoteEventPayload]?
            let cursor: String?
        }
        if let wrapped = try? JSONDecoder().decode(Wrapper.self, from: data) {
            return (wrapped.events ?? wrapped.items ?? [], wrapped.cursor)
        }
        if let direct = try? JSONDecoder().decode([TickerRemoteEventPayload].self, from: data) {
            return (direct, nil)
        }
        return ([], nil)
    }

    public nonisolated static func decodeEventArray(from data: Data) -> [TickerRemoteEventPayload] {
        decodeSnapshotPayload(from: data).events
    }

    // MARK: - Persistence (No secrets written to disk)

    private func load() {
        guard let data = try? Data(contentsOf: storageURL),
              let decoded = try? JSONDecoder().decode([TickerRemoteStream].self, from: data) else {
            return
        }
        self.streams = decoded
    }

    private func save() {
        let dir = storageURL.deletingLastPathComponent()
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        if let data = try? encoder.encode(streams) {
            try? data.write(to: storageURL, options: .atomic)
        }
    }
}
