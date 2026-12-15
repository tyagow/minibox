import Foundation

// The one archive rule for every surface: the Mac Radar, the Mac's mobile hub and the iPhone.
//
// Archive is never blocked by a question. A card whose question can no longer be answered (it expired,
// it was answered, cancelled or superseded, or it arrived without any option to choose) archives at once.
// Only an open question that can still be answered asks for a confirmation first, because archiving it
// tells the waiting agent that nobody will answer. There is no "refuse" outcome: `MiniBoxArchiveVerdict`
// has no such case, so no caller can build the old "decide before archiving" dead end again.

/// What the card's question is at a given moment, as far as archiving is concerned.
public enum MiniBoxArchiveQuestion: String, CaseIterable, Equatable, Sendable {
    /// The card never asked anything.
    case none
    /// Open, in time and with at least one option to choose.
    case answerable
    /// The round timed out.
    case expired
    /// Answered, cancelled or superseded.
    case closed
    /// Still open on paper, but nothing can be chosen (zero actions, an empty decision sheet,
    /// or no option this device may send).
    case noOptions

    /// Only a question that can still be answered asks before archiving.
    public var needsConfirmation: Bool { self == .answerable }

    /// The state in words, shown beside Arquivar (STYLE_GUIDE §6.11). Nil when there is nothing to say.
    public var label: String? {
        switch self {
        case .none, .answerable: nil
        case .expired: "Expirou"
        case .closed: "Encerrada"
        case .noOptions: "Sem opções para escolher"
        }
    }
}

/// What Arquivar does. Deliberately without a "blocked" case.
public enum MiniBoxArchiveVerdict: Equatable, Sendable {
    /// Archive now (the phone still offers 5 s to undo).
    case archive
    /// Ask "Arquivar sem decidir?" first; on yes, archive and tell the agent.
    case confirmFirst
}

public enum MiniBoxArchivePolicy {
    /// The status a source reports for a card's round, reduced to what archiving needs.
    public enum RoundStatus: Equatable, Sendable {
        /// Pending or viewed.
        case open
        /// Timed out (reported, or past `expiresAt`).
        case expired
        /// Answered, cancelled or superseded.
        case closed

        /// Reads a wire or stored status ("pending", "viewed", "responded", "expired", "cancelled", "superseded").
        public init(raw: String) {
            switch raw.lowercased() {
            case "pending", "viewed", "open": self = .open
            case "expired", "timed_out", "timeout": self = .expired
            default: self = .closed
            }
        }
    }

    /// Classifies a card's question.
    /// - Parameters:
    ///   - status: the round's status, nil when the card never asked anything.
    ///   - expiresAt: the earliest deadline of the card or its round.
    ///   - optionCount: options the person looking at it could actually send. Zero makes an open round `noOptions`.
    public static func question(status: RoundStatus?, expiresAt: Date?, optionCount: Int,
                                now: Date) -> MiniBoxArchiveQuestion {
        guard let status else { return .none }
        switch status {
        case .expired: return .expired
        case .closed: return .closed
        case .open:
            if let expiresAt, expiresAt <= now { return .expired }
            return optionCount > 0 ? .answerable : .noOptions
        }
    }

    public static func verdict(for question: MiniBoxArchiveQuestion) -> MiniBoxArchiveVerdict {
        question.needsConfirmation ? .confirmFirst : .archive
    }

    /// The server-side check: archive goes through unless the question is still answerable and nobody confirmed.
    public static func allowsArchive(_ question: MiniBoxArchiveQuestion, confirmed: Bool) -> Bool {
        verdict(for: question) == .archive || confirmed
    }

    /// Options a decision sheet really offers: an empty sheet offers none, whatever actions came with it.
    public static func optionCount(actionCount: Int, decisionSheetItemCount: Int?) -> Int {
        guard let items = decisionSheetItemCount else { return actionCount }
        return items > 0 && actionCount > 0 ? items : 0
    }
}
