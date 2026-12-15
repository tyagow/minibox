import AppKit
import SwiftUI
import Testing
@testable import MiniBoxApp
@testable import MiniBoxCore
@testable import PrismTool

/// W16J pictures: every Chat visual kind inline (wide main window 1440 × 900 and the narrow 520 pt Chat, text 1.0× and
/// 1.44×) and opened large. Invented content only: a drawn chart, a tiny flow, a page with a drawn bar chart, an SVG
/// cyclist and a drawn cyclist picture. Set `MINIBOX_W16J_DIR` and `MINIBOX_W16J_STAGE` (before or after) to write them;
/// `compare` joins before and after side by side.
@MainActor @Suite(.serialized, .enabled(if: ProcessInfo.processInfo.environment["MINIBOX_W16J_DIR"] != nil))
struct ChatW16JRenderTests {
    static let texts: [(name: String, scale: Double)] = [("texto-100", 1.0), ("texto-144", 1.44)]
    static let kinds = ["grafico", "diagrama", "pagina", "svg", "imagem"]
    static let wide = NSSize(width: 1440, height: 900)
    static let narrow = NSSize(width: 520, height: 820)

    private static var root: URL { URL(fileURLWithPath: ProcessInfo.processInfo.environment["MINIBOX_W16J_DIR"] ?? NSTemporaryDirectory()) }
    private static var stage: String { ProcessInfo.processInfo.environment["MINIBOX_W16J_STAGE"] ?? "after" }

    static func answer(_ kind: String) -> (prompt: String, markdown: String) {
        switch kind {
        case "grafico":
            return ("Como dividi os gastos do mês?", """
            Os gastos do mês, por categoria:

            ```mermaid
            pie title Gastos do mês
              "Casa" : 40
              "Comida" : 25
              "Bicicleta" : 20
              "Outros" : 15
            ```
            """)
        case "diagrama":
            return ("Desenhe as etapas de um pedido", """
            Um pedido passa por três etapas:

            ```mermaid
            flowchart LR
              A[Pedido feito] --> B[Pago]
              B --> C[Entregue]
            ```
            """)
        case "pagina":
            return ("Monte uma página com as voltas da semana", """
            A página com as voltas da semana:

            ```html
            <!doctype html><html><body style="font-family:-apple-system;background:#0B0D12;color:#EDF1F7;padding:24px">
            <h2>Voltas da semana</h2>
            <div style="display:flex;gap:16px;align-items:flex-end;height:180px">
            <div style="width:48px;height:60px;background:#34D399"></div><div style="width:48px;height:120px;background:#34D399"></div>
            <div style="width:48px;height:90px;background:#34D399"></div><div style="width:48px;height:170px;background:#34D399"></div>
            </div><p>Seg · Ter · Qua · Qui</p></body></html>
            ```
            """)
        case "svg":
            return ("Desenhe um ciclista simples", """
            Um ciclista em SVG:

            ```svg
            <svg xmlns="http://www.w3.org/2000/svg" width="320" height="200" viewBox="0 0 320 200">
            <rect width="320" height="200" fill="#13161E"/>
            <circle cx="90" cy="140" r="40" fill="none" stroke="#74CBE8" stroke-width="6"/>
            <circle cx="230" cy="140" r="40" fill="none" stroke="#74CBE8" stroke-width="6"/>
            <path d="M90 140 L140 90 L200 90 L230 140 M140 90 L160 140 L200 90" stroke="#FF8A64" stroke-width="6" fill="none"/>
            <circle cx="165" cy="40" r="14" fill="#BBAAFF"/><path d="M165 54 L160 90 L190 70" stroke="#BBAAFF" stroke-width="6" fill="none"/>
            </svg>
            ```
            """)
        default:
            return ("O que tem na foto?", "Um ciclista numa estrada de terra, ao fim da tarde, com duas montanhas ao fundo.")
        }
    }

    /// A drawn cyclist: 640 × 400 pixels, a dusk sky, a hill, wheels, a frame and a rider.
    static func cyclistPNG() -> Data {
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 640, pixelsHigh: 400, bitsPerSample: 8, samplesPerPixel: 4,
                                   hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        rep.size = NSSize(width: 640, height: 400)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        NSGradient(colors: [.systemIndigo, .systemOrange])!.draw(in: NSRect(x: 0, y: 0, width: 640, height: 400), angle: -90)
        NSColor(calibratedRed: 0.16, green: 0.22, blue: 0.18, alpha: 1).setFill()
        let hill = NSBezierPath()
        hill.move(to: .zero); hill.line(to: NSPoint(x: 0, y: 150))
        hill.curve(to: NSPoint(x: 640, y: 120), controlPoint1: NSPoint(x: 220, y: 260), controlPoint2: NSPoint(x: 420, y: 40))
        hill.line(to: NSPoint(x: 640, y: 0)); hill.close(); hill.fill()
        NSColor.white.setStroke()
        for x in [220.0, 420.0] {
            let wheel = NSBezierPath(ovalIn: NSRect(x: x - 60, y: 60, width: 120, height: 120))
            wheel.lineWidth = 10; wheel.stroke()
        }
        let frame = NSBezierPath()
        frame.move(to: NSPoint(x: 220, y: 120)); frame.line(to: NSPoint(x: 300, y: 200)); frame.line(to: NSPoint(x: 390, y: 200))
        frame.line(to: NSPoint(x: 420, y: 120)); frame.move(to: NSPoint(x: 300, y: 200)); frame.line(to: NSPoint(x: 330, y: 120))
        frame.line(to: NSPoint(x: 390, y: 200))
        frame.lineWidth = 9; NSColor.systemPink.setStroke(); frame.stroke()
        NSColor.systemTeal.setFill()
        NSBezierPath(ovalIn: NSRect(x: 320, y: 300, width: 44, height: 44)).fill()
        let body = NSBezierPath()
        body.move(to: NSPoint(x: 340, y: 300)); body.line(to: NSPoint(x: 315, y: 205)); body.move(to: NSPoint(x: 335, y: 270))
        body.line(to: NSPoint(x: 395, y: 215))
        body.lineWidth = 14; NSColor.systemTeal.setStroke(); body.stroke()
        NSGraphicsContext.restoreGraphicsState()
        return rep.representation(using: .png, properties: [:])!
    }

    private final class ChatPage: MiniApp {
        let id = "prism", name = "Chat", tagline = "Chat", symbolName = "bubble.left.fill", accentColor = Color.purple
        let category = MiniAppCategory.productivity, defaultHotkey: HotkeyDescriptor? = nil, menuActions: [MiniAppMenuAction] = []
        let page: AnyView
        init(_ page: some View) { self.page = AnyView(page) }
        func triggerPrimaryAction() {}
        func makeMainView() -> AnyView? { page }
    }

    /// A Chat coordinator showing one invented conversation of `kind`.
    static func chat(_ kind: String) -> ChatCoordinator {
        let chat = ChatCoordinator()
        chat.speak = { _, _, _ in }
        let session = ChatCoordinator.blank()
        let (prompt, markdown) = answer(kind)
        session.setExplicitTitle(prompt)
        session.turns = [PrismConversationTurn(prompt: prompt, markdown: markdown, metrics: "Qwen · 1ª palavra em 310 ms",
                                               isRunning: false, tier: .quickSummary)]
        if kind == "imagem" {
            session.updateIngestedSource(IngestedText(text: "", sourceAppName: "SnapShot", method: "Imagem", imagePNGData: cyclistPNG(),
                                                      imagePixelSize: CGSize(width: 640, height: 400)))
            session.showSourcePreview = true
        }
        session.persistToStore()
        chat.show(session, in: chat.main)
        return chat
    }

    static func visualIndex(_ session: PrismCardSession) -> PrismChatArtifact.ID? {
        guard let turn = session.turns.first,
              let index = turn.segments.firstIndex(where: { if case .visual = $0 { true } else { false } }) else { return nil }
        return .init(turn: turn.id, index: index)
    }

    /// Lets the view settle in a window, then draws it at 2×.
    static func write(_ view: some View, _ size: NSSize, to url: URL) async throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        _ = NSApplication.shared
        let host = NSHostingView(rootView: view.frame(width: size.width, height: size.height).environment(\.colorScheme, .dark))
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        for _ in 0..<10 {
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
        let suite = "minibox.test.w16j.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let out = Self.root.appendingPathComponent(Self.stage, isDirectory: true)

        for (textName, textScale) in Self.texts {
            let scale = MiniBoxDisplayScale(defaults: defaults)
            scale.set(readingScale: textScale, density: textScale > 1.3 ? .xl : .balanced, persist: false)
            for kind in Self.kinds {
                // Wide: the main window on the Chat place.
                let wide = Self.chat(kind)
                let registry = MiniAppRegistry(defaults: defaults, registerSystemHotkeys: false)
                registry.register(ChatPage(ChatHome(chat: wide, onFloat: {})))
                let navigation = MainNavigation(registry: registry, defaults: defaults, questions: { 0 }, problems: { 0 })
                navigation.open(.chat)
                try await Self.write(ChatPolishPreviewTests.shell(navigation, metrics: scale.metrics, size: Self.wide, level: 0.6),
                                     Self.wide, to: out.appendingPathComponent("\(kind)-largo-\(textName).png"))

                // Narrow: the Chat alone at 520 pt.
                let narrow = Self.chat(kind)
                try await Self.write(ChatView(chat: narrow, window: narrow.main).environment(\.miniboxScale, scale.metrics)
                    .background(MiniBoxTheme.Obsidian.canvas), Self.narrow,
                                     to: out.appendingPathComponent("\(kind)-estreito-\(textName).png"))

                // Opened large.
                try await Self.write(expanded(kind, chat: wide, navigation: navigation, metrics: scale.metrics), Self.wide,
                                     to: out.appendingPathComponent("\(kind)-aberto-\(textName).png"))
                for chat in [wide, narrow] {
                    chat.main.session.cancel()
                    store.deleteSession(id: chat.main.session.sessionID)
                }
            }
        }
    }

    /// After W16J: the one viewer, at the whole 1440 × 900 screen, on the visual of this kind.
    private func expanded(_ kind: String, chat: ChatCoordinator, navigation: MainNavigation, metrics: MiniBoxScaleMetrics) -> AnyView {
        let session = chat.main.session
        let items = ChatVisualViewer.items(session: session, sourceTitle: "Captura do SnapShot")
        let id = kind == "imagem" ? ChatVisualViewer.sourceImageID
            : Self.visualIndex(session).map { ChatVisualViewer.itemID($0) } ?? ""
        let viewer = MiniBoxViewerSession(items: items, index: items.firstIndex { $0.id == id } ?? 0)
        return AnyView(MiniBoxViewerPage(session: viewer, accent: prismAccent) {}
            .environment(\.miniboxIsGlassShell, false)
            .padding(MiniBoxTheme.Space.s3)
            .miniBoxWindowShell()
            .environment(\.miniboxScale, metrics))
    }

    @Test func compare() async throws {
        let before = Self.root.appendingPathComponent("before", isDirectory: true)
        let after = Self.root.appendingPathComponent("after", isDirectory: true)
        let out = Self.root.appendingPathComponent("compare", isDirectory: true)
        try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        let files = (try? FileManager.default.contentsOfDirectory(atPath: after.path))?.filter { $0.hasSuffix(".png") }.sorted() ?? []
        for file in files {
            guard let left = NSImage(contentsOf: before.appendingPathComponent(file)),
                  let right = NSImage(contentsOf: after.appendingPathComponent(file)) else { continue }
            let size = right.size
            let gap: CGFloat = 24, label: CGFloat = 40
            let canvas = NSSize(width: size.width * 2 + gap, height: size.height + label)
            let rep = try #require(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(canvas.width), pixelsHigh: Int(canvas.height),
                                                    bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                                    colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
            rep.size = canvas
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
            NSColor.black.setFill()
            NSRect(origin: .zero, size: canvas).fill()
            left.draw(in: NSRect(x: 0, y: 0, width: size.width, height: size.height))
            right.draw(in: NSRect(x: size.width + gap, y: 0, width: size.width, height: size.height))
            let attrs: [NSAttributedString.Key: Any] = [.font: NSFont.boldSystemFont(ofSize: 22), .foregroundColor: NSColor.white]
            ("Antes" as NSString).draw(at: NSPoint(x: 12, y: size.height + 8), withAttributes: attrs)
            ("Depois" as NSString).draw(at: NSPoint(x: size.width + gap + 12, y: size.height + 8), withAttributes: attrs)
            NSGraphicsContext.restoreGraphicsState()
            try #require(rep.representation(using: .png, properties: [:])).write(to: out.appendingPathComponent(file))
        }
    }
}
