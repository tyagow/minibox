import Foundation
import MiniBoxCore
import Observation
import SwiftUI

public enum DigestAccent {
    /// Digest's signature Emerald Teal accent — calm, distinct identity inside MiniBoxContainer.
    public static let emeraldTeal = Color(red: 0.08, green: 0.72, blue: 0.65)
    /// Matching Prism accent tint for 1-click handoff icon button (zero cross-module import).
    public static let prismIndigo = Color(red: 0.36, green: 0.44, blue: 0.96)
    /// Matching Audio Brief accent tint for 1-click listen icon button (zero cross-module import).
    public static let audioAmber = Color(red: 0.96, green: 0.62, blue: 0.12)
}

public enum DigestPriority: String, Codable, CaseIterable, Identifiable, Sendable {
    case actToday
    case decide
    case fyi

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .actToday: return "Act Today"
        case .decide: return "Decide"
        case .fyi: return "FYI"
        }
    }

    public var sortOrder: Int {
        switch self {
        case .actToday: return 0
        case .decide: return 1
        case .fyi: return 2
        }
    }

    public var symbolName: String {
        switch self {
        case .actToday: return "flame.fill"
        case .decide: return "scale.3d"
        case .fyi: return "info.circle.fill"
        }
    }

    public var color: Color {
        switch self {
        case .actToday: return MiniBoxTheme.signalRed
        case .decide: return MiniBoxTheme.signalAmber
        case .fyi: return DigestAccent.emeraldTeal
        }
    }

    /// Normalizes loose model strings (e.g. `act_today`, `Act Today`, `decision`, `skim`) into a canonical priority.
    public static func normalized(from raw: String) -> DigestPriority {
        let token = raw
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
            .replacingOccurrences(of: "_", with: "")
            .replacingOccurrences(of: "-", with: "")
            .replacingOccurrences(of: " ", with: "")

        switch token {
        case "acttoday", "act", "urgent", "action", "actionrequired", "high", "p0", "p1", "today":
            return .actToday
        case "decide", "decision", "decisions", "decisionsneeded", "review", "medium", "p2":
            return .decide
        case "fyi", "skim", "info", "informational", "low", "readlater", "p3":
            return .fyi
        default:
            if token.contains("act") || token.contains("urgent") {
                return .actToday
            }
            if token.contains("decid") || token.contains("decision") {
                return .decide
            }
            return .fyi
        }
    }
}

public enum DigestItemStatus: String, Codable, Sendable {
    case queued
    case processing
    case ready
    case failed

    public var label: String {
        switch self {
        case .queued: return "Queued"
        case .processing: return "Summarizing…"
        case .ready: return "Ready"
        case .failed: return "Failed"
        }
    }
}

public struct DigestItem: Identifiable, Codable, Equatable, Sendable {
    public let id: UUID
    public let createdAt: Date
    public var sourceName: String
    public var rawText: String
    public var title: String
    public var tldr: String
    public var keyPoints: [String]
    public var actionRequired: String?
    public var priority: DigestPriority
    public var status: DigestItemStatus
    public var isArchived: Bool
    public var errorMessage: String?

    public init(
        id: UUID = UUID(),
        createdAt: Date = Date(),
        sourceName: String = "Clipboard",
        rawText: String,
        title: String = "",
        tldr: String = "",
        keyPoints: [String] = [],
        actionRequired: String? = nil,
        priority: DigestPriority = .fyi,
        status: DigestItemStatus = .queued,
        isArchived: Bool = false,
        errorMessage: String? = nil
    ) {
        self.id = id
        self.createdAt = createdAt
        self.sourceName = sourceName
        self.rawText = rawText
        self.title = title
        self.tldr = tldr
        self.keyPoints = keyPoints
        self.actionRequired = actionRequired
        self.priority = priority
        self.status = status
        self.isArchived = isArchived
        self.errorMessage = errorMessage
    }

    public var wordCount: Int {
        rawText.split(whereSeparator: { $0.isWhitespace || $0.isNewline }).count
    }

    public var displayTitle: String {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty {
            return trimmed
        }
        return Self.provisionalTitle(from: rawText)
    }

    public var formattedMarkdown: String {
        var lines: [String] = []
        lines.append("### [\(priority.displayName)] \(displayTitle)")
        if !tldr.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            lines.append("**TL;DR:** \(tldr)")
        }
        for point in keyPoints where !point.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            lines.append("- \(point)")
        }
        if let action = actionRequired?.trimmingCharacters(in: .whitespacesAndNewlines), !action.isEmpty {
            lines.append("**Action:** \(action)")
        }
        return lines.joined(separator: "\n")
    }

    public static func provisionalTitle(from rawText: String) -> String {
        let firstLine = rawText
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .first(where: { !$0.isEmpty }) ?? "Untitled Note"

        let cleaned = firstLine
            .replacingOccurrences(of: #"^#+\s*"#, with: "", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)

        let candidate = cleaned.isEmpty ? "Untitled Note" : cleaned
        if candidate.count <= 72 {
            return candidate
        }
        return String(candidate.prefix(71)) + "…"
    }
}

public struct DigestAnalysis: Codable, Equatable, Sendable {
    public let title: String
    public let priority: DigestPriority
    public let tldr: String
    public let keyPoints: [String]
    public let actionRequired: String?

    public init(
        title: String,
        priority: DigestPriority,
        tldr: String,
        keyPoints: [String],
        actionRequired: String? = nil
    ) {
        self.title = title
        self.priority = priority
        self.tldr = tldr
        self.keyPoints = keyPoints
        self.actionRequired = actionRequired
    }
}

public struct ExecutiveBriefing: Codable, Equatable, Sendable {
    public let generatedAt: Date
    public let itemCount: Int
    public let markdown: String
    // Both fields are absent in previously saved briefings.
    let activeItemIDs: Set<UUID>?
    let sourceIDsByLine: [Int: [UUID]]?

    public init(
        generatedAt: Date = Date(),
        itemCount: Int,
        markdown: String,
        activeItemIDs: Set<UUID>? = nil,
        sourceIDsByLine: [Int: [UUID]]? = nil
    ) {
        self.generatedAt = generatedAt
        self.itemCount = itemCount
        self.markdown = markdown
        self.activeItemIDs = activeItemIDs
        self.sourceIDsByLine = sourceIDsByLine
    }

    func queueChanged(activeItems: [DigestItem]) -> Bool {
        if let activeItemIDs {
            return activeItemIDs != Set(activeItems.map(\.id))
        }
        return itemCount != activeItems.count || activeItems.contains { $0.createdAt > generatedAt }
    }
}

public enum DigestTab: String, CaseIterable, Identifiable, Sendable {
    case queue = "Queue"
    case briefing = "Executive Briefing"

    public var id: String { rawValue }
}

public enum DigestQueueFilter: String, CaseIterable, Identifiable, Sendable {
    case all = "All"
    case actToday = "Act Today"
    case decide = "Decide"
    case fyi = "FYI"
    case archived = "Archived"

    public var id: String { rawValue }
}

/// How the Digest queue is ordered: by priority (Act Today → Decide → FYI, tie-broken by newest)
/// or purely newest-first.
public enum DigestSortOrder: String, CaseIterable, Identifiable, Sendable {
    case priority = "Priority"
    case newest = "Newest"

    public var id: String { rawValue }

    public var symbolName: String {
        switch self {
        case .priority: return "line.3.horizontal.decrease"
        case .newest: return "clock.fill"
        }
    }

    public var helpText: String {
        switch self {
        case .priority: return "Sorted by priority — click to sort newest first"
        case .newest: return "Sorted newest first — click to sort by priority"
        }
    }
}

// MARK: - Scoped Preferences (Rule R06: minibox.digest.*)

public enum DigestPreferences {
    public static let aiProfileKey = "minibox.digest.aiProfile"
    public static let endpointURLKey = "minibox.digest.endpointURL"
    public static let autoProcessKey = "minibox.digest.autoProcess"
    public static let sortOrderKey = "minibox.digest.sortOrder"

    public static let defaultEndpointURL = "http://127.0.0.1:8000/v1"
    public static let defaultAIProfile = MiniBoxAIProfile(
        backend: .splashLocal,
        model: "auto",
        effort: .low,
        endpointURL: defaultEndpointURL
    )

    public static func registerDefaults(in defaults: UserDefaults = .standard) {
        defaults.register(defaults: [
            endpointURLKey: defaultEndpointURL,
            autoProcessKey: true
        ])
    }

    public static func endpointURL(in defaults: UserDefaults = .standard) -> String {
        let raw = defaults.string(forKey: endpointURLKey)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return raw.isEmpty ? defaultEndpointURL : raw
    }

    public static func setEndpointURL(_ url: String, in defaults: UserDefaults = .standard) {
        let trimmed = url.trimmingCharacters(in: .whitespacesAndNewlines)
        defaults.set(trimmed.isEmpty ? defaultEndpointURL : trimmed, forKey: endpointURLKey)
    }

    public static func autoProcess(in defaults: UserDefaults = .standard) -> Bool {
        if defaults.object(forKey: autoProcessKey) == nil {
            return true
        }
        return defaults.bool(forKey: autoProcessKey)
    }

    public static func setAutoProcess(_ enabled: Bool, in defaults: UserDefaults = .standard) {
        defaults.set(enabled, forKey: autoProcessKey)
    }

    public static func sortOrder(in defaults: UserDefaults = .standard) -> DigestSortOrder {
        guard let raw = defaults.string(forKey: sortOrderKey) else {
            return .priority
        }
        return DigestSortOrder(rawValue: raw) ?? .priority
    }

    public static func setSortOrder(_ order: DigestSortOrder, in defaults: UserDefaults = .standard) {
        defaults.set(order.rawValue, forKey: sortOrderKey)
    }

    public static func aiProfile(in defaults: UserDefaults = .standard) -> MiniBoxAIProfile {
        if let data = defaults.data(forKey: aiProfileKey),
           let decoded = try? JSONDecoder().decode(MiniBoxAIProfile.self, from: data) {
            return decoded
        }
        return MiniBoxAIProfile(
            backend: .splashLocal,
            model: "auto",
            effort: .low,
            endpointURL: endpointURL(in: defaults)
        )
    }

    public static func setAIProfile(_ profile: MiniBoxAIProfile, in defaults: UserDefaults = .standard) {
        if let data = try? JSONEncoder().encode(profile) {
            defaults.set(data, forKey: aiProfileKey)
        }
        if profile.backend == .splashLocal {
            setEndpointURL(profile.resolvedEndpointURL, in: defaults)
        }
    }
}

// MARK: - Reactive Digest Configuration Store

@MainActor
@Observable
public final class DigestConfigStore {
    public static let shared = DigestConfigStore()

    public var aiProfile: MiniBoxAIProfile {
        didSet {
            DigestPreferences.setAIProfile(aiProfile, in: defaults)
        }
    }

    public var autoProcess: Bool {
        didSet {
            DigestPreferences.setAutoProcess(autoProcess, in: defaults)
        }
    }

    public var sortOrder: DigestSortOrder {
        didSet {
            DigestPreferences.setSortOrder(sortOrder, in: defaults)
        }
    }

    private let defaults: UserDefaults

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        DigestPreferences.registerDefaults(in: defaults)
        self.aiProfile = DigestPreferences.aiProfile(in: defaults)
        self.autoProcess = DigestPreferences.autoProcess(in: defaults)
        self.sortOrder = DigestPreferences.sortOrder(in: defaults)
    }

    public func resetToDefaultProfile() {
        aiProfile = DigestPreferences.defaultAIProfile
    }
}
