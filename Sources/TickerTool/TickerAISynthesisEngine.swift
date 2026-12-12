import CryptoKit
import Foundation
import MiniBoxCore
import Observation

// Compatibility for saved Pulse briefs. Live refinement belongs to TickerAILayerEngine.

public struct TickerPulseGroup: Identifiable, Codable, Equatable, Sendable {
    public let id: String
    public let title: String
    public let itemIDs: [UUID]

    public init(id: String, title: String, itemIDs: [UUID]) {
        let cleanedID = id.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanedTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        self.id = cleanedID.isEmpty ? TickerInteractionRuntime.slugify(cleanedTitle, fallback: "group") : cleanedID
        self.title = cleanedTitle.isEmpty ? self.id : cleanedTitle
        self.itemIDs = itemIDs
    }
}

public struct TickerPulseBrief: Codable, Equatable, Sendable {
    public var headline: String
    public var humanSummary: String
    public var recommendedAction: String?
    public var focusItemIDs: [UUID]
    public var groupedNoiseSummary: String?
    public var decisionGroups: [TickerPulseGroup]
    public var pendingDecisionCount: Int
    public var contentHash: String
    public var isAIGenerated: Bool
    public var generatedAt: Date

    public init(
        headline: String,
        humanSummary: String,
        recommendedAction: String? = nil,
        focusItemIDs: [UUID] = [],
        groupedNoiseSummary: String? = nil,
        decisionGroups: [TickerPulseGroup] = [],
        pendingDecisionCount: Int = 0,
        contentHash: String = "",
        isAIGenerated: Bool = false,
        generatedAt: Date = Date()
    ) {
        self.headline = headline.trimmingCharacters(in: .whitespacesAndNewlines)
        self.humanSummary = humanSummary.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanedAction = recommendedAction?.trimmingCharacters(in: .whitespacesAndNewlines)
        self.recommendedAction = (cleanedAction?.isEmpty == false) ? cleanedAction : nil
        self.focusItemIDs = focusItemIDs
        let cleanedNoise = groupedNoiseSummary?.trimmingCharacters(in: .whitespacesAndNewlines)
        self.groupedNoiseSummary = (cleanedNoise?.isEmpty == false) ? cleanedNoise : nil
        self.decisionGroups = decisionGroups
        self.pendingDecisionCount = max(0, pendingDecisionCount)
        self.contentHash = contentHash
        self.isAIGenerated = isAIGenerated
        self.generatedAt = generatedAt
    }

    private enum CodingKeys: String, CodingKey {
        case headline
        case humanSummary
        case recommendedAction
        case focusItemIDs
        case groupedNoiseSummary
        case decisionGroups
        case pendingDecisionCount
        case contentHash
        case isAIGenerated
        case generatedAt
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.headline = try c.decodeIfPresent(String.self, forKey: .headline) ?? ""
        self.humanSummary = try c.decodeIfPresent(String.self, forKey: .humanSummary) ?? ""
        self.recommendedAction = try c.decodeIfPresent(String.self, forKey: .recommendedAction)
        self.focusItemIDs = try c.decodeIfPresent([UUID].self, forKey: .focusItemIDs) ?? []
        self.groupedNoiseSummary = try c.decodeIfPresent(String.self, forKey: .groupedNoiseSummary)
        self.decisionGroups = try c.decodeIfPresent([TickerPulseGroup].self, forKey: .decisionGroups) ?? []
        self.pendingDecisionCount = try c.decodeIfPresent(Int.self, forKey: .pendingDecisionCount) ?? 0
        self.contentHash = try c.decodeIfPresent(String.self, forKey: .contentHash) ?? ""
        self.isAIGenerated = try c.decodeIfPresent(Bool.self, forKey: .isAIGenerated) ?? false
        self.generatedAt = try c.decodeIfPresent(Date.self, forKey: .generatedAt) ?? Date()
    }
}

@MainActor
@Observable
public final class TickerAISynthesisStore {
    public static let shared = TickerAISynthesisStore()

    public nonisolated static let enabledKey = TickerDefaultsKey.aiSynthesisEnabled

    public var isEnabled: Bool {
        didSet {
            defaults.set(isEnabled, forKey: Self.enabledKey)
        }
    }

    public private(set) var currentBrief: TickerPulseBrief?
    private let defaults: UserDefaults

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        if defaults.object(forKey: Self.enabledKey) != nil {
            self.isEnabled = defaults.bool(forKey: Self.enabledKey)
        } else {
            self.isEnabled = true
        }
    }

    // MARK: - Deterministic SHA-256 Fingerprint

    public nonisolated static func computeContentHash(for items: [TickerItem]) -> String {
        let fingerprint = items.map { item in
            let status = item.incidentStatus?.rawValue ?? ""
            let ixID = item.interaction?.interactionID ?? ""
            let ixStatus = item.interaction?.effectiveStatus.rawValue ?? ""
            let pending = item.hasPendingInteraction ? "1" : "0"
            return "\(item.id.uuidString)|\(item.priority.rawValue)|\(status)|\(item.isRead ? "1" : "0")|\(pending)|\(ixID)|\(ixStatus)|\(item.text)|\(item.details ?? "")"
        }.joined(separator: "\n")

        let digest = SHA256.hash(data: Data(fingerprint.utf8))
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    public func deterministicBrief(for items: [TickerItem]) -> TickerPulseBrief {
        let pending = items.filter(\.hasPendingInteraction).sorted(by: Self.focusSort)
        let alerts = items.filter { !$0.hasPendingInteraction && Self.isFocusSignal($0) }.sorted(by: Self.focusSort)
        let focus = pending + alerts.prefix(max(0, 3 - pending.count))
        let noise = items.count - focus.count
        let headline: String
        if !pending.isEmpty {
            headline = pending.count == 1 ? "1 decisão pendente" : "\(pending.count) decisões pendentes"
        } else {
            headline = focus.isEmpty ? "Tudo tranquilo no radar." : "Alertas prioritários"
        }
        let summary = focus.prefix(2).map {
            "#\($0.channel) · \(TickerAILayerEngine.humanizeHeadline($0.text).prefix(110))"
        }.joined(separator: "\n")
        return TickerPulseBrief(
            headline: headline,
            humanSummary: summary.isEmpty ? "Nenhuma ação pendente." : summary,
            recommendedAction: focus.first.map { "Revise #\($0.channel)." },
            focusItemIDs: focus.map(\.id),
            groupedNoiseSummary: noise > 0 ? "\(noise) registros agrupados" : nil,
            decisionGroups: Self.buildDecisionGroups(from: pending),
            pendingDecisionCount: pending.count,
            contentHash: Self.computeContentHash(for: items)
        )
    }

    public func refreshIfNeeded(for items: [TickerItem], force: Bool = false) {
        if force || currentBrief?.contentHash != Self.computeContentHash(for: items) {
            currentBrief = deterministicBrief(for: items)
        }
    }

    public nonisolated static func parseAISynthesisJSON(
        _ raw: String,
        fallback: TickerPulseBrief
    ) -> TickerPulseBrief? {
        let cleaned = MiniBoxAIRunner.stripThinkBlocks(raw)
        guard let start = cleaned.firstIndex(of: "{"), let end = cleaned.lastIndex(of: "}"), start < end,
              let dict = try? JSONSerialization.jsonObject(with: Data(cleaned[start...end].utf8)) as? [String: Any]
        else { return nil }

        let parsedHeadline = nonEmpty(dict["headline"]) ?? nonEmpty(dict["manchete"])
        let parsedSummary = nonEmpty(dict["human_summary"])
            ?? nonEmpty(dict["humanSummary"])
            ?? nonEmpty(dict["summary"])
            ?? nonEmpty(dict["resumo"])
        let parsedAction = nonEmpty(dict["recommended_action"])
            ?? nonEmpty(dict["recommendedAction"])
            ?? nonEmpty(dict["acao_recomendada"])
        let parsedNoise = nonEmpty(dict["grouped_noise_summary"])
            ?? nonEmpty(dict["groupedNoiseSummary"])
            ?? nonEmpty(dict["noise_summary"])

        guard parsedHeadline != nil || parsedSummary != nil else {
            return nil
        }

        let resolvedGroups = parseValidatedDecisionGroups(
            from: dict["groups"] ?? dict["decision_groups"] ?? dict["decisionGroups"],
            fallback: fallback
        )

        return TickerPulseBrief(
            headline: parsedHeadline.map { TickerAILayerEngine.humanizeHeadline($0) } ?? fallback.headline,
            humanSummary: parsedSummary ?? fallback.humanSummary,
            recommendedAction: parsedAction ?? fallback.recommendedAction,
            focusItemIDs: fallback.focusItemIDs,
            groupedNoiseSummary: parsedNoise ?? fallback.groupedNoiseSummary,
            decisionGroups: resolvedGroups,
            pendingDecisionCount: fallback.pendingDecisionCount,
            contentHash: fallback.contentHash,
            isAIGenerated: true,
            generatedAt: Date()
        )
    }

    private nonisolated static func focusSort(_ lhs: TickerItem, _ rhs: TickerItem) -> Bool {
        if lhs.hasPendingInteraction != rhs.hasPendingInteraction {
            return lhs.hasPendingInteraction
        }
        if lhs.isPinned != rhs.isPinned {
            return lhs.isPinned
        }
        if lhs.priority.sortRank != rhs.priority.sortRank {
            return lhs.priority.sortRank < rhs.priority.sortRank
        }
        return lhs.updatedAt > rhs.updatedAt
    }

    private nonisolated static func buildDecisionGroups(from pendingItems: [TickerItem]) -> [TickerPulseGroup] {
        guard !pendingItems.isEmpty else { return [] }
        var orderedKeys: [String] = []
        var grouped: [String: [UUID]] = [:]

        for item in pendingItems {
            let slug = TickerItem.normalizeChannel(item.channel)
            if grouped[slug] == nil {
                orderedKeys.append(slug)
            }
            grouped[slug, default: []].append(item.id)
        }

        return orderedKeys.compactMap { slug in
            guard let ids = grouped[slug], !ids.isEmpty else { return nil }
            return TickerPulseGroup(
                id: "topic-\(slug)",
                title: "#\(slug)",
                itemIDs: ids
            )
        }
    }

    private nonisolated static func parseValidatedDecisionGroups(
        from raw: Any?,
        fallback: TickerPulseBrief
    ) -> [TickerPulseGroup] {
        let authoritativeOrder: [UUID] = {
            let fromFallbackGroups = fallback.decisionGroups.flatMap(\.itemIDs)
            if !fromFallbackGroups.isEmpty {
                return fromFallbackGroups
            }
            if fallback.pendingDecisionCount > 0 {
                return Array(fallback.focusItemIDs.prefix(fallback.pendingDecisionCount))
            }
            return []
        }()

        guard !authoritativeOrder.isEmpty,
              let rawArray = raw as? [[String: Any]],
              !rawArray.isEmpty else {
            return fallback.decisionGroups
        }

        let validIDs = Set(authoritativeOrder)
        var claimed = Set<UUID>()
        var parsedGroups: [TickerPulseGroup] = []

        for (index, entry) in rawArray.enumerated() {
            let title = nonEmpty(entry["title"])
                ?? nonEmpty(entry["name"])
                ?? nonEmpty(entry["topic"])
            let rawIDList = (entry["item_ids"] as? [Any])
                ?? (entry["itemIDs"] as? [Any])
                ?? (entry["items"] as? [Any])
                ?? []

            var groupUUIDs: [UUID] = []
            for rawItemID in rawIDList {
                guard let idStr = rawItemID as? String,
                      let uuid = UUID(uuidString: idStr.trimmingCharacters(in: .whitespacesAndNewlines)),
                      validIDs.contains(uuid),
                      claimed.insert(uuid).inserted else {
                    continue
                }
                groupUUIDs.append(uuid)
            }

            guard !groupUUIDs.isEmpty else { continue }
            let resolvedTitle = title ?? "Decisões \(index + 1)"
            let explicitID = nonEmpty(entry["id"])
                ?? TickerInteractionRuntime.slugify(resolvedTitle, fallback: "group_\(index + 1)")
            parsedGroups.append(TickerPulseGroup(id: explicitID, title: resolvedTitle, itemIDs: groupUUIDs))
        }

        guard !parsedGroups.isEmpty else {
            return fallback.decisionGroups
        }

        let ungrouped = authoritativeOrder.filter { !claimed.contains($0) }
        if !ungrouped.isEmpty {
            parsedGroups.append(
                TickerPulseGroup(
                    id: "other-decisions",
                    title: "Outras decisões",
                    itemIDs: ungrouped
                )
            )
        }

        return parsedGroups
    }

    private nonisolated static func isContainedOrResolved(_ item: TickerItem) -> Bool {
        if item.hasPendingInteraction {
            return false
        }
        if let status = item.incidentStatus, (status == .blocked || status == .resolved) {
            return true
        }
        if let ixStatus = item.interaction?.effectiveStatus, ixStatus.isTerminal {
            return true
        }
        let lower = item.text.lowercased()
        let containedMarkers = [
            "[contained]",
            "[resolved]",
            "[mitigated]",
            "[blocked]",
            "auto-blocked",
            "auto blocked",
            "já contido",
            "contido",
            "resolvido",
            "mitigated"
        ]
        return containedMarkers.contains(where: { lower.contains($0) })
    }

    private nonisolated static func isFocusSignal(_ item: TickerItem) -> Bool {
        if item.hasPendingInteraction {
            return true
        }
        if isContainedOrResolved(item) {
            return false
        }
        let upper = item.text.uppercased()
        if upper.contains("[NEEDS DECISION]") || upper.contains("NEEDS DECISION") || upper.contains("ACTION REQUIRED") {
            return true
        }
        if item.priority == .breaking {
            return true
        }
        if item.priority == .urgent && !item.isRead {
            return true
        }
        if let status = item.incidentStatus, (status == .detected || status == .investigating) && !item.isRead {
            return true
        }
        return false
    }

    private nonisolated static func nonEmpty(_ value: Any?) -> String? {
        guard let str = value as? String else { return nil }
        let trimmed = str.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }
}
