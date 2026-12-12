import Foundation
import MiniBoxCore
import Observation

extension TickerItem {
    // Only locally authored, non-interactive entries have no principal or provenance.
    var waitSource: String {
        authenticatedSource ?? interaction?.provenance ?? authenticatedPrincipalID ?? source
    }

    var waitOwner: String { authenticatedPrincipalID ?? interaction?.ownerPrincipalID ?? waitSource }
}

@MainActor @Observable
final class TickerReturnConditionEngine {
    enum Kind: String, Codable, CaseIterable {
        case anyUpdate = "Qualquer atualização"
        case agentResult = "Resultado do agente"
        case noPendingErrors = "Sem erros pendentes"
    }

    struct Matcher: Codable {
        var sourceContains = ""
        var channel = ""
        var dedupeKey = ""
        var linkedItemID: UUID?
        var requiredText = ""
        var revisionToken = ""
        var kind: Kind = .anyUpdate

        static let limit = 160
        var valid: Bool {
            !sourceContains.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
            [sourceContains, channel, dedupeKey, requiredText, revisionToken].allSatisfy { $0.count <= Self.limit }
        }

        func matches(_ event: TickerItem, items: [TickerItem], previous: TickerItem? = nil, explicitMessageType: Bool = false) -> Bool {
            guard valid, !event.isExpired(), event.streamID == nil,
                  event.waitSource.localizedCaseInsensitiveContains(sourceContains) || event.waitOwner == sourceContains,
                  channel.isEmpty || event.channel == TickerItem.normalizeChannel(channel),
                  dedupeKey.isEmpty || event.dedupeKey == dedupeKey,
                  linkedItemID == nil || event.id == linkedItemID else { return false }
            let evidence = event.contextEvidence
            guard requiredText.isEmpty || evidence.contains(requiredText),
                  revisionToken.isEmpty || evidence.split(whereSeparator: { !$0.isLetter && !$0.isNumber && !"-_.".contains($0) })
                    .contains(Substring(revisionToken)) else { return false }
            // A details-only edit or stale badge/receipt is not a fresh result or resolved error state.
            let changedResultContent = previous == nil || event.text != previous?.text ||
                event.fullContent != previous?.fullContent || event.interaction?.blocks != previous?.interaction?.blocks
            let changedBody = changedResultContent || event.details != previous?.details
            let newMessage = event.interaction?.threadMessages.last?.role == .agent &&
                event.interaction?.threadMessages.last?.id != previous?.interaction?.threadMessages.last?.id
            let phase = event.interaction?.agentReceipt?.phase
            let newPhase = phase != previous?.interaction?.agentReceipt?.phase
            let changedType = event.messageType != previous?.messageType
            let freshResult = changedResultContent || changedType
            let freshNoErrors = previous == nil || changedType || (explicitMessageType && changedResultContent)
            let newIncident = event.incidentStatus != previous?.incidentStatus
            switch kind {
            case .anyUpdate: return changedBody || changedType || newMessage || newPhase || newIncident
            case .agentResult:
                return (freshResult && (event.messageType == "result" || event.messageType == "agent_result")) ||
                    (newPhase && (phase == .completed || phase == .failed)) || newMessage
            case .noPendingErrors:
                guard (newIncident && event.incidentStatus == .resolved) || (newPhase && phase == .completed) ||
                      (freshNoErrors && event.messageType == "no_pending_errors") else { return false }
                return !items.contains { other in
                    other.streamID == nil && !other.isExpired() && other.waitOwner == event.waitOwner && other.channel == event.channel &&
                    (other.incidentStatus?.isActiveIncident == true || other.interaction?.agentReceipt?.phase == .failed ||
                     (other.messageType == "error" && other.incidentStatus != .resolved))
                }
            }
        }
    }

    struct Condition: Codable {
        let interactionID: String
        var createdAt: Date? = .now
        let round: UUID?
        let matcher: Matcher
        var trigger: MiniBoxContextReference?
        var triggerSource: String?

        func applies(to item: TickerItem) -> Bool {
            item.streamID == nil && item.hasPendingInteraction && !item.isExpired() &&
            interactionID == item.interaction?.interactionID && round == item.interaction?.threadMessages.last?.id
        }
    }

    private static let key = "minibox.ticker.returnConditions"
    private let defaults: UserDefaults?
    private var records: [UUID: Condition]

    init(defaults: UserDefaults?) {
        self.defaults = defaults
        let loaded = defaults?.data(forKey: Self.key).flatMap {
            try? JSONDecoder().decode([UUID: Condition].self, from: $0)
        } ?? [:]
        records = [:]
        for (id, var condition) in loaded where condition.matcher.valid && records.count < 64 {
            if condition.createdAt == nil { condition.createdAt = .now }
            records[id] = condition
        }
        if loaded.count != records.count || loaded.values.contains(where: { $0.createdAt == nil }) { persist() }
    }

    private func persist() {
        guard let defaults, let data = try? JSONEncoder().encode(records) else { return }
        defaults.set(data, forKey: Self.key)
    }

    func condition(for item: TickerItem) -> Condition? {
        guard let record = records[item.id], record.applies(to: item) else { return nil }
        return record
    }

    func isWaiting(_ item: TickerItem) -> Bool {
        guard let condition = condition(for: item) else { return false }
        return condition.trigger == nil
    }

    @discardableResult
    func wait(for item: TickerItem, matching matcher: Matcher) -> Bool {
        guard records.count < 64 || records[item.id] != nil,
              let interaction = item.interaction, matcher.valid, matcher.linkedItemID != item.id,
              item.streamID == nil, item.hasPendingInteraction, !item.isExpired() else { return false }
        records[item.id] = Condition(interactionID: interaction.interactionID,
                                     round: interaction.threadMessages.last?.id, matcher: matcher)
        persist()
        return true
    }

    func cancel(_ id: UUID) {
        if records.removeValue(forKey: id) != nil { persist() }
    }

    // Called only after a successful board write. Local reads, user actions and transport ACKs are not evidence.
    func reconcile(_ items: [TickerItem], event: TickerItem? = nil, previous: TickerItem? = nil,
                   explicitMessageType: Bool = false, decisions: TickerDecisionSession) {
        guard !records.isEmpty else { return }
        var changed = false
        for (id, condition) in records {
            guard let target = items.first(where: { $0.id == id }), condition.applies(to: target) else {
                records[id] = nil
                changed = true
                continue
            }
            guard condition.trigger == nil, let event, event.id != id,
                  let createdAt = condition.createdAt, event.updatedAt > createdAt,
                  condition.matcher.matches(event, items: items, previous: previous,
                                            explicitMessageType: explicitMessageType) else { continue }
            let reference = TickerContextSource(card: event).id
            records[id]?.trigger = reference
            records[id]?.triggerSource = event.waitSource
            decisions.draft(for: target).attach(reference)
            changed = true
        }
        if changed { persist() }
    }
}
