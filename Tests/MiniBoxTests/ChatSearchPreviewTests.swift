import AppKit
import SwiftUI
import Testing
@testable import MiniBoxApp
@testable import MiniBoxCore
@testable import PrismTool

/// Pictures of "buscar nas conversas" with invented conversations only. Set `MINIBOX_CHAT_SEARCH_PREVIEW_DIR` and the
/// optional `MINIBOX_CHAT_SEARCH_STAGE` (before or after) to write them; `compare` joins before and after side by side.
@MainActor @Suite(.serialized, .enabled(if: ProcessInfo.processInfo.environment["MINIBOX_CHAT_SEARCH_PREVIEW_DIR"] != nil))
struct ChatSearchPreviewTests {
    static let sizes = [NSSize(width: 1070, height: 910), NSSize(width: 760, height: 700)]
    static let states = ["1-fechado", "2-aberto-vazio", "3-digitando", "4-sem-resultado", "5-quinhentas"]

    private static var root: URL {
        URL(fileURLWithPath: ProcessInfo.processInfo.environment["MINIBOX_CHAT_SEARCH_PREVIEW_DIR"] ?? NSTemporaryDirectory(), isDirectory: true)
    }

    private static var stage: String { ProcessInfo.processInfo.environment["MINIBOX_CHAT_SEARCH_STAGE"] ?? "after" }

    /// Invented talks. Every word is made up for the picture.
    static let talks: [(title: String, question: String, answer: String, days: Double, pinned: Bool)] = [
        ("Roteiro da viagem a Lisboa", "Monte um roteiro de quatro dias em Lisboa", "Dia 1: Alfama a pé.\nDia 2: Belém e os pastéis.\nDia 3: Sintra de trem.\nDia 4: LX Factory e a volta.", 0.02, true),
        ("Orçamento da reforma da cozinha", "Quanto custa trocar a bancada e o piso?", "A bancada de granito fica perto de R$ 3.800.\nO piso vinílico sai por R$ 95 o metro.\nO orçamento total fica em R$ 9.400.", 0.1, false),
        ("Lista para a viagem de inverno", "O que levar para a serra em julho?", "Leve casaco impermeável, gorro e meias de lã.\nNa viagem de carro, deixe as correntes no porta-malas.", 0.4, false),
        ("Receita de pão sem sova", "Como faço pão sem sovar?", "Misture farinha, água, sal e fermento.\nDeixe crescer 12 horas e asse em panela tampada.", 1, false),
        ("Comparar três bicicletas de estrada", "Qual bicicleta vale mais para treino?", "A de alumínio custa menos.\nA de carbono pesa 1,2 kg a menos.\nPara treino de fim de semana, a de alumínio basta.", 1.2, false),
        ("Ideias de nome para o café", "Sugira nomes curtos para um café de bairro", "Grão da Esquina, Pausa, Cafeína & Cia, Torra Lenta.", 3, false),
        ("Resumo do contrato de aluguel", "Resuma o contrato em cinco linhas", "Prazo de 30 meses.\nReajuste anual pelo IPCA.\nMulta de três aluguéis antes de um ano.", 5, false),
        ("Plano de treino para a corrida", "Plano de oito semanas para 10 km", "Três treinos por semana.\nUm longo no sábado.\nNa viagem, troque o longo por esteira.", 9, false),
        ("Trocar o óleo do carro", "De quanto em quanto tempo troco o óleo?", "A cada 10 mil km ou um ano, o que vier antes.", 20, false),
        ("Presentes de fim de ano", "Ideias de presente até R$ 150", "Um livro de receitas, uma caneca térmica ou um jogo de tabuleiro.\nO orçamento por pessoa fica em R$ 120.", 40, false)
    ]

    static func record(_ talk: (title: String, question: String, answer: String, days: Double, pinned: Bool), extra: Int = 0) -> PrismSessionRecord {
        let date = Date.now.addingTimeInterval(-talk.days * 86400)
        var turns = [PrismConversationTurn(prompt: talk.question, markdown: talk.answer, isRunning: false, tier: .quickSummary).toStoredTurn()]
        for index in 0..<extra {
            turns.append(PrismConversationTurn(prompt: "Pergunta \(index + 2) sobre \(talk.title.lowercased())",
                                               markdown: "Resposta curta número \(index + 2).", isRunning: false, tier: .quickSummary).toStoredTurn())
        }
        return PrismSessionRecord(title: talk.title, sourceAppName: "Quick Chat", captureMethod: "Quick Chat", sourceText: "", turns: turns,
                                  createdAt: date, updatedAt: date, isPinned: talk.pinned)
    }

    /// Five hundred invented talks built from a few topics, so the list is as long as the store keeps.
    static func manyRecords() -> [PrismSessionRecord] {
        let topics = ["viagem", "orçamento", "receita", "treino", "jardim", "contrato", "bicicleta", "mudança", "café", "presente"]
        let places = ["Lisboa", "Recife", "Gramado", "Paraty", "Bonito", "Curitiba", "Ouro Preto", "Ilhabela", "Belém", "Natal"]
        return (0..<500).map { index in
            let topic = topics[index % topics.count], place = places[(index / topics.count) % places.count]
            let talk = (title: "\(topic.capitalized) em \(place) \(index / 100 + 1)", question: "Me ajude com \(topic) em \(place)",
                        answer: "Primeiro passo para \(topic) em \(place).\nO orçamento estimado é R$ \(400 + index * 7).\nGuarde esta lista.",
                        days: Double(index) * 0.6 + 0.01, pinned: false)
            return record(talk, extra: index % 4)
        }
    }

    // MARK: - Render

    static func write(_ view: some View, _ size: NSSize, to url: URL) async throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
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
        try #require(rep.representation(using: .png, properties: [:])).write(to: url)
        window.contentView = nil
        window.close()
    }

    /// The main window on the Chat place over an invented dusk desktop.
    static func shell(_ navigation: MainNavigation, metrics: MiniBoxScaleMetrics, size: NSSize, @ViewBuilder over: () -> some View) -> some View {
        MainWindowView(navigation: navigation, updater: .shared, onSearch: {}) { Color.clear }
            .environment(\.mainGlassNativeBlur, false)
            .overlay(alignment: .topLeading) {
                HStack(spacing: 8) { ForEach([Color.red, .yellow, .green], id: \.self) { Circle().fill($0).frame(width: 12) } }
                    .frame(height: 12).padding(.leading, 14).padding(.top, MainGlassPalette.barHeight(metrics) / 2 - 6)
            }
            .overlay { over() }
            .environment(\.miniboxScale, metrics).font(metrics.font(.body))
            .frame(width: size.width, height: size.height)
            .background { PreviewDusk() }
    }

    private final class ChatPage: MiniApp {
        let id = "prism", name = "Chat", tagline = "Chat", symbolName = "bubble.left.fill", accentColor = Color.purple
        let category = MiniAppCategory.productivity, defaultHotkey: HotkeyDescriptor? = nil, menuActions: [MiniAppMenuAction] = []
        let page: AnyView
        init(_ page: some View) { self.page = AnyView(page) }
        func triggerPrimaryAction() {}
        func makeMainView() -> AnyView? { page }
    }

    @Test func states() async throws {
        let folder = Self.root.appendingPathComponent(Self.stage, isDirectory: true)
        let suite = "minibox.test.chat-search.preview.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let scale = MiniBoxDisplayScale(defaults: defaults)
        scale.set(readingScale: 1.25, density: .balanced, persist: false)
        let metrics = scale.metrics

        let store = PrismSessionStore.shared
        let few = Self.talks.map { Self.record($0, extra: 1) }
        let many = Self.manyRecords()
        func load(_ records: [PrismSessionRecord]) {
            for item in store.index { store.deleteSession(id: item.id) }
            for record in records { store.restoreSession(record, imagePNGData: nil) }
        }
        defer { for item in store.index { store.deleteSession(id: item.id) } }

        for size in Self.sizes {
            let tag = "\(Int(size.width))x\(Int(size.height))"
            for state in Self.states {
                load(state == "5-quinhentas" ? many : few)
                let chat = ChatCoordinator()
                chat.speak = { _, _, _ in }
                chat.main.showsList = true
                chat.open(few[1].id, in: chat.main)
                let registry = MiniAppRegistry(defaults: defaults, registerSystemHotkeys: false)
                registry.register(ChatPage(ChatHome(chat: chat, onFloat: {})))
                let navigation = MainNavigation(registry: registry, defaults: defaults, questions: { 0 }, problems: { 0 })
                navigation.open(.chat)
                let query: String? = switch state {
                case "2-aberto-vazio": ""
                case "3-digitando": "viagem"
                case "4-sem-resultado": "xyzw"
                case "5-quinhentas": "orçamento"
                default: nil
                }
                let url = folder.appendingPathComponent("\(state)-\(tag).png")
                try await Self.render(chat: chat, navigation: navigation, metrics: metrics, size: size, query: query, to: url)
            }
        }
    }

    /// The compare sheets: the before picture on the left and the after picture on the right, with their names.
    @Test func compare() async throws {
        let before = Self.root.appendingPathComponent("before", isDirectory: true)
        let after = Self.root.appendingPathComponent("after", isDirectory: true)
        let out = Self.root.appendingPathComponent("compare", isDirectory: true)
        try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        for size in Self.sizes {
            let tag = "\(Int(size.width))x\(Int(size.height))"
            for state in Self.states {
                let name = "\(state)-\(tag).png"
                guard let left = NSImage(contentsOf: before.appendingPathComponent(name)),
                      let right = NSImage(contentsOf: after.appendingPathComponent(name)) else { continue }
                let sheet = HStack(alignment: .top, spacing: 24) {
                    ForEach([("Antes", left), ("Depois", right)], id: \.0) { label, image in
                        VStack(alignment: .leading, spacing: 10) {
                            Text("\(label) · \(state) · \(tag)").font(.system(size: 20, weight: .semibold)).foregroundStyle(.white)
                            Image(nsImage: image).resizable().frame(width: size.width, height: size.height)
                        }
                    }
                }
                .padding(24).background(Color(white: 0.08))
                try await Self.write(sheet, NSSize(width: size.width * 2 + 72, height: size.height + 86), to: out.appendingPathComponent(name))
            }
        }
    }
}

/// An invented dusk desktop under the glass window.
private struct PreviewDusk: View {
    var body: some View {
        ZStack {
            LinearGradient(colors: [Color(red: 0.05, green: 0.11, blue: 0.21), Color(red: 0.17, green: 0.22, blue: 0.34),
                                    Color(red: 0.25, green: 0.27, blue: 0.39), Color(red: 0.12, green: 0.19, blue: 0.29)],
                           startPoint: .top, endPoint: .bottom)
            RadialGradient(colors: [Color(red: 1, green: 0.62, blue: 0.42).opacity(0.32), .clear], center: UnitPoint(x: 0.82, y: 0.5),
                           startRadius: 0, endRadius: 420)
        }
    }
}

extension ChatSearchPreviewTests {
    /// Before: the list filters titles in place, and the magnifier of the bar opens the 624 × 464 search of everything,
    /// centered and scaled with the text, over the whole window.
    static func render(chat: ChatCoordinator, navigation: MainNavigation, metrics: MiniBoxScaleMetrics, size: NSSize,
                       query: String?, to url: URL) async throws {
        if stage == "after" { return try await renderAfter(chat: chat, navigation: navigation, metrics: metrics, size: size, query: query, to: url) }
        let prism = PrismMiniApp()
        defer { withExtendedLifetime(prism) {} }
        chat.main.query = query ?? ""
        let model = CommandPaletteModel()
        model.reset()
        model.query = query ?? ""
        let text = max(1, metrics.text)
        let palette = CGSize(width: MiniBoxWindowLayout.grid(624 * text), height: MiniBoxWindowLayout.grid(464 * text))
        let view = shell(navigation, metrics: metrics, size: size) {
            if query != nil {
                CommandPaletteView(model: model) { _ in }
                    .frame(width: palette.width, height: palette.height)
                    .shadow(color: .black.opacity(0.55), radius: 30, y: 16)
            }
        }
        try await write(view, size, to: url)
    }
}

extension ChatSearchPreviewTests {
    /// After: the search hangs from the list's field, as tall as its results, and never covers the whole window.
    static func renderAfter(chat: ChatCoordinator, navigation: MainNavigation, metrics: MiniBoxScaleMetrics, size: NSSize,
                            query: String?, to url: URL) async throws {
        let window = chat.main
        if let query {
            window.search.reset()
            window.isSearchOpen = true
            window.search.query = query
            await window.search.settle()
        }
        try await write(shell(navigation, metrics: metrics, size: size) { EmptyView() }, size, to: url)
    }

    /// After only: Return on a line opened its conversation at that turn, which glows for a moment.
    @Test func openedAtTurn() async throws {
        guard Self.stage == "after" else { return }
        let suite = "minibox.test.chat-search.turn.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let scale = MiniBoxDisplayScale(defaults: defaults)
        scale.set(readingScale: 1.25, density: .balanced, persist: false)
        let store = PrismSessionStore.shared
        let long = Self.record(Self.talks[7], extra: 6)
        store.restoreSession(long, imagePNGData: nil)
        defer { store.deleteSession(id: long.id) }
        for size in Self.sizes {
            let chat = ChatCoordinator()
            chat.speak = { _, _, _ in }
            chat.main.showsList = true
            let registry = MiniAppRegistry(defaults: defaults, registerSystemHotkeys: false)
            registry.register(ChatPage(ChatHome(chat: chat, onFloat: {})))
            let navigation = MainNavigation(registry: registry, defaults: defaults, questions: { 0 }, problems: { 0 })
            navigation.open(.chat)
            _ = chat.open(long.id, in: chat.main)
            chat.main.focusTurn = ChatTurnFocus(turn: long.turns[3].id)
            let url = Self.root.appendingPathComponent("after/6-aberta-no-trecho-\(Int(size.width))x\(Int(size.height)).png")
            try await Self.write(Self.shell(navigation, metrics: scale.metrics, size: size) { EmptyView() }, size, to: url)
        }
    }

    /// After only: "Buscar em tudo" (⌘K) at its new frame, under the magnifier of the window.
    @Test func paletteAfter() async throws {
        guard Self.stage == "after" else { return }
        let suite = "minibox.test.chat-search.palette.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let scale = MiniBoxDisplayScale(defaults: defaults)
        scale.set(readingScale: 1.25, density: .balanced, persist: false)
        let metrics = scale.metrics
        let store = PrismSessionStore.shared
        let few = Self.talks.map { Self.record($0, extra: 1) }
        for record in few { store.restoreSession(record, imagePNGData: nil) }
        defer { for record in few { store.deleteSession(id: record.id) } }
        let prism = PrismMiniApp()
        defer { withExtendedLifetime(prism) {} }
        for size in Self.sizes {
            let chat = ChatCoordinator()
            chat.speak = { _, _, _ in }
            chat.main.showsList = true
            _ = chat.open(few[1].id, in: chat.main)
            let registry = MiniAppRegistry(defaults: defaults, registerSystemHotkeys: false)
            registry.register(ChatPage(ChatHome(chat: chat, onFloat: {})))
            let navigation = MainNavigation(registry: registry, defaults: defaults, questions: { 0 }, problems: { 0 })
            navigation.open(.chat)
            let model = CommandPaletteModel()
            model.reset()
            model.query = "viagem"
            let host = CGRect(origin: .zero, size: size)
            let bar = MainGlassPalette.barHeight(metrics)
            let frame = CommandPaletteController.frame(text: metrics.text, screen: CGRect(x: -400, y: -400, width: 3000, height: 3000), host: host, barHeight: bar)
            let view = Self.shell(navigation, metrics: metrics, size: size) {
                CommandPaletteView(model: model) { _ in }
                    .frame(width: frame.width, height: frame.height)
                    .shadow(color: .black.opacity(0.55), radius: 30, y: 16)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
                    .padding(.top, size.height - frame.maxY).padding(.trailing, size.width - frame.maxX)
            }
            try await Self.write(view, size, to: Self.root.appendingPathComponent("after/7-buscar-em-tudo-\(Int(size.width))x\(Int(size.height)).png"))
        }
    }
}
