import Foundation
import Testing
@testable import MiniBoxCore
@testable import TickerTool

/// After the user answers in the Theater, the screen says what happened: sent, read by the agent, done or failed,
/// and the agent's reply shows up in the conversation. Invented cards only.
@MainActor
struct TheaterAnswerStateTests {
    private let utc = TimeZone(identifier: "UTC")!
    /// 2026-12-14 17:11:00 UTC.
    private let answeredAt = Date(timeIntervalSince1970: 1_797_268_260)

    private func state(receipt: TickerAgentReceipt? = nil, delivered: Date? = nil, thread: [TickerThreadMessage] = [],
                       multiTurn: Bool = false, status: TickerInteractionStatus = .responded) -> TickerInteractionState {
        TickerInteractionState(
            status: status,
            ownerPrincipalID: "agent-opus",
            actions: [.init(id: "pick", label: "Escolher")],
            response: status == .responded
                ? TickerUserResponse(actionID: "pick", actionLabel: "Escolher", selectedVariantID: "a", respondedAt: answeredAt)
                : nil,
            agentReceipt: receipt,
            deliveredToAgentAt: delivered,
            multiTurn: multiTurn,
            threadMessages: thread
        )
    }

    @Test func answeringShowsASentStateNotTheSameButtons() throws {
        let sent = try #require(TickerTheaterAnswerState.evaluate(state(), sender: "Opus driver", timeZone: utc))
        #expect(sent.phase == .sent)
        #expect(sent.title == "Enviado · 17:11")
        #expect(sent.answer == "Sua resposta: Escolher · variante A")
        #expect(sent.step == 0)
        let delivered = try #require(TickerTheaterAnswerState.evaluate(
            state(delivered: answeredAt.addingTimeInterval(5)), sender: "Opus driver", timeZone: utc))
        #expect(delivered.phase == .delivered)
        #expect(delivered.detail == "Entregue a Opus driver às 17:11. Esperando a leitura.")
        // A card still waiting for an answer has no answer band: its buttons stay.
        #expect(TickerTheaterAnswerState.evaluate(state(status: .pending), sender: "Opus driver") == nil)
    }

    @Test func theAgentReceiptShowsLive() throws {
        let read = TickerAgentReceipt(phase: .received, declaredByAgent: true, updatedAt: answeredAt.addingTimeInterval(120))
        let received = try #require(TickerTheaterAnswerState.evaluate(state(receipt: read), sender: "Opus driver", timeZone: utc))
        #expect(received.phase == .received)
        #expect(received.title == "Recebido pelo agente · 17:13")
        #expect(received.step == 1)

        let done = TickerAgentReceipt(phase: .completed, declaredByAgent: true, detail: "Variante A aplicada no build 2.1.215",
                                      updatedAt: answeredAt.addingTimeInterval(300))
        let finished = try #require(TickerTheaterAnswerState.evaluate(state(receipt: done), sender: "Opus driver", timeZone: utc))
        #expect(finished.phase == .done && finished.title == "Feito · 17:16")
        #expect(finished.detail == "Variante A aplicada no build 2.1.215")

        let broke = TickerAgentReceipt(phase: .failed, declaredByAgent: true, detail: "Build quebrou nos testes de layout",
                                       updatedAt: answeredAt.addingTimeInterval(240))
        let failed = try #require(TickerTheaterAnswerState.evaluate(state(receipt: broke), sender: "Opus driver", timeZone: utc))
        #expect(failed.phase == .failed && failed.title == "Falhou · 17:15")
        #expect(failed.detail == "Build quebrou nos testes de layout")
        #expect(failed.step == 2)
    }

    @Test func theAgentReplyReachesTheTheater() throws {
        let before = TickerThreadMessage(role: .agent, author: "Opus driver", text: "Qual variante?", timestamp: answeredAt.addingTimeInterval(-60))
        let mine = TickerThreadMessage(role: .human, author: "Tiago", text: "Escolher", actionLabel: "Escolher", timestamp: answeredAt)
        let reply = TickerThreadMessage(role: .agent, author: "Opus driver", text: "Fechado, sigo com a **A**.",
                                        timestamp: answeredAt.addingTimeInterval(120))
        let thread = [before, mine, reply]
        let answered = try #require(TickerTheaterAnswerState.evaluate(state(thread: thread), sender: "Opus driver", timeZone: utc))
        #expect(answered.reply == reply)
        #expect(answered.phase == .received)
        #expect(answered.title == "Opus driver respondeu · 17:13")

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
