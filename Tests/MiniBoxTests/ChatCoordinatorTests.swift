import SwiftUI
@testable import MiniBoxCore
@testable import PrismTool
import Testing

@Suite("Chat: one conversation, two windows", .serialized)
@MainActor
struct ChatCoordinatorTests {
    private func talk(_ title: String, isEphemeral: Bool = false) -> PrismCardSession {
        let session = ChatCoordinator.blank(isEphemeral: isEphemeral)
        session.setExplicitTitle(title)
        session.turns = [PrismConversationTurn(prompt: title, markdown: "Resposta", isRunning: false, tier: .quickSummary)]
        session.persistToStore()
        return session
    }

    @Test("Both windows show one object and only one of them is in use")
    func oneObject() {
        let desk = ChatCoordinator()
        let session = talk("Duas janelas")
        desk.show(session, in: desk.main)
        let window = desk.openFloating(with: session)
        let opened = desk.open(session.sessionID, in: window)
        #expect(opened && window.session === desk.main.session)
        #expect(desk.isInUse(by: window) && !desk.isInUse(by: desk.main))
        desk.take(desk.main)
        #expect(!desk.isInUse(by: window) && desk.isInUse(by: desk.main))
        desk.closeFloating()
        #expect(desk.isInUse(by: desk.main) && desk.main.session === session)
    }

    @Test("A move between windows keeps the running answer and sends nothing again")
    func moveKeepsAnswer() {
        let desk = ChatCoordinator()
        let session = desk.newChat(in: desk.main)
        // No await before the cancel, so no request leaves this test.
        session.run(instruction: "Pergunta longa")
        let turn = session.turns.first?.id
        let window = desk.openFloating(with: session)
        desk.newChat(in: desk.main)
        #expect(session.isRunning && window.session === session && desk.main.session !== session)
        desk.show(session, in: desk.main)
        desk.closeFloating()
        #expect(session.isRunning && session.turns.map(\.id) == [turn].compactMap { $0 })
        session.cancel()
    }

    @Test("Another conversation does not stop the answer, and the same object comes back")
    func answerGoesOn() {
        let desk = ChatCoordinator()
        let session = desk.newChat(in: desk.main)
        session.run(instruction: "Continue sem mim")
        desk.newChat(in: desk.main)
        #expect(session.isRunning && desk.session(id: session.sessionID) === session)
        session.cancel()
        desk.newChat(in: desk.main, workspace: FileManager.default.temporaryDirectory.path)
        #expect(desk.live[session.sessionID] == nil)
    }

    @Test("The anonymous conversation is never saved, never listed and has one copy")
    func anonymous() {
        let desk = ChatCoordinator()
        let secret = talk("Assunto secreto", isEphemeral: true)
        desk.show(secret, in: desk.main)
        let window = desk.openFloating(with: ChatCoordinator.blank())
        desk.openAnonymous(in: window)
        #expect(window.session === secret && desk.main.session === secret && desk.live[secret.sessionID] == nil)
        #expect(PrismSessionStore.shared.loadSession(id: secret.sessionID) == nil)
        let ids = ChatGroup.make(from: desk, window: desk.main).flatMap(\.rows).map(\.id)
        #expect(!ids.contains(secret.sessionID))
        _ = NSApplication.shared
        let turnID = secret.turns[0].id
        func panel() -> FluidPanel {
            MiniBoxDesktopCard.show(id: turnID, key: nil, title: "Chat", scale: .init(text: 1, density: .balanced)) { Text("Resposta") }
        }
        let answer = panel()
        desk.closeFloating()
        #expect(desk.anonymous === secret)
        #expect(panel() === answer)
        desk.windowClosed(.main)
        #expect(desk.anonymous == nil && desk.main.session !== secret)
        let reopened = panel()
        #expect(reopened !== answer)
        reopened.close()
    }

    @Test("Delete takes one click and the undo brings the same conversation back")
    func undo() throws {
        let desk = ChatCoordinator()
        let session = talk("Apagar por engano")
        desk.show(session, in: desk.main)
        desk.delete(session.sessionID)
        #expect(desk.removed?.id == session.sessionID && desk.main.session !== session)
        #expect(PrismSessionStore.shared.loadSession(id: session.sessionID) == nil)
        desk.undoDelete()
        #expect(desk.main.session === session && desk.removed == nil)
        let saved = try #require(PrismSessionStore.shared.loadSession(id: session.sessionID))
        #expect(saved.record.title == "Apagar por engano")
        desk.delete(session.sessionID)
    }

    @Test("The list groups by day and keeps pinned conversations first")
    func groups() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try #require(TimeZone(identifier: "UTC"))
        let now = Date(timeIntervalSince1970: 1_800_014_400)
        func item(_ title: String, daysAgo: Double, pinned: Bool = false) -> PrismSessionSummary {
            let date = now.addingTimeInterval(-daysAgo * 86400)
            return PrismSessionSummary(id: UUID(), title: title, sourceAppName: "Quick Chat", preview: "", createdAt: date, updatedAt: date,
                                       turnCount: 1, hasImage: false, hasVisual: false, isPinned: pinned)
        }
        let items = [item("Fixa", daysAgo: 9, pinned: true), item("Agora", daysAgo: 0), item("Ontem", daysAgo: 1), item("Antiga", daysAgo: 5)]
        let groups = ChatGroup.make(items, drafts: [], now: now, calendar: calendar)
        #expect(groups.map(\.title) == ["Fixadas", "Hoje", "Ontem", "Anteriores"])
        #expect(groups.map { $0.rows.map(\.title) } == [["Fixa"], ["Agora"], ["Ontem"], ["Antiga"]])
    }
}
