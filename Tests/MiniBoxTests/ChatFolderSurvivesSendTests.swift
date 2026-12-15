import Foundation
@testable import PrismTool
import Testing

/// Tiago (2026-12-14): "The folder selection did not work. The yellow icon appeared on the folder icon, but when I sent
/// the message, the icon disappeared." A folder attached to a fresh chat must stay attached after the first question,
/// also after the conversation is read again from the store.
@MainActor
@Suite("Chat: an attached folder survives the first question", .serialized)
struct ChatFolderSurvivesSendTests {
    private func folder() throws -> String {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("chat-folder-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return try #require(PrismWorkspaceStore.validateDirectory(url.path)).path
    }

    @Test("Attach on a fresh chat, send the first question: the folder stays, also after a reload")
    func folderStaysAfterFirstSend() throws {
        let path = try folder()
        defer { try? FileManager.default.removeItem(atPath: path) }
        let chat = ChatCoordinator()
        let session = chat.main.session
        session.setWorkspacePath(path, autoEnableFullPower: false)
        #expect(session.workspacePath == path)

        session.commandText = "O que tem nesta pasta?"
        ChatView(chat: chat, window: chat.main).submitCommand()
        session.cancel()

        #expect(chat.main.session === session)
        #expect(chat.main.session.workspacePath == path)
        #expect(session.turns.count == 1)
        let saved = try #require(PrismSessionStore.shared.loadSession(id: session.sessionID))
        #expect(saved.record.workspacePath == path)
        let reloaded = PrismCardSession(record: saved.record, imagePNGData: nil)
        #expect(reloaded.workspacePath == path)
        PrismSessionStore.shared.deleteSession(id: session.sessionID)
    }

    /// Tiago dictates. The voice shortcut (or "Chat vazio") with nothing copied opens the waiting chat in the main window
    /// and starts to listen; the second press sends what was said. That entry must keep the folder he just attached.
    @Test("The voice shortcut on the waiting chat keeps its folder, and the dictated question is sent with it")
    func voiceEntryKeepsFolder() throws {
        let path = try folder()
        defer { try? FileManager.default.removeItem(atPath: path) }
        let chat = ChatCoordinator()
        let floating = ChatFloatingWindow(chat: chat)
        floating.onOpenMainWindow = {}
        let session = chat.main.session
        session.setWorkspacePath(path, autoEnableFullPower: false)

        floating.presentQuickChat(startVoiceListening: true)
        #expect(chat.main.session === session)
        #expect(chat.main.session.workspacePath == path)

        session.commandText = "Resuma o que tem aqui"
        ChatView(chat: chat, window: chat.main).submitCommand()
        session.cancel()
        #expect(chat.main.session.workspacePath == path)
        let saved = try #require(PrismSessionStore.shared.loadSession(id: session.sessionID))
        #expect(saved.record.workspacePath == path)
        PrismSessionStore.shared.deleteSession(id: session.sessionID)
    }

    @Test("Another program that opens the Chat with its own folder still sets that folder")
    func explicitFolderStillWins() throws {
        let mine = try folder(), theirs = try folder()
        defer { try? FileManager.default.removeItem(atPath: mine); try? FileManager.default.removeItem(atPath: theirs) }
        let chat = ChatCoordinator()
        let floating = ChatFloatingWindow(chat: chat)
        floating.onOpenMainWindow = {}
        chat.main.session.setWorkspacePath(mine, autoEnableFullPower: false)
        floating.presentQuickChat(workspacePath: theirs)
        #expect(chat.main.session.workspacePath == theirs)
    }
}
