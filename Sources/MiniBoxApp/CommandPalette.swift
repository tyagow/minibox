import AppKit
import Carbon.HIToolbox
import MiniBoxCore
import Observation
import SwiftUI

/// Other words for the same thing, in Portuguese and English.
enum SearchSynonyms {
    private static let groups: [(words: [String], targets: [String])] = [
        (["print screen", "tirar print", "print", "screenshot", "snap", "recorte", "foto", "galeria", "tela", "capture"], ["capturar", "captura"]),
        (["perguntar", "pergunta", "pesquisar", "duvida", "ask", "question", "conversa", "quick chat", "prism"], ["chat"]),
        (["em voz alta", "ler texto", "audio brief", "escutar", "narrar", "listen", "speak", "audio"], ["ouvir"]),
        (["falar", "ditar", "voice", "microfone", "mic"], ["voz", "falar"]),
        (["ocultar", "sumir", "minimizar", "aparecer", "toggle", "hide", "show", "esconder", "mostrar"], ["mostrar", "esconder"]),
        (["desenho", "desenhar", "mapa", "fluxo", "diagram", "draw"], ["diagrama"]),
        (["noticias", "alerta", "alertas", "urgente", "barra", "hud", "ticker", "news", "alert", "agentes"], ["radar"]),
        (["mcp", "claude", "codex", "cursor", "connect"], ["conectar"]),
        (["config", "configuracoes", "preferencias", "atalhos", "chave", "settings", "shortcuts"], ["ajustes"]),
        (["update", "upgrade", "changelog", "versao"], ["atualizacao", "novidades"])
    ]

    /// The same question in the words that the titles use. Nothing for an unknown word.
    static func rewrites(of query: String) -> [String] {
        let query = MiniBoxCommandSearch.folded(query)
        guard query.count >= 2 else { return [] }
        var found: [String] = []
        for group in groups {
            if group.words.contains(where: { $0 == query || (query.count >= 3 && $0.hasPrefix(query)) }) { found += group.targets }
            let words = query.split(separator: " ").map(String.init)
            for (index, word) in words.enumerated() where words.count > 1 && group.words.contains(word) {
                found += group.targets.map { target in
                    var copy = words
                    copy[index] = target
                    return copy.joined(separator: " ")
                }
            }
        }
        var seen = Set([query])
        return found.filter { seen.insert($0).inserted }
    }
}

@MainActor @Observable
final class CommandPaletteModel {
    struct Section: Identifiable {
        let title: String
        let items: [MiniBoxSearchResult]
        var id: String { title }
    }

    /// What most people start, in this order, before they type.
    static let firstActions = ["action.prism", "action.snapshot.region", "action.arrange", "place.radar", "place.chat", "place.snapshot", "place.settings"]

    var query = "" { didSet { if query != oldValue { refresh() } } }
    var category: MiniBoxSearchCategory? { didSet { if category != oldValue { refresh() } } }
    private(set) var sections: [Section] = []
    private(set) var counts: [MiniBoxSearchCategory: Int] = [:]
    var selectedID: String?
    var focusTrigger = 0
    var isPresented = false

    var results: [MiniBoxSearchResult] { sections.flatMap(\.items) }
    var selected: MiniBoxSearchResult? { results.first { $0.id == selectedID } }
    var isFiltered: Bool { !query.isEmpty || category != nil }
    var categories: [MiniBoxSearchCategory] { MiniBoxSearchCategory.allCases.filter { counts[$0, default: 0] > 0 || $0 == category } }

    func reset() {
        query = ""
        category = nil
        refresh()
        focusTrigger += 1
    }

    func refresh(keepsSelection: Bool = false) {
        let all = matches()
        counts = Dictionary(grouping: all, by: \.category).mapValues(\.count)
        if isFiltered {
            sections = [Section(title: "", items: category.map { wanted in all.filter { $0.category == wanted } } ?? all)]
        } else {
            let first = Self.firstActions.compactMap { id in all.first { $0.id == id } }
            let recent = Array(all.filter { $0.category != .action }.prefix(4))
            let used = Set((first + recent).map(\.id))
            sections = [Section(title: "Comece por aqui", items: first), Section(title: "Recentes", items: recent),
                        Section(title: "Tudo", items: all.filter { !used.contains($0.id) })]
        }
        sections.removeAll { $0.items.isEmpty }
        if !keepsSelection || selected == nil { selectedID = results.first?.id }
    }

    /// Each result one time, with its best score. A result that only a synonym finds comes a little later.
    private func matches() -> [MiniBoxSearchResult] {
        let search = MiniBoxCommandSearch.shared
        var best = Dictionary(search.search(query: query, limit: .max).map { ($0.id, (item: $0, score: $0.score)) }, uniquingKeysWith: { old, _ in old })
        for other in SearchSynonyms.rewrites(of: query) {
            // The row that asks the Chat carries the typed words, so it never comes from a synonym.
            for item in search.search(query: other, limit: .max) where !item.id.hasPrefix("prism.quickchat.") {
                if best[item.id].map({ $0.score < item.score - 4 }) ?? true { best[item.id] = (item, item.score - 4) }
            }
        }
        return best.values.sorted { $0.score == $1.score ? ($0.item.title, $0.item.id) < ($1.item.title, $1.item.id) : $0.score > $1.score }.map(\.item)
    }

    func move(_ step: Int) {
        let ids = results.map(\.id)
        guard !ids.isEmpty else { return }
        let now = selectedID.flatMap(ids.firstIndex) ?? 0
        selectedID = ids[(now + step + ids.count) % ids.count]
    }

    func cycleCategory(_ step: Int) {
        let options = [nil] + categories.map(Optional.some)
        let now = options.firstIndex(of: category) ?? 0
        category = options[(now + step + options.count) % options.count]
    }

    /// Escape goes back one step. False when there is nothing left to undo.
    func goBack() -> Bool {
        if !query.isEmpty { query = "" } else if category != nil { category = nil } else { return false }
        return true
    }
}

@MainActor
final class CommandPaletteController: NSObject, NSWindowDelegate {
    nonisolated static let size = NSSize(width: 624, height: 464)
    private let model = CommandPaletteModel()
    private var panel: NSWindow?
    private var keyMonitor: Any?

    func toggle() { if panel?.isVisible == true { dismiss() } else { show() } }

    func show() {
        let panel = panel ?? makePanel()
        self.panel = panel
        // Each open starts at its own place: under the magnifier of the main window, or centered on the screen.
        let screen = MiniBoxWindowPolicy.currentScreen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let metrics = MiniBoxDisplayScale.shared.metrics
        let host = Self.hostWindow.map { $0.frame }
        panel.setFrame(Self.frame(text: metrics.text, screen: screen, host: host, barHeight: MainGlassPalette.barHeight(metrics)), display: false)
        model.isPresented = true
        model.reset()
        if keyMonitor == nil {
            keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
                guard let self, self.panel?.isKeyWindow == true else { return event }
                return self.handle(event) ? nil : event
            }
        }
        MiniBoxWindowPolicy.shared.show(panel, on: MiniBoxWindowPolicy.currentScreen)
    }

    func dismiss() {
        model.isPresented = false
        keyMonitor.map(NSEvent.removeMonitor)
        keyMonitor = nil
        panel?.orderOut(nil)
    }

    func windowDidResignKey(_ notification: Notification) {
        if panel?.styleMask.contains(.fullScreen) != true { dismiss() }
    }

    func windowWillClose(_ notification: Notification) { dismiss() }

    /// The main window when it is in front: its glass bar holds the magnifier that opened the search.
    private static var hostWindow: NSWindow? {
        guard let window = NSApp.keyWindow, window.isVisible, window.title == "Veto",
              window.frame.width >= minimum.width else { return nil }
        return window
    }

    nonisolated static let minimum = CGSize(width: 420, height: 300)

    /// The search's frame in screen points. It grows a little with large text, never past 1.15×, half the screen,
    /// or 62% of the window it hangs from. Under the main window's bar its right edge meets the magnifier.
    nonisolated static func frame(text: CGFloat, screen: CGRect, host: CGRect?, barHeight: CGFloat) -> CGRect {
        let scale = min(max(1, text), 1.15)
        var size = CGSize(width: min(MiniBoxWindowLayout.grid(Self.size.width * scale), screen.width * 0.5),
                          height: min(MiniBoxWindowLayout.grid(Self.size.height * scale), screen.height * 0.6))
        guard let host else { return MiniBoxWindowLayout.centered(size, in: screen) }
        let margin = MiniBoxFloatingPanelLayout.margin
        size.width = max(minimum.width, min(size.width, host.width * MiniBoxFloatingPanelLayout.maxWidthFraction))
        size.height = max(minimum.height, min(size.height, (host.height - barHeight) * MiniBoxFloatingPanelLayout.maxHeightFraction))
        // AppKit counts y from the bottom: the top edge sits just under the bar.
        var origin = CGPoint(x: host.maxX - margin - size.width, y: host.maxY - barHeight - 4 - size.height)
        origin.x = min(max(origin.x, screen.minX), screen.maxX - size.width)
        origin.y = min(max(origin.y, screen.minY), screen.maxY - size.height)
        return CGRect(origin: origin, size: size)
    }

    private func makePanel() -> NSWindow {
        let screen = MiniBoxWindowPolicy.currentScreen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let panel = NSWindow(contentRect: Self.frame(text: MiniBoxDisplayScale.shared.metrics.text, screen: screen, host: nil, barHeight: 0),
                             styleMask: MiniBoxWindowPolicy.style.subtracting(.fullSizeContentView), backing: .buffered, defer: false)
        panel.title = "Buscar em tudo"
        panel.delegate = self
        let host = NSHostingView(rootView: CommandPaletteView(model: model) { [weak self] in self?.run($0) }
            .miniBoxDisplay(showsToast: false))
        host.sizingOptions = []
        panel.contentView = host
        MiniBoxWindowDragInstaller.install(on: panel)
        // No saved frame: a size the user once dragged larger must not make every later search open giant.
        MiniBoxWindowPolicy.shared.install(panel, key: nil, minimum: Self.minimum)
        return panel
    }

    private func run(_ item: MiniBoxSearchResult) {
        dismiss()
        Task { @MainActor in item.perform() }
    }

    private func handle(_ event: NSEvent) -> Bool {
        switch Int(event.keyCode) {
        case kVK_DownArrow: model.move(1)
        case kVK_UpArrow: model.move(-1)
        case kVK_Return, kVK_ANSI_KeypadEnter: model.selected.map(run)
        case kVK_Escape: if !model.goBack() { dismiss() }
        case kVK_Tab: model.cycleCategory(event.modifierFlags.contains(.shift) ? -1 : 1)
        default: return false
        }
        return true
    }
}

struct CommandPaletteView: View {
    @Environment(\.miniboxScale) private var metrics
    @Bindable var model: CommandPaletteModel
    let onRun: (MiniBoxSearchResult) -> Void
    @FocusState private var isFocused: Bool
    private typealias Ink = MiniBoxTheme.Obsidian

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: MiniBoxWindowLayout.cornerRadius, style: .continuous)
        VStack(spacing: 0) {
            field
            line
            if model.isFiltered { ScrollView(.horizontal) { categories }.fixedSize(horizontal: false, vertical: true) }
            if model.results.isEmpty { nothing } else { list }
            line
            footer
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Ink.card, in: shape).clipShape(shape)
        .overlay(shape.strokeBorder(.white.opacity(0.16)))
        .environment(\.colorScheme, .dark)
        .onAppear(perform: focus)
        .onChange(of: model.focusTrigger) { focus() }
        // A message that arrives while the search is open appears without a new search.
        .onChange(of: model.isPresented ? MiniBoxCalmRadar.shared.revision : nil) { old, new in
            if old != nil, new != nil { model.refresh(keepsSelection: true) }
        }
    }

    private var line: some View { Rectangle().fill(Ink.line).frame(height: 1) }

    private func focus() {
        Task { @MainActor in
            isFocused = false
            await Task.yield()
            isFocused = true
        }
    }

    private var field: some View {
        HStack(spacing: metrics.space(12)) {
            Image(systemName: "magnifyingglass").font(.system(size: metrics.icon(17), weight: .semibold)).foregroundStyle(Ink.muted)
            TextField("O que você quer fazer?", text: $model.query).textFieldStyle(.plain)
                .font(metrics.font(18)).foregroundStyle(Ink.ink).focused($isFocused)
            if !model.query.isEmpty {
                Button { model.query = ""; focus() } label: { Image(systemName: "xmark.circle.fill").font(metrics.font(15)).foregroundStyle(Ink.faint) }
                    .buttonStyle(.plain).miniBoxIconLabel(name: "Limpar", side: .bottom)
            }
        }
        .padding(.horizontal, metrics.space(18)).frame(height: metrics.controlHeight(56))
        .miniBoxWindowDragHandle()
    }

    private var categories: some View {
        HStack(spacing: metrics.space(6)) {
            chip("Tudo", nil, count: model.counts.values.reduce(0, +))
            ForEach(model.categories) { chip($0.rawValue, $0, count: model.counts[$0, default: 0]) }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, metrics.space(14)).padding(.top, metrics.space(10))
    }

    private func chip(_ title: String, _ category: MiniBoxSearchCategory?, count: Int) -> some View {
        let isOn = model.category == category
        return Button { model.category = category } label: {
            HStack(spacing: metrics.space(6)) {
                Text(title).fontWeight(.semibold).foregroundStyle(isOn ? Ink.ink : Ink.muted)
                Text("\(count)").monospacedDigit().foregroundStyle(Ink.faint)
            }
            .font(metrics.font(.callout)).lineLimit(1).fixedSize()
            .padding(.horizontal, metrics.space(11)).frame(height: metrics.controlHeight(28))
            .background(.white.opacity(isOn ? 0.15 : 0.05), in: Capsule()).contentShape(Capsule())
        }
        .buttonStyle(.plain).accessibilityAddTraits(isOn ? .isSelected : [])
    }

    private var list: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: metrics.space(2)) {
                    ForEach(model.sections) { section in
                        if !section.title.isEmpty {
                            Text(section.title).font(metrics.font(.caption).weight(.semibold)).foregroundStyle(Ink.faint)
                                .padding(.horizontal, metrics.space(10)).padding(.top, metrics.space(8))
                        }
                        ForEach(section.items) { item in
                            CommandPaletteRow(item: item, isSelected: item.id == model.selectedID) { onRun(item) }.id(item.id)
                        }
                    }
                }
                .padding(metrics.space(8))
            }
            .onChange(of: model.selectedID) { _, id in if let id { proxy.scrollTo(id) } }
        }
        .frame(maxHeight: .infinity)
    }

    private var nothing: some View {
        VStack(spacing: metrics.space(8)) {
            Text(model.query.isEmpty ? "Nada aqui ainda" : "Nada com “\(model.query)”")
                .font(metrics.font(17, weight: .bold)).foregroundStyle(Ink.ink)
            Text("Tente outra palavra.").font(metrics.font(.body)).foregroundStyle(Ink.muted)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var footer: some View {
        HStack(spacing: metrics.space(14)) {
            Text("↑↓ escolher")
            Text(model.selectedID?.hasPrefix("prism.quickchat.") == true ? "↩ enviar" : "↩ abrir")
            Text("Tab filtrar")
            Spacer(minLength: 0)
            Text(model.isFiltered ? "Esc voltar" : "Esc fechar")
        }
        .font(metrics.font(.caption)).foregroundStyle(Ink.faint).lineLimit(1)
        .padding(.horizontal, metrics.space(18)).frame(height: metrics.controlHeight(34))
        .miniBoxWindowDragHandle()
    }
}

private struct CommandPaletteRow: View {
    @Environment(\.miniboxScale) private var metrics
    let item: MiniBoxSearchResult
    let isSelected: Bool
    let action: () -> Void
    @State private var isHovering = false
    private typealias Ink = MiniBoxTheme.Obsidian

    private var isShortcut: Bool { item.badge?.contains { "⌘⌥⌃⇧".contains($0) } == true }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: metrics.corner(9), style: .continuous)
        Button(action: action) {
            HStack(spacing: metrics.space(12)) {
                Image(systemName: item.symbolName).font(.system(size: metrics.icon(14), weight: .semibold)).foregroundStyle(item.accent)
                    .frame(width: metrics.icon(24))
                Text(item.title).font(metrics.font(14, weight: .medium)).foregroundStyle(Ink.ink).layoutPriority(1)
                Text(item.subtitle).font(metrics.font(.callout)).foregroundStyle(Ink.faint)
                Spacer(minLength: metrics.space(8))
                if let badge = item.badge {
                    Text(badge).font(metrics.font(.callout).weight(isShortcut ? .semibold : .regular))
                        .foregroundStyle(isShortcut ? Ink.muted : Ink.faint).fixedSize()
                }
            }
            .lineLimit(1)
            .padding(.horizontal, metrics.space(10)).frame(height: metrics.controlHeight(36))
            .background(.white.opacity(isSelected ? 0.13 : isHovering ? 0.06 : 0), in: shape)
            .contentShape(shape)
        }
        .buttonStyle(.plain).onHover { isHovering = $0 }
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}
