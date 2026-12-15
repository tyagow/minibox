import AppKit
import SwiftUI
import Testing
@testable import MiniBoxApp
@testable import MiniBoxCore
@testable import PrismTool
@testable import SnapShotTool
@testable import TickerTool

/// Pictures of the main window at Vidro over three invented desktops (black, a mid-gray photo, white), with invented
/// cards and conversations only: `W14V_DIR=/tmp/w14v W14V_STAGE=after ./scripts/test.sh --filter AdaptiveGlassRender`.
/// Nothing here reads the real wallpaper, the screen or the app's own data.
@MainActor @Suite(.serialized, .enabled(if: ProcessInfo.processInfo.environment["W14V_DIR"] != nil))
struct AdaptiveGlassRenderTests {
    static let sizes = [NSSize(width: 1440, height: 900), NSSize(width: 1280, height: 800)]
    static let margin: CGFloat = 28

    static var folder: URL {
        let root = URL(fileURLWithPath: ProcessInfo.processInfo.environment["W14V_DIR"] ?? NSTemporaryDirectory(), isDirectory: true)
        return root.appendingPathComponent(ProcessInfo.processInfo.environment["W14V_STAGE"] ?? "after", isDirectory: true)
    }

    /// An invented desktop.
    enum Desktop: String, CaseIterable {
        case black = "preta", photo = "foto", white = "branca"

        @ViewBuilder var view: some View {
            switch self {
            case .black: Color.black
            case .white: Color.white
            case .photo: AdaptiveGlassPhotoDesktop()
            }
        }
    }

    private nonisolated static func answer(_ verdict: String, _ sentence: String, facts: [(String, String)] = []) -> String {
        let list = facts.map { #"{"nome":"\#($0.0)","valor":"\#($0.1)"}"# }.joined(separator: ",")
        return #"{"veredito":"\#(verdict)","frase":"\#(sentence)","motivo":"inventado","falta":[],"fatos":[\#(list)],"trecho":""}"#
    }

    private static func draw(_ view: some View, _ size: NSSize) async throws -> NSBitmapImageRep {
        _ = NSApplication.shared
        let host = NSHostingView(rootView: view.frame(width: size.width, height: size.height).environment(\.colorScheme, .dark))
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        for _ in 0..<6 {
            host.layoutSubtreeIfNeeded()
            try await Task.sleep(for: .milliseconds(80))
        }
        let rep = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: rep)
        window.contentView = nil
        window.close()
        return rep
    }

    /// The main window over a desktop, with a blurred copy of the desktop under it as the real window would sample.
    private static func shoot(_ window: some View, size: NSSize, desktop: Desktop, name: String) async throws {
        let canvas = NSSize(width: size.width + margin * 2, height: size.height + margin * 2)
        let backdrop = try await draw(desktop.view, canvas)
        let image = try #require(backdrop.cgImage)
        let luminance = W14VTone.luminance(image, canvas: canvas, window: CGRect(x: margin, y: margin, width: size.width, height: size.height))
        let scene = ZStack {
            desktop.view
            desktop.view.frame(width: canvas.width, height: canvas.height).blur(radius: 18)
                .frame(width: size.width, height: size.height)
                .clipShape(RoundedRectangle(cornerRadius: MiniBoxTheme.GlassShell.windowRadius, style: .continuous))
            window.frame(width: size.width, height: size.height)
                .shadow(color: .black.opacity(0.45), radius: 18, y: 10)
        }
        .environment(\.miniboxAppearanceLevel, MiniBoxTransparency.glass.level)
        .w14vDesktopLuminance(luminance)
        let rep = try await draw(scene, canvas)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try #require(rep.representation(using: .png, properties: [:])).write(to: folder.appendingPathComponent(name + ".png"))
        try "\(luminance)".write(to: folder.appendingPathComponent(name + ".luminance.txt"), atomically: true, encoding: .utf8)
    }

    private final class Page: MiniApp {
        let id: String, name = "Exemplo", tagline = "Exemplo", symbolName = "star", accentColor = Color.blue
        let category = MiniAppCategory.productivity, defaultHotkey: HotkeyDescriptor? = nil, menuActions: [MiniAppMenuAction] = []
        let page: AnyView?
        init(_ id: String, _ page: AnyView? = nil) { self.id = id; self.page = page }
        func triggerPrimaryAction() {}
        func makeMainView() -> AnyView? { page }
    }

    @Test func pictures() async throws {
        let suite = "minibox.test.w14v.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(suite + ".json")
        defer {
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: url)
        }
        // The Radar with invented cards.
        let readings: [(String, String)] = [
            ("Renovar o domínio", Self.answer("precisa", "O domínio da loja de teste vence em 3 dias; renovar custa R$ 89.", facts: [("Prazo", "3 dias"), ("Custo", "R$ 89")])),
            ("Trocar a fonte", Self.answer("precisa", "O app de exemplo quer trocar a fonte dos títulos; nada quebra.")),
            ("Fila de e-mails", Self.answer("saber", "A fila de e-mails de teste caiu de 1.200 para 40 mensagens.", facts: [("Fila", "40")])),
            ("Backup", Self.answer("saber", "O backup inventado terminou em 4 minutos.")),
        ]
        let reader = TickerReader { _, prompt in
            readings.first { prompt.contains($0.0) }?.1 ?? Self.answer("saber", "Atualização inventada para o teste.")
        }
        let store = TickerStore(storageURL: url)
        let config = TickerConfigStore(defaults: defaults)
        config.displayScale.set(readingScale: 1.0, density: .balanced, persist: false)
        let floating = TickerHUDController(store: store, config: config, urgency: .init(defaults: defaults),
                                           place: .floating, defaults: defaults, reader: reader)
        let main = TickerHUDController(store: store, config: config, urgency: .init(defaults: defaults),
                                       place: .main, defaults: defaults, reader: reader)
        let approve = TickerCardAction(id: "ok", label: "Renovar", style: .primary), later = TickerCardAction(id: "no", label: "Depois")
        store.post(text: "Backup noturno da loja de teste concluído", source: "Cron Demo")
        store.post(text: "Fila de e-mails de teste normalizada", fullContent: "A fila caiu de 1.200 para 40 mensagens.", source: "Mail Bot")
        store.post(text: "Trocar a fonte dos títulos do app de exemplo?", source: "Design Bot",
                   interaction: .init(actions: [.init(id: "y", label: "Trocar"), .init(id: "n", label: "Manter")]))
        store.post(text: "Renovar o domínio da loja de teste?", fullContent: "O domínio vence em 3 dias. Renovar custa R$ 89 por ano.",
                   source: "Infra Demo", priority: .urgent, interaction: .init(actions: [approve, later]))
        for item in store.activeItems { _ = await reader.waitForReading(item, seconds: 5) }

        // The Chat with an invented conversation, in the test run's own temporary session store.
        let sessions = PrismSessionStore.shared
        try #require(sessions.rootDirectory.path.contains("minibox-prism-tests-"), "the session store is not the test folder")
        let chat = ChatCoordinator()
        chat.speak = { _, _, _ in }
        chat.main.showsList = true
        let session = ChatCoordinator.blank()
        session.setExplicitTitle("Somar os pedidos pagos")
        session.turns = [
            PrismConversationTurn(prompt: "Como somo só os pedidos pagos em Swift?",
                                  markdown: "Use `filter` e depois `reduce`:\n\n```swift\nlet total = pedidos.filter { $0.pago }.reduce(0) { $0 + $1.valor }\n```\n\nRode os testes antes de trocar.",
                                  metrics: "Qwen · 1ª palavra em 310 ms", isRunning: false, tier: .quickSummary),
            PrismConversationTurn(prompt: "Resuma em uma linha", markdown: "Troque o laço pelo `reduce` e rode os testes.",
                                  metrics: "Qwen · 1ª palavra em 290 ms", isRunning: false, tier: .quickSummary),
        ]
        session.persistToStore()
        chat.show(session, in: chat.main)
        defer { sessions.deleteSession(id: session.sessionID) }

        // The Replay with an invented recording.
        let now = Date(timeIntervalSince1970: 1_760_000_900)
        let recording = ReplayScrubberViewModel(isReplayEnabled: true, isRecording: true, recordingStatusLabel: "Gravando")
        recording.displays = [ReplayTimelineDisplay(id: 1, name: "Monitor", width: 1920, height: 1080)]
        recording.selectedDisplayID = 1
        recording.segmentsByDisplay = [1: [ReplayTimelineSegment(id: "exemplo", displayID: 1, url: URL(fileURLWithPath: "/tmp/exemplo.mov"),
                                                                 start: now.addingTimeInterval(-900), end: now)]]
        recording.selectedTimestamp = now.addingTimeInterval(-165)
        recording.referenceNow = now
        recording.previewImage = try Self.inventedScreen()

        let registry = MiniAppRegistry(defaults: defaults, registerSystemHotkeys: false)
        registry.register(Page("ticker"))
        registry.register(Page("prism"))
        registry.register(Page("snapshot"))
        let navigation = MainNavigation(registry: registry, defaults: defaults, questions: { 0 }, problems: { 0 })
        let metrics = config.displayScale.metrics
        func window(_ place: MainPlace) -> some View {
            MainWindowView(navigation: navigation, updater: .shared, onSearch: {}, placeView: { place, _ in
                switch place {
                case .radar: AnyView(TickerSurfaceView(controller: main, floatingRadar: floating))
                case .chat: AnyView(ChatHome(chat: chat, onFloat: {}))
                case .replay: AnyView(ReplayScrubberStageView(viewModel: recording, retentionMinutes: 15))
                default: nil
                }
            }) { EmptyView() }
                .environment(\.mainGlassNativeBlur, false)
                .environment(\.miniboxShellNativeBlur, false)
                .environment(\.miniboxScale, metrics).font(metrics.font(.body))
        }
        let shots: [(String, MainPlace, TickerHUDPresentation?)] = [
            ("radar-lista", .radar, .list), ("radar-foco", .radar, .focus), ("chat", .chat, nil), ("replay", .replay, nil),
        ]
        for (name, place, mode) in shots {
            if let mode { for host in [floating, main] { host.present(mode) } }
            navigation.open(place)
            for size in Self.sizes {
                for desktop in Desktop.allCases {
                    try await Self.shoot(window(place), size: size, desktop: desktop,
                                         name: "\(name)-\(desktop.rawValue)-\(Int(size.width))x\(Int(size.height))")
                }
            }
        }
        // The detached Radar window (the window shell) in Lista.
        for host in [floating, main] { host.present(.list) }
        for desktop in Desktop.allCases {
            try await Self.shoot(TickerSurfaceView(controller: floating).environment(\.miniboxShellNativeBlur, false),
                                 size: NSSize(width: 480, height: 720), desktop: desktop, name: "radar-destacado-\(desktop.rawValue)-480x720")
        }
    }

    /// An invented recording frame: a window, a sidebar and lines of text. Never a real capture.
    private static func inventedScreen() throws -> CGImage {
        let context = try #require(CGContext(data: nil, width: 1600, height: 900, bitsPerComponent: 8, bytesPerRow: 0,
                                             space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.setFillColor(NSColor(hue: 0.58, saturation: 0.35, brightness: 0.55, alpha: 1).cgColor)
        context.fill(CGRect(x: 0, y: 0, width: 1600, height: 900))
        context.setFillColor(NSColor(white: 0.97, alpha: 1).cgColor)
        context.fill(CGRect(x: 160, y: 120, width: 1280, height: 660))
        context.setFillColor(NSColor(white: 0.88, alpha: 1).cgColor)
        context.fill(CGRect(x: 160, y: 120, width: 260, height: 660))
        context.setFillColor(NSColor(white: 0.55, alpha: 1).cgColor)
        for row in 0..<9 { context.fill(CGRect(x: 470, y: 690 - row * 60, width: 760 - (row % 3) * 140, height: 16)) }
        return try #require(context.makeImage())
    }
}

/// An invented photo-like desktop of middle brightness: a hazy sky, two hills, a lake and a pale sun.
struct AdaptiveGlassPhotoDesktop: View {
    var body: some View {
        GeometryReader { proxy in
            let size = proxy.size
            ZStack {
                LinearGradient(colors: [Color(red: 0.52, green: 0.60, blue: 0.70), Color(red: 0.74, green: 0.70, blue: 0.62)],
                               startPoint: .top, endPoint: .bottom)
                Circle().fill(Color(red: 0.96, green: 0.90, blue: 0.74)).frame(width: size.width * 0.12)
                    .position(x: size.width * 0.72, y: size.height * 0.26).blur(radius: 6)
                Ellipse().fill(Color(red: 0.36, green: 0.42, blue: 0.36)).frame(width: size.width * 1.1, height: size.height * 0.7)
                    .position(x: size.width * 0.3, y: size.height * 0.95)
                Ellipse().fill(Color(red: 0.46, green: 0.50, blue: 0.40)).frame(width: size.width * 0.9, height: size.height * 0.5)
                    .position(x: size.width * 0.85, y: size.height * 0.9)
                Rectangle().fill(Color(red: 0.58, green: 0.66, blue: 0.72)).frame(height: size.height * 0.12)
                    .position(x: size.width / 2, y: size.height * 0.94)
            }
        }
    }
}
