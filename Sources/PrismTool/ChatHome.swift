import MiniBoxCore
import SwiftUI

/// The Chat page of the main window. It fills the space it gets and draws no bar of its own.
struct ChatHome: View {
    let chat: ChatCoordinator
    let onFloat: () -> Void

    var body: some View {
        ChatView(chat: chat, window: chat.main, onMove: onFloat)
            .onReceive(NotificationCenter.default.publisher(for: NSWindow.willCloseNotification)) { note in
                guard let closing = note.object as? NSWindow, closing === chat.main.host else { return }
                chat.windowClosed(.main)
            }
    }
}
