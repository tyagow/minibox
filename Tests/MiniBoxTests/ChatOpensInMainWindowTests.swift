import Testing
@testable import PrismTool

/// Tiago (2026-12-14): the Chat moved into the main window, but its shortcut still opened the old floating window.
/// With the main window wired, every shortcut opens the Chat there. The floating window opens only on "Destacar".
@MainActor
@Suite("Chat shortcuts open the main window")
struct ChatOpensInMainWindowTests {
    private func wired() -> (ChatCoordinator, ChatFloatingWindow, () -> Int) {
        let chat = ChatCoordinator()
        let window = ChatFloatingWindow(chat: chat)
        var opened = 0
        window.onOpenMainWindow = { opened += 1 }
        return (chat, window, { opened })
    }

    @Test("⌘⇧E opens a new chat in the main window, not the floating one")
    func newChatOpensMain() {
        let (chat, window, opened) = wired()
        window.newChat()
        #expect(opened() == 1)
        #expect(chat.floating == nil)
        #expect(!window.isVisible)
    }

    @Test("Text from the screen or the clipboard opens its conversation in the main window")
    func ingestedTextOpensMain() {
        let (chat, window, opened) = wired()
        let ingested = IngestedText(text: "Texto inventado para o teste", sourceAppName: "Notas", method: "Teste")
        window.present(ingested: ingested)
        #expect(opened() == 1)
        #expect(chat.floating == nil)
        #expect(chat.main.session.ingested.text == ingested.text)
    }

    @Test("Mostrar o Chat brings the main window instead of a floating window")
    func toggleOpensMain() {
        let (chat, window, opened) = wired()
        #expect(window.toggleVisibility())
        #expect(opened() == 1)
        #expect(chat.floating == nil)
    }

    @Test("Without a main window the floating window still opens, so nothing is lost")
    func floatingWithoutMain() {
        let chat = ChatCoordinator()
        let window = ChatFloatingWindow(chat: chat)
        window.newChat()
        #expect(chat.floating != nil)
        window.close()
    }
}
