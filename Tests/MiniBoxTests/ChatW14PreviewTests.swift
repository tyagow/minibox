import AppKit
import SwiftUI
import Testing
@testable import MiniBoxApp
@testable import MiniBoxCore
@testable import PrismTool

/// Pictures for the W14 Chat pass, with invented content only: an empty chat with a folder, a chat while it answers,
/// an answer with a diagram (inline and expanded) and the folder popover, at 1440 × 900 and 1280 × 800, at Vidro,
/// Fosco and Sólido. Set `MINIBOX_W14C_DIR` and `MINIBOX_W14C_STAGE` (before or after) to write them; `compare` joins
/// before and after side by side. The session store of a test run is a temporary folder.
@MainActor @Suite(.serialized, .enabled(if: ProcessInfo.processInfo.environment["MINIBOX_W14C_DIR"] != nil))
struct ChatW14PreviewTests {
    static let sizes = [NSSize(width: 1440, height: 900), NSSize(width: 1280, height: 800)]
    static let levels: [(name: String, level: Double)] = [("vidro", 0), ("fosco", 0.6), ("solido", 1)]
    static let states = ["01-vazia-com-pasta", "02-respondendo", "03-diagrama", "04-diagrama-expandido", "05-pasta-popover"]

    private static var root: URL { URL(fileURLWithPath: ProcessInfo.processInfo.environment["MINIBOX_W14C_DIR"] ?? NSTemporaryDirectory()) }
    private static var stage: String { ProcessInfo.processInfo.environment["MINIBOX_W14C_STAGE"] ?? "after" }

    static let diagram = """
    O pedido passa por três etapas antes de chegar ao cliente:

    ```mermaid
    flowchart LR
      A[Pedido feito] --> B[Pagamento aprovado]
      B --> C[Separação no estoque]
      C --> D[Entrega ao cliente]
    ```

    A etapa mais lenta é a separação: perto de dois dias quando o estoque está cheio.
    """

    private func turn(_ prompt: String, _ markdown: String, isRunning: Bool = false) -> PrismConversationTurn {
        PrismConversationTurn(prompt: prompt, markdown: markdown, metrics: isRunning ? nil : "Qwen · 1ª palavra em 310 ms",
                              isRunning: isRunning, tier: .quickSummary)
    }

    private final class ChatPage: MiniApp {
        let id = "prism", name = "Chat", tagline = "Chat", symbolName = "bubble.left.fill", accentColor = Color.purple
        let category = MiniAppCategory.productivity, defaultHotkey: HotkeyDescriptor? = nil, menuActions: [MiniAppMenuAction] = []
        let page: AnyView
        init(_ page: some View) { self.page = AnyView(page) }
        func triggerPrimaryAction() {}
        func makeMainView() -> AnyView? { page }
    }

    private func prepare(_ state: String, folder: URL) -> ChatCoordinator {
        let chat = ChatCoordinator()
        chat.speak = { _, _, _ in }
        chat.main.showsList = true
        let session = ChatCoordinator.blank()
        session.workspacePath = folder.path
        switch state {
        case "02-respondendo":
            session.setExplicitTitle("Prazo da entrega")
            session.turns = [turn("Quanto tempo leva uma entrega no total?",
                                  "Somando as etapas, a entrega leva de três a cinco dias úteis. O passo que mais varia", isRunning: true)]
        case "03-diagrama", "04-diagrama-expandido":
            session.setExplicitTitle("Etapas do pedido")
            session.turns = [turn("Desenhe as etapas de um pedido, do clique à entrega", Self.diagram)]
            if state == "04-diagrama-expandido", let t = session.turns.first,
               let index = t.segments.firstIndex(where: { if case .visual = $0 { true } else { false } }) {
                session.studioID = .init(turn: t.id, index: index)
            }
        default: break
        }
        if !session.turns.isEmpty { session.persistToStore() }
        chat.show(session, in: chat.main)
        return chat
    }

    @Test func states() async throws {
        let store = PrismSessionStore.shared
        try #require(store.rootDirectory.path.contains("minibox-prism-tests-"), "the session store is not the test folder")
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("projeto-exemplo", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        for name in ["fotos-da-viagem", "receitas-da-familia", "site-da-padaria", "planilha-de-gastos", "notas-da-reuniao"] {
            let url = FileManager.default.temporaryDirectory.appendingPathComponent(name, isDirectory: true)
            try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
            PrismWorkspaceStore.shared.recordRecentFolder(url.path)
        }
        let suite = "minibox.test.w14c.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let scale = MiniBoxDisplayScale(defaults: defaults)
        scale.set(readingScale: 1.0, density: .balanced, persist: false)
        let out = Self.root.appendingPathComponent(Self.stage, isDirectory: true)

        for size in Self.sizes {
            let tag = "\(Int(size.width))x\(Int(size.height))"
            for state in Self.states {
                for (name, level) in Self.levels {
                    let chat = prepare(state, folder: folder)
                    let registry = MiniAppRegistry(defaults: defaults, registerSystemHotkeys: false)
                    registry.register(ChatPage(ChatHome(chat: chat, onFloat: {})))
                    let navigation = MainNavigation(registry: registry, defaults: defaults, questions: { 0 }, problems: { 0 })
                    navigation.open(.chat)
                    let shell = ChatPolishPreviewTests.shell(navigation, metrics: scale.metrics, size: size, level: level)
                    let file = out.appendingPathComponent("\(state)-\(name)-\(tag).png")
                    if state == "05-pasta-popover" {
                        // A popover is its own window in the app. Here it hangs under the folder tool of the list column.
                        let popover = Self.popover(chat.main.session).environment(\.miniboxAppearanceLevel, level)
                            .environment(\.miniboxScale, scale.metrics)
                            .fixedSize()
                        try await ChatSearchPreviewTests.write(
                            shell.overlay(alignment: .bottomLeading) {
                                popover.clipShape(RoundedRectangle(cornerRadius: MiniBoxTheme.Radius.panel, style: .continuous))
                                    .shadow(color: .black.opacity(0.4), radius: 18, y: 8)
                                    .padding(.leading, 20).padding(.bottom, 76)
                            }, size, to: file)
                    } else {
                        try await ChatSearchPreviewTests.write(shell, size, to: file)
                    }
                    chat.main.session.cancel()
                    store.deleteSession(id: chat.main.session.sessionID)
                }
            }
        }
    }

    static func popover(_ session: PrismCardSession) -> some View {
        PrismWorkspacePopover(session: session)
    }

    @Test func compare() async throws {
        let before = Self.root.appendingPathComponent("before", isDirectory: true)
        let after = Self.root.appendingPathComponent("after", isDirectory: true)
        let out = Self.root.appendingPathComponent("compare", isDirectory: true)
        try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        for size in Self.sizes {
            let tag = "\(Int(size.width))x\(Int(size.height))"
            let half = NSSize(width: size.width / 2, height: size.height / 2)
            for state in Self.states {
                for (name, _) in Self.levels {
                    let file = "\(state)-\(name)-\(tag).png"
                    guard let left = NSImage(contentsOf: before.appendingPathComponent(file)),
                          let right = NSImage(contentsOf: after.appendingPathComponent(file)) else { continue }
                    let sheet = HStack(alignment: .top, spacing: 16) {
                        ForEach([("Antes", left), ("Depois", right)], id: \.0) { label, image in
                            VStack(alignment: .leading, spacing: 8) {
                                Text("\(label) · \(state) · \(name) · \(tag)").font(.system(size: 15, weight: .semibold)).foregroundStyle(.white)
                                Image(nsImage: image).resizable().frame(width: half.width, height: half.height)
                            }
                        }
                    }
                    .padding(16).background(MiniBoxTheme.Obsidian.void)
                    try await ChatSearchPreviewTests.write(sheet, NSSize(width: size.width + 48, height: half.height + 62),
                                                           to: out.appendingPathComponent(file))
                }
            }
        }
    }
}
