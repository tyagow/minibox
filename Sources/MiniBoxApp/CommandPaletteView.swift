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
    var query: String = "" {
        didSet {
            if query != oldValue {
                refreshResults(resetSelection: true)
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
    private(set) var categoryCounts: [MiniBoxSearchCategory: Int] = [:]
    private(set) var totalCount: Int = 0
    var selectedIndex: Int = 0
    var focusTrigger: Int = 0

    var selectedResult: MiniBoxSearchResult? {
        guard results.indices.contains(selectedIndex) else { return nil }
        return results[selectedIndex]
    }

    func resetAndRefresh() {
        query = ""
        selectedCategory = nil
        refreshResults(resetSelection: true)
        focusTrigger &+= 1
    }

    func refreshResults(resetSelection: Bool = false) {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        var mergedByID: [String: MiniBoxSearchResult] = [:]

        let directMatches = MiniBoxCommandSearch.shared.search(
            query: trimmed,
            category: nil,
            limit: 200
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
                    limit: 60
                )
                for item in synonymMatches {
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
            return lhs.title.localizedCaseInsensitiveCompare(rhs.title) == .orderedAscending
        }

        totalCount = allMatches.count

        var counts: [MiniBoxSearchCategory: Int] = [:]
        for item in allMatches {
            counts[item.category, default: 0] += 1
        }
        categoryCounts = counts

        if let selectedCategory {
            results = Array(allMatches.filter { $0.category == selectedCategory }.prefix(50))
        } else {
            results = Array(allMatches.prefix(50))
        }

        if resetSelection {
            selectedIndex = 0
        } else if results.isEmpty {
            selectedIndex = 0
        } else if selectedIndex >= results.count {
            selectedIndex = results.count - 1
        }
    }

    func moveSelection(by delta: Int) {
        let count = results.count
        guard count > 0 else { return }
        selectedIndex = ((selectedIndex + delta) % count + count) % count
    }

    func cycleCategory(forward: Bool) {
        let options: [MiniBoxSearchCategory?] = [nil] + MiniBoxSearchCategory.allCases.map { Optional($0) }
        let currentIdx = options.firstIndex(where: { $0 == selectedCategory }) ?? 0
        let delta = forward ? 1 : -1
        let nextIdx = ((currentIdx + delta) % options.count + options.count) % options.count
        selectedCategory = options[nextIdx]
    }
}

// MARK: - Command Palette Controller

@MainActor
final class CommandPaletteController: NSObject, NSWindowDelegate {
    private static let panelSize = NSSize(width: 640, height: 468)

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
        model.resetAndRefresh()
        positionPanelOnActiveScreen(panel)
        installKeyMonitor()

        NSApp.activate(ignoringOtherApps: true)
        panel.makeKeyAndOrderFront(nil)
    }

    func dismiss() {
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
        created.isMovableByWindowBackground = true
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
        hostingView.wantsLayer = true
        hostingView.layer?.backgroundColor = NSColor.clear.cgColor
        created.contentView = hostingView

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

        let size = Self.panelSize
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
            self?.handleKeyDown(event) ?? event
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
            dismiss()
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
    @State private var hoveredID: String?

    var body: some View {
        VStack(spacing: 0) {
            searchHeader

            Rectangle()
                .fill(MiniBoxTheme.hudHairline)
                .frame(height: 1)

            categoryBar

            Rectangle()
                .fill(MiniBoxTheme.hudHairline.opacity(0.65))
                .frame(height: 1)

            resultsList

            Rectangle()
                .fill(MiniBoxTheme.hudHairline)
                .frame(height: 1)

            dailyShortcutsStrip

            Rectangle()
                .fill(MiniBoxTheme.hudHairline.opacity(0.6))
                .frame(height: 1)

            footerBar
        }
        .frame(width: 640, height: 468)
        .background(
            ZStack {
                VisualEffectBlur(material: .hudWindow, blendingMode: .behindWindow, state: .active)
                MiniBoxTheme.hudFill.opacity(0.62)
            }
        )
        .clipShape(RoundedRectangle(cornerRadius: 15, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 15, style: .continuous)
                .strokeBorder(MiniBoxTheme.hudHairlineStrong, lineWidth: 0.9)
        )
        .shadow(color: Color.black.opacity(0.45), radius: 28, y: 14)
        .preferredColorScheme(.dark)
        .onAppear {
            focusSearchField()
        }
        .onChange(of: model.focusTrigger) { _, _ in
            focusSearchField()
        }
    }

    // MARK: - Search Bar

    private var searchHeader: some View {
        HStack(spacing: 11) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(model.query.isEmpty ? Color.white.opacity(0.55) : MiniBoxTheme.vermilion)

            TextField(
                "Search Prism sessions, Digest, Screenshots, Ticker, or run an action…",
                text: $model.query
            )
            .textFieldStyle(.plain)
            .font(.system(size: 15.5, weight: .regular))
            .foregroundStyle(Color.white.opacity(0.96))
            .focused($isSearchFocused)

            if !model.query.isEmpty {
                Button {
                    model.query = ""
                    focusSearchField()
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 13))
                        .foregroundStyle(Color.white.opacity(0.42))
                }
                .buttonStyle(.plain)
                .help("Clear search")
            }

            Text("\(model.results.count)")
                .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                .foregroundStyle(Color.white.opacity(0.56))
                .padding(.horizontal, 7)
                .padding(.vertical, 2.5)
                .background(
                    Capsule(style: .continuous)
                        .fill(Color.white.opacity(0.08))
                )

            Button {
                onDismiss()
            } label: {
                Text("Esc")
                    .font(.system(size: 10, weight: .semibold, design: .monospaced))
                    .foregroundStyle(Color.white.opacity(0.72))
                    .padding(.horizontal, 6.5)
                    .padding(.vertical, 3)
                    .background(
                        RoundedRectangle(cornerRadius: 5, style: .continuous)
                            .fill(Color.white.opacity(0.08))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 5, style: .continuous)
                            .strokeBorder(Color.white.opacity(0.16), lineWidth: 0.75)
                    )
            }
            .buttonStyle(.plain)
            .help("Close Command Palette")
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 13)
    }

    // MARK: - Category Filter Pills

    private var categoryBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                CategoryFilterPill(
                    title: "All",
                    symbolName: nil,
                    count: model.totalCount,
                    isSelected: model.selectedCategory == nil
                ) {
                    model.selectedCategory = nil
                }

                ForEach(MiniBoxSearchCategory.allCases) { category in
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
            .padding(.vertical, 8)
        }
        .background(Color.white.opacity(0.025))
    }

    // MARK: - Live Results List

    private var resultsList: some View {
        Group {
            if model.results.isEmpty {
                emptyState
            } else {
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(spacing: 3) {
                            ForEach(Array(model.results.enumerated()), id: \.element.id) { index, item in
                                CommandPaletteRow(
                                    item: item,
                                    isSelected: index == model.selectedIndex,
                                    isHovered: hoveredID == item.id,
                                    showCategoryTag: model.selectedCategory == nil
                                ) {
                                    onExecute(item)
                                }
                                .id(item.id)
                                .onHover { hovering in
                                    hoveredID = hovering ? item.id : (hoveredID == item.id ? nil : hoveredID)
                                    if hovering {
                                        model.selectedIndex = index
                                    }
                                }
                            }
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 8)
                    }
                    .onChange(of: model.selectedIndex) { _, newIndex in
                        guard model.results.indices.contains(newIndex) else { return }
                        let targetID = model.results[newIndex].id
                        withAnimation(.easeOut(duration: 0.12)) {
                            proxy.scrollTo(targetID)
                        }
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var emptyState: some View {
        VStack(spacing: 9) {
            Image(systemName: model.selectedCategory?.symbolName ?? "magnifyingglass")
                .font(.system(size: 24, weight: .medium))
                .foregroundStyle(Color.white.opacity(0.32))

            Text(model.query.isEmpty ? "No items in this category yet" : "No matches for \"\(model.query)\"")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(Color.white.opacity(0.78))

            Text("Try another keyword, or switch category filters with Tab.")
                .font(.system(size: 11.5))
                .foregroundStyle(Color.white.opacity(0.45))

            if model.selectedCategory != nil {
                Button {
                    model.selectedCategory = nil
                } label: {
                    Text("Show All Categories")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(Color.white.opacity(0.92))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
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

    // MARK: - Daily Shortcuts Strip & Footer Bar

    private var dailyShortcutsStrip: some View {
        HStack(spacing: 12) {
            Text("DAILY")
                .font(.system(size: 9, weight: .bold, design: .monospaced))
                .tracking(0.8)
                .foregroundStyle(Color.white.opacity(0.36))

            HStack(spacing: 10) {
                dailyShortcutChip(keys: "⌘⇧E", label: "Prism")
                dailyShortcutChip(keys: "⌥⌘E", label: "Toggle")
                dailyShortcutChip(keys: "⌘⇧X", label: "Snap")
                dailyShortcutChip(keys: "⌘⇧D", label: "Digest")
            }

            Spacer(minLength: 0)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 6.5)
        .background(Color.white.opacity(0.02))
    }

    private func dailyShortcutChip(keys: String, label: String) -> some View {
        HStack(spacing: 5) {
            Text(KeycapPill.spacedSymbols(keys))
                .font(.system(size: 9.5, weight: .semibold, design: .monospaced))
                .foregroundStyle(Color.white.opacity(0.72))
                .padding(.horizontal, 5)
                .padding(.vertical, 1.5)
                .background(
                    RoundedRectangle(cornerRadius: 4, style: .continuous)
                        .fill(Color.white.opacity(0.07))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 4, style: .continuous)
                        .strokeBorder(Color.white.opacity(0.12), lineWidth: 0.65)
                )

            Text(label)
                .font(.system(size: 10.5, weight: .medium))
                .foregroundStyle(Color.white.opacity(0.52))
        }
    }

    private var footerBar: some View {
        HStack(spacing: 10) {
            HStack(spacing: 6) {
                MiniBoxLogoMark(size: 14)
                Text("MiniBox Command")
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(Color.white.opacity(0.54))
            }

            Spacer()

            Text("↑↓ Navigate · ↩ Run · Tab Filter · Esc Close")
                .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                .foregroundStyle(Color.white.opacity(0.48))
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8.5)
        .background(Color.black.opacity(0.18))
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
    let title: String
    let symbolName: String?
    let count: Int
    let isSelected: Bool
    let action: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 5) {
                if let symbolName {
                    Image(systemName: symbolName)
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(isSelected ? MiniBoxTheme.vermilion : Color.white.opacity(0.55))
                }

                Text(title)
                    .font(.system(size: 11.5, weight: isSelected ? .semibold : .medium))
                    .foregroundStyle(isSelected ? Color.white : Color.white.opacity(isHovered ? 0.88 : 0.68))

                if count > 0 {
                    Text("\(count)")
                        .font(.system(size: 9.5, weight: .semibold, design: .monospaced))
                        .foregroundStyle(isSelected ? Color.white.opacity(0.88) : Color.white.opacity(0.44))
                }
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 4.5)
            .background(
                Capsule(style: .continuous)
                    .fill(
                        isSelected
                            ? MiniBoxTheme.vermilion.opacity(0.22)
                            : (isHovered ? Color.white.opacity(0.09) : Color.white.opacity(0.045))
                    )
            )
            .overlay(
                Capsule(style: .continuous)
                    .strokeBorder(
                        isSelected ? MiniBoxTheme.vermilion.opacity(0.55) : Color.white.opacity(0.10),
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
    let item: MiniBoxSearchResult
    let isSelected: Bool
    let isHovered: Bool
    let showCategoryTag: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 11) {
                iconBadge
                titleStack
                Spacer(minLength: 8)
                trailingMetadata
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7.5)
            .background(rowFill)
            .overlay(alignment: .leading) { selectionBar }
            .overlay(rowBorder)
            .contentShape(RoundedRectangle(cornerRadius: 8.5, style: .continuous))
        }
        .buttonStyle(.plain)
    }

    private var iconBadge: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .fill(item.accent.opacity(isSelected ? 0.24 : 0.14))
                .overlay(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .strokeBorder(
                            item.accent.opacity(isSelected ? 0.50 : 0.24),
                            lineWidth: 0.75
                        )
                )
            Image(systemName: item.symbolName)
                .font(.system(size: 12.5, weight: .semibold))
                .foregroundStyle(isSelected ? item.accent : item.accent.opacity(0.90))
        }
        .frame(width: 28, height: 28)
    }

    private var titleStack: some View {
        VStack(alignment: .leading, spacing: 1.5) {
            Text(item.title)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(Color.white.opacity(isSelected ? 0.98 : 0.88))
                .lineLimit(1)

            if !item.subtitle.isEmpty {
                Text(item.subtitle)
                    .font(.system(size: 11.5, weight: .regular))
                    .foregroundStyle(Color.white.opacity(isSelected ? 0.68 : 0.50))
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
        }
    }

    @ViewBuilder
    private var trailingMetadata: some View {
        if showCategoryTag {
            Text(item.category.rawValue)
                .font(.system(size: 9.5, weight: .medium))
                .foregroundStyle(Color.white.opacity(0.42))
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .background(
                    Capsule(style: .continuous)
                        .fill(Color.white.opacity(0.05))
                )
        }

        if let badge = item.badge, !badge.isEmpty {
            badgePill(badge)
        }

        if isSelected {
            Text("↩")
                .font(.system(size: 11, weight: .semibold, design: .monospaced))
                .foregroundStyle(MiniBoxTheme.vermilion)
        }
    }

    private func badgePill(_ raw: String) -> some View {
        let formatted = KeycapPill.spacedSymbols(raw)
        let fgOpacity = isSelected ? 0.95 : 0.72
        let bgOpacity = isSelected ? 0.14 : 0.075
        let borderOpacity = isSelected ? 0.24 : 0.13

        return Text(formatted)
            .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
            .foregroundStyle(Color.white.opacity(fgOpacity))
            .padding(.horizontal, 7)
            .padding(.vertical, 3)
            .background(
                RoundedRectangle(cornerRadius: 5.5, style: .continuous)
                    .fill(Color.white.opacity(bgOpacity))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 5.5, style: .continuous)
                    .strokeBorder(Color.white.opacity(borderOpacity), lineWidth: 0.75)
            )
    }

    private var rowFill: some View {
        let fill: Color = isSelected
            ? Color.white.opacity(0.11)
            : (isHovered ? Color.white.opacity(0.055) : Color.clear)
        return RoundedRectangle(cornerRadius: 8.5, style: .continuous).fill(fill)
    }

    @ViewBuilder
    private var selectionBar: some View {
        if isSelected {
            Capsule(style: .continuous)
                .fill(item.accent)
                .frame(width: 2.5, height: 18)
                .padding(.leading, 2.5)
        }
    }

    private var rowBorder: some View {
        RoundedRectangle(cornerRadius: 8.5, style: .continuous)
            .strokeBorder(isSelected ? Color.white.opacity(0.16) : Color.clear, lineWidth: 0.75)
    }
}
