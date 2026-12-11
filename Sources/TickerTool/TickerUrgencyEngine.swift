import AppKit
import Foundation
import MiniBoxCore
import Observation
import SwiftUI

// MARK: - Urgency Rule Match Kind

public enum TickerUrgencyMatchKind: String, Codable, CaseIterable, Identifiable, Sendable {
    case priority
    case template
    case channel
    case messageType = "message_type"

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .priority: return "Prioridade"
        case .template: return "Template"
        case .channel: return "Canal"
        case .messageType: return "Tipo"
        }
    }

    public var placeholder: String {
        switch self {
        case .priority: return "breaking, urgent ou normal"
        case .template: return "approval, decision, diff_review, read_ack, progress"
        case .channel: return "deploys, alerts, agents"
        case .messageType: return "deploy, incident, pr_review"
        }
    }

    /// Lower rank is evaluated first so more-specific rules win over broad priority rules.
    public var specificityRank: Int {
        switch self {
        case .template: return 0
        case .messageType: return 1
        case .channel: return 2
        case .priority: return 3
        }
    }
}

// MARK: - Native macOS Sound Choices

public enum TickerSoundChoice: String, Codable, CaseIterable, Identifiable, Sendable {
    case none = "none"
    case glass = "Glass"
    case hero = "Hero"
    case ping = "Ping"
    case pop = "Pop"
    case purr = "Purr"
    case submarine = "Submarine"
    case tink = "Tink"
    case basso = "Basso"
    case funk = "Funk"

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .none: return "Silencioso"
        case .glass: return "Glass"
        case .hero: return "Hero"
        case .ping: return "Ping"
        case .pop: return "Pop"
        case .purr: return "Purr"
        case .submarine: return "Submarine"
        case .tink: return "Tink"
        case .basso: return "Basso"
        case .funk: return "Funk"
        }
    }

    public var isSilent: Bool {
        self == .none
    }
}

// MARK: - Editable Urgency Rule

public struct TickerUrgencyRule: Identifiable, Codable, Equatable, Sendable {
    public let id: UUID
    public var name: String
    public var matchKind: TickerUrgencyMatchKind
    public var matchValue: String
    public var sound: TickerSoundChoice
    public var wakeHUD: Bool
    public var promoteToFocus: Bool
    public var isEnabled: Bool

    public init(
        id: UUID = UUID(),
        name: String,
        matchKind: TickerUrgencyMatchKind,
        matchValue: String,
        sound: TickerSoundChoice = .ping,
        wakeHUD: Bool = true,
        promoteToFocus: Bool = true,
        isEnabled: Bool = true
    ) {
        self.id = id
        let cleanedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        self.name = cleanedName.isEmpty ? "Regra" : cleanedName
        self.matchKind = matchKind
        self.matchValue = matchValue.trimmingCharacters(in: .whitespacesAndNewlines)
        self.sound = sound
        self.wakeHUD = wakeHUD
        self.promoteToFocus = promoteToFocus
        self.isEnabled = isEnabled
    }

    public func matches(_ item: TickerItem) -> Bool {
        guard isEnabled else { return false }
        let needle = matchValue.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !needle.isEmpty else { return false }

        switch matchKind {
        case .priority:
            return item.priority.rawValue.lowercased() == needle

        case .template:
            guard let templateID = item.interaction?.templateID?
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .lowercased(),
                  !templateID.isEmpty else {
                return false
            }
            return templateID == needle

        case .channel:
            let cleanNeedle = needle.hasPrefix("#") ? String(needle.dropFirst()) : needle
            let normalizedNeedle = TickerItem.normalizeChannel(cleanNeedle)
            return TickerItem.normalizeChannel(item.channel) == normalizedNeedle

        case .messageType:
            if let messageType = item.messageType?
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .lowercased(),
               !messageType.isEmpty,
               messageType == needle {
                return true
            }
            if let category = item.category?
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .lowercased(),
               !category.isEmpty,
               category == needle {
                return true
            }
            return false
        }
    }
}

// MARK: - Evaluation Decision

public struct TickerUrgencyDecision: Equatable, Sendable {
    public let matchedRuleName: String?
    public let sound: TickerSoundChoice
    public let wakeHUD: Bool
    public let promoteToFocus: Bool

    public init(
        matchedRuleName: String?,
        sound: TickerSoundChoice,
        wakeHUD: Bool,
        promoteToFocus: Bool
    ) {
        self.matchedRuleName = matchedRuleName
        self.sound = sound
        self.wakeHUD = wakeHUD
        self.promoteToFocus = promoteToFocus
    }

    public static let silent = TickerUrgencyDecision(
        matchedRuleName: nil,
        sound: .none,
        wakeHUD: false,
        promoteToFocus: false
    )
}

// MARK: - Urgency Rules & Sound Store (Rule R06)

@MainActor
@Observable
public final class TickerUrgencyStore {
    public static let shared = TickerUrgencyStore()

    public nonisolated static let rulesKey = "minibox.ticker.urgencyRules"
    public nonisolated static let dndKey = "minibox.ticker.dndEnabled"

    public var rules: [TickerUrgencyRule] {
        didSet { saveRules() }
    }

    public var dndEnabled: Bool {
        didSet { defaults.set(dndEnabled, forKey: Self.dndKey) }
    }

    /// Lightweight in-memory signal so Calm Radar / HUD can jump Mission Control directly to "Ações".
    public var pendingWarRoomNeedsActionFilter: Bool = false

    private let defaults: UserDefaults

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults

        if let data = defaults.data(forKey: Self.rulesKey),
           let decoded = try? JSONDecoder().decode([TickerUrgencyRule].self, from: data),
           !decoded.isEmpty {
            self.rules = decoded
        } else {
            self.rules = Self.defaultRules
        }

        if defaults.object(forKey: Self.dndKey) != nil {
            self.dndEnabled = defaults.bool(forKey: Self.dndKey)
        } else {
            self.dndEnabled = false
        }
    }

    public static var defaultRules: [TickerUrgencyRule] {
        [
            TickerUrgencyRule(
                name: "Aprovações",
                matchKind: .template,
                matchValue: "approval",
                sound: .glass,
                wakeHUD: true,
                promoteToFocus: true,
                isEnabled: true
            ),
            TickerUrgencyRule(
                name: "Decisões / Perguntas",
                matchKind: .template,
                matchValue: "decision",
                sound: .pop,
                wakeHUD: true,
                promoteToFocus: true,
                isEnabled: true
            ),
            TickerUrgencyRule(
                name: "Crítico (Breaking)",
                matchKind: .priority,
                matchValue: "breaking",
                sound: .hero,
                wakeHUD: true,
                promoteToFocus: true,
                isEnabled: true
            ),
            TickerUrgencyRule(
                name: "Urgente",
                matchKind: .priority,
                matchValue: "urgent",
                sound: .ping,
                wakeHUD: true,
                promoteToFocus: true,
                isEnabled: true
            ),
            TickerUrgencyRule(
                name: "Informativo (Normal)",
                matchKind: .priority,
                matchValue: "normal",
                sound: .none,
                wakeHUD: false,
                promoteToFocus: false,
                isEnabled: true
            )
        ]
    }

    public func evaluate(
        _ item: TickerItem,
        mutedChannels: Set<String> = []
    ) -> TickerUrgencyDecision {
        if dndEnabled {
            return .silent
        }
        let normalizedChannel = TickerItem.normalizeChannel(item.channel)
        if mutedChannels.contains(normalizedChannel) {
            return .silent
        }

        // Stable specificity sort: template -> messageType -> channel -> priority
        let orderedRules = rules.enumerated()
            .filter(\.element.isEnabled)
            .sorted { lhs, rhs in
                if lhs.element.matchKind.specificityRank != rhs.element.matchKind.specificityRank {
                    return lhs.element.matchKind.specificityRank < rhs.element.matchKind.specificityRank
                }
                return lhs.offset < rhs.offset
            }
            .map(\.element)

        for rule in orderedRules where rule.matches(item) {
            return TickerUrgencyDecision(
                matchedRuleName: rule.name,
                sound: rule.sound,
                wakeHUD: rule.wakeHUD,
                promoteToFocus: rule.promoteToFocus
            )
        }

        return .silent
    }

    public func addRule(_ rule: TickerUrgencyRule) {
        rules.insert(rule, at: 0)
    }

    public func updateRule(_ rule: TickerUrgencyRule) {
        guard let idx = rules.firstIndex(where: { $0.id == rule.id }) else { return }
        rules[idx] = rule
    }

    public func deleteRule(id: UUID) {
        rules.removeAll(where: { $0.id == id })
    }

    public func resetDefaults() {
        rules = Self.defaultRules
    }

    public func requestWarRoomNeedsActionFilter() {
        pendingWarRoomNeedsActionFilter = true
    }

    public func consumeWarRoomNeedsActionFilter() -> Bool {
        guard pendingWarRoomNeedsActionFilter else { return false }
        pendingWarRoomNeedsActionFilter = false
        return true
    }

    public func playSound(_ choice: TickerSoundChoice) {
        guard choice != .none else { return }
        guard !Self.isRunningTests && NSApp != nil else { return }
        NSSound(named: NSSound.Name(choice.rawValue))?.play()
    }

    @discardableResult
    public func handleIncomingItem(
        _ item: TickerItem,
        config: TickerConfigStore = .shared,
        onWakeHUD: (() -> Void)? = nil
    ) -> TickerUrgencyDecision {
        let decision = evaluate(item, mutedChannels: config.mutedChannels)
        if decision.sound != .none {
            playSound(decision.sound)
        }
        if decision.wakeHUD && config.autoShowOnIncoming {
            onWakeHUD?()
        }
        return decision
    }

    private func saveRules() {
        if let data = try? JSONEncoder().encode(rules) {
            defaults.set(data, forKey: Self.rulesKey)
        }
    }

    private nonisolated static var isRunningTests: Bool {
        let env = ProcessInfo.processInfo.environment
        let procName = ProcessInfo.processInfo.processName.lowercased()
        return env["XCTestConfigurationFilePath"] != nil
            || env["XCTestBundlePath"] != nil
            || procName.contains("xctest")
            || procName.contains("testing-helper")
            || procName.hasSuffix("packagetests")
    }
}
