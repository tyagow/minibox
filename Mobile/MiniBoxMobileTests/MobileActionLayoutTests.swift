import Foundation
import Testing
@testable import MiniBoxMobile

// The decision band's layout rules and the archive question, without a view. Invented content only.

private func action(_ id: String, _ label: String, role: MobileActionRole = .secondary,
                    input: Bool = false) -> MobileRadarAction {
    MobileRadarAction(id: id, label: label, role: role, requiresHold: false, requiresEvidence: false, requiresInput: input)
}

private let publish = action("publish", "Publicar", role: .primary)
private let wait = action("wait", "Esperar")
private let later = action("later", "Adiar")
private let cancel = action("cancel", "Cancelar", role: .destructive)
private let split = action("split", "Dividir")
private let ask = action("ask", "Revisar")
private let comment = action("need_more_context", "Comentar", input: true)

/// iPhone SE (375 pt) and Pro Max (440 pt), minus the band's 14 pt side padding.
private let seWidth = 375.0 - 28
private let maxWidth = 440.0 - 28

struct MobileActionLayoutTests {
    @Test func twoChoicesSitSideBySideUnderTheirPrimary() {
        let layout = MobileActionLayout.make(actions: [wait, publish, comment], width: seWidth, textSize: .large)
        #expect(layout.primary == publish, "The Mac's primary leads, wherever it was in the list")
        #expect(layout.inline == [wait])
        #expect(layout.axis == .row)
        #expect(!layout.showsMore)
        #expect(layout.comment == comment, "Comentar is never one of the buttons")
    }

    @Test func fourChoicesFitInOneRowOnTheSmallestPhone() {
        let layout = MobileActionLayout.make(actions: [publish, wait, later, cancel, comment], width: seWidth, textSize: .large)
        #expect(layout.inline == [wait, later, cancel])
        #expect(layout.axis == .row)
        #expect(!layout.showsMore)
    }

    @Test func sixChoicesPutTheRestBehindMais() {
        let layout = MobileActionLayout.make(actions: [publish, wait, later, cancel, split, ask, comment],
                                             width: seWidth, textSize: .large)
        #expect(layout.primary == publish)
        // "Mais 4 opções" is words, not an icon: on the smallest phone it shares the row with one choice.
        #expect(layout.inline == [wait])
        #expect(layout.overflow == [later, cancel, split, ask])
        #expect(layout.moreLabel == "Mais 4 opções")
        #expect(layout.axis == .row)
        #expect(layout.inline.count + 1 <= MobileActionLayout.rowSlots, "Never more than three side by side")
    }

    @Test func longLabelsStackInsteadOfSqueezing() {
        let long = [publish, action("a", "Publicar só para a equipe"), action("b", "Esperar o próximo ciclo")]
        let small = MobileActionLayout.make(actions: long, width: seWidth, textSize: .large)
        #expect(small.axis == .stack)
        #expect(small.inline.count == 2 && !small.showsMore, "Up to three choices are always all shown")
        let shortSet = [publish, wait, later, cancel]
        #expect(MobileActionLayout.make(actions: shortSet, width: seWidth, textSize: .xxxLarge).axis == .grid,
                "The same labels that fit one row at Large take two columns at the largest non-accessibility size")
        #expect(MobileActionLayout.make(actions: [publish, wait], width: maxWidth, textSize: .xxxLarge).axis == .row)
    }

    @Test func wideScreenKeepsARowTheSmallScreenUsesTwoColumns() {
        let medium = [publish, action("a", "Reverter"), action("b", "Manter já"), action("c", "Pausar")]
        let se = MobileActionLayout.make(actions: medium, width: seWidth, textSize: .xLarge)
        let proMax = MobileActionLayout.make(actions: medium, width: maxWidth, textSize: .xLarge)
        #expect(se.axis == .grid && se.inline.count == 3)
        #expect(proMax.axis == .row && proMax.inline.count == 3)
    }

    @Test func manyLongerChoicesKeepOneRowWithOneChoiceAndMais() {
        let many = [publish, wait, action("a", "Adiar 1 dia"), action("b", "Só para a equipe"),
                    action("c", "Dividir em duas"), cancel]
        let layout = MobileActionLayout.make(actions: many, width: seWidth, textSize: .large)
        #expect(layout.axis == .row)
        #expect(layout.inline == [wait])
        #expect(layout.overflow.count == 4 && layout.moreLabel == "Mais 4 opções")
    }

    @Test(arguments: [MobileActionLayout.TextSize.accessibility1, .accessibility3, .accessibility5])
    func accessibilitySizesStackWithOneChoiceAndMais(size: MobileActionLayout.TextSize) {
        let two = MobileActionLayout.make(actions: [publish, wait, comment], width: seWidth, textSize: size)
        #expect(two.axis == .stack)
        #expect(two.inline == [wait] && !two.showsMore)
        let six = MobileActionLayout.make(actions: [publish, wait, later, cancel, split, ask], width: maxWidth, textSize: size)
        #expect(six.axis == .stack)
        #expect(six.inline.isEmpty)
        #expect(six.overflow == [wait, later, cancel, split, ask])
    }

    @Test(arguments: [MobileActionLayout.TextSize.xSmall, .large, .xLarge, .xxLarge, .xxxLarge])
    func everyRowLabelFitsOnOneLine(size: MobileActionLayout.TextSize) {
        let sets: [[MobileRadarAction]] = [
            [publish, wait], [publish, wait, later, cancel], [publish, wait, later, cancel, split, ask],
            [publish, action("a", "Publicar só para a equipe"), wait]
        ]
        for actions in sets {
            for width in [seWidth, maxWidth] {
                let layout = MobileActionLayout.make(actions: actions, width: width, textSize: size)
                let labels = layout.inline.map(\.label) + (layout.showsMore ? [layout.moreLabel] : [])
                switch layout.axis {
                case .row: #expect(MobileActionLayout.fitsInRow(labels, width: width, textSize: size), "\(labels) at \(width)")
                case .grid: #expect(MobileActionLayout.fitsInColumns(labels, width: width, textSize: size), "\(labels)")
                case .stack: #expect(layout.inline.count + (layout.showsMore ? 1 : 0) <= MobileActionLayout.visibleLimit)
                }
                #expect(layout.inline.count <= MobileActionLayout.visibleLimit, "Never more than three choices shown")
            }
        }
    }

    @Test func withoutAPrimaryTheFirstChoiceLeadsAndCommentStaysQuiet() {
        let reply = action("reply", "Pedir ajustes", input: true)
        let layout = MobileActionLayout.make(actions: [wait, later, reply], width: seWidth, textSize: .large)
        #expect(layout.primary == wait)
        #expect(layout.inline == [later])
        #expect(layout.comment == reply)
        #expect(MobileCommentField.placeholder(for: reply) == "Pedir ajustes…")
        #expect(MobileCommentField.placeholder(for: comment) == "Comentar…")
    }

    @Test func onlyCommentLeavesNoButtons() {
        let layout = MobileActionLayout.make(actions: [comment], width: seWidth, textSize: .large)
        #expect(layout.primary == nil && layout.inline.isEmpty && !layout.showsMore)
        #expect(layout.comment == comment)
    }
}

// MARK: - The archive question on the phone

private let now = Date(timeIntervalSince1970: 1_800_000_000)

private func decision(actions: [MobileRadarAction] = [publish, wait], pending: Bool = true, expiresIn: TimeInterval? = nil,
                      status: String? = nil, sheetItems: Int? = nil) -> MobileRadarCard {
    let id = UUID()
    let sheet = sheetItems.map { count in
        MobileDecisionSheet(title: "Decisões", summary: nil, preselectNormalRecommendations: true,
                            items: (0..<count).map { MobileDecisionItem(id: "D\($0)", title: "Item", recommendation: "Sim",
                                                                         meaning: nil, ifAccept: nil, ifOpposite: nil,
                                                                         acceptLabel: "Aceitar", oppositeLabel: "Recusar",
                                                                         isHighStakes: false, evidence: []) })
    }
    return MobileRadarCard(id: id, revision: "1", source: "Codex", title: "Publicar?", summary: nil,
                           createdAt: now, updatedAt: now, isPendingDecision: pending, interactionID: "int-\(id)",
                           roundID: "r", expiresAt: expiresIn.map { now.addingTimeInterval($0) }, actions: actions,
                           bodyDigest: nil, decisionSheet: sheet, visualMock: nil, receiptPhase: nil,
                           canArchive: true, isArchived: false, roundStatus: status)
}

struct MobileArchiveQuestionTests {
    @Test func openDecisionStaysADecisionThatAsksBeforeArchive() {
        let card = decision(expiresIn: 600)
        #expect(card.question(at: now) == .answerable)
        #expect(MobileThumbActions.band(for: card, now: now) == .decision)
        #expect(MobileThumbActions.archive(for: card) != nil)
        #expect(MobileThumbActions.archiveVerdict(for: card, now: now) == .confirmFirst)
    }

    @Test func expiredDecisionIsArchivableAndSaysExpirou() {
        for card in [decision(expiresIn: -1), decision(status: "expired")] {
            #expect(card.question(at: now) == .expired)
            #expect(card.question(at: now).label == "Expirou")
            #expect(!card.isAnswerable(at: now))
            #expect(MobileThumbActions.band(for: card, now: now) == .archive)
            #expect(MobileThumbActions.archiveVerdict(for: card, now: now) == .archive)
            #expect(MobileThumbActions.main(for: card, now: now).intent == .ask, "Swipe right asks, never reviews")
        }
    }

    @Test func decisionWithoutOptionsReadsAsAPlainCard() {
        let cards = [decision(actions: []), decision(pending: false, status: "pending"),
                     decision(sheetItems: 0), decision(actions: [], sheetItems: 3)]
        for card in cards {
            #expect(card.question(at: now) == .noOptions)
            #expect(MobileThumbActions.band(for: card, now: now) == .archive)
            #expect(MobileThumbActions.archiveVerdict(for: card, now: now) == .archive)
        }
    }

    @Test func answeredCancelledAndSupersededRoundsAreClosed() {
        for status in ["responded", "cancelled", "superseded"] {
            let card = decision(pending: false, status: status)
            #expect(card.question(at: now) == .closed)
            #expect(MobileThumbActions.archiveVerdict(for: card, now: now) == .archive)
        }
        #expect(decision(pending: false).question(at: now) == .closed, "Older Macs without a status")
    }

    @Test func confirmationFlagGoesOnlyWithRoundsThePhoneShowedOpen() {
        let open = decision()
        #expect(MobileRadarStore.archiveConfirmation(for: open, undo: MobileArchiveUndo(card: open, confirmed: true), now: now) == true)
        #expect(MobileRadarStore.archiveConfirmation(for: open, undo: MobileArchiveUndo(card: open), now: now) == nil)
        let expired = decision(expiresIn: -1)
        #expect(MobileRadarStore.archiveConfirmation(for: expired, undo: MobileArchiveUndo(card: expired), now: now) == true)
        let empty = decision(actions: [])
        #expect(MobileRadarStore.archiveConfirmation(for: empty, undo: MobileArchiveUndo(card: empty), now: now) == nil)
    }

    @Test func archivedCardsHaveNoArchiveAction() {
        let id = UUID()
        let card = MobileRadarCard(id: id, revision: "1", source: "Codex", title: "Antigo", summary: nil,
                                   createdAt: now, updatedAt: now, isPendingDecision: false, interactionID: nil,
                                   roundID: nil, expiresAt: nil, actions: [], bodyDigest: nil, decisionSheet: nil,
                                   visualMock: nil, receiptPhase: nil, canArchive: false, isArchived: true)
        #expect(MobileThumbActions.archive(for: card) == nil)
        #expect(MobileThumbActions.band(for: card, now: now) == .tools)
    }
}
