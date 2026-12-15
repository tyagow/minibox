import Foundation
@testable import MiniBoxCore
@testable import PrismTool
import Testing

/// Tiago: "and have a default folder for the Chat, if I want." Off by default; a new chat starts in it; it never replaces
/// a folder the user or another program chose.
@MainActor
@Suite("Chat: default folder", .serialized)
struct ChatDefaultFolderTests {
    private func store() throws -> (PrismWorkspaceStore, UserDefaults, String) {
        let suite = "minibox.test.chat-default-folder.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        return (PrismWorkspaceStore(defaults: defaults), defaults, suite)
    }

    private func folder(_ name: String) throws -> String {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(name)-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return try #require(PrismWorkspaceStore.validateDirectory(url.path)).path
    }

    @Test("Off by default: a new chat has no folder")
    func offByDefault() throws {
        let (folders, defaults, suite) = try store()
        defer { defaults.removePersistentDomain(forName: suite) }
        #expect(folders.defaultFolder == nil)
        #expect(PrismWorkspaceStore.defaultFolderKey == "minibox.prism.defaultFolder")
        let chat = ChatCoordinator(folders: folders)
        #expect(chat.main.session.workspacePath == nil)
        #expect(chat.newChat(in: chat.main).workspacePath == nil)
    }

    @Test("Set, it applies to every new chat and is kept across launches; a folder that is gone reads as none")
    func appliesToNewChats() throws {
        let (folders, defaults, suite) = try store()
        defer { defaults.removePersistentDomain(forName: suite) }
        let home = try folder("pasta-padrao")
        folders.setDefaultFolder(home)
        #expect(PrismWorkspaceStore(defaults: defaults).defaultFolder == home)

        let chat = ChatCoordinator(folders: folders)
        #expect(chat.main.session.workspacePath == home)
        // A conversation with a question, then ⌘N: the new one starts in the default folder.
        chat.main.session.turns = [PrismConversationTurn(prompt: "Oi", markdown: "Olá", isRunning: false, tier: .quickSummary)]
        let fresh = chat.newChat(in: chat.main)
        #expect(fresh.workspacePath == home)

        try FileManager.default.removeItem(atPath: home)
        #expect(PrismWorkspaceStore(defaults: defaults).defaultFolder == nil)
        folders.setDefaultFolder(nil)
        #expect(defaults.string(forKey: PrismWorkspaceStore.defaultFolderKey) == nil)
    }

    @Test("A folder the user or another program chose is never replaced by the default")
    func neverOverwrites() throws {
        let (folders, defaults, suite) = try store()
        defer { defaults.removePersistentDomain(forName: suite) }
        let home = try folder("pasta-padrao"), project = try folder("projeto"), mine = try folder("minha")
        defer { for path in [home, project, mine] { try? FileManager.default.removeItem(atPath: path) } }
        folders.setDefaultFolder(home)
        let chat = ChatCoordinator(folders: folders)

        // "Abrir uma nova conversa em <projeto>": the asked folder wins.
        #expect(chat.newChat(in: chat.main, workspace: project).workspacePath == project)

        // The user picks another folder in the waiting chat, then the voice shortcut opens the Chat: it stays.
        let floating = ChatFloatingWindow(chat: chat)
        floating.onOpenMainWindow = {}
        let waiting = chat.newChat(in: chat.main)
        waiting.setWorkspacePath(mine, autoEnableFullPower: false)
        floating.presentQuickChat(startVoiceListening: true)
        #expect(chat.main.session.workspacePath == mine)

        // A saved conversation without a folder opens without one.
        let saved = ChatCoordinator.blank()
        saved.turns = [PrismConversationTurn(prompt: "Antiga", markdown: "Resposta", isRunning: false, tier: .quickSummary)]
        saved.persistToStore()
        defer { PrismSessionStore.shared.deleteSession(id: saved.sessionID) }
        let other = ChatCoordinator(folders: folders)
        #expect(other.open(saved.sessionID, in: other.main))
        #expect(other.main.session.workspacePath == nil)

        // An anonymous chat reads no folder.
        let anonymous = ChatCoordinator.blank(isEphemeral: true)
        anonymous.startInDefaultFolder(folders)
        #expect(anonymous.workspacePath == nil)
    }
}
