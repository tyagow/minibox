import Foundation
import Testing
@testable import MiniBoxCore
@testable import TickerTool

/// After the user answers in the Theater, the screen reads the single `TickerDeliveryPhase` evaluator:
/// sent, queued, delivered-to-listener (calm queued, never green), escalated at 60 s, agent-confirmed received, completed or failed,
/// and the agent's reply shows up in the conversation. Invented cards only.
@MainActor
struct TheaterAnswerStateTests {
    private let utc = TimeZone(identifier: "UTC")!
    /// 2026-12-14 17:11:00 UTC.
    private let answeredAt = Date(timeIntervalSince1970: 1_797_268_260)

    private func state(
        receipt: TickerAgentReceipt? = nil,
        delivered: Date? = nil,
        deliveredVia: String? = nil,
        wakeResult: String? = nil,
        wakeRequestedAt: Date? = nil,
        thread: [TickerThreadMessage] = [],
        multiTurn: Bool = false,
        status: TickerInteractionStatus = .responded
    ) -> TickerInteractionState {
        var interaction = TickerInteractionState(
            status: status,
            ownerPrincipalID: "agent-opus",
            actions: [.init(id: "pick", label: "Escolher")],
            response: status == .responded
                ? TickerUserResponse(actionID: "pick", actionLabel: "Escolher", selectedVariantID: "a", respondedAt: answeredAt)
                : nil,
            agentReceipt: receipt,
            deliveredToAgentAt: delivered,
            deliveredVia: deliveredVia,
            multiTurn: multiTurn,
            threadMessages: thread
        )
        interaction.wakeResult = wakeResult
        interaction.wakeRequestedAt = wakeRequestedAt
        return interaction
    }

    @Test func answeringUsesSingleEvaluatorAndNeverTurnsGreenOnHandOff() throws {
        let baseState = state()
        let sent = try #require(
            TickerTheaterAnswerState.evaluate(baseState, sender: "Opus driver", now: answeredAt.addingTimeInterval(1), timeZone: utc)
        )
        let directSent = TickerDeliveryPhase.evaluate(state: baseState, sender: "Opus driver", now: answeredAt.addingTimeInterval(1), timeZone: utc)
        #expect(sent.evaluation == directSent)
        #expect(sent.phase == .sent)
        #expect(sent.tone == .info)
        #expect(sent.title == "Enviado · 17:11:00")
        #expect(sent.answer == "Sua resposta: Escolher · variante A")

        let queued = try #require(
            TickerTheaterAnswerState.evaluate(baseState, sender: "Opus driver", now: answeredAt.addingTimeInterval(12), timeZone: utc)
        )
        #expect(queued.phase == .queued)
        #expect(queued.tone == .queued)
        #expect(queued.title.contains("leitura ainda não confirmada"))

        let deliveredState = state(delivered: answeredAt.addingTimeInterval(5), deliveredVia: "inbox_wait")
        let delivered = try #require(
            TickerTheaterAnswerState.evaluate(deliveredState, sender: "Opus driver", now: answeredAt.addingTimeInterval(15), timeZone: utc)
        )
        #expect(delivered.phase == .delivered)
        #expect(delivered.tone == .queued)
        #expect(delivered.tone != .live)
        #expect(delivered.title == "Entregue ao ouvinte · leitura pendente há 10 s · via inbox")

        let escalatedAfterHandOff = try #require(
            TickerTheaterAnswerState.evaluate(deliveredState, sender: "Opus driver", now: answeredAt.addingTimeInterval(65), timeZone: utc)
        )
        #expect(escalatedAfterHandOff.phase == .unclaimed)
        #expect(escalatedAfterHandOff.tone == .attention)
        #expect(escalatedAfterHandOff.evaluation.needsEscalation)

        // A card still waiting for an answer has no answer band: its buttons stay.
        #expect(TickerTheaterAnswerState.evaluate(state(status: .pending), sender: "Opus driver", now: answeredAt) == nil)
    }

    @Test func theAgentReceiptShowsLive() throws {
        let read = TickerAgentReceipt(phase: .received, declaredByAgent: true, updatedAt: answeredAt.addingTimeInterval(120))
        let received = try #require(
            TickerTheaterAnswerState.evaluate(state(receipt: read), sender: "Opus driver", now: answeredAt.addingTimeInterval(125), timeZone: utc)
        )
        #expect(received.phase == .received)
        #expect(received.tone == .live)
        #expect(received.title == "Opus driver confirmou leitura · 17:13:00")

        let done = TickerAgentReceipt(phase: .completed, declaredByAgent: true, detail: "Variante A aplicada no build 2.1.215",
                                      updatedAt: answeredAt.addingTimeInterval(300))
        let finished = try #require(
            TickerTheaterAnswerState.evaluate(state(receipt: done), sender: "Opus driver", now: answeredAt.addingTimeInterval(305), timeZone: utc)
        )
        #expect(finished.phase == .completed)
        #expect(finished.tone == .done)
        #expect(finished.title == "Feito · Variante A aplicada no build 2.1.215")

        let broke = TickerAgentReceipt(phase: .failed, declaredByAgent: true, detail: "Build quebrou nos testes de layout",
                                       updatedAt: answeredAt.addingTimeInterval(240))
        let failed = try #require(
            TickerTheaterAnswerState.evaluate(state(receipt: broke), sender: "Opus driver", now: answeredAt.addingTimeInterval(245), timeZone: utc)
        )
        #expect(failed.phase == .failed)
        #expect(failed.tone == .failed)
        #expect(failed.title == "Falhou · Build quebrou nos testes de layout")
    }

    @Test func theAgentReplyReachesTheTheater() throws {
        let before = TickerThreadMessage(role: .agent, author: "Opus driver", text: "Qual variante?", timestamp: answeredAt.addingTimeInterval(-60))
        let mine = TickerThreadMessage(role: .human, author: "Tiago", text: "Escolher", actionLabel: "Escolher", timestamp: answeredAt)
        let reply = TickerThreadMessage(role: .agent, author: "Opus driver", text: "Fechado, sigo com a **A**.",
                                        timestamp: answeredAt.addingTimeInterval(120))
        let thread = [before, mine, reply]
        let receipt = TickerAgentReceipt(phase: .received, declaredByAgent: true, updatedAt: answeredAt.addingTimeInterval(120))
        let answered = try #require(
            TickerTheaterAnswerState.evaluate(
                state(receipt: receipt, thread: thread),
                sender: "Opus driver",
                now: answeredAt.addingTimeInterval(125),
                timeZone: utc
            )
        )
        #expect(answered.reply == reply)
        #expect(answered.phase == .received)
        #expect(answered.tone == .live)
        #expect(answered.title == "Opus driver confirmou leitura · 17:13:00")

        // Without an explicit agent receipt, a thread reply alone never fakes green `.received`.
        let withoutReceipt = try #require(
            TickerTheaterAnswerState.evaluate(
                state(thread: thread),
                sender: "Opus driver",
                now: answeredAt.addingTimeInterval(20),
                timeZone: utc
            )
        )
        #expect(withoutReceipt.reply == reply)
        #expect(withoutReceipt.phase == .queued)
        #expect(withoutReceipt.tone != .live)

        // The rail opens by itself for a conversation, newest line last, and grows when a reply arrives.
        let item = TickerItem(text: "Escolha a variante", source: "Opus driver", interaction: state(thread: thread, multiTurn: true))
        #expect(TickerTheaterConversation.isVisible(userChoice: nil, item: item, hasLocalTalk: false))
        #expect(!TickerTheaterConversation.isVisible(userChoice: false, item: item, hasLocalTalk: false))
        let lines = TickerTalkLine.make(item, local: [])
        #expect(lines.map(\.id) == thread.map(\.id.uuidString))
        let fewer = TickerItem(text: "Escolha a variante", source: "Opus driver", interaction: state(thread: [before, mine]))
        #expect(TickerTheaterConversation.key(item, talkSize: 0) != TickerTheaterConversation.key(fewer, talkSize: 0))
    }

    @Test func aMultiTurnReplyBoxAnswersTheAgent() {
        let reply = TickerThreadMessage(role: .agent, author: "Opus driver", text: "Algo mais?", timestamp: answeredAt)
        var item = TickerItem(text: "Escolha a variante", source: "Opus driver", interaction: state(thread: [reply], multiTurn: true))
        #expect(TickerTheaterConversation.repliesToAgent(item))
        item.interaction?.multiTurn = false
        #expect(!TickerTheaterConversation.repliesToAgent(item))
    }
}
