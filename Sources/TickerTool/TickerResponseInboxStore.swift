import Foundation

struct TickerInboxResponseEntry: Codable, Sendable {
    let responseID: UUID
    let interactionID: String
    let itemID: UUID
    let ownerPrincipalID: String
    let responder: String?
    // Optional additions keep earlier flat inbox files decodable.
    var version: Int?
    var responderKind: String?
    var selectedVariantID: String?
    var visualPins: [TickerParsedVisualPin]?
    var decisionAnswers: [String: TickerDecisionItemAnswer]?
    var convertedDecisions: [TickerConvertedDecision]?
    var reroutedFrom: UUID?
    var redeliveryCount: Int?
    var lastRedeliveryAt: Date?
    var supersededBy: UUID?
    let actionID: String
    let actionLabel: String
    let note: String?
    let formValues: [String: String]
    let selectedOptionIDs: [String: [String]]
    let checkedIDs: [String: [String]]
    let respondedAt: Date
    let multiTurn: Bool
    var deliveredVia: String?
    var deliveredAt: Date?
    var acknowledgedAt: Date?
    var terminalAt: Date?
    var terminalPhase: String?
    var terminalDetail: String?

    init(itemID: UUID, interaction: TickerInteractionState, response: TickerUserResponse) {
        self.itemID = itemID
        interactionID = interaction.interactionID
        ownerPrincipalID = interaction.ownerPrincipalID
        multiTurn = interaction.multiTurn
        responseID = response.id
        version = 1
        responder = response.responder
        responderKind = response.responderKind
        selectedVariantID = response.selectedVariantID
        visualPins = response.visualPins
        decisionAnswers = response.decisionAnswers
        convertedDecisions = response.convertedDecisions.isEmpty ? nil : response.convertedDecisions
        redeliveryCount = interaction.redeliveryCount
        actionID = response.actionID
        actionLabel = response.actionLabel
        note = response.inputText
        formValues = response.formValues
        selectedOptionIDs = response.selectedChoices
        checkedIDs = response.checkedIDs
        respondedAt = response.respondedAt
        deliveredVia = interaction.deliveredVia
        deliveredAt = interaction.deliveredToAgentAt
    }

    var readyAt: Date {
        (lastRedeliveryAt ?? deliveredAt)?.addingTimeInterval(30) ?? .distantPast
    }

    var pending: Bool { acknowledgedAt == nil && supersededBy == nil }

    func response(id: UUID) -> TickerUserResponse {
        .init(id: id, actionID: actionID, actionLabel: actionLabel, inputText: note, formValues: formValues,
              checkedIDs: checkedIDs, selectedChoices: selectedOptionIDs, selectedVariantID: selectedVariantID,
              visualPins: visualPins ?? [], decisionAnswers: decisionAnswers ?? [:],
              convertedDecisions: convertedDecisions ?? [], respondedAt: respondedAt,
              responder: responder ?? "Tiago", responderKind: responderKind ?? "human")
    }

    mutating func acknowledge(phase: String, detail: String?, at date: Date) {
        acknowledgedAt = acknowledgedAt ?? date
        if phase != "received" {
            terminalAt = terminalAt ?? date
            terminalPhase = phase
            terminalDetail = detail
        }
    }

    func dictionary(canReply: Bool) -> [String: Any] {
        var payload: [String: Any] = [
            "response_id": responseID.uuidString, "interaction_id": interactionID,
            "item_id": itemID.uuidString, "owner_principal_id": ownerPrincipalID,
            "action_id": actionID, "action_label": actionLabel, "form_values": formValues,
            "selected_option_ids": selectedOptionIDs, "checked_ids": checkedIDs,
            "responded_at": TickerInteractionRuntime.iso8601String(from: respondedAt), "multi_turn": multiTurn
        ]
        payload.merge(response(id: responseID).toDictionary()) { _, new in new }
        payload["response_version"] = version ?? 0
        payload["rerouted_from"] = reroutedFrom?.uuidString
        payload["superseded_by"] = supersededBy?.uuidString
        payload["redelivery_count"] = redeliveryCount ?? 0
        payload["note"] = note
        payload["delivered_via"] = deliveredVia
        payload["delivered_at"] = deliveredAt.map(TickerInteractionRuntime.iso8601String)
        payload["acknowledged_at"] = acknowledgedAt.map(TickerInteractionRuntime.iso8601String)
        payload["terminal_phase"] = terminalPhase
        payload["terminal_detail"] = terminalDetail
        let phase = terminalPhase ?? (acknowledgedAt == nil ? nil : "received")
        return payload.merging(TickerProtocolContract.guidance(
            interactionID: interactionID, itemID: itemID, status: .responded,
            responseID: responseID, phase: phase, multiTurn: multiTurn && canReply,
            needsContext: canReply && actionID == TickerCardAction.needMoreContext.id
        )) { _, new in new }
    }
}

/// Main-actor read/modify/write keeps separate brokers for the same board in sync.
/// File order is commit order, including when timestamps coincide.
@MainActor
struct TickerResponseInboxStore {
    let url: URL
    private let board: TickerStore

    init(board: TickerStore) {
        self.board = board
        let basename = board.storageURL.deletingPathExtension().lastPathComponent
        let name = basename == "ticker-board" ? "ticker" : board.storageURL.lastPathComponent
        url = board.storageURL.deletingLastPathComponent().appendingPathComponent("\(name)-response-inbox.json")
    }

    private func load() throws -> [TickerInboxResponseEntry] {
        do {
            return try JSONDecoder().decode([TickerInboxResponseEntry].self, from: Data(contentsOf: url))
        } catch CocoaError.fileReadNoSuchFile {
            return []
        }
    }

    private func save(_ entries: [TickerInboxResponseEntry]) throws {
        try JSONEncoder().encode(entries).write(to: url, options: .atomic)
    }

    func entries(for principal: TickerAuthenticatedPrincipal) throws -> [TickerInboxResponseEntry] { try entries(owner: principal.id) }
    func entries(owner: String) throws -> [TickerInboxResponseEntry] { try load().filter { $0.ownerPrincipalID == owner } }

    func contains(_ responseID: String, itemID: UUID) -> Bool {
        let id = UUID(uuidString: responseID)
        return (try? load().contains { $0.responseID == id && $0.itemID == itemID }) == true
    }

    /// Repair the board-first crash window, including receipts saved just before a restart.
    func reconcile() throws {
        var entries = try load()
        var changed = false
        for item in board.items + board.archivedItems where item.streamID == nil {
            guard let state = item.interaction, let response = state.response else { continue }
            let index = entries.firstIndex { $0.responseID == response.id }
            var entry = index.map { entries[$0] } ?? .init(itemID: item.id, interaction: state, response: response)
            guard entry.itemID == item.id, entry.ownerPrincipalID == state.ownerPrincipalID else { continue }
            if entry.version == nil {
                entry.version = 1
                entry.responderKind = state.threadMessages.last(where: { $0.id == response.id })?.role == .agent
                    ? "agent" : response.responderKind
                entry.selectedVariantID = response.selectedVariantID
                entry.visualPins = response.visualPins
                entry.decisionAnswers = response.decisionAnswers
                entry.convertedDecisions = response.convertedDecisions.isEmpty ? nil : response.convertedDecisions
                changed = true
            }
            // Transport writes the inbox first. Restore the board only for this exact revision.
            if (entry.deliveredAt != nil && state.deliveredToAgentAt == nil) ||
                (entry.acknowledgedAt != nil && !state.hasReceipt) || (entry.redeliveryCount ?? 0) > state.redeliveryCount {
                board.updateInteraction(interactionID: state.interactionID) { current in
                    guard current.response?.id == entry.responseID else { return }
                    current.deliveredToAgentAt = current.deliveredToAgentAt ?? entry.deliveredAt
                    current.deliveredVia = current.deliveredVia ?? entry.deliveredVia
                    current.redeliveryCount = max(current.redeliveryCount, entry.redeliveryCount ?? 0)
                    if !current.hasReceipt, let date = entry.acknowledgedAt {
                        current.agentReceipt = .init(phase: TickerAgentReceiptPhase.normalized(from: entry.terminalPhase) ?? .received,
                                                     declaredByAgent: true, detail: entry.terminalDetail, updatedAt: entry.terminalAt ?? date)
                        current.nextRecoveryAt = nil
                    }
                }
            }
            if entry.deliveredAt == nil, let delivered = state.deliveredToAgentAt {
                entry.deliveredAt = delivered
                entry.deliveredVia = state.deliveredVia
                changed = true
            }
            if state.hasReceipt, let receipt = state.agentReceipt,
               (entry.terminalPhase ?? (entry.acknowledgedAt == nil ? nil : "received")) != receipt.phase.rawValue {
                entry.acknowledge(phase: receipt.phase.rawValue, detail: receipt.detail, at: receipt.updatedAt)
                changed = true
            }
            if let index { entries[index] = entry } else { entries.append(entry); changed = true }
        }
        if changed {
            try save(entries)
            board.history.record(entries)
        }
    }

    func record(_ entry: TickerInboxResponseEntry, replacing previous: UUID? = nil, update: ((inout TickerInboxResponseEntry) -> Void)? = nil) throws {
        var entries = try load()
        if let previous, let i = entries.firstIndex(where: { $0.responseID == previous }) {
            entries[i].supersededBy = entry.responseID
        }
        if let index = entries.firstIndex(where: { $0.responseID == entry.responseID }) {
            guard entries[index].ownerPrincipalID == entry.ownerPrincipalID,
                  entries[index].itemID == entry.itemID,
                  entries[index].interactionID == entry.interactionID else { throw CocoaError(.fileWriteUnknown) }
            if let update { update(&entries[index]) } else { entries[index] = entry }
        } else {
            if entries.count >= 500 {
                let cutoff = Date().addingTimeInterval(-7 * 86400)
                // Only prune acknowledged or terminal entries — never silently discard an unacknowledged human answer.
                if let victim = entries.firstIndex(where: { $0.terminalPhase != nil && ($0.acknowledgedAt ?? .distantFuture) < cutoff })
                    ?? entries.firstIndex(where: { $0.terminalPhase != nil })
                    ?? entries.firstIndex(where: { $0.acknowledgedAt != nil }) {
                    entries.remove(at: victim)
                }
            }
            var newEntry = entry
            update?(&newEntry)
            entries.append(newEntry)
        }
        try save(entries)
        board.history.sync(board.items + board.archivedItems)
        board.history.record(entries.filter { $0.responseID == entry.responseID })
    }

    func markDelivered(_ ids: Set<UUID>, via: String, at date: Date, interactionID: String? = nil, retry: Bool = false) throws {
        var entries = try load()
        var changed = false
        for i in entries.indices where ids.contains(entries[i].responseID) {
            if let interactionID, entries[i].interactionID != interactionID { continue }
            if entries[i].deliveredAt == nil {
                entries[i].deliveredAt = date
                entries[i].deliveredVia = via
            } else {
                guard retry, entries[i].pending, entries[i].readyAt <= date else { continue }
                entries[i].redeliveryCount = (entries[i].redeliveryCount ?? 0) + 1
                entries[i].lastRedeliveryAt = date
            }
            changed = true
        }
        if changed {
            try save(entries)
            board.history.record(entries.filter { ids.contains($0.responseID) })
        }
    }

    /// Use the pre-reply state because a continued thread clears its current response.
    func acknowledge(item: TickerItem, phase: String, detail: String?, date: Date) throws {
        guard item.streamID == nil, let state = item.interaction, let response = state.response else { return }
        try record(.init(itemID: item.id, interaction: state, response: response)) {
            $0.acknowledge(phase: phase, detail: detail, at: date)
        }
    }

    static func diagnostics(_ entries: [TickerInboxResponseEntry]) -> [String: Any] {
        let latencies = entries.compactMap { entry in
            entry.acknowledgedAt.map { max(0, $0.timeIntervalSince(entry.respondedAt)) * 1000 }
        }
        var result: [String: Any] = [
            "pending_unacknowledged": entries.filter(\.pending).count,
            "confirmed_receipts": latencies.count,
            "terminal_completions": entries.filter { $0.terminalPhase == "completed" }.count,
            "terminal_failures": entries.filter { $0.terminalPhase == "failed" }.count,
            "average_ack_latency_ms": NSNull()
        ]
        if !latencies.isEmpty { result["average_ack_latency_ms"] = latencies.reduce(0, +) / Double(latencies.count) }
        return result
    }
}
