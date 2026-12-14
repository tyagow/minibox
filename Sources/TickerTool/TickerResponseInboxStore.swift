import Foundation

struct TickerInboxResponseEntry: Codable, Sendable {
    let responseID: UUID
    let interactionID: String
    let itemID: UUID
    let ownerPrincipalID: String
    let responder: String?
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
        responder = response.responder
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
        payload["responder"] = responder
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

    func record(_ entry: TickerInboxResponseEntry, update: ((inout TickerInboxResponseEntry) -> Void)? = nil) throws {
        var entries = try load()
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

    func markDelivered(_ ids: Set<UUID>, via: String, at date: Date, interactionID: String? = nil) throws {
        var entries = try load()
        var changed = false
        for i in entries.indices where ids.contains(entries[i].responseID) && entries[i].deliveredAt == nil {
            if let interactionID, entries[i].interactionID != interactionID { continue }
            entries[i].deliveredAt = date
            entries[i].deliveredVia = via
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
            "pending_unacknowledged": entries.count - latencies.count,
            "confirmed_receipts": latencies.count,
            "terminal_completions": entries.filter { $0.terminalPhase == "completed" }.count,
            "terminal_failures": entries.filter { $0.terminalPhase == "failed" }.count,
            "average_ack_latency_ms": NSNull()
        ]
        if !latencies.isEmpty { result["average_ack_latency_ms"] = latencies.reduce(0, +) / Double(latencies.count) }
        return result
    }
}
