import AppKit
import SwiftUI
import Testing
@testable import MiniBoxApp
@testable import MiniBoxCore
@testable import PrismTool

/// Pictures of a visual opened large on the Chat stage, with invented content only: a 4-step flow diagram and a small
/// picture, at 1440 × 900 and 1280 × 800, at text 1.0× and 1.44×. Set `MINIBOX_W15V_DIR` and `MINIBOX_W15V_STAGE`
/// (before or after) to write them; `compare` joins before and after side by side. The stage sizes itself from a
/// live layout pass, so the pictures come from a hosting window drawn at 2×, not from one ImageRenderer pass.
@MainActor @Suite(.serialized, .enabled(if: ProcessInfo.processInfo.environment["MINIBOX_W15V_DIR"] != nil))
struct ChatStageFillPreviewTests {
    static let sizes = [NSSize(width: 1440, height: 900), NSSize(width: 1280, height: 800)]
    static let texts: [(name: String, scale: Double)] = [("texto-100", 1.0), ("texto-144", 1.44)]
    static let states = ["diagrama-expandido", "imagem-expandida"]

    private static var root: URL { URL(fileURLWithPath: ProcessInfo.processInfo.environment["MINIBOX_W15V_DIR"] ?? NSTemporaryDirectory()) }
    private static var stage: String { ProcessInfo.processInfo.environment["MINIBOX_W15V_STAGE"] ?? "after" }

    static let diagram = """
    Um pedido passa por quatro etapas:

    ```mermaid
    flowchart TD
      A[Pedido feito] --> B[Pagamento aprovado]
      B --> C[Separação]
      C --> D[Entrega]
    ```
    """

    private final class ChatPage: MiniApp {
        let id = "prism", name = "Chat", tagline = "Chat", symbolName = "bubble.left.fill", accentColor = Color.purple
        let category = MiniAppCategory.productivity, defaultHotkey: HotkeyDescriptor? = nil, menuActions: [MiniAppMenuAction] = []
        let page: AnyView
        init(_ page: some View) { self.page = AnyView(page) }
        func triggerPrimaryAction() {}
        func makeMainView() -> AnyView? { page }
    }

    /// A small invented picture: 320 × 200 pixels of colored bands with a label.
    static func samplePicture() -> NSImage {
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 320, pixelsHigh: 200, bitsPerSample: 8, samplesPerPixel: 4,
                                   hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        rep.size = NSSize(width: 320, height: 200)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        for (index, color) in [NSColor.systemTeal, .systemIndigo, .systemOrange, .systemPink].enumerated() {
            color.setFill()
            NSRect(x: CGFloat(index) * 80, y: 0, width: 80, height: 200).fill()
        }
        ("Exemplo 320 × 200" as NSString).draw(at: NSPoint(x: 16, y: 16),
                                              withAttributes: [.font: NSFont.boldSystemFont(ofSize: 20), .foregroundColor: NSColor.white])
        NSGraphicsContext.restoreGraphicsState()
        let image = NSImage(size: rep.size)
        image.addRepresentation(rep)
        return image
    }

    /// Lets the view settle in a window, then draws it at 2×.
    static func write(_ view: some View, _ size: NSSize, to url: URL) async throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        _ = NSApplication.shared
        let host = NSHostingView(rootView: view.frame(width: size.width, height: size.height).environment(\.colorScheme, .dark))
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        for _ in 0..<8 {
            host.layoutSubtreeIfNeeded()
            try await Task.sleep(for: .milliseconds(90))
        }
        let rep = try #require(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size.width) * 2, pixelsHigh: Int(size.height) * 2,
                                                bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                                colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
        rep.size = size
        host.cacheDisplay(in: host.bounds, to: rep)
        try #require(rep.representation(using: .png, properties: [:])).write(to: url)
        window.contentView = nil
        window.close()
    }

    @Test func states() async throws {
        let store = PrismSessionStore.shared
        try #require(store.rootDirectory.path.contains("minibox-prism-tests-"), "the session store is not the test folder")
        let suite = "minibox.test.w15v.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let out = Self.root.appendingPathComponent(Self.stage, isDirectory: true)

        for size in Self.sizes {
            let tag = "\(Int(size.width))x\(Int(size.height))"
            for (textName, textScale) in Self.texts {
                let scale = MiniBoxDisplayScale(defaults: defaults)
                scale.set(readingScale: textScale, density: textScale > 1.3 ? .xl : .balanced, persist: false)
                for state in Self.states {
                    let file = out.appendingPathComponent("\(state)-\(textName)-\(tag).png")
                    if state == "imagem-expandida" {
                        // The picture of a conversation, opened large: the same stage, over the Chat's place.
                        // Since W16J the picture opens in the one viewer, not on the stage.
                        let session = MiniBoxViewerSession(items: [.image(Self.samplePicture(), id: "p", title: "Captura de exemplo",
                                                                          accent: prismAccent)], index: 0)
                        let view = MiniBoxViewerPage(session: session, accent: prismAccent) {}
                            .background(MiniBoxTheme.Obsidian.canvas)
                            .environment(\.miniboxScale, scale.metrics)
                        try await Self.write(view, size, to: file)
                        continue
                    }
                    let chat = ChatCoordinator()
                    chat.speak = { _, _, _ in }
                    let session = ChatCoordinator.blank()
                    session.setExplicitTitle("Etapas do pedido")
                    session.turns = [PrismConversationTurn(prompt: "Desenhe as etapas de um pedido", markdown: Self.diagram,
                                                           metrics: "Qwen · 1ª palavra em 310 ms", isRunning: false, tier: .quickSummary)]
                    if let turn = session.turns.first,
                       let index = turn.segments.firstIndex(where: { if case .visual = $0 { true } else { false } }) {
                        session.studioID = .init(turn: turn.id, index: index)
                    }
                    session.persistToStore()
                    chat.show(session, in: chat.main)
                    let registry = MiniAppRegistry(defaults: defaults, registerSystemHotkeys: false)
                    registry.register(ChatPage(ChatHome(chat: chat, onFloat: {})))
                    let navigation = MainNavigation(registry: registry, defaults: defaults, questions: { 0 }, problems: { 0 })
                    navigation.open(.chat)
                    try await Self.write(ChatPolishPreviewTests.shell(navigation, metrics: scale.metrics, size: size, level: 0.6), size, to: file)
                    chat.main.session.cancel()
                    store.deleteSession(id: chat.main.session.sessionID)
                }
            }
        }
    }

    @Test func compare() async throws {
        let before = Self.root.appendingPathComponent("before", isDirectory: true)
        let after = Self.root.appendingPathComponent("after", isDirectory: true)
        let out = Self.root.appendingPathComponent("compare", isDirectory: true)
        try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        for size in Self.sizes {
            let tag = "\(Int(size.width))x\(Int(size.height))"
            let half = NSSize(width: size.width / 2, height: size.height / 2)
            for (textName, _) in Self.texts {
                for state in Self.states {
                    let file = "\(state)-\(textName)-\(tag).png"
                    guard let left = NSImage(contentsOf: before.appendingPathComponent(file)),
                          let right = NSImage(contentsOf: after.appendingPathComponent(file)) else { continue }
                    let sheet = HStack(alignment: .top, spacing: 16) {
                        ForEach([("Antes", left), ("Depois", right)], id: \.0) { label, image in
                            VStack(alignment: .leading, spacing: 8) {
                                Text("\(label) · \(state) · \(textName) · \(tag)").font(.system(size: 15, weight: .semibold)).foregroundStyle(.white)
                                Image(nsImage: image).resizable().frame(width: half.width, height: half.height)
                            }
                        }
                    }
                    .padding(16).background(MiniBoxTheme.Obsidian.void)
                    try await Self.write(sheet, NSSize(width: size.width + 48, height: half.height + 62), to: out.appendingPathComponent(file))
                }
            }
        }
    }
}
