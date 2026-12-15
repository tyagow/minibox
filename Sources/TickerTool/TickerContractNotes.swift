import Foundation

/// Notes MiniBox writes to an agent about the protocol, such as "send decision_sheet, not numbered prose".
/// They reach only that agent (ticker_inbox, ticker_wait, the listener), never Tiago's Radar, and never count as his
/// answer or approval. Memory only: at most one note per code and sender principal in 24 hours, delivered once.
struct TickerContractNoteBook: Sendable {
    struct Note: Equatable, Sendable {
        let id: UUID
        let principalID: String
        let code: String
        let message: String
        let capabilityID: String
        let examplePayload: String
        let itemID: UUID
        let createdAt: Date

        func toDictionary() -> [String: Any] {
            [
                "note_id": id.uuidString, "kind": "contract_note", "from": "minibox",
                "code": code, "message": message, "capability_id": capabilityID, "example_payload": examplePayload,
                "item_id": itemID.uuidString, "created_at": TickerInteractionRuntime.iso8601String(from: createdAt),
                "counts_as_answer": false,
                "guidance": "A protocol note from MiniBox, not a reply from Tiago. Nothing was approved. Nothing to acknowledge. "
                    + "Next time send template \"decision_sheet\" as in example_payload."
            ]
        }
    }

    static let window: TimeInterval = 24 * 60 * 60

    private var queued: [String: [Note]] = [:]
    /// When the last note of each code went to each principal, delivered or not.
    private var lastQueuedAt: [String: Date] = [:]

    /// Queues the note unless this principal already got one with this code in the last 24 hours.
    @discardableResult
    mutating func queue(_ warning: PassiveDecisionWarning, principalID: String, itemID: UUID, now: Date = Date()) -> Note? {
        let key = principalID + "\u{1F}" + warning.code
        if let last = lastQueuedAt[key], now.timeIntervalSince(last) < Self.window { return nil }
        lastQueuedAt[key] = now
        let note = Note(id: UUID(), principalID: principalID, code: warning.code, message: warning.message,
                        capabilityID: warning.capabilityID, examplePayload: warning.examplePayload,
                        itemID: itemID, createdAt: now)
        queued[principalID, default: []].append(note)
        return note
    }

    func pending(for principalID: String) -> [Note] { queued[principalID] ?? [] }

    /// Called after the transport delivered them. A failed send keeps them for the next read.
    mutating func markDelivered(_ ids: Set<UUID>, principalID: String) {
        queued[principalID]?.removeAll { ids.contains($0.id) }
        if queued[principalID]?.isEmpty == true { queued[principalID] = nil }
    }
}
