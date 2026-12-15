import Foundation
import MiniBoxCore

// The Mac side of `MiniBoxArchivePolicy` (MiniBoxSharedCore): the Radar, its batch archive and the mobile hub
// read the same answer, so a card that cannot be answered any more is archivable everywhere.

extension TickerItem {
    /// The round's status for archiving: nil when the card never asked anything.
    var archiveRoundStatus: MiniBoxArchivePolicy.RoundStatus? {
        guard let interaction else { return nil }
        if interaction.status.isOpen { return .open }
        return interaction.status == .expired ? .expired : .closed
    }

    /// The earliest deadline of the card or its round.
    var archiveDeadline: Date? {
        [isPinned ? nil : expiresAt, interaction?.expiresAt].compactMap { $0 }.min()
    }

    /// Options the Mac itself could send for this card.
    var archiveOptionCount: Int {
        guard let interaction else { return 0 }
        // A remote stream without actions has nothing to answer (see `isAnswerablePendingInteraction`).
        let actions = streamID != nil && interaction.actions.isEmpty ? 0 : interaction.actions.count
        return MiniBoxArchivePolicy.optionCount(actionCount: actions,
                                                decisionSheetItemCount: interaction.decisionSheet?.items.count)
    }

    /// What Arquivar means for this card now. `optionCount` overrides the Mac's own count
    /// (the mobile hub passes what one device may send).
    func archiveQuestion(now: Date = Date(), optionCount: Int? = nil) -> MiniBoxArchiveQuestion {
        MiniBoxArchivePolicy.question(status: archiveRoundStatus, expiresAt: archiveDeadline,
                                      optionCount: optionCount ?? archiveOptionCount, now: now)
    }
}
