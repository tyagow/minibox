import Foundation
import MiniBoxCore
import Testing
@testable import TickerTool

@Suite("Archive decision policy")
struct ArchiveDecisionPolicyTests {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    @Test("Only an open round with options in time asks for confirmation; nothing is ever refused")
    func classification() {
        let past = now.addingTimeInterval(-1)
        let future = now.addingTimeInterval(600)
        let cases: [(MiniBoxArchivePolicy.RoundStatus?, Date?, Int, MiniBoxArchiveQuestion)] = [
            (nil, nil, 3, .none),
            (.open, nil, 2, .answerable),
            (.open, future, 1, .answerable),
            (.open, past, 2, .expired),
            (.open, now, 2, .expired),
            (.expired, future, 2, .expired),
            (.closed, nil, 2, .closed),
            (.closed, past, 2, .closed),
            (.open, nil, 0, .noOptions),
            (.open, past, 0, .expired),
        ]
        for (status, deadline, options, expected) in cases {
            let question = MiniBoxArchivePolicy.question(status: status, expiresAt: deadline, optionCount: options, now: now)
            #expect(question == expected, "\(String(describing: status)) \(String(describing: deadline)) \(options)")
        }
        for question in MiniBoxArchiveQuestion.allCases {
            #expect(MiniBoxArchivePolicy.allowsArchive(question, confirmed: true))
            #expect(MiniBoxArchivePolicy.allowsArchive(question, confirmed: false) == !question.needsConfirmation)
            #expect(MiniBoxArchivePolicy.verdict(for: question) == (question == .answerable ? .confirmFirst : .archive))
        }
    }

    @Test("Wire statuses map to the three round states")
    func rawStatuses() {
        #expect(MiniBoxArchivePolicy.RoundStatus(raw: "pending") == .open)
        #expect(MiniBoxArchivePolicy.RoundStatus(raw: "Viewed") == .open)
        #expect(MiniBoxArchivePolicy.RoundStatus(raw: "expired") == .expired)
        for raw in ["responded", "cancelled", "superseded", "completed", ""] {
            #expect(MiniBoxArchivePolicy.RoundStatus(raw: raw) == .closed, "\(raw)")
        }
    }

    @Test("An empty decision sheet offers nothing, whatever actions came with it")
    func sheetOptions() {
        #expect(MiniBoxArchivePolicy.optionCount(actionCount: 2, decisionSheetItemCount: nil) == 2)
        #expect(MiniBoxArchivePolicy.optionCount(actionCount: 1, decisionSheetItemCount: 0) == 0)
        #expect(MiniBoxArchivePolicy.optionCount(actionCount: 0, decisionSheetItemCount: 3) == 0)
        #expect(MiniBoxArchivePolicy.optionCount(actionCount: 1, decisionSheetItemCount: 3) == 3)
    }

    @Test("Expired, answered and option-less cards state their reason in words")
    func labels() {
        #expect(MiniBoxArchiveQuestion.expired.label == "Expirou")
        #expect(MiniBoxArchiveQuestion.noOptions.label == "Sem opções para escolher")
        #expect(MiniBoxArchiveQuestion.closed.label == "Encerrada")
        #expect(MiniBoxArchiveQuestion.answerable.label == nil)
    }

    @Test("Mac cards read the same rule: expiry, closed status, empty sheet and remote streams")
    func tickerItems() {
        func item(_ state: TickerInteractionState?, stream: UUID? = nil, expires: Date? = nil) -> TickerItem {
            TickerItem(text: "Card", source: "Agente", streamID: stream, expiresAt: expires, interaction: state)
        }
        let yes = TickerCardAction(id: "yes", label: "Sim")
        #expect(item(nil).archiveQuestion(now: now) == .none)
        #expect(item(.init(actions: [yes])).archiveQuestion(now: now) == .answerable)
        #expect(item(.init(expiresAt: now.addingTimeInterval(-5), actions: [yes])).archiveQuestion(now: now) == .expired)
        #expect(item(.init(actions: [yes]), expires: now.addingTimeInterval(-5)).archiveQuestion(now: now) == .expired)
        #expect(item(.init(status: .expired, actions: [yes])).archiveQuestion(now: now) == .expired)
        #expect(item(.init(status: .responded, actions: [yes])).archiveQuestion(now: now) == .closed)
        #expect(item(.init(status: .cancelled, actions: [yes])).archiveQuestion(now: now) == .closed)
        #expect(item(.init(actions: [])).archiveQuestion(now: now) == .noOptions)
        #expect(item(.init(actions: [yes], decisionSheet: .init(items: []))).archiveQuestion(now: now) == .noOptions)
        #expect(item(.init(actions: []), stream: UUID()).archiveQuestion(now: now) == .noOptions)
        #expect(item(.init(actions: [yes])).archiveQuestion(now: now, optionCount: 0) == .noOptions)
    }
}
