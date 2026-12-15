import Foundation
import MiniBoxSharedCore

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
    /// Swipe left / the bar's archive slot. Every active card has one (`MiniBoxArchivePolicy`): a question that
    /// cannot be answered never blocks it, and an answerable round only asks "Arquivar sem decidir?" first.
    /// Nil only for a card already in the archive.
    public static func archive(for card: MobileRadarCard) -> MobileThumbAction? {
        guard card.canArchive, !card.isArchived else { return nil }
        return MobileThumbAction(label: "Arquivar", symbol: "archivebox.fill", intent: .archive)
    }

    /// What Arquivar does for this card now.
    public static func archiveVerdict(for card: MobileRadarCard, now: Date = .now) -> MiniBoxArchiveVerdict {
        MiniBoxArchivePolicy.verdict(for: card.question(at: now))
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

    /// What the open card's bottom band leads with (A · Manchete). The tools row always follows.
    public enum Band: Equatable, Sendable {
        /// The decision's choices on top; Arquivar stays in the tools and asks before it drops the question.
        case decision
        /// Nothing to decide (an update, an expired round, a round without options): Arquivar is the main button.
        case archive
        /// A card already in the archive: tools only.
        case tools
    }

    public static func band(for card: MobileRadarCard, now: Date = .now) -> Band {
        if card.isAnswerable(at: now), card.visualMock == nil {
            return .decision
        }
        return archive(for: card) == nil ? .tools : .archive
    }

    /// VoiceOver hint and notice for Arquivar, in words (STYLE_GUIDE §6.11).
    public static func archiveHint(for card: MobileRadarCard, now: Date = .now) -> String {
        if archive(for: card) == nil { return "Este item já está arquivado." }
        return archiveVerdict(for: card, now: now) == .confirmFirst
            ? "A decisão ainda está aberta: pede confirmação antes de arquivar."
            : "Arquiva e mostra Desfazer por 5 segundos"
    }

    /// The question of the confirmation shown before an answerable round is archived.
    public static let confirmTitle = "Arquivar sem decidir?"
    public static func confirmMessage(for card: MobileRadarCard) -> String {
        "\(card.source) fica sabendo que esta decisão foi arquivada sem resposta. Você pode restaurar o item depois."
    }
}

// MARK: - Undo window

/// The 5 s "Arquivado · Desfazer" window. Each archive gets its own token, so a late timer never commits a newer one.
public struct MobileArchiveUndo: Equatable, Sendable, Identifiable {
    public let id: UUID
    public let card: MobileRadarCard
    public let deadline: Date
    /// The person answered "Arquivar sem decidir?" with yes.
    public let confirmed: Bool

    public static let window: TimeInterval = 5

    public init(card: MobileRadarCard, now: Date = .now, window: TimeInterval = MobileArchiveUndo.window,
                confirmed: Bool = false) {
        id = UUID()
        self.card = card
        deadline = now.addingTimeInterval(window)
        self.confirmed = confirmed
    }

    public var message: String { "Arquivado" }
}
