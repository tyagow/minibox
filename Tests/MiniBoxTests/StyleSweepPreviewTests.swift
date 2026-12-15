import AppKit
import SwiftUI
import Testing
@testable import MiniBoxApp
@testable import MiniBoxCore
@testable import PrismTool
@testable import SnapShotTool
@testable import TickerTool

/// Draws every surface that opens outside the main window, with invented content only, at its natural size over an
/// invented desktop: `MINIBOX_SWEEP_DIR=/tmp/x ./scripts/test.sh --filter StyleSweepPreview`. docs/DESIGN_SYSTEM.md §6.4.
@MainActor @Suite(.serialized, .enabled(if: ProcessInfo.processInfo.environment["MINIBOX_SWEEP_DIR"] != nil))
struct StyleSweepPreviewTests {
    /// Window-hosted drawing: ImageRenderer leaves scroll content blank.
    /// `level` draws one transparency step; `blurBehind` stands for the desktop blur an offscreen window cannot sample.
    static func write(_ view: some View, _ size: NSSize, _ name: String, level: Double? = nil, blurBehind: Bool = false,
                      bright: Bool = false) async throws {
        let folder = URL(fileURLWithPath: try #require(ProcessInfo.processInfo.environment["MINIBOX_SWEEP_DIR"]))
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        _ = NSApplication.shared
        let margin: CGFloat = 28
        let canvas = NSSize(width: size.width + margin * 2, height: size.height + margin * 2)
        let scene = ZStack {
            SweepDesktop(bright: bright)
            if blurBehind {
                SweepDesktop(bright: bright).frame(width: canvas.width, height: canvas.height).blur(radius: 18)
                    .frame(width: size.width, height: size.height)
                    .clipShape(RoundedRectangle(cornerRadius: MiniBoxTheme.GlassShell.windowRadius, style: .continuous))
            }
            view.frame(width: size.width, height: size.height)
                .shadow(color: .black.opacity(0.45), radius: 18, y: 10)
        }
        .environment(\.miniboxAppearanceLevel, level)
        .frame(width: canvas.width, height: canvas.height)
        .environment(\.colorScheme, .dark)
        .sweepPreviewEnvironment()
        let host = NSHostingView(rootView: scene)
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: canvas), styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        for _ in 0..<5 {
            host.layoutSubtreeIfNeeded()
            try await Task.sleep(for: .milliseconds(80))
        }
        let rep = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: rep)
        try #require(rep.representation(using: .png, properties: [:])).write(to: folder.appendingPathComponent(name + ".png"))
        window.contentView = nil
        window.close()
    }

    private nonisolated static func answer(_ verdict: String, _ sentence: String, _ reason: String,
                                           missing: [String] = [], facts: [(String, String)] = []) -> String {
        let list = facts.map { #"{"nome":"\#($0.0)","valor":"\#($0.1)"}"# }.joined(separator: ",")
        let gaps = missing.map { "\"\($0)\"" }.joined(separator: ",")
        return #"{"veredito":"\#(verdict)","frase":"\#(sentence)","motivo":"\#(reason)","falta":[\#(gaps)],"fatos":[\#(list)],"trecho":""}"#
    }

    /// An invented picture: a dusk gradient with a sun, for the Estúdio and the pinned capture.
    static func picture(width: Int = 960, height: Int = 600) -> NSImage {
        let image = NSImage(size: NSSize(width: width, height: height))
        image.lockFocus()
        NSGradient(colors: [NSColor(srgbRed: 0.98, green: 0.62, blue: 0.40, alpha: 1), NSColor(srgbRed: 0.30, green: 0.22, blue: 0.45, alpha: 1),
                            NSColor(srgbRed: 0.08, green: 0.10, blue: 0.22, alpha: 1)])?.draw(in: NSRect(x: 0, y: 0, width: width, height: height), angle: -90)
        NSColor(srgbRed: 1, green: 0.85, blue: 0.55, alpha: 0.9).setFill()
        NSBezierPath(ovalIn: NSRect(x: width / 2 - 70, y: height / 3, width: 140, height: 140)).fill()
        NSColor(srgbRed: 0.05, green: 0.07, blue: 0.14, alpha: 1).setFill()
        NSBezierPath(rect: NSRect(x: 0, y: 0, width: width, height: height / 4)).fill()
        image.unlockFocus()
        return image
    }

    private func radar(_ defaults: UserDefaults, _ url: URL) async throws -> (TickerHUDController, TickerItem) {
        let reader = TickerReader { _, prompt in
            prompt.contains("Publicar")
                ? Self.answer("precisa", "O salvamento automático passou nos testes e já protege os rascunhos de 38 pessoas.", "espera você",
                              facts: [("Testes", "212/212"), ("Reversão", "1 clique"), ("Pessoas", "38")])
                : Self.answer("saber", "O gasto com IA subiu 40% esta semana.", "gasto mudou")
        }
        let hud = TickerHUDController(store: TickerStore(storageURL: url), config: .init(defaults: defaults),
                                      urgency: .init(defaults: defaults), defaults: defaults, reader: reader)
        hud.config.displayScale.set(readingScale: 1.25, density: .balanced, persist: false)
        let store = hud.store
        store.post(text: "Relatório semanal de gasto", fullContent: "gasto subiu 40%", source: "Gemini")
        let item = try #require(store.post(text: "Publicar a versão 2.4 agora?", fullContent: """
        A correção resolve a perda de rascunhos relatada por 38 usuários.
        | Etapa | Resultado |
        | --- | --- |
        | Canário 10% | sem erros |
        | Banco | sem mudança |
        Para desfazer: 1 clique no painel.
        """, source: "Claude Code", interaction: .init(actions: [.init(id: "yes", label: "Publicar", style: .primary), .init(id: "no", label: "Esperar")])))
        for each in store.activeItems { _ = await reader.waitForReading(each, seconds: 5) }
        return (hud, item)
    }

    @Test func surfaces() async throws {
        let suite = "minibox.test.sweep.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(suite + ".json")
        defer {
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: url)
        }
        let (hud, item) = try await radar(defaults, url)
        let metrics = hud.config.displayScale.metrics
        let palette = TickerHUDPalette(accent: TickerTheme.radar)
        func card(_ title: String, _ content: some View) -> some View {
            DesktopCardSheet(title: title, content: content, restored: true, close: {}, fit: { _ in }, resize: { _ in })
                .environment(\.miniboxScale, metrics)
        }

        // 1–3. "Destacar na mesa" from the Radar, the Chat and the Estúdio, and the Radar's conversations card.
        try await Self.write(card("Radar · Claude Code", TickerDesktopReading(item: item, controller: hud, palette: palette)),
                             NSSize(width: 640, height: 640), "01-radar-destacar-na-mesa")
        let markdown = """
        Use **hospedagem estática**. É grátis e não cai.

        | Critério | Opção A | Opção B |
        | --- | --- | --- |
        | Preço por mês | R$ 0 | R$ 25 |
        | Tempo para publicar | 1 min | 5 min |

        - Troque para a B só se precisar de banco de dados.
        """
        let turn = PrismConversationTurn(prompt: "Onde hospedar o site?", markdown: markdown, isRunning: false, tier: .quickSummary)
        try await Self.write(card("Onde hospedar o site?", PrismRichMarkdownView(segments: turn.segments, isRunning: false)),
                             NSSize(width: 620, height: 420), "02-chat-destacar-resposta-na-mesa")
        try await Self.write(card("Versão 2 · Estúdio", Image(nsImage: Self.picture()).resizable().scaledToFit()
                                    .clipShape(RoundedRectangle(cornerRadius: MiniBoxTheme.Radius.card, style: .continuous))),
                             NSSize(width: 620, height: 470), "03-estudio-destacar-na-mesa")
        try await Self.write(card("Radar · Conversas", TickerAgentSpace(controller: hud, agent: nil)),
                             NSSize(width: 640, height: 560), "04-radar-conversas-na-mesa")

        // 5–8. The floating Radar, its bar, the quick note and the Radar options popover.
        try await Self.write(TickerSurfaceView(controller: hud).environment(\.miniboxScale, metrics),
                             NSSize(width: 520, height: 600), "05-radar-flutuante")
        try await Self.write(TickerSurfaceView(controller: hud).environment(\.miniboxScale, metrics),
                             NSSize(width: 860, height: 56), "06-radar-barra")
        try await Self.write(TickerQuickPostView(config: hud.config, onPost: { _, _, _, _, _, _ in }, onCancel: {})
                                .environment(\.miniboxScale, metrics), NSSize(width: 512, height: 296), "07-radar-aviso-rapido")
        try await Self.write(TickerRadarOptions(controller: hud).environment(\.miniboxScale, metrics),
                             NSSize(width: 440, height: 600), "08-radar-opcoes-popover")

        // 9–11. Modo Livre: the Faixa, the reading and the Chat answer.
        hud.open(item)
        try await Self.write(TickerFluidStripView(controller: hud).environment(\.miniboxScale, metrics),
                             NSSize(width: 560, height: 56), "09-modo-livre-faixa")
        try await Self.write(TickerFluidReadingView(controller: hud, itemID: item.id, detachedLensKind: nil, canDetachLens: false,
                                                    onToggleLens: {}, onClose: {}).environment(\.miniboxScale, metrics),
                             NSSize(width: 560, height: 600), "10-modo-livre-leitura")
        hud.closeDetail()
        try await Self.write(PrismFluidAnswerView(title: "Diferença de performance",
                                                  preview: "A segunda abordagem reduz a latência em 32% porque não realoca o buffer da janela a cada quadro.",
                                                  modelLabel: "147 tok/s", onOpenConversation: {}, onDismiss: {})
                                .environment(\.miniboxScale, metrics), NSSize(width: 420, height: 230), "11-modo-livre-resposta-do-chat")

        // 12. The floating Chat window.
        let chat = ChatCoordinator()
        chat.speak = { _, _, _ in }
        let session = ChatCoordinator.blank()
        session.setExplicitTitle("Onde hospedar o site")
        session.turns = [turn]
        let window = chat.openFloating(with: session)
        try await Self.write(ChatView(chat: chat, window: window, onMove: {}).environment(\.miniboxScale, metrics),
                             NSSize(width: 820, height: 600), "12-chat-janela-flutuante")
        chat.closeFloating()

        // 13. Search everything (⌘K).
        let model = CommandPaletteModel()
        model.reset()
        try await Self.write(CommandPaletteView(model: model) { _ in }.environment(\.miniboxScale, metrics),
                             NSSize(width: 620 * 1.25, height: 460 * 1.25), "13-buscar-em-tudo")

        // 14. The pinned capture.
        let cg = try #require(Self.picture(width: 640, height: 400).cgImage(forProposedRect: nil, context: nil, hints: nil))
        try await Self.write(PinnedImageView(image: cg, onSave: {}, onClose: {}), NSSize(width: 480, height: 340), "14-snapshot-captura-fixada")

        // 15. The toast.
        try await Self.write(ToastHUDView(title: "Está no Radar", subtitle: "Publicar a versão 2.4", symbolName: "dot.radiowaves.left.and.right",
                                          accent: TickerTheme.radar, actionTitle: "Desfazer", onAction: {}).fixedSize(),
                             NSSize(width: 340, height: 64), "15-aviso-toast")

        // 16. The Audio Brief player.
        let brief = AudioBriefHUDState()
        brief.input = AudioBriefInput(text: "O gasto com IA subiu 40% esta semana.", sourceAppName: "Notas", captureMethod: "Seleção")
        brief.phase = .condensing(status: "Resumindo o texto")
        let player = AudioBriefPlayerHUDView(state: brief, speechEngine: SpeechEngine(), config: AudioBriefConfigStore(defaults: defaults),
                                             onTogglePlayPause: {}, onRestart: {}, onStop: {}, onCycleSpeed: {}, onSelectLanguageMode: { _ in },
                                             onToggleTranscript: {}, onCopyScript: {}, onCopyAudio: {}, onSpeakFallback: {}, onRetry: {}, onDismiss: {})
        try await Self.write(player, NSSize(width: 384, height: 210), "16-resumo-em-audio")

        // 17. A popover shell with invented rows.
        let popover = MiniBoxPopoverShell(size: .standard) {
            Text("Contexto").font(metrics.font(.headline))
            ForEach(["Projeto do site", "Notas da reunião", "Plano da mudança"], id: \.self) { Label($0, systemImage: "doc.text") }
        }.environment(\.miniboxScale, metrics)
        try await Self.write(popover, NSSize(width: 440, height: 200), "17-popover-padrao")

        // 18. The SnapShot capture toolbar.
        let toolbar = CaptureToolbarState()
        toolbar.activeTool = .pen
        try await Self.write(FloatingToolbarView(state: toolbar, compact: false).fixedSize(), NSSize(width: 900, height: 120), "18-snapshot-barra-de-captura")
    }
}

extension StyleSweepPreviewTests {
    /// Ajustes › Estilo e tema: the main window, the floating Radar, a desk card and the Chat at Vidro, Fosco and Sólido.
    @Test func themeSteps() async throws {
        let suite = "minibox.test.theme.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(suite + ".json")
        defer {
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: url)
        }
        let (hud, item) = try await radar(defaults, url)
        let metrics = hud.config.displayScale.metrics
        let palette = TickerHUDPalette(accent: TickerTheme.radar)
        let desk = SettingsDesk()
        desk.navigation.open(.style)
        let registry = MiniAppRegistry(defaults: defaults, registerSystemHotkeys: false)
        let navigation = MainNavigation(registry: registry, defaults: defaults, questions: { 0 }, problems: { 0 })
        navigation.open(.settings)
        let chat = ChatCoordinator()
        chat.speak = { _, _, _ in }
        let session = ChatCoordinator.blank()
        session.setExplicitTitle("Onde hospedar o site")
        session.turns = [PrismConversationTurn(prompt: "Onde hospedar o site?", markdown: "Use **hospedagem estática**. É grátis e não cai.",
                                               isRunning: false, tier: .quickSummary)]
        let window = chat.openFloating(with: session)
        defer { chat.closeFloating() }

        for step in MiniBoxTransparency.allCases {
            desk.context.appearance.preset = step
            let main = MainWindowView(navigation: navigation, updater: .shared, onSearch: {}) { SettingsHome(navigation: desk.navigation) }
                .environment(\.mainGlassNativeBlur, false)
                .environment(\.miniboxScale, metrics).font(metrics.font(.body))
            try await Self.write(main, NSSize(width: 1180, height: 780), "janela-principal-\(step.rawValue)", level: step.level, blurBehind: true, bright: true)
            try await Self.write(TickerSurfaceView(controller: hud).environment(\.miniboxScale, metrics),
                                 NSSize(width: 520, height: 600), "radar-flutuante-\(step.rawValue)", level: step.level, blurBehind: true, bright: true)
            try await Self.write(DesktopCardSheet(title: "Radar · Claude Code", content: TickerDesktopReading(item: item, controller: hud, palette: palette),
                                                  restored: true, close: {}, fit: { _ in }, resize: { _ in })
                                    .environment(\.miniboxScale, metrics),
                                 NSSize(width: 640, height: 640), "destacar-na-mesa-\(step.rawValue)", level: step.level, blurBehind: true, bright: true)
            try await Self.write(ChatView(chat: chat, window: window, onMove: {}).environment(\.miniboxScale, metrics),
                                 NSSize(width: 820, height: 600), "chat-\(step.rawValue)", level: step.level, blurBehind: true, bright: true)
        }
    }

    /// The Replay place in the main window: its header, chrome and states, over the same light desktop, at each step.
    @Test func replayPlace() async throws {
        let suite = "minibox.test.replay.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let registry = MiniAppRegistry(defaults: defaults, registerSystemHotkeys: false)
        registry.register(SweepApp("snapshot"))
        let navigation = MainNavigation(registry: registry, defaults: defaults, questions: { 0 }, problems: { 0 })
        navigation.open(.replay)
        let metrics = MiniBoxScaleMetrics(text: 1.25)

        let now = Date(timeIntervalSince1970: 1_760_000_900)
        let recording = ReplayScrubberViewModel(isReplayEnabled: true, isRecording: true, recordingStatusLabel: "Gravando")
        recording.displays = [ReplayTimelineDisplay(id: 1, name: "Monitor", width: 1920, height: 1080)]
        recording.selectedDisplayID = 1
        recording.segmentsByDisplay = [1: [ReplayTimelineSegment(id: "exemplo", displayID: 1,
                                                                 url: URL(fileURLWithPath: "/tmp/exemplo.mov"),
                                                                 start: now.addingTimeInterval(-900), end: now)]]
        recording.selectedTimestamp = now.addingTimeInterval(-165)
        recording.referenceNow = now
        recording.previewImage = try Self.inventedScreen()
        let off = ReplayScrubberViewModel(isReplayEnabled: false, isRecording: false, recordingStatusLabel: "Replay desativado")

        func main(_ stage: some View) -> some View {
            MainWindowView(navigation: navigation, updater: .shared, onSearch: {}, placeView: { _, _ in AnyView(stage) }) { EmptyView() }
                .environment(\.mainGlassNativeBlur, false)
                .environment(\.miniboxScale, metrics).font(metrics.font(.body))
        }
        let size = NSSize(width: 1180, height: 760)
        try await Self.write(main(ReplayScrubberStageView(viewModel: recording, retentionMinutes: 15)),
                             size, "19-replay-gravando", level: 0, blurBehind: true, bright: true)
        try await Self.write(main(ReplayScrubberStageView(viewModel: off, retentionMinutes: 15, onEnableReplay: {})),
                             size, "20-replay-desativado", level: 0, blurBehind: true, bright: true)
        try await Self.write(main(ReplayStateNotice(symbol: "exclamationmark.triangle",
                                                    text: "O Replay parou: falta a permissão de Gravação de Tela.", tone: .warning)
                                    .frame(maxWidth: .infinity, maxHeight: .infinity)),
                             size, "21-replay-aviso", level: 0, blurBehind: true, bright: true)
        for step in MiniBoxTransparency.allCases {
            try await Self.write(main(ReplayScrubberStageView(viewModel: recording, retentionMinutes: 15)),
                                 size, "replay-\(step.rawValue)", level: step.level, blurBehind: true, bright: true)
        }
    }

    /// An invented screen recording frame: a window, a sidebar and lines of text. Never a real capture.
    private static func inventedScreen() throws -> CGImage {
        let context = try #require(CGContext(data: nil, width: 1600, height: 900, bitsPerComponent: 8, bytesPerRow: 0,
                                             space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.setFillColor(NSColor(hue: 0.58, saturation: 0.35, brightness: 0.55, alpha: 1).cgColor)
        context.fill(CGRect(x: 0, y: 0, width: 1600, height: 900))
        context.setFillColor(NSColor(white: 0.97, alpha: 1).cgColor)
        context.fill(CGRect(x: 160, y: 90, width: 1280, height: 720))
        context.setFillColor(NSColor(white: 0.88, alpha: 1).cgColor)
        context.fill(CGRect(x: 160, y: 90, width: 260, height: 720))
        for line in 0..<9 {
            context.setFillColor(NSColor(hue: 0.6, saturation: 0.2, brightness: line == 0 ? 0.3 : 0.6, alpha: 1).cgColor)
            context.fill(CGRect(x: 470, y: 720 - line * 64, width: line == 0 ? 520 : 820 - (line % 3) * 140, height: line == 0 ? 34 : 18))
        }
        return try #require(context.makeImage())
    }
}

/// A stand-in app, so the main window opens a place. Its page is never shown: the test passes the place view.
@MainActor
private final class SweepApp: MiniApp {
    let id: String, name = "Exemplo", tagline = "Exemplo", symbolName = "star", accentColor = Color.blue
    let category = MiniAppCategory.productivity, defaultHotkey: HotkeyDescriptor? = nil, menuActions: [MiniAppMenuAction] = []
    init(_ id: String) { self.id = id }
    func triggerPrimaryAction() {}
    func makeMainView() -> AnyView? { nil }
}

/// An invented desktop, so translucent glass shows what it sits on. Never the real wallpaper.
private struct SweepDesktop: View {
    /// A light wallpaper with strong shapes, for the transparency steps: the worst case for see-through glass.
    var bright = false

    var body: some View {
        if bright { StyleSampleDesktop() } else { dusk }
    }

    private var dusk: some View {
        ZStack {
            LinearGradient(colors: [Color(red: 0.03, green: 0.10, blue: 0.20), Color(red: 0.23, green: 0.265, blue: 0.385),
                                    Color(red: 0.42, green: 0.30, blue: 0.34)], startPoint: .top, endPoint: .bottom)
            RadialGradient(colors: [Color(red: 1, green: 0.62, blue: 0.42).opacity(0.45), .clear], center: UnitPoint(x: 0.82, y: 0.7),
                           startRadius: 0, endRadius: 420)
        }
    }
}

private extension View {
    /// Offscreen windows cannot sample the desktop: the shell draws its pane over the invented one instead.
    func sweepPreviewEnvironment() -> some View { environment(\.miniboxShellNativeBlur, false) }
}
