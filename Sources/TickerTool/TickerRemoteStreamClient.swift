import Foundation
import MiniBoxCore
import Observation
import Security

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

    public var isConnected: Bool {
        if case .connected = self { return true }
        return false
    }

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

// MARK: - Keychain Token Store (Never persists Bearer tokens in plaintext JSON)

public protocol TickerTokenStoring: Sendable {
    func token(forStreamID id: UUID) -> String?
    func setToken(_ token: String, forStreamID id: UUID)
    func removeToken(forStreamID id: UUID)
}

public final class TickerKeychainTokenStore: TickerTokenStoring, @unchecked Sendable {
    public static let shared = TickerKeychainTokenStore()
    private let service = "com.tiago.minibox.ticker.streams"

    public init() {}

    public func token(forStreamID id: UUID) -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: id.uuidString,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var result: AnyObject?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        guard status == errSecSuccess,
              let data = result as? Data,
              let value = String(data: data, encoding: .utf8),
              !value.isEmpty else {
            return nil
        }
        return value
    }

    public func setToken(_ token: String, forStreamID id: UUID) {
        let trimmed = token.trimmingCharacters(in: .whitespacesAndNewlines)
        removeToken(forStreamID: id)
        guard !trimmed.isEmpty, let data = trimmed.data(using: .utf8) else { return }

        let attrs: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: id.uuidString,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
            kSecValueData as String: data
        ]
        SecItemAdd(attrs as CFDictionary, nil)
    }

    public func removeToken(forStreamID id: UUID) {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: id.uuidString
        ]
        SecItemDelete(query as CFDictionary)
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
    /// Security: read-only remote streams are never permitted to inject outbound webhooks or interactive exfiltration forms.
    public let blocks: [TickerWidgetBlock]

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
    private var drillTask: Task<Void, Never>?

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

    public var connectedStreamCount: Int {
        streams.filter { $0.isEnabled && (connectionStates[$0.id]?.isConnected == true) }.count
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
                        handleSSEFrame(frame, streamID: streamID)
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

        let snapshot = Self.decodeSnapshotPayload(from: data)
        for event in snapshot.events {
            ingest(event: event, streamID: stream.id)
        }
        if let cursor = snapshot.cursor, !cursor.isEmpty,
           let idx = streams.firstIndex(where: { $0.id == stream.id }) {
            streams[idx].lastEventID = cursor
            save()
        }
    }

    public func handleSSEFrame(_ frame: TickerSSEFrame, streamID: UUID) {
        lastHeartbeatByStream[streamID] = Date()
        if let eventID = frame.id, !eventID.isEmpty,
           let idx = streams.firstIndex(where: { $0.id == streamID }) {
            streams[idx].lastEventID = eventID
        }

        let data = Data(frame.data.utf8)
        let eventName = frame.event.lowercased()

        switch eventName {
        case "heartbeat", "ping":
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
            let events = Self.decodeEventArray(from: data)
            for event in events {
                ingest(event: event, streamID: streamID)
            }
        default:
            if let event = try? JSONDecoder().decode(TickerRemoteEventPayload.self, from: data) {
                ingest(event: event, streamID: streamID)
            }
        }
    }

    @discardableResult
    public func ingest(event: TickerRemoteEventPayload, streamID: UUID) -> TickerItem? {
        guard !event.text.isEmpty else { return nil }
        guard let stream = streams.first(where: { $0.id == streamID }) else { return nil }
        let channel = TickerItem.normalizeChannel(event.channel)
        guard stream.accepts(channel: channel, priority: event.priority) else { return nil }

        let scopedDedupeKey = event.dedupeKey.map { "stream:\(streamID.uuidString):\($0)" }
        // Read-only streams may supply rich `fullContent` and read-only informational `blocks`,
        // NEVER outbound webhooks or interactive actions/forms.
        let streamDisplayBlocksInteraction: TickerInteractionState? = !event.blocks.isEmpty
            ? TickerInteractionState(
                status: .pending,
                provenance: stream.name,
                ownerPrincipalID: "stream:\(streamID.uuidString)",
                expiresAt: nil,
                actions: [],
                blocks: event.blocks,
                callbackURL: nil
            )
            : nil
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
            interaction: streamDisplayBlocksInteraction
        )

        if item != nil {
            receivedCountByStream[streamID, default: 0] += 1
        }
        return item
    }

    // MARK: - Safe Local War Room Drill (Demo / Verification without touching production)

    public func runLocalWarRoomDrill() {
        drillTask?.cancel()

        // Step 1: Threat Intel Advisory (instant)
        store.post(
            text: "CVE-2026-4108: Active exploitation reported on edge reverse proxies — patch verified clean on our fleet",
            details: "Threat-intel feed flagged active scanning from 3 botnet ASNs targeting HTTP/2 header parsing. Automated inventory check confirmed all production edge nodes are already patched.",
            source: "Threat Intel",
            channel: "cve-news",
            category: "Advisory",
            priority: .normal,
            incidentStatus: .advisory,
            visual: TickerVisualPayload(
                metrics: [
                    TickerMetricCard(label: "Fleet Patched", value: "100%", delta: "24/24 nodes", tone: .good),
                    TickerMetricCard(label: "CVSS", value: "8.8", delta: "High", tone: .warning)
                ],
                tags: ["CVE-2026-4108", "edge-proxy", "patched"]
            ),
            dedupeKey: "drill-cve-2026-4108",
            symbolName: "newspaper.fill"
        )

        // Step 2: Live Credential Stuffing / Layer-7 Spike DETECTED
        let spikeSeries = TickerChartSeries(
            title: "Blocked Requests / sec (Edge WAF)",
            unit: "req/s",
            chartType: .sparkline,
            points: [
                TickerChartPoint(label: "-10m", value: 420),
                TickerChartPoint(label: "-8m", value: 460),
                TickerChartPoint(label: "-6m", value: 510),
                TickerChartPoint(label: "-4m", value: 3800),
                TickerChartPoint(label: "-2m", value: 11400),
                TickerChartPoint(label: "now", value: 14200)
            ],
            threshold: 5000
        )

        store.post(
            text: "L7 Credential Stuffing Spike on /api/v1/auth — 14.2k req/s from 312 rotating IPs",
            details: "Automated WAF telemetry detected a 28× surge in POST /api/v1/auth attempts with distributed residential proxies. Zero successful account takeovers observed; AI Defense Agent is deploying progressive challenge + ASN rate-limit.",
            source: "SOC Edge WAF",
            channel: "waf-attacks",
            category: "L7 Attack",
            priority: .breaking,
            incidentStatus: .detected,
            visual: TickerVisualPayload(
                metrics: [
                    TickerMetricCard(label: "Attack Rate", value: "14.2k/s", delta: "+2,740%", tone: .critical),
                    TickerMetricCard(label: "Origin Health", value: "99.98%", delta: "Protected", tone: .good),
                    TickerMetricCard(label: "Source IPs", value: "312", delta: "4 ASNs", tone: .warning),
                    TickerMetricCard(label: "Auth Failures", value: "99.4%", delta: "0 takeovers", tone: .good)
                ],
                series: spikeSeries,
                timeline: [
                    TickerTimelineEntry(timestamp: "00:00", actor: "Edge WAF", summary: "Anomaly threshold (5k req/s) breached on /api/v1/auth", status: .detected),
                    TickerTimelineEntry(timestamp: "+18s", actor: "AI Defense Agent", summary: "Clustered 312 IPs across 4 residential proxy ASNs; drafted rule #WAF-884", status: .investigating)
                ],
                tags: ["/api/v1/auth", "ASN-14061", "WAF-884", "us-east-1"],
                diagramMermaid: """
                flowchart LR
                  Botnet[312 Rotating Proxies] -->|14.2k req/s| EdgeWAF[Edge WAF Rule #884]
                  EdgeWAF -->|99.4% Dropped| Sink[Tarpit / 429]
                  EdgeWAF -->|Clean Traffic| AuthAPI[/api/v1/auth]
                """
            ),
            dedupeKey: "drill-waf-auth-spike",
            symbolName: "exclamationmark.shield.fill",
            pinned: true
        )

        // Step 3: Live progression to MITIGATING → BLOCKED after 4 seconds (demonstrates live dedupe_key updates!)
        drillTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 4_000_000_000)
            guard let self, !Task.isCancelled else { return }

            let mitigatedSeries = TickerChartSeries(
                title: "Blocked Requests / sec (Edge WAF)",
                unit: "req/s",
                chartType: .sparkline,
                points: [
                    TickerChartPoint(label: "-10m", value: 420),
                    TickerChartPoint(label: "-8m", value: 3800),
                    TickerChartPoint(label: "-6m", value: 14200),
                    TickerChartPoint(label: "-4m", value: 9100),
                    TickerChartPoint(label: "-2m", value: 1850),
                    TickerChartPoint(label: "now", value: 490)
                ],
                threshold: 5000
            )

            self.store.post(
                text: "L7 Auth Spike CONTAINED — Rule #WAF-884 dropped 99.7% at edge, latency nominal",
                details: "AI Defense Agent deployed dynamic JA4 fingerprint + ASN rate-limit rule #WAF-884. Origin CPU stayed under 22%, p99 auth latency back to 41ms. Audit log archived.",
                source: "AI Defense Agent",
                channel: "ai-defense",
                category: "Mitigated",
                priority: .urgent,
                incidentStatus: .blocked,
                visual: TickerVisualPayload(
                    metrics: [
                        TickerMetricCard(label: "Current Rate", value: "490/s", delta: "-96.5%", tone: .good),
                        TickerMetricCard(label: "Dropped at Edge", value: "99.7%", delta: "Rule #WAF-884", tone: .good),
                        TickerMetricCard(label: "Auth p99", value: "41ms", delta: "Nominal", tone: .good),
                        TickerMetricCard(label: "Takeovers", value: "0", delta: "Verified", tone: .good)
                    ],
                    series: mitigatedSeries,
                    timeline: [
                        TickerTimelineEntry(timestamp: "00:00", actor: "Edge WAF", summary: "Anomaly threshold (5k req/s) breached on /api/v1/auth", status: .detected),
                        TickerTimelineEntry(timestamp: "+18s", actor: "AI Defense Agent", summary: "Clustered 312 IPs across 4 ASNs; staged JA4 rule #WAF-884", status: .investigating),
                        TickerTimelineEntry(timestamp: "+35s", actor: "AI Defense Agent", summary: "Activated edge challenge + rate-limit rule #WAF-884", status: .mitigating),
                        TickerTimelineEntry(timestamp: "+1m 12s", actor: "SOC Verifier", summary: "Attack volume dropped 96.5%; origin p99 nominal at 41ms", status: .blocked)
                    ],
                    tags: ["/api/v1/auth", "JA4-block", "WAF-884", "contained"],
                    diagramMermaid: """
                    flowchart LR
                      Botnet[312 Rotating Proxies] -->|Blocked 99.7%| EdgeWAF[Edge WAF Rule #884]
                      EdgeWAF -->|Clean Traffic 41ms| AuthAPI[/api/v1/auth]
                    """
                ),
                dedupeKey: "drill-waf-auth-spike",
                symbolName: "checkmark.shield.fill",
                pinned: false
            )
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
