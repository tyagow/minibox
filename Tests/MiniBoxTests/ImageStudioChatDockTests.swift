import AppKit
import SwiftUI
import Testing
@testable import MiniBoxApp
@testable import MiniBoxCore
@testable import PrismTool

/// The Estúdio with its chat open, in the main window, with an invented picture and invented chat text:
/// `MINIBOX_CHAT_FIX_DIR=/tmp/x ./scripts/test.sh --filter ImageStudioChatDockPreview`.
@MainActor @Suite(.serialized, .enabled(if: ProcessInfo.processInfo.environment["MINIBOX_CHAT_FIX_DIR"] != nil))
struct ImageStudioChatDockPreviewTests {
    private final class PrismApp: MiniApp {
        let id = "prism", name = "Prism", tagline = "Chat", symbolName = "sparkles", accentColor = Color.purple
        let category = MiniAppCategory.productivity, defaultHotkey: HotkeyDescriptor? = nil, menuActions: [MiniAppMenuAction] = []
        let view: AnyView
        init(_ view: AnyView) { self.view = view }
        func triggerPrimaryAction() {}
        func makeMainView() -> AnyView? { view }
    }

    static let sizes = [NSSize(width: 1280, height: 800), NSSize(width: 1440, height: 900), NSSize(width: 1728, height: 1117)]

    /// The calm digest an image question used to get: the look Tiago read as "the Radar".
    static let digest = PrismCalmBrief(needsYou: true, statusLabel: "Ação sua · hoje",
                                       onlyThingThatMatters: "O salto ficou escuro: suba a luz do ciclista antes de publicar.",
                                       whatYouCanIgnore: "O céu e a rampa já estão bons.", suggestedReply: nil, steps: [],
                                       detailsMarkdown: "O ciclista está contra a luz e perde o contorno.")

    @Test func studioChat() async throws {
        let folder = URL(fileURLWithPath: try #require(ProcessInfo.processInfo.environment["MINIBOX_CHAT_FIX_DIR"]), isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let suite = "minibox.test.estudio.chat.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let picture = ImageStudioPreviewTests.scene(width: 1600, height: 1000, seed: 3)

        for size in Self.sizes {
            let desk = ChatCoordinator()
            desk.speak = { _, _, _ in }
            let handoff = MiniBoxImageStudioHandoff(imagePNGData: picture, sourceLabel: "SnapShot · Captura de tela")
            let state = ChatImageStudioState(store: MiniBoxImageProviderStore(defaults: defaults, secretStorage: InMemoryMiniBoxImageSecretStorage(),
                                                                               environmentProvider: { [:] }),
                                             defaults: defaults, library: nil)
            let session = PrismStudioPlaceModel.session(for: handoff, state: state)
            session.turns = [
                PrismConversationTurn(prompt: nil, displayPrompt: "Resumir", markdown: Self.digest.formattedMarkdown, calmBrief: Self.digest,
                                      metrics: "Qwen · 1ª palavra em 310 ms", isRunning: false, tier: .quickSummary)
            ]
            desk.show(session, in: desk.main)
            state.isChatDrawerOpen = true
            let registry = MiniAppRegistry(defaults: defaults, registerSystemHotkeys: false)
            registry.register(PrismApp(AnyView(ChatHome(chat: desk, onFloat: {}))))
            let navigation = MainNavigation(registry: registry, defaults: defaults, questions: { 0 }, problems: { 0 })
            navigation.open(.chat)
            let view = MainWindowView(navigation: navigation, updater: .shared, onSearch: {}, placeView: MainPlaceViews.standard) { Color.clear }
                .environment(\.mainGlassNativeBlur, false)
            let rep = try await ImageStudioPreviewTests.render(view, size)
            let name = "estudio-chat-\(Int(size.width))x\(Int(size.height))"
            try #require(rep.representation(using: .png, properties: [:])).write(to: folder.appendingPathComponent(name + ".png"))
        }
    }
}
