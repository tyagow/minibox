import AppKit
import SwiftUI
import Testing
@testable import MiniBoxApp
@testable import MiniBoxCore
@testable import PrismTool

/// Pictures of the Chat in the main window, with invented conversations only, at the three window sizes Tiago uses and at
/// each glass step (Vidro, Fosco, Sólido). Set `MINIBOX_CHAT_POLISH_DIR` and `MINIBOX_CHAT_POLISH_STAGE` (before or after)
/// to write them; `compare` joins before and after side by side. Nothing here reads or writes the app's own data: the
/// session store of a test run lives in a temporary folder, and the glass step is forced through the environment.
@MainActor @Suite(.serialized, .enabled(if: ProcessInfo.processInfo.environment["MINIBOX_CHAT_POLISH_DIR"] != nil))
struct ChatPolishPreviewTests {
    static let sizes = [NSSize(width: 1440, height: 900), NSSize(width: 1280, height: 800), NSSize(width: 1728, height: 1117)]
    static let levels: [(name: String, level: Double)] = [("vidro", 0), ("fosco", 0.6), ("solido", 1)]
    static let states = ["01-inicio", "02-longa", "03-respondendo", "04-lista-pasta", "05-trilho", "06-gaveta",
                         "07-busca", "08-modelos", "09-anexos", "10-anonima"]

    private static var root: URL {
        URL(fileURLWithPath: ProcessInfo.processInfo.environment["MINIBOX_CHAT_POLISH_DIR"] ?? NSTemporaryDirectory(), isDirectory: true)
    }

    private static var stage: String { ProcessInfo.processInfo.environment["MINIBOX_CHAT_POLISH_STAGE"] ?? "after" }

    /// An invented picture: a dusk sky over three hills. No real image is read.
    static func inventedPNG() -> Data {
        let size = NSSize(width: 640, height: 400)
        let image = NSImage(size: size, flipped: false) { rect in
            NSGradient(colors: [NSColor.systemIndigo, NSColor.systemOrange])?.draw(in: rect, angle: 90)
            for (index, color) in [NSColor.systemTeal, NSColor.systemGreen, NSColor.systemBlue].enumerated() {
                color.withAlphaComponent(0.85).setFill()
                NSBezierPath(ovalIn: NSRect(x: CGFloat(index) * 220 - 80, y: -180, width: 420, height: 320)).fill()
            }
            NSColor.white.withAlphaComponent(0.9).setFill()
            NSBezierPath(ovalIn: NSRect(x: 470, y: 270, width: 70, height: 70)).fill()
            return true
        }
        let rep = NSBitmapImageRep(data: image.tiffRepresentation!)!
        return rep.representation(using: .png, properties: [:])!
    }

    static let code = """
    Troque o laço por um `reduce`:

    ```swift
    let total = pedidos
        .filter { $0.pago }
        .reduce(0) { $0 + $1.valor }
    print("Total pago: R$ \\(total)")
    ```

    | Jeito | Linhas | Lê fácil? |
    | --- | --- | --- |
    | Laço `for` | 6 | Sim |
    | `reduce` | 3 | Sim, depois de uma semana |

    - Rode os testes antes de trocar.
    - Guarde o laço antigo num comentário só até o próximo commit.
    """

    static let plan = (1...6).map {
        "## Passo \($0)\n\nEscolha uma hora calma, avise quem usa a planilha e guarde uma cópia antes de mexer. "
            + "Depois confira se a cópia abre em outro computador.\n\n- Quem faz: uma pessoa só\n- Quanto tempo: perto de vinte minutos"
    }.joined(separator: "\n\n")

    private func turn(_ prompt: String?, _ markdown: String = "", isRunning: Bool = false, tier: PrismTier = .quickSummary) -> PrismConversationTurn {
        PrismConversationTurn(prompt: prompt, markdown: markdown, metrics: isRunning ? nil : "Qwen · 1ª palavra em 310 ms",
                              isRunning: isRunning, tier: tier)
    }

    private func talk(_ title: String, _ turns: [PrismConversationTurn], isEphemeral: Bool = false) -> PrismCardSession {
        let session = ChatCoordinator.blank(isEphemeral: isEphemeral)
        if !title.isEmpty { session.setExplicitTitle(title) }
        session.turns = turns
        return session
    }

    /// Invented list rows: pinned, today, yesterday and older, with one very long title to check truncation.
    private func seed() -> [UUID] {
        let rows: [(String, String, Double, Bool)] = [
            ("Plano da mudança para a casa nova", "Quick Chat", 70, true), ("Ideias para o jardim de inverno", "Quick Chat", 0.02, false),
            ("Resumo do contrato de aluguel", "Pré-Visualização", 0.15, false),
            ("Comparar três bicicletas de estrada para treinos longos de fim de semana na serra", "Safari", 0.3, false),
            ("Receita de pão sem sova", "Quick Chat", 1, false), ("Trocar o óleo do carro", "Quick Chat", 1.1, false),
            ("Lista para a viagem de inverno", "Notas", 6, false), ("Ideias de nome para o café", "Quick Chat", 15, false),
            ("Orçamento da reforma da cozinha", "Quick Chat", 22, false), ("Presentes de fim de ano", "Quick Chat", 40, false)
        ]
        return rows.map { title, app, days, isPinned in
            let date = Date.now.addingTimeInterval(-days * 86400)
            let record = PrismSessionRecord(title: title, sourceAppName: app, captureMethod: "Quick Chat", sourceText: "",
                                            turns: [turn(title, "Resposta curta.").toStoredTurn()], createdAt: date, updatedAt: date, isPinned: isPinned)
            PrismSessionStore.shared.restoreSession(record, imagePNGData: nil)
            return record.id
        }
    }

    /// The main window on the Chat place over an invented dusk desktop, at one glass step.
    static func shell(_ navigation: MainNavigation, metrics: MiniBoxScaleMetrics, size: NSSize, level: Double) -> some View {
        MainWindowView(navigation: navigation, updater: .shared, onSearch: {}) { Color.clear }
            .environment(\.mainGlassNativeBlur, false)
            .environment(\.miniboxShellNativeBlur, false)
            .environment(\.miniboxAppearanceLevel, level)
            .environment(\.miniboxScale, metrics).font(metrics.font(.body))
            .frame(width: size.width, height: size.height)
            .background { InventedDesktop() }
    }

    private final class ChatPage: MiniApp {
        let id = "prism", name = "Chat", tagline = "Chat", symbolName = "bubble.left.fill", accentColor = Color.purple
        let category = MiniAppCategory.productivity, defaultHotkey: HotkeyDescriptor? = nil, menuActions: [MiniAppMenuAction] = []
        let page: AnyView
        init(_ page: some View) { self.page = AnyView(page) }
        func triggerPrimaryAction() {}
        func makeMainView() -> AnyView? { page }
    }

    /// Builds one state on a fresh coordinator.
    private func prepare(_ state: String, folder: URL) async -> ChatCoordinator {
        let chat = ChatCoordinator()
        chat.speak = { _, _, _ in }
        chat.main.showsList = true
        let image = Self.inventedPNG()
        let session: PrismCardSession
        switch state {
        case "01-inicio":
            session = ChatCoordinator.blank()
        case "02-longa", "04-lista-pasta", "05-trilho", "06-gaveta", "07-busca", "08-modelos":
            session = talk("Somar os pedidos pagos", [
                turn("Como somo só os pedidos pagos em Swift?", Self.code),
                turn("E o plano para trocar a planilha antiga?", Self.plan, tier: .agentAction),
                turn("Resuma em uma linha", "Troque o laço pelo `reduce`, rode os testes e guarde uma cópia da planilha.")
            ])
            session.updateIngestedSource(IngestedText(text: "Foto do quadro da reunião", sourceAppName: "Pré-Visualização",
                                                      method: "Imagem", imagePNGData: image, imagePixelSize: CGSize(width: 640, height: 400)))
            if state == "04-lista-pasta" || state == "05-trilho" { session.workspacePath = folder.path }
        case "03-respondendo":
            session = talk("Somar os pedidos pagos", [
                turn("Como somo só os pedidos pagos em Swift?", Self.code),
                turn("Agora explique o reduce passo a passo", "O `reduce` começa com um valor inicial, zero aqui, e depois", isRunning: true)
            ])
        case "09-anexos":
            session = talk("Quadro da reunião", [turn("O que está escrito no quadro?", "Três metas para o trimestre e uma data: 14 de março.")])
            session.updateIngestedSource(IngestedText(text: "Metas do trimestre:\n1. Lançar o site\n2. Fechar o orçamento\n3. Contratar uma pessoa",
                                                      sourceAppName: "Pré-Visualização", method: "Imagem", imagePNGData: image,
                                                      imagePixelSize: CGSize(width: 640, height: 400)))
            session.showSourcePreview = true
            session.workspacePath = folder.path
            session.commandText = "Transforme as três metas em uma tabela com dono e prazo, e deixe a data do lançamento em destaque no topo"
        case "10-anonima":
            session = talk("", [turn("Qual hospedagem é melhor para um site pequeno?", "Use hospedagem estática. É grátis e não cai.")], isEphemeral: true)
        default:
            session = ChatCoordinator.blank()
        }
        if session.isEphemeral {
            chat.openAnonymous(in: chat.main)
            chat.main.session.turns = session.turns
        } else {
            session.persistToStore()
            chat.show(session, in: chat.main)
        }
        switch state {
        case "05-trilho": chat.main.showsList = false
        case "06-gaveta": chat.main.showsList = false; chat.main.isDrawerOpen = true
        case "07-busca":
            chat.main.search.reset()
            chat.main.isSearchOpen = true
            chat.main.search.query = "viagem"
            await chat.main.search.settle()
        case "08-modelos": chat.main.showModelSwitcherPopover = true
        default: break
        }
        return chat
    }

    @Test func states() async throws {
        let store = PrismSessionStore.shared
        // The store of a test run is a temporary folder. Stop before deleting anything anywhere else.
        try #require(store.rootDirectory.path.contains("minibox-prism-tests-"), "the session store is not the test folder: \(store.rootDirectory.path)")
        for item in store.index { store.deleteSession(id: item.id) }
        let ids = seed()
        defer { for item in store.index { store.deleteSession(id: item.id) } }
        _ = ids

        // An invented project folder for the folder chip.
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("projeto-exemplo-\(UUID().uuidString.prefix(6))", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try "# Projeto exemplo\n".write(to: folder.appendingPathComponent("LEIAME.md"), atomically: true, encoding: .utf8)
        defer { try? FileManager.default.removeItem(at: folder) }

        let suite = "minibox.test.chat-polish.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let scale = MiniBoxDisplayScale(defaults: defaults)
        scale.set(readingScale: 1.0, density: .balanced, persist: false)
        let only = ProcessInfo.processInfo.environment["MINIBOX_CHAT_POLISH_ONLY"]

        let out = Self.root.appendingPathComponent(Self.stage, isDirectory: true)
        for size in Self.sizes {
            let tag = "\(Int(size.width))x\(Int(size.height))"
            for state in Self.states where only.map({ $0.split(separator: ",").contains { state.hasPrefix($0) } }) ?? true {
                for (name, level) in Self.levels {
                    let chat = await prepare(state, folder: folder)
                    let prism = PrismMiniApp()
                    defer { withExtendedLifetime(prism) {} }
                    let registry = MiniAppRegistry(defaults: defaults, registerSystemHotkeys: false)
                    registry.register(ChatPage(ChatHome(chat: chat, onFloat: {})))
                    let navigation = MainNavigation(registry: registry, defaults: defaults, questions: { 0 }, problems: { 0 })
                    navigation.open(.chat)
                    try await ChatSearchPreviewTests.write(Self.shell(navigation, metrics: scale.metrics, size: size, level: level), size,
                                                           to: out.appendingPathComponent("\(state)-\(name)-\(tag).png"))
                    if chat.anonymous != nil { chat.endAnonymous() } else { store.deleteSession(id: chat.main.session.sessionID) }
                }
            }
        }
    }

    /// Before and after side by side, for every state at 1440 × 900 and at the narrowest size.
    @Test func compare() async throws {
        let before = Self.root.appendingPathComponent("before", isDirectory: true)
        let after = Self.root.appendingPathComponent("after", isDirectory: true)
        let out = Self.root.appendingPathComponent("compare", isDirectory: true)
        try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        for size in Self.sizes.prefix(2) {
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

/// An invented desktop: a dusk gradient with a bright sun and a white card, so the glass steps show their difference.
private struct InventedDesktop: View {
    var body: some View {
        ZStack {
            LinearGradient(colors: [MiniBoxTheme.Obsidian.void, MiniBoxTheme.PlaceAccent.chat.color.opacity(0.55),
                                    MiniBoxTheme.signalAmber.opacity(0.7)], startPoint: .top, endPoint: .bottom)
            RadialGradient(colors: [MiniBoxTheme.Obsidian.ink, .clear], center: UnitPoint(x: 0.18, y: 0.7), startRadius: 0, endRadius: 360)
            RoundedRectangle(cornerRadius: MiniBoxTheme.Radius.floating).fill(MiniBoxTheme.Obsidian.ink)
                .frame(width: 420, height: 260).offset(x: 360, y: -160)
        }
    }
}
