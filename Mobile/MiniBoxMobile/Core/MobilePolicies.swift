import CoreGraphics
import CryptoKit
import Foundation

// Pure, deterministic policies used by the views and the network layer.
// Foundation + CryptoKit only: no UIKit, no SwiftUI, no MiniBoxSharedCore.

// MARK: - Origin policy

public enum MobileOriginError: Error, Equatable, Sendable {
    case notHTTPS
    case missingHost
    case userInfoNotAllowed
    case queryOrFragmentNotAllowed
    case pathNotAllowed
    case notTailnetHost
    case unparseable
}

/// Canonical HTTPS origin rules for the Hub and the M5 endpoint (plan §4, step 2).
public enum MobileOriginPolicy {
    /// Parses and canonicalizes an origin. Accepts an optional trailing slash, nothing else after the authority.
    /// `requireTailnet` limits manual entry to MagicDNS names (`*.ts.net`).
    public static func canonicalOrigin(_ raw: String, requireTailnet: Bool) throws -> URL {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let components = URLComponents(string: trimmed) else { throw MobileOriginError.unparseable }
        guard components.scheme?.lowercased() == "https" else { throw MobileOriginError.notHTTPS }
        guard let host = components.host?.lowercased(), !host.isEmpty else { throw MobileOriginError.missingHost }
        guard components.user == nil, components.password == nil else { throw MobileOriginError.userInfoNotAllowed }
        guard components.query == nil, components.fragment == nil else { throw MobileOriginError.queryOrFragmentNotAllowed }
        guard components.path.isEmpty || components.path == "/" else { throw MobileOriginError.pathNotAllowed }
        if requireTailnet && !host.hasSuffix(".ts.net") { throw MobileOriginError.notTailnetHost }
        var canonical = URLComponents()
        canonical.scheme = "https"
        canonical.host = host
        if let port = components.port, port != 443 {
            guard (1...65_535).contains(port) else { throw MobileOriginError.unparseable }
            canonical.port = port
        }
        guard let url = canonical.url else { throw MobileOriginError.unparseable }
        return url
    }

    /// True when `url` has exactly the scheme, host and effective port of `origin`.
    public static func sameOrigin(_ url: URL?, as origin: URL) -> Bool {
        guard let url,
              url.scheme?.lowercased() == "https",
              url.scheme?.lowercased() == origin.scheme?.lowercased(),
              url.host?.lowercased() == origin.host?.lowercased() else { return false }
        return (url.port ?? 443) == (origin.port ?? 443)
    }

    /// Builds `origin + path` from literal, pre-validated path segments only.
    /// Segments are percent-encoded individually, so an identifier can never add a route.
    public static func endpoint(_ origin: URL, segments: [String]) -> URL? {
        guard !segments.isEmpty, segments.allSatisfy({ !$0.isEmpty && $0 != "." && $0 != ".." }) else { return nil }
        var allowed = CharacterSet.urlPathAllowed
        allowed.remove(charactersIn: "/?#;")
        let encoded = segments.compactMap { $0.addingPercentEncoding(withAllowedCharacters: allowed) }
        guard encoded.count == segments.count else { return nil }
        var components = URLComponents()
        components.scheme = origin.scheme
        components.host = origin.host
        components.port = origin.port
        components.percentEncodedPath = "/" + encoded.joined(separator: "/")
        guard let url = components.url, sameOrigin(url, as: origin) else { return nil }
        return url
    }
}

// MARK: - Reconnect backoff

/// Exponential retry with full jitter from 1 to 60 s, reset after 30 s of healthy stream (plan §7, risk 2).
public struct MobileReconnectBackoff: Sendable, Equatable {
    public static let minimum: Double = 1
    public static let maximum: Double = 60
    public static let healthyResetAfter: Double = 30

    public private(set) var attempt: Int = 0

    public init() {}

    /// Returns the delay in seconds for the next attempt. `unit` is a random value in 0..<1.
    public mutating func nextDelay(unit: Double) -> Double {
        attempt += 1
        let ceiling = min(Self.maximum, Self.minimum * pow(2, Double(attempt - 1)))
        let jittered = Self.minimum + (ceiling - Self.minimum) * min(max(unit, 0), 1)
        return min(max(jittered, Self.minimum), Self.maximum)
    }

    public mutating func streamWasHealthy(for seconds: Double) {
        if seconds >= Self.healthyResetAfter { attempt = 0 }
    }

    public mutating func reset() { attempt = 0 }
}

// MARK: - Offline draft bounds

public struct MobileDraftKey: Codable, Hashable, Sendable {
    public let hubID: String
    public let deviceID: String
    public let itemID: UUID
    public let roundID: String
    public let revision: String

    public init(hubID: String, deviceID: String, itemID: UUID, roundID: String, revision: String) {
        self.hubID = hubID
        self.deviceID = deviceID
        self.itemID = itemID
        self.roundID = roundID
        self.revision = revision
    }

    public var fileStem: String {
        let joined = [hubID, deviceID, itemID.uuidString, roundID, revision].joined(separator: "|")
        return SHA256.hash(data: Data(joined.utf8)).map { String(format: "%02x", $0) }.joined()
    }
}

/// Only unsent human input. A draft never holds a nonce, signature, approval or archive command.
public struct MobileDraft: Codable, Equatable, Sendable {
    public let key: MobileDraftKey
    public var savedAt: Date
    public var choices: [String: MobileDecisionChoice]
    public var freeText: String
    public var selectedVariantID: String?
    public var pins: [MobileVisualPin]
    /// Asset digests the pins were placed on. Pins never move to a changed digest.
    public var assetDigests: [String: String]

    public init(key: MobileDraftKey, savedAt: Date, choices: [String: MobileDecisionChoice] = [:],
                freeText: String = "", selectedVariantID: String? = nil, pins: [MobileVisualPin] = [],
                assetDigests: [String: String] = [:]) {
        self.key = key
        self.savedAt = savedAt
        self.choices = choices
        self.freeText = freeText
        self.selectedVariantID = selectedVariantID
        self.pins = pins
        self.assetDigests = assetDigests
    }
}

public enum MobileDraftPolicy {
    public static let maxDrafts = 20
    public static let maxAge: TimeInterval = 7 * 24 * 60 * 60

    /// Keeps drafts newer than 7 days, then the 20 newest. Returns (kept, evicted).
    public static func prune(_ drafts: [MobileDraft], now: Date) -> (kept: [MobileDraft], evicted: [MobileDraft]) {
        let sorted = drafts.sorted { $0.savedAt > $1.savedAt }
        var kept: [MobileDraft] = []
        var evicted: [MobileDraft] = []
        for draft in sorted {
            if now.timeIntervalSince(draft.savedAt) > maxAge || kept.count >= maxDrafts {
                evicted.append(draft)
            } else {
                kept.append(draft)
            }
        }
        return (kept, evicted)
    }

    /// True when saving one more draft would evict the oldest (the UI warns first).
    public static func wouldEvict(currentCount: Int) -> Bool { currentCount >= maxDrafts }
}

// MARK: - Decision Sheet selection

public enum MobileDecisionSelection {
    /// Pre-selects `accept` for normal-stakes items when the sheet allows it.
    /// High-stakes items are NEVER pre-selected, whatever the sheet says.
    public static func initialChoices(for sheet: MobileDecisionSheet) -> [String: MobileDecisionChoice] {
        guard sheet.preselectNormalRecommendations else { return [:] }
        var choices: [String: MobileDecisionChoice] = [:]
        for item in sheet.items where !item.isHighStakes {
            choices[item.id] = .accept
        }
        return choices
    }

    /// Submit is enabled only when every item has an explicit choice and every `change` has a note.
    public static func isComplete(_ choices: [String: MobileDecisionChoice], for sheet: MobileDecisionSheet) -> Bool {
        sheet.items.allSatisfy { item in
            guard let choice = choices[item.id] else { return false }
            if case .change(let note) = choice {
                return !note.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            }
            return true
        }
    }

    public static func unansweredCount(_ choices: [String: MobileDecisionChoice], for sheet: MobileDecisionSheet) -> Int {
        sheet.items.filter { choices[$0.id] == nil }.count
    }

    /// True when a high-stakes item is answered, so the submit needs the hold + biometric gate.
    public static func requiresHold(_ choices: [String: MobileDecisionChoice], for sheet: MobileDecisionSheet) -> Bool {
        sheet.items.contains { $0.isHighStakes && choices[$0.id] != nil }
    }
}

// MARK: - Hold-to-confirm gate

/// The 850 ms continuous-hold state machine. The view feeds touch events and a clock;
/// any cancel reason resets progress to zero. Only `.armed` may proceed to the biometric step.
public struct MobileHoldGate: Equatable, Sendable {
    public static let requiredDuration: TimeInterval = 0.850

    public enum Phase: Equatable, Sendable {
        case idle
        case holding(startedAt: TimeInterval)
        case armed
        case cancelled(MobileHoldCancelReason)
    }

    public private(set) var phase: Phase = .idle
    public let revision: String

    public init(revision: String) { self.revision = revision }

    /// Starts a hold from idle or after a cancel. A hold in progress or an armed gate is left alone.
    public mutating func begin(at time: TimeInterval) {
        switch phase {
        case .idle, .cancelled: phase = .holding(startedAt: time)
        case .holding, .armed: break
        }
    }

    /// Progress 0...1 at `time`. Reaching 1 arms the gate exactly once.
    public mutating func tick(at time: TimeInterval) -> Double {
        guard case .holding(let start) = phase else { return phase == .armed ? 1 : 0 }
        let elapsed = time - start
        // 0.5 ms tolerance: clock arithmetic like 10.850 - 10 yields 0.8499999.
        if elapsed >= Self.requiredDuration - 0.0005 {
            phase = .armed
            return 1
        }
        return min(max(elapsed / Self.requiredDuration, 0), 1)
    }

    public mutating func cancel(_ reason: MobileHoldCancelReason) {
        switch phase {
        case .holding, .armed: phase = .cancelled(reason)
        case .idle, .cancelled: break
        }
    }

    /// A revision change invalidates the hold even if it was armed.
    public mutating func observe(revision current: String) {
        if current != revision { cancel(.revisionChanged) }
    }

    public mutating func reset() { phase = .idle }
}

public enum MobileHoldCancelReason: String, Equatable, Sendable {
    case fingerLifted, draggedOff, backgrounded, revisionChanged, expired
}

// MARK: - Pin geometry

public enum MobilePinGeometry {
    /// Aspect-fit content rect of `content` inside `container`, excluding letterbox margins.
    public static func aspectFitRect(content: CGSize, in container: CGRect) -> CGRect {
        guard content.width > 0, content.height > 0, container.width > 0, container.height > 0 else { return .zero }
        let scale = min(container.width / content.width, container.height / content.height)
        let size = CGSize(width: content.width * scale, height: content.height * scale)
        return CGRect(x: container.midX - size.width / 2, y: container.midY - size.height / 2,
                      width: size.width, height: size.height)
    }

    /// Converts a point in unzoomed content coordinates to wire percentages (0...1).
    /// Returns nil for a tap outside the content rect (letterbox margins are rejected).
    public static func wirePercent(for point: CGPoint, in contentRect: CGRect) -> (x: Double, y: Double)? {
        guard contentRect.width > 0, contentRect.height > 0, contentRect.contains(point) else { return nil }
        let x = (point.x - contentRect.minX) / contentRect.width
        let y = (point.y - contentRect.minY) / contentRect.height
        guard x.isFinite, y.isFinite else { return nil }
        // Desktop stores 0–100 with one decimal; keep the same resolution on the 0–1 wire.
        return ((x * 1000).rounded() / 1000, (y * 1000).rounded() / 1000)
    }

    /// Projects a saved wire anchor back into the current content rect (after rotate, resize or zoom).
    public static func point(forWire x: Double, _ y: Double, in contentRect: CGRect) -> CGPoint {
        CGPoint(x: contentRect.minX + contentRect.width * x, y: contentRect.minY + contentRect.height * y)
    }

    /// Loupe center: 72 pt above the finger, shifted below or sideways near an edge.
    public static func loupeCenter(finger: CGPoint, bounds: CGRect, diameter: CGFloat = 96,
                                   offset: CGFloat = 72) -> CGPoint {
        let radius = diameter / 2
        var center = CGPoint(x: finger.x, y: finger.y - offset)
        if center.y - radius < bounds.minY { center.y = finger.y + offset }
        if center.x - radius < bounds.minX { center.x = finger.x + offset }
        if center.x + radius > bounds.maxX { center.x = finger.x - offset }
        center.x = min(max(center.x, bounds.minX + radius), bounds.maxX - radius)
        center.y = min(max(center.y, bounds.minY + radius), bounds.maxY - radius)
        return center
    }
}

// MARK: - Category tags

/// Matches `MiniBoxVisualMockReviewView.parseCategoryTag` exactly, including the space after `]`.
public enum MobileCategoryTag: String, CaseIterable, Sendable {
    case layout = "Layout", texto = "Texto", fluxo = "Fluxo", visual = "Visual"

    public var prefix: String { "[\(rawValue)] " }

    public static func parse(_ note: String) -> (tag: MobileCategoryTag?, body: String) {
        for tag in allCases where note.hasPrefix(tag.prefix) {
            return (tag, String(note.dropFirst(tag.prefix.count)))
        }
        return (nil, note)
    }

    public static func apply(_ tag: MobileCategoryTag?, to note: String) -> String {
        let body = parse(note).body
        guard let tag else { return body }
        return tag.prefix + body
    }
}

// MARK: - Voice intents

/// Deterministic local intents for push-to-talk. No intent can approve, archive or submit.
public enum MobileVoiceIntent: Equatable, Sendable {
    case lens(String)        // a `VisualLensID` raw value: compare, bars, matrix, spine, quadrant, claims
    case undo
    case pinDictation(String)
    case question(String)

    public static func classify(_ transcript: String, pinModeActive: Bool) -> MobileVoiceIntent {
        let text = transcript.trimmingCharacters(in: .whitespacesAndNewlines)
        if pinModeActive { return .pinDictation(text) }
        let folded = text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: Locale(identifier: "pt_BR"))
            .trimmingCharacters(in: .punctuationCharacters)
        let table: [(phrases: [String], intent: MobileVoiceIntent)] = [
            (["desfazer", "voltar"], .undo),
            (["so excecoes", "excecoes", "so as excecoes"], .lens("matrix")),
            (["compare", "comparar", "antes e depois"], .lens("compare")),
            (["barras", "grafico de barras"], .lens("bars")),
            (["etapas", "fases"], .lens("spine")),
            (["duas dimensoes", "quadrante"], .lens("quadrant")),
            (["frases", "trechos"], .lens("claims"))
        ]
        for entry in table where entry.phrases.contains(folded) {
            return entry.intent
        }
        return .question(text)
    }
}

// MARK: - AudioBrief Whisper

public enum MobileAudioBrief {
    public static let maxWords = 15
    public static let maxSeconds: Double = 6
    /// Measured pt-BR rate is tuned on device; 2.6 words/s keeps 15 words inside 6 s.
    public static let wordsPerSecond: Double = 2.6

    /// Shortens at a sentence boundary so the brief fits six seconds; never exceeds 15 words.
    public static func fit(_ sentences: [String]) -> String {
        let budget = min(maxWords, Int(maxSeconds * wordsPerSecond))
        var words: [String] = []
        for sentence in sentences {
            let next = sentence.split(whereSeparator: \.isWhitespace).map(String.init)
            if next.isEmpty { continue }
            if words.count + next.count > budget { break }
            words += next
        }
        if words.isEmpty, let first = sentences.first {
            words = Array(first.split(whereSeparator: \.isWhitespace).map(String.init).prefix(budget))
        }
        return words.joined(separator: " ")
    }
}

// MARK: - Status line

public enum MobileStatusLine {
    /// "1 decisão · 6 ativos". Unknown activity says "sem sinal" (plan §1, Z0).
    public static func text(pendingDecisions: Int, activeAgents: Int?) -> String {
        let decisions = pendingDecisions == 1 ? "1 decisão" : "\(pendingDecisions) decisões"
        guard let activeAgents else { return "\(decisions) · sem sinal" }
        let agents = activeAgents == 1 ? "1 ativo" : "\(activeAgents) ativos"
        return "\(decisions) · \(agents)"
    }

    /// Short relative age in Portuguese: "agora", "3 min", "2 h", "4 d".
    public static func age(from date: Date, now: Date) -> String {
        let seconds = max(0, now.timeIntervalSince(date))
        switch seconds {
        case ..<45: return "agora"
        case ..<3_600: return "\(Int(seconds / 60)) min"
        case ..<86_400: return "\(Int(seconds / 3_600)) h"
        default: return "\(Int(seconds / 86_400)) d"
        }
    }
}

// MARK: - Pairing short code

public enum MobilePairingCode {
    /// 6-digit comparison code matching `MobileCanonicalCrypto.shortPairingCode` (M1) and `TickerMobilePairingStore` (M2):
    /// length-prefixed UTF-8 fields `minibox.mobile.pairing.code`, canonical origin, lowercase hub UUID, base64url secret.
    public static func shortCode(hubID: String, origin: URL, pairingSecret: Data, devicePublicKey _: Data) -> String {
        let secret = pairingSecret.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
        func framed(_ s: String) -> Data {
            let bytes = Data(s.utf8)
            var len = UInt32(bytes.count).bigEndian
            return withUnsafeBytes(of: &len) { Data($0) } + bytes
        }
        var transcript = Data()
        transcript.append(framed("minibox.mobile.pairing.code"))
        transcript.append(framed(origin.absoluteString))
        transcript.append(framed(hubID.lowercased()))
        transcript.append(framed(secret))
        let digest = Array(SHA256.hash(data: transcript))
        let value = (UInt32(digest[0]) << 24 | UInt32(digest[1]) << 16 | UInt32(digest[2]) << 8 | UInt32(digest[3]))
        return String(format: "%06u", value % 1_000_000)
    }
}

// MARK: - Digests

public enum MobileDigest {
    public static func sha256Hex(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    /// Constant-time comparison of two lowercase hex digests.
    public static func matches(_ data: Data, expectedHex: String) -> Bool {
        let actual = Array(sha256Hex(data).utf8)
        let expected = Array(expectedHex.lowercased().utf8)
        guard actual.count == expected.count else { return false }
        var diff: UInt8 = 0
        for index in actual.indices { diff |= actual[index] ^ expected[index] }
        return diff == 0
    }
}
