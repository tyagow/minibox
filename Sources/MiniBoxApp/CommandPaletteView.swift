import AppKit
import Carbon.HIToolbox
import MiniBoxCore
import Observation
import SwiftUI

// MARK: - Key-Capable Borderless Panel

@MainActor
private final class CommandPalettePanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

// MARK: - Natural-Intent PT-BR + EN Query Expander

enum CommandPaletteIntentExpander {
    struct IntentRule: Sendable {
        let triggers: [String]
        let expansions: [String]
    }

    private static let phraseRules: [IntentRule] = [
        IntentRule(
            triggers: ["war room", "warroom", "sala de guerra"],
            expansions: ["war room", "ticker"]
        ),
        IntentRule(
            triggers: ["ler depois", "read later"],
            expansions: ["digest", "queue", "drop"]
        ),
        IntentRule(
            triggers: ["print screen", "captura de tela", "tirar print"],
            expansions: ["capture", "screenshot", "snapshot"]
        ),
        IntentRule(
            triggers: ["quick chat", "chat rapido", "pesquisa rapida", "perguntar ia", "ask ai"],
            expansions: ["quick chat", "prism"]
        ),
        IntentRule(
            triggers: ["em voz alta", "ler texto", "audio brief"],
            expansions: ["audio", "listen", "brief"]
        )
    ]

    private static let tokenRules: [IntentRule] = [
        IntentRule(
            triggers: ["esconder", "ocultar", "sumir", "minimizar", "mostrar", "aparecer", "toggle", "hide", "show"],
            expansions: ["toggle", "hide", "show"]
        ),
        IntentRule(
            triggers: ["ouvir", "voz", "falar", "audio", "escutar", "narrar", "narracao", "listen", "speak", "voice", "pausar", "play", "pause"],
            expansions: ["audio", "listen", "play"]
        ),
        IntentRule(
            triggers: ["print", "captura", "capturar", "tela", "recorte", "foto", "screenshot", "snap", "colar", "galeria"],
            expansions: ["capture", "screenshot", "snapshot", "paste"]
        ),
        IntentRule(
            triggers: ["chat", "perguntar", "pergunta", "pesquisar", "pesquisa", "buscar", "duvida", "ask", "research", "question", "ia", "ai"],
            expansions: ["quick chat", "prism", "research"]
        ),
        IntentRule(
            triggers: ["resumo", "resumir", "explicar", "explica", "entender", "analisar", "analise", "visao", "diagrama", "espacial", "3d", "ultimo", "reabrir", "explain", "summarize", "summary", "analyze"],
            expansions: ["prism", "summarize", "analyze", "spatial", "reopen"]
        ),
        IntentRule(
            triggers: ["fila", "briefing", "executivo", "pauta", "triagem", "guardar", "salvar", "inbox", "queue", "digest", "triage"],
            expansions: ["digest", "queue", "briefing", "drop"]
        ),
        IntentRule(
            triggers: ["noticias", "noticia", "alerta", "alertas", "urgente", "breaking", "hud", "barra", "letreiro", "feed", "rss", "news", "alert", "ticker", "agentes", "mcp", "incidente", "incidentes", "guerra"],
            expansions: ["ticker", "hud", "breaking", "war room", "agents", "mcp"]
        ),
        IntentRule(
            triggers: ["config", "configuracoes", "preferencias", "atalhos", "atalho", "chave", "api", "atualizar", "novidades", "inicio", "home"],
            expansions: ["settings", "shortcuts", "ai", "update", "changelog", "hub"]
        )
    ]

    static func normalize(_ raw: String) -> String {
        raw.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: .current)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Returns `(expandedQuery, scorePenalty)` pairs for natural PT-BR + EN verbs/phrases.
    static func expandedQueries(for rawQuery: String) -> [(query: String, penalty: Int)] {
        let normalized = normalize(rawQuery)
        guard normalized.count >= 2 else { return [] }

        var candidates: [(String, Int)] = []
        var seen: Set<String> = [normalized]

        func appendCandidate(_ candidate: String, penalty: Int) {
            let norm = normalize(candidate)
            guard !norm.isEmpty, seen.insert(norm).inserted else { return }
            candidates.append((norm, penalty))
        }

        // 1. Phrase-level matches (e.g. "war room", "ler depois")
        for rule in phraseRules {
            let matched = rule.triggers.contains { trigger in
                normalized == trigger
                    || normalized.contains(trigger)
                    || (normalized.count >= 3 && trigger.hasPrefix(normalized))
            }
            if matched {
                for expansion in rule.expansions {
                    appendCandidate(expansion, penalty: 3)
                }
            }
        }

        // 2. Token-level matches (supports both single verbs like "esconder" and combos like "esconder prism")
        let tokens = normalized.split(whereSeparator: \.isWhitespace).map(String.init)
        if tokens.count == 1, let token = tokens.first {
            for rule in tokenRules where matchesToken(token, triggers: rule.triggers) {
                for expansion in rule.expansions {
                    appendCandidate(expansion, penalty: 4)
                }
            }
        } else if tokens.count > 1 {
            var matchedAnyToken = false
            for (index, token) in tokens.enumerated() {
                for rule in tokenRules where matchesToken(token, triggers: rule.triggers) {
                    matchedAnyToken = true
                    for expansion in rule.expansions.prefix(2) {
                        var rewritten = tokens
                        rewritten[index] = expansion
                        appendCandidate(rewritten.joined(separator: " "), penalty: 3)
                    }
                }
            }
            if matchedAnyToken && candidates.isEmpty {
                for token in tokens {
                    for rule in tokenRules where matchesToken(token, triggers: rule.triggers) {
                        for expansion in rule.expansions.prefix(2) {
                            appendCandidate(expansion, penalty: 6)
                        }
                    }
                }
            }
        }

        return candidates
    }

    private static func matchesToken(_ token: String, triggers: [String]) -> Bool {
        triggers.contains { trigger in
            token == trigger || (token.count >= 3 && trigger.hasPrefix(token))
        }
    }
}

// MARK: - Palette ViewModel

@MainActor
@Observable
final class CommandPaletteModel {
    private static let preferredQuickShortcutOrder: [String] = [
        "⌥⇧SPACE", "⌘⇧E", "⌥⌘E", "⌥⇧E", "⌘⇧X", "⌘⇧D", "⌥⇧⌘T", "⌘⇧L", "⌘⇧M"
    ]

    private static let shortcutModifierSymbols: Set<Character> = ["⌘", "⌥", "⌃", "⇧"]

    var query: String = "" {
        didSet {
            if query != oldValue {
                refreshResults(resetSelection: query.isEmpty)
            }
        }
    }

    var selectedCategory: MiniBoxSearchCategory? = nil {
        didSet {
            if selectedCategory != oldValue {
                refreshResults(resetSelection: true)
            }
        }
    }

    private(set) var results: [MiniBoxSearchResult] = []
    private(set) var quickActionCount: Int = 0
    private(set) var recentCount = 0
    private(set) var categoryCounts: [MiniBoxSearchCategory: Int] = [:]
    private(set) var totalCount: Int = 0
    var selectedIndex: Int = 0
    var focusTrigger: Int = 0
    var isPresented = false

    var trimmedQuery: String {
        query.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var isCuratedDefaultMode: Bool {
        trimmedQuery.isEmpty && selectedCategory == nil
    }

    var showsCategoryBar: Bool {
        !isCuratedDefaultMode
    }

    var visibleCategories: [MiniBoxSearchCategory] {
        if trimmedQuery.isEmpty {
            return MiniBoxSearchCategory.allCases
        }
        return MiniBoxSearchCategory.allCases.filter { category in
            (categoryCounts[category] ?? 0) > 0 || selectedCategory == category
        }
    }

    var selectedResult: MiniBoxSearchResult? {
        guard results.indices.contains(selectedIndex) else { return nil }
        return results[selectedIndex]
    }

    static func isShortcutBadge(_ badge: String?) -> Bool {
        guard let badge, !badge.isEmpty else { return false }
        return badge.contains { shortcutModifierSymbols.contains($0) }
    }

    private static func normalizedShortcutKey(_ badge: String) -> String {
        badge.filter { !$0.isWhitespace }.uppercased()
    }

    func resetAndRefresh() {
        query = ""
        selectedCategory = nil
        refreshResults(resetSelection: true)
        focusTrigger &+= 1
    }

    func refreshResults(resetSelection: Bool = false) {
        let previousID = resetSelection ? nil : selectedResult?.id
        let trimmed = trimmedQuery
        var mergedByID: [String: MiniBoxSearchResult] = [:]

        let directMatches = MiniBoxCommandSearch.shared.search(
            query: trimmed,
            category: nil,
            limit: .max
        )
        for item in directMatches {
            mergedByID[item.id] = item
        }

        if !trimmed.isEmpty {
            let expanded = CommandPaletteIntentExpander.expandedQueries(for: trimmed)
            for (expandedQuery, penalty) in expanded {
                let synonymMatches = MiniBoxCommandSearch.shared.search(
                    query: expandedQuery,
                    category: nil,
                    limit: .max
                )
                for item in synonymMatches {
                    // Never synthesize dynamic Quick Chat ask rows from expanded synonym tokens.
                    if item.id.hasPrefix("prism.quickchat.") { continue }
                    let adjustedScore = max(1, item.score - penalty)
                    if let existing = mergedByID[item.id], existing.score >= adjustedScore {
                        continue
                    }
                    mergedByID[item.id] = MiniBoxSearchResult(
                        id: item.id,
                        title: item.title,
                        subtitle: item.subtitle,
                        category: item.category,
                        symbolName: item.symbolName,
                        accent: item.accent,
                        badge: item.badge,
                        score: adjustedScore,
                        perform: item.perform
                    )
                }
            }
        }

        let allMatches = mergedByID.values.sorted { lhs, rhs in
            if lhs.score != rhs.score { return lhs.score > rhs.score }
            let order = lhs.title.localizedCaseInsensitiveCompare(rhs.title)
            return order == .orderedSame ? lhs.id < rhs.id : order == .orderedAscending
        }

        totalCount = allMatches.count

        var counts: [MiniBoxSearchCategory: Int] = [:]
        for item in allMatches {
            counts[item.category, default: 0] += 1
        }
        categoryCounts = counts

        if trimmed.isEmpty && selectedCategory == nil {
            let curated = curateDefaultResults(from: allMatches)
            let featuredIDs = Set(curated.results.map(\.id))
            results = curated.results + allMatches.filter { !featuredIDs.contains($0.id) }
            quickActionCount = curated.quickActionCount
            recentCount = curated.results.count - quickActionCount
        } else {
            quickActionCount = 0
            recentCount = 0
            if let selectedCategory {
                results = allMatches.filter { $0.category == selectedCategory }
            } else {
                results = allMatches
            }
        }

        selectedIndex = previousID.flatMap { id in results.firstIndex { $0.id == id } } ?? 0
    }

    private func curateDefaultResults(
        from allMatches: [MiniBoxSearchResult]
    ) -> (results: [MiniBoxSearchResult], quickActionCount: Int) {
        let sortedActions = allMatches
            .filter { $0.category == .action }
            .sorted { lhs, rhs in
                let lhsRank = quickActionRank(for: lhs)
                let rhsRank = quickActionRank(for: rhs)
                if lhsRank != rhsRank { return lhsRank < rhsRank }
                if lhs.score != rhs.score { return lhs.score > rhs.score }
                return lhs.title.localizedCaseInsensitiveCompare(rhs.title) == .orderedAscending
            }

        var quickActions: [MiniBoxSearchResult] = []
        var seenShortcutKeys: Set<String> = []
        for action in sortedActions {
            guard quickActions.count < 6 else { break }
            if let badge = action.badge, Self.isShortcutBadge(badge) {
                let normalizedKey = Self.normalizedShortcutKey(badge)
                guard seenShortcutKeys.insert(normalizedKey).inserted else { continue }
            }
            quickActions.append(action)
        }

        let recentItems = Array(
            allMatches
                .filter { $0.category != .action }
                .prefix(3)
        )

        return (quickActions + recentItems, quickActions.count)
    }

    private func quickActionRank(for item: MiniBoxSearchResult) -> Int {
        guard let badge = item.badge, Self.isShortcutBadge(badge) else {
            return 200
        }
        let normalizedKey = Self.normalizedShortcutKey(badge)
        if let preferredIndex = Self.preferredQuickShortcutOrder.firstIndex(of: normalizedKey) {
            return preferredIndex
        }
        return 100
    }

    func moveSelection(by delta: Int) {
        let count = results.count
        guard count > 0 else { return }
        selectedIndex = ((selectedIndex + delta) % count + count) % count
    }

    func cycleCategory(forward: Bool) {
        let options: [MiniBoxSearchCategory?] = [nil] + visibleCategories.map { Optional($0) }
        guard options.count > 1 else { return }
        let currentIdx = options.firstIndex(where: { $0 == selectedCategory }) ?? 0
        let delta = forward ? 1 : -1
        let nextIdx = ((currentIdx + delta) % options.count + options.count) % options.count
        selectedCategory = options[nextIdx]
    }
}

// MARK: - Command Palette Controller

@MainActor
final class CommandPaletteController: NSObject, NSWindowDelegate {
    private static let panelSize = NSSize(width: 580, height: 412)

    private let model = CommandPaletteModel()
    private var panel: CommandPalettePanel?
    private var keyMonitor: Any?

    var isVisible: Bool {
        panel?.isVisible == true
    }

    func toggle() {
        if isVisible {
            dismiss()
        } else {
            show()
        }
    }

    func show() {
        let panel = ensurePanel()
        model.isPresented = true
        model.resetAndRefresh()
        positionPanelOnActiveScreen(panel)
        installKeyMonitor()

        NSApp.activate(ignoringOtherApps: true)
        panel.makeKeyAndOrderFront(nil)
    }

    func dismiss() {
        model.isPresented = false
        removeKeyMonitor()
        panel?.orderOut(nil)
    }

    func windowDidResignKey(_ notification: Notification) {
        dismiss()
    }

    // MARK: - Private Setup & Events

    private func ensurePanel() -> CommandPalettePanel {
        if let panel {
            return panel
        }

        let created = CommandPalettePanel(
            contentRect: NSRect(origin: .zero, size: Self.panelSize),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        created.level = .floating
        created.isOpaque = false
        created.backgroundColor = .clear
        created.hasShadow = true
        created.hidesOnDeactivate = false
        created.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        created.delegate = self

        let rootView = CommandPaletteView(
            model: model,
            onExecute: { [weak self] item in
                self?.execute(item)
            },
            onDismiss: { [weak self] in
                self?.dismiss()
            }
        )
        let hostingView = NSHostingView(rootView: rootView)
        hostingView.sizingOptions = []
        hostingView.wantsLayer = true
        hostingView.layer?.backgroundColor = NSColor.clear.cgColor
        created.contentView = hostingView
        MiniBoxWindowDragInstaller.install(on: created)

        self.panel = created
        return created
    }

    private func positionPanelOnActiveScreen(_ panel: NSPanel) {
        let mouseLocation = NSEvent.mouseLocation
        let activeScreen = NSScreen.screens.first { NSMouseInRect(mouseLocation, $0.frame, false) }
            ?? NSScreen.main
            ?? NSScreen.screens.first

        guard let visible = activeScreen?.visibleFrame else {
            panel.center()
            return
        }

        let scale = max(1, MiniBoxDisplayScale.shared.metrics(.hub).text)
        let size = NSSize(width: min(visible.width - 24, Self.panelSize.width * scale),
                          height: min(visible.height - 24, Self.panelSize.height * scale))
        let x = round(visible.midX - size.width / 2)
        // Upper-middle Spotlight/Raycast vertical placement (AppKit origin is bottom-left).
        let y = round(visible.minY + (visible.height - size.height) * 0.68)
        let clampedX = min(max(x, visible.minX + 12), max(visible.minX + 12, visible.maxX - size.width - 12))
        let clampedY = min(max(y, visible.minY + 12), max(visible.minY + 12, visible.maxY - size.height - 12))
        panel.setFrame(NSRect(x: clampedX, y: clampedY, width: size.width, height: size.height), display: true)
    }

    private func execute(_ item: MiniBoxSearchResult) {
        dismiss()
        let action = item.perform
        Task { @MainActor in
            await Task.yield()
            action()
        }
    }

    private func installKeyMonitor() {
        removeKeyMonitor()
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self else { return event }
            return self.handleKeyDown(event)
        }
    }

    private func removeKeyMonitor() {
        if let keyMonitor {
            NSEvent.removeMonitor(keyMonitor)
            self.keyMonitor = nil
        }
    }

    private func handleKeyDown(_ event: NSEvent) -> NSEvent? {
        guard panel?.isVisible == true, panel?.isKeyWindow == true else {
            return event
        }

        switch Int(event.keyCode) {
        case kVK_DownArrow:
            model.moveSelection(by: 1)
            return nil
        case kVK_UpArrow:
            model.moveSelection(by: -1)
            return nil
        case kVK_Return, kVK_ANSI_KeypadEnter:
            if let selected = model.selectedResult {
                execute(selected)
            }
            return nil
        case kVK_Escape:
            if !model.query.isEmpty {
                model.query = ""
            } else if model.selectedCategory != nil {
                model.selectedCategory = nil
            } else {
                dismiss()
            }
            return nil
        case kVK_Tab:
            let forward = !event.modifierFlags.contains(.shift)
            model.cycleCategory(forward: forward)
            return nil
        default:
            return event
        }
    }
}

// MARK: - Command Palette View

struct CommandPaletteView: View {
    @Bindable var model: CommandPaletteModel
    let onExecute: (MiniBoxSearchResult) -> Void
    let onDismiss: () -> Void

    @FocusState private var isSearchFocused: Bool
    private var metrics: MiniBoxScaleMetrics { MiniBoxDisplayScale.shared.metrics(.hub) }

    var body: some View {
        VStack(spacing: 0) {
            searchHeader.miniBoxWindowDragHandle()

            Rectangle()
                .fill(MiniBoxTheme.hudHairline)
                .frame(height: 1)

            if model.showsCategoryBar {
                categoryBar

                Rectangle()
                    .fill(MiniBoxTheme.hudHairline.opacity(0.65))
                    .frame(height: 1)
            }

            resultsList

            Rectangle()
                .fill(MiniBoxTheme.hudHairline.opacity(0.85))
                .frame(height: 1)

            footerBar.miniBoxWindowDragHandle()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .environment(\.miniboxScale, metrics)
        .background(
            ZStack {
                VisualEffectBlur(material: .hudWindow, blendingMode: .behindWindow, state: .active)
                MiniBoxTheme.hudFill.opacity(0.64)
            }
        )
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(MiniBoxTheme.hudHairlineStrong, lineWidth: 0.9)
        )
        .shadow(color: Color.black.opacity(0.45), radius: 28, y: 14)
        .preferredColorScheme(.dark)
        .onAppear {
            focusSearchField()
        }
        .onChange(of: model.isPresented ? MiniBoxCalmRadar.shared.revision : nil) { old, new in
            if old != nil, new != nil { model.refreshResults() }
        }
        .onChange(of: model.focusTrigger) { _, _ in
            focusSearchField()
        }
    }

    // MARK: - Search Bar

    private var searchHeader: some View {
        HStack(spacing: 10) {
            Image(systemName: "magnifyingglass")
                .font(metrics.font(15, weight: .medium))
                .foregroundStyle(model.query.isEmpty ? Color.white.opacity(0.48) : MiniBoxTheme.vermilion)

            TextField(
                "Search or type a command…",
                text: $model.query
            )
            .textFieldStyle(.plain)
            .font(metrics.font(15, weight: .regular))
            .foregroundStyle(Color.white.opacity(0.96))
            .focused($isSearchFocused)

            if !model.query.isEmpty {
                Button {
                    model.query = ""
                    focusSearchField()
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(metrics.font(13))
                        .foregroundStyle(Color.white.opacity(0.38))
                }
                .buttonStyle(.plain)
                .help("Clear search")
            }
        }
        .padding(.horizontal, 15)
        .padding(.vertical, 11.5)
    }

    // MARK: - Category Filter Pills

    private var categoryBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 5) {
                CategoryFilterPill(
                    title: "All",
                    symbolName: nil,
                    count: model.totalCount,
                    isSelected: model.selectedCategory == nil
                ) {
                    model.selectedCategory = nil
                }

                ForEach(model.visibleCategories) { category in
                    CategoryFilterPill(
                        title: category.rawValue,
                        symbolName: category.symbolName,
                        count: model.categoryCounts[category] ?? 0,
                        isSelected: model.selectedCategory == category
                    ) {
                        model.selectedCategory = category
                    }
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 6.5)
        }
        .background(Color.white.opacity(0.02))
    }

    // MARK: - Live Results List

    private var resultsList: some View {
        Group {
            if model.results.isEmpty {
                emptyState
            } else {
                ScrollViewReader { proxy in
                    ScrollView {
                        if model.isCuratedDefaultMode {
                            curatedResultsContent
                        } else {
                            filteredResultsContent
                        }
                    }
                    .onChange(of: model.selectedIndex, initial: true) { _, _ in
                        if let id = model.selectedResult?.id { proxy.scrollTo(id) }
                    }
                    .onChange(of: model.focusTrigger) { _, _ in
                        if let id = model.selectedResult?.id { proxy.scrollTo(id, anchor: .top) }
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var curatedResultsContent: some View {
        let quickCount = min(model.quickActionCount, model.results.count)
        let quickItems = Array(model.results.prefix(quickCount).enumerated())
        let recentItems = Array(model.results.dropFirst(quickCount).prefix(model.recentCount).enumerated())
        let featuredCount = quickCount + recentItems.count

        return LazyVStack(alignment: .leading, spacing: 1.5) {
            if !quickItems.isEmpty {
                sectionHeader("QUICK ACTIONS", topPadding: 2)

                ForEach(quickItems, id: \.element.id) { index, item in
                    resultRow(item: item, index: index, presentation: .quickAction)
                }
            }

            if !recentItems.isEmpty {
                sectionHeader("RECENT", topPadding: quickItems.isEmpty ? 2 : 7)

                ForEach(recentItems, id: \.element.id) { offset, item in
                    resultRow(item: item, index: quickCount + offset, presentation: .recentItem)
                }
            }
            if featuredCount < model.results.count {
                sectionHeader("ALL OTHER RESULTS", topPadding: 7)
                ForEach(Array(model.results.dropFirst(featuredCount).enumerated()), id: \.element.id) { offset, item in
                    resultRow(item: item, index: featuredCount + offset, presentation: .searchResult(showCategoryTag: true))
                }
            }
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 6)
    }

    private var filteredResultsContent: some View {
        LazyVStack(spacing: 2) {
            ForEach(Array(model.results.enumerated()), id: \.element.id) { index, item in
                resultRow(
                    item: item,
                    index: index,
                    presentation: .searchResult(showCategoryTag: model.selectedCategory == nil)
                )
            }
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 7)
    }

    private func sectionHeader(_ title: String, topPadding: CGFloat) -> some View {
        Text(title)
            .font(metrics.font(9.5, weight: .semibold, design: .monospaced))
            .tracking(0.9)
            .foregroundStyle(Color.white.opacity(0.35))
            .padding(.horizontal, 9)
            .padding(.top, topPadding)
            .padding(.bottom, 2)
    }

    private func resultRow(
        item: MiniBoxSearchResult,
        index: Int,
        presentation: CommandPaletteRow.Presentation
    ) -> some View {
        CommandPaletteRow(
            item: item,
            isSelected: index == model.selectedIndex,
            presentation: presentation
        ) {
            onExecute(item)
        }
        .id(item.id)
    }

    private var emptyState: some View {
        VStack(spacing: 8) {
            Image(systemName: model.selectedCategory?.symbolName ?? "magnifyingglass")
                .font(metrics.font(22, weight: .medium))
                .foregroundStyle(Color.white.opacity(0.28))

            Text(model.trimmedQuery.isEmpty ? "No items in this category yet" : "No matches for \"\(model.trimmedQuery)\"")
                .font(metrics.font(13, weight: .semibold))
                .foregroundStyle(Color.white.opacity(0.76))

            Text("Try another keyword, or switch categories with Tab.")
                .font(metrics.font(11.5))
                .foregroundStyle(Color.white.opacity(0.42))

            if model.selectedCategory != nil {
                Button {
                    model.selectedCategory = nil
                } label: {
                    Text("Show All Categories")
                        .font(metrics.font(11, weight: .semibold))
                        .foregroundStyle(Color.white.opacity(0.92))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 4.5)
                        .background(
                            Capsule(style: .continuous)
                                .fill(MiniBoxTheme.vermilion.opacity(0.85))
                        )
                }
                .buttonStyle(.plain)
                .padding(.top, 2)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: - Footer Bar

    private var footerBar: some View {
        let item = model.selectedResult
        let escape = !model.query.isEmpty ? "Limpar" : model.selectedCategory != nil ? "Todas" : "Fechar"
        return VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 8) {
                if let item {
                    Label(item.category.rawValue, systemImage: item.category.symbolName)
                        .font(metrics.font(10.5, weight: .semibold))
                        .padding(.horizontal, 8).padding(.vertical, 3)
                        .background(item.accent.opacity(0.24), in: Capsule())
                        .fixedSize()
                    Text(item.title)
                        .font(metrics.font(12, weight: .medium))
                        .lineLimit(1)
                        .help(item.subtitle)
                    Spacer(minLength: 0)
                    if let badge = item.badge, CommandPaletteModel.isShortcutBadge(badge) {
                        Text(KeycapPill.spacedSymbols(badge)).fixedSize()
                    }
                } else {
                    Text("Nenhum resultado")
                    Spacer()
                }
                Text("\(item == nil ? 0 : model.selectedIndex + 1) de \(model.results.count)")
                    .monospacedDigit().fixedSize()
            }
            .foregroundStyle(.white.opacity(0.94))

            HStack(spacing: 12) {
                if item != nil { Text("↑↓ Navegar    ↩ Executar") }
                Text("Tab / ⇧Tab Filtrar")
                Spacer(minLength: 0)
                Text("Esc \(escape)")
            }
            .foregroundStyle(.white.opacity(0.68))
        }
        .font(metrics.font(11, weight: .medium))
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(Color.black.opacity(0.16))
    }

    private func focusSearchField() {
        Task { @MainActor in
            isSearchFocused = false
            await Task.yield()
            isSearchFocused = true
        }
    }
}

// MARK: - Category Pill

private struct CategoryFilterPill: View {
    @Environment(\.miniboxScale) private var metrics
    let title: String
    let symbolName: String?
    let count: Int
    let isSelected: Bool
    let action: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 4.5) {
                if let symbolName {
                    Image(systemName: symbolName)
                        .font(metrics.font(9.5, weight: .semibold))
                        .foregroundStyle(isSelected ? MiniBoxTheme.vermilion : Color.white.opacity(0.50))
                }

                Text(title)
                    .font(metrics.font(11, weight: isSelected ? .semibold : .medium))
                    .foregroundStyle(isSelected ? Color.white : Color.white.opacity(isHovered ? 0.86 : 0.64))

                if count > 0 {
                    Text("\(count)")
                        .font(metrics.font(9, weight: .semibold, design: .monospaced))
                        .foregroundStyle(isSelected ? Color.white.opacity(0.84) : Color.white.opacity(0.40))
                }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 3.5)
            .background(
                Capsule(style: .continuous)
                    .fill(
                        isSelected
                            ? MiniBoxTheme.vermilion.opacity(0.20)
                            : (isHovered ? Color.white.opacity(0.08) : Color.white.opacity(0.04))
                    )
            )
            .overlay(
                Capsule(style: .continuous)
                    .strokeBorder(
                        isSelected ? MiniBoxTheme.vermilion.opacity(0.50) : Color.white.opacity(0.09),
                        lineWidth: 0.75
                    )
            )
            .contentShape(Capsule(style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            withAnimation(MiniBoxTheme.hoverAnimation) {
                isHovered = hovering
            }
        }
    }
}

// MARK: - Result Row

private struct CommandPaletteRow: View {
    @Environment(\.miniboxScale) private var metrics
    enum Presentation {
        case quickAction
        case recentItem
        case searchResult(showCategoryTag: Bool)
    }

    let item: MiniBoxSearchResult
    let isSelected: Bool
    @State private var isHovered = false
    let presentation: Presentation
    let action: () -> Void

    private var isSingleLineCurated: Bool {
        switch presentation {
        case .quickAction, .recentItem:
            return true
        case .searchResult:
            return false
        }
    }

    private var displayTitle: String {
        guard let badge = item.badge, !badge.isEmpty else { return item.title }
        let redundantSuffix = " (\(badge))"
        if item.title.hasSuffix(redundantSuffix) {
            return String(item.title.dropLast(redundantSuffix.count))
        }
        return item.title
    }

    private var displaySubtitle: String? {
        guard case .searchResult = presentation else { return nil }
        let cleaned = item.subtitle.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else { return nil }
        if cleaned.caseInsensitiveCompare(displayTitle) == .orderedSame {
            return nil
        }
        return cleaned
    }

    var body: some View {
        Button(action: action) {
            HStack(spacing: isSingleLineCurated ? 9.5 : 10) {
                iconBadge
                titleStack
                Spacer(minLength: 8)
                trailingMetadata
            }
            .padding(.horizontal, 9)
            .padding(.vertical, isSingleLineCurated ? 4.5 : 6)
            .background(rowFill)
            .overlay(alignment: .leading) { selectionBar }
            .overlay(rowBorder)
            .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
    }

    private var iconBadge: some View {
        let boxSize = metrics.icon(isSingleLineCurated ? 22 : 25)
        let cornerRadius: CGFloat = isSingleLineCurated ? 5.5 : 6.5
        let symbolSize: CGFloat = isSingleLineCurated ? 11 : 12

        return ZStack {
            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                .fill(item.accent.opacity(isSelected ? 0.22 : 0.13))
                .overlay(
                    RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                        .strokeBorder(
                            item.accent.opacity(isSelected ? 0.44 : 0.20),
                            lineWidth: 0.7
                        )
                )
            Image(systemName: item.symbolName)
                .font(metrics.font(symbolSize, weight: .semibold))
                .foregroundStyle(isSelected ? item.accent : item.accent.opacity(0.88))
        }
        .frame(width: boxSize, height: boxSize)
    }

    private var titleStack: some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(displayTitle)
                .font(metrics.font(12.5, weight: .medium))
                .foregroundStyle(Color.white.opacity(isSelected ? 0.98 : 0.86))
                .lineLimit(1)
                .truncationMode(.tail)

            if let subtitle = displaySubtitle {
                Text(subtitle)
                    .font(metrics.font(11, weight: .regular))
                    .foregroundStyle(Color.white.opacity(isSelected ? 0.60 : 0.44))
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
        }
    }

    @ViewBuilder
    private var trailingMetadata: some View {
        switch presentation {
        case .quickAction:
            if let badge = item.badge, !badge.isEmpty {
                badgePill(badge)
            }

        case .recentItem:
            mutedAppLabel(item.category.rawValue)

        case .searchResult(let showCategoryTag):
            if let badge = item.badge, CommandPaletteModel.isShortcutBadge(badge) {
                badgePill(badge)
            } else if !showCategoryTag, let badge = item.badge, !badge.isEmpty {
                badgePill(badge)
            } else if showCategoryTag {
                if item.category == .action, let badge = item.badge, !badge.isEmpty {
                    badgePill(badge)
                } else {
                    mutedAppLabel(item.category.rawValue)
                }
            }
        }

        if isSelected {
            Text("↩")
                .font(metrics.font(10.5, weight: .semibold, design: .monospaced))
                .foregroundStyle(MiniBoxTheme.vermilion)
        }
    }

    private func mutedAppLabel(_ text: String) -> some View {
        Text(text)
            .font(metrics.font(10.5, weight: .regular))
            .foregroundStyle(Color.white.opacity(isSelected ? 0.56 : 0.36))
            .lineLimit(1)
    }

    private func badgePill(_ raw: String) -> some View {
        let formatted = KeycapPill.spacedSymbols(raw)
        let fgOpacity = isSelected ? 0.92 : 0.68
        let bgOpacity = isSelected ? 0.13 : 0.065
        let borderOpacity = isSelected ? 0.22 : 0.11

        return Text(formatted)
            .font(metrics.font(10, weight: .semibold, design: .monospaced))
            .foregroundStyle(Color.white.opacity(fgOpacity))
            .padding(.horizontal, 6.5)
            .padding(.vertical, 2.5)
            .background(
                RoundedRectangle(cornerRadius: 5, style: .continuous)
                    .fill(Color.white.opacity(bgOpacity))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 5, style: .continuous)
                    .strokeBorder(Color.white.opacity(borderOpacity), lineWidth: 0.7)
            )
    }

    private var rowFill: some View {
        let fill: Color = isSelected
            ? Color.white.opacity(0.10)
            : (isHovered ? Color.white.opacity(0.05) : Color.clear)
        return RoundedRectangle(cornerRadius: 8, style: .continuous).fill(fill)
    }

    @ViewBuilder
    private var selectionBar: some View {
        if isSelected {
            Capsule(style: .continuous)
                .fill(item.accent)
                .frame(width: 2.5, height: isSingleLineCurated ? 15 : 17)
                .padding(.leading, 2.5)
        }
    }

    private var rowBorder: some View {
        RoundedRectangle(cornerRadius: 8, style: .continuous)
            .strokeBorder(isSelected ? Color.white.opacity(0.14) : Color.clear, lineWidth: 0.7)
    }
}
