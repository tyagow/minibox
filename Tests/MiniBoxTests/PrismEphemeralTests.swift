import Foundation
@testable import MiniBoxCore
@testable import PrismTool
import Testing

@Suite("Anonymous conversation", .serialized)
@MainActor
struct PrismEphemeralTests {
    private func chat(_ text: String = "", isEphemeral: Bool) -> PrismCardSession {
        let chat = PrismCardSession(ingested: IngestedText(text: text, sourceAppName: "Quick Chat", method: "Quick Chat"), isEphemeral: isEphemeral)
        chat.turns = [PrismConversationTurn(prompt: "Pergunta secreta", markdown: "Resposta secreta", tier: .quickSummary)]
        return chat
    }

    @Test("Nothing reaches the disk and the title never carries the subject")
    func staysOffDisk() {
        let secret = chat("Texto secreto", isEphemeral: true)
        #expect(!secret.persistToStore())
        secret.setExplicitTitle("Assunto secreto")
        secret.updateIngestedSource(IngestedText(text: "Outro texto secreto", sourceAppName: "Quick Chat", method: "Quick Chat"))
        #expect(secret.title == PrismCardSession.ephemeralTitle && !secret.persistToStore())
        #expect(PrismSessionStore.shared.loadSession(id: secret.sessionID) == nil)
        #expect(chat(isEphemeral: false).persistToStore())
    }

    @Test("It survives a visit to another conversation and dies when it ends")
    func lifetime() {
        var secret: PrismCardSession? = chat(isEphemeral: true)
        weak var trace = secret
        let desk = ChatCoordinator()
        if let secret { desk.show(secret, in: desk.main) }
        desk.show(chat(isEphemeral: false), in: desk.main)
        #expect(desk.anonymous === secret && desk.anonymous?.turns.count == 1)
        #expect(PrismSessionStore.shared.index.allSatisfy { $0.id != secret?.sessionID })
        desk.endAnonymous()
        secret = nil
        #expect(desk.anonymous == nil && trace == nil)
    }
}
