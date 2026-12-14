import Foundation

// One-thumb actions for a Radar item: what a swipe, the open card's bottom bar and a notification offer.
// Foundation only, so the rules are tested without a view.
//
// Safety (plan §4): no swipe and no notification commits a decision. The main action of an open decision
// opens its review with that choice; the hold, proof and Face ID gates still apply there.

public enum MobileThumbIntent: Equatable, Sendable {
    /// Archive now, with 5 s to undo.
    case archive
    /// Open the review of a decision. `actionID` preselects one choice; nil shows all of them.
    case review(actionID: String?)
    /// Open the card itself (decision sheets and visual mocks are answered inside the card).
    case open
    /// Ask the private AI about the item.
    case ask
}

public struct MobileThumbAction: Equatable, Sendable {
    public let label: String
    public let symbol: String
    public let intent: MobileThumbIntent
}

public enum MobileThumbActions {
    /// Swipe left / the bar's archive slot. Nil when the Mac would refuse: open decisions stay until answered.
    public static func archive(for card: MobileRadarCard) -> MobileThumbAction? {
        guard card.canArchive, !card.isPendingDecision else { return nil }
        return MobileThumbAction(label: "Arquivar", symbol: "archivebox.fill", intent: .archive)
    }

    /// Swipe right: the decision's main choice, otherwise "Perguntar".
    public static func main(for card: MobileRadarCard, now: Date = .now) -> MobileThumbAction {
        guard card.isAnswerable(at: now) else {
            return MobileThumbAction(label: "Perguntar", symbol: "bubble.left.and.text.bubble.right.fill", intent: .ask)
        }
        if card.decisionSheet != nil || card.visualMock != nil {
            return MobileThumbAction(label: "Revisar", symbol: "checklist", intent: .open)
        }
        guard let action = primaryChoice(of: card) else {
            return MobileThumbAction(label: "Responder", symbol: "arrowshape.turn.up.left.fill", intent: .review(actionID: nil))
        }
        let symbol = action.requiresInput ? "arrowshape.turn.up.left.fill" : "checkmark.circle.fill"
        return MobileThumbAction(label: action.label, symbol: symbol, intent: .review(actionID: action.id))
    }

    /// The choice the Mac marked primary, else the first one.
    public static func primaryChoice(of card: MobileRadarCard) -> MobileRadarAction? {
        card.actions.first { $0.role == .primary } ?? card.actions.first
    }

    /// Why the archive slot is empty, said in words (STYLE_GUIDE §6.11).
    /// What the open card's bottom band leads with (A · Manchete). The tools row always follows.
    public enum Band: Equatable, Sendable {
        /// The decision's choices on top; Arquivar stays in the tools, dimmed, and explains.
        case decision
        /// Nothing to decide: Arquivar is the main button on top.
        case archive
        /// Neither applies (an expired round, a card the Mac will not archive): tools only.
        case tools
    }

    public static func band(for card: MobileRadarCard, now: Date = .now) -> Band {
        if card.isAnswerable(at: now), card.visualMock == nil, card.decisionSheet != nil || !card.actions.isEmpty {
            return .decision
        }
        return archive(for: card) == nil ? .tools : .archive
    }

    public static func archiveRefusal(for card: MobileRadarCard) -> String {
        card.isPendingDecision ? "Decida antes de arquivar. Decisões abertas ficam no Radar." : "Este item não pode ser arquivado."
    }
}

// MARK: - Undo window

/// The 5 s "Arquivado · Desfazer" window. Each archive gets its own token, so a late timer never commits a newer one.
public struct MobileArchiveUndo: Equatable, Sendable, Identifiable {
    public let id: UUID
    public let card: MobileRadarCard
    public let deadline: Date

    public static let window: TimeInterval = 5

    public init(card: MobileRadarCard, now: Date = .now, window: TimeInterval = MobileArchiveUndo.window) {
        id = UUID()
        self.card = card
        deadline = now.addingTimeInterval(window)
    }

    public var message: String { "Arquivado" }
}
