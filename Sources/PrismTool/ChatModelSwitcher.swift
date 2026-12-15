import AppKit
import MiniBoxCore
import SwiftUI

enum PrismModelSwitcherSearch {
    static let recentKey = "minibox.prism.recentModels"

    // Persist identifiers only. Always use the live catalog for credentials and availability.
    static func remember(_ profile: PrismProfile, defaults: UserDefaults = .standard) {
        let id = "\(profile.backend.rawValue):\(profile.model)"
        let previous = defaults.stringArray(forKey: recentKey) ?? []
        defaults.set([id] + previous.filter { $0 != id }.prefix(2), forKey: recentKey)
    }

    static func prioritize(_ rows: [Row], recent: [String], active: PrismProfile) -> [Row] {
        let current = "\(active.backend.rawValue):\(MiniBoxSplashTier.from(profile: active)?.defaultModelID ?? active.model)"
        var remaining = rows
        var first: [Row] = []
        // Return switches back to the previous model instead of reselecting the active one.
        for id in recent.filter({ $0 != current }) + recent.filter({ $0 == current }) {
            guard let index = remaining.firstIndex(where: { $0.id == id }) else { continue }
            var row = remaining.remove(at: index)
            row.isRecent = true
            first.append(row)
        }
        return first + remaining
    }

    enum Category: String, CaseIterable {
        case all = "Todos", local = "Local", cli = "CLI / MCP", cloud = "Cloud"
    }

    struct Row: Identifiable {
        let backend: MiniBoxAIBackend
        let model: MiniBoxModelOption
        var tier: MiniBoxSplashTier?
        var missingKey = false
        var isRecent = false
        /// A server on another Mac of the user, such as the M5 Max. It is not a cloud.
        var isOwnServer = false

        var id: String { "\(backend.rawValue):\(model.id)" }
        var category: Category { backend.isLocal || isOwnServer ? .local : backend.usesHTTP ? .cloud : .cli }
        var provider: String { isOwnServer ? "M5 Max" : backend.shortName }
        var name: String { isOwnServer ? Self.shortName(model.id) : model.displayName }

        /// "org/Qwen3.8-Flash-Next-GSQ-…-GGUF:IQ3_S" reads as "Qwen3.8 Flash Next".
        static func shortName(_ id: String) -> String {
            let build: Set<String> = ["gsq", "rco", "gguf", "mlx", "mtp", "uncensored", "abliterated", "aggressive"]
            let words = (id.split(separator: "/").last.map(String.init) ?? id).split(separator: ":").first.map(String.init) ?? id
            let kept = words.split(separator: "-").prefix { !build.contains($0.lowercased()) }
            return kept.isEmpty ? words : kept.joined(separator: " ")
        }

        init(backend: MiniBoxAIBackend, model: MiniBoxModelOption, missingKey: Bool = false) {
            self.backend = backend
            self.model = model
            self.missingKey = missingKey
        }

        init(tier: MiniBoxSplashTier) {
            self.init(backend: .splashLocal, model: .init(id: tier.defaultModelID, displayName: tier.displayName))
            self.tier = tier
        }
    }

    // Keep provider and catalog order within each rank, including an unfiltered search.
    static func filter(_ rows: [Row], query: String, category: Category = .all) -> [Row] {
        let candidates = rows.filter { category == .all || $0.category == category }
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !term.isEmpty else { return candidates }
        return candidates.compactMap { row -> (Int, Row)? in
            let names = [row.tier?.rawValue ?? "", row.provider.lowercased(),
                         row.model.displayName.lowercased(), row.model.id.lowercased()]
            if names.contains(term) { return (0, row) }
            if names.contains(where: { $0.hasPrefix(term) }) { return (1, row) }
            // Prefix-only provider matches keep "pi" distinct from "API" and "Anthropic".
            let provider = row.backend.displayName.lowercased().split { !$0.isLetter && !$0.isNumber }
            if (term.count >= 3 && names.suffix(2).contains(where: { $0.contains(term) }))
                || provider.contains(where: { $0.hasPrefix(term) })
                || row.category.rawValue.lowercased().contains(term) { return (2, row) }
            return nil
        }.sorted { $0.0 < $1.0 }.map(\.1)
    }
}

struct PrismModelCommandOverlay: View {
    private typealias Search = PrismModelSwitcherSearch
    private enum Field { case search, model, endpoint, command }

    @Environment(\.miniboxScale) private var metrics
    let window: ChatWindowState
    private var session: PrismCardSession { window.session }
    private func dismiss() { window.showModelSwitcherPopover = false }
    private let splash = MiniBoxSplashTierState.shared
    private let catalog = MiniBoxModelCatalog.shared

    @State private var connected: [MiniBoxCLI] = []
    @State private var query = ""
    @State private var category = Search.Category.all
    @State private var selection: String?
    @State private var custom: PrismProfile?
    @FocusState private var focus: Field?

    private var active: PrismProfile { session.effectiveProfile }
    /// The user's own server stays in the list also while another model is active.
    private let ownServer = MiniBoxPrivateEndpoint.preferredFlashProfile()

    private func profile(for backend: MiniBoxAIBackend) -> PrismProfile {
        if backend == active.backend {
            return session.resolvedExecutionProfile(for: session.chatMode.routingTier)
        }
        if backend == .openAICompatible, var server = ownServer {
            server.effort = active.effort
            return server
        }
        return PrismProfile(backend: backend, effort: active.effort)
    }

    private func state(for profile: PrismProfile) -> MiniBoxProviderModelsState {
        catalog.state(for: profile.backend, endpointURL: profile.endpointURL,
                      apiKey: profile.apiKey, apiKeyEnvVar: profile.apiKeyEnvVar)
    }

    private func refresh(_ backend: MiniBoxAIBackend, force: Bool) async {
        guard backend.usesHTTP else { return }
        let profile = profile(for: backend)
        await catalog.refreshModels(for: backend, endpointURL: profile.endpointURL,
                                    apiKey: profile.apiKey, apiKeyEnvVar: profile.apiKeyEnvVar, force: force)
    }

    private var results: [Search.Row] {
        let providers: [MiniBoxAIBackend] = [
            .openAICompatible, .splashLocal, .ollama, .lmStudio, .codexCLI, .claudeCLI, .geminiCLI, .cursorCLI, .antigravityCLI, .piCLI, .customCLI,
            .openAI, .anthropic, .gemini, .grok, .openRouter
        ]
        var rows = MiniBoxSplashTier.allCases.filter { splash.installedTiers.contains($0) }.map(Search.Row.init(tier:))
        for backend in providers {
            let profile = profile(for: backend)
            let missing = backend.requiresAPIKey && !connected.contains { $0.cloud == backend } && profile.resolvedAPIKey() == nil
            var options = state(for: profile).models
            let isOwnServer = MiniBoxPrivateEndpoint.isRemote(profile)
            if backend == active.backend || isOwnServer, !profile.model.isEmpty, !options.contains(where: { $0.id == profile.model }) {
                options.insert(MiniBoxModelOption(id: profile.model), at: 0)
            }
            for model in options {
                if backend == .splashLocal, !splash.installedTiers.isEmpty {
                    var candidate = profile
                    candidate.model = model.id
                    if MiniBoxSplashTier.from(profile: candidate) != nil { continue }
                }
                var row = Search.Row(backend: backend, model: model, missingKey: missing)
                row.isOwnServer = isOwnServer
                rows.append(row)
            }
        }
        let filtered = Search.filter(rows, query: query, category: category)
        guard query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return filtered }
        return Search.prioritize(filtered, recent: UserDefaults.standard.stringArray(forKey: Search.recentKey) ?? [],
                                 active: active)
    }

    var body: some View {
        let rows = results
        let choices = rows.filter(canSelect)
        let selected = choices.first { $0.id == selection } ?? choices.first
        let shape = RoundedRectangle(cornerRadius: metrics.corner(MiniBoxTheme.Radius.panel), style: .continuous)
        VStack(spacing: 0) {
            searchHeader
            Rectangle().fill(MiniBoxTheme.Obsidian.line).frame(height: 1)
            filters
            if let draft = Binding($custom) {
                customEditor(draft)
            } else {
                modelList(rows, selected: selected?.id)
            }
            Rectangle().fill(MiniBoxTheme.Obsidian.line).frame(height: 1)
            effortStrip
            footer
        }
        .buttonStyle(.plain)
        .font(metrics.font(.callout))
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .contentShape(Rectangle())
        // The popover glass of every panel (docs/DESIGN_SYSTEM.md §6.3, §6.5): it follows Vidro, Fosco and Sólido.
        .background { ChatFloatingGlass() }
        .clipShape(shape)
        .overlay(shape.strokeBorder(MiniBoxTheme.GlassShell.cardRim, lineWidth: 0.75))
        .shadow(color: .black.opacity(0.42), radius: 22, y: 10)
        .onAppear {
            focus = .search
            window.handleModelKey = handleKey
        }
        .onDisappear { window.handleModelKey = nil }
        .task { await splash.refresh() }
        .task { connected = await MiniBoxCLI.connected() }
        .task(id: active.backend) { await refresh(active.backend, force: false) }
        .task { if ownServer != nil { await refresh(.openAICompatible, force: false) } }
        .onChange(of: query) { selection = nil; custom = nil }
        .onExitCommand(perform: dismiss)
    }

    private func canSelect(_ row: Search.Row) -> Bool {
        row.tier == nil || splash.switchingTo == nil
    }

    private func handleKey(_ code: UInt16) -> Bool {
        // Return, keypad Enter, Down and Up. Read the live selection even during a catalog refresh.
        guard custom == nil, [36, 76, 125, 126].contains(code) else { return false }
        let choices = results.filter(canSelect)
        guard !choices.isEmpty else { return true }
        let index = choices.firstIndex { $0.id == selection } ?? 0
        if code == 36 || code == 76 {
            apply(choices[index])
        } else {
            let step = code == 125 ? 1 : -1
            selection = choices[(index + step + choices.count) % choices.count].id
        }
        return true
    }

    private var searchHeader: some View {
        HStack(spacing: metrics.space(9)) {
            Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
            TextField("Buscar modelo, provedor ou CLI", text: $query, prompt: Text(""))
                .textFieldStyle(.plain)
                .font(metrics.font(13, weight: .medium))
                .focused($focus, equals: .search)
                .overlay(alignment: .leading) {
                    if query.isEmpty {
                        Text("Buscar modelo, provedor ou CLI… (qwen, deep, codex, opus, pi)")
                            .font(metrics.font(13, weight: .medium))
                            .foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.35)
                            .allowsHitTesting(false).accessibilityHidden(true)
                    }
                }
            KeycapPill("Esc", compact: true)
            Button(action: dismiss) {
                Image(systemName: "xmark").frame(width: metrics.controlHeight(28), height: metrics.controlHeight(28))
                    .background(MiniBoxTheme.Obsidian.pressed, in: Circle()).contentShape(Circle())
            }.miniBoxIconLabel(name: "Fechar", shortcut: "Esc", side: .bottom)
        }
        .padding(.horizontal, metrics.space(16)).padding(.vertical, metrics.space(12))
    }

    private var filters: some View {
        HStack(spacing: metrics.space(6)) {
            ForEach(Search.Category.allCases, id: \.self) { group in
                MiniBoxPopoverSegment(group.rawValue, selected: category == group, accent: prismAccent) {
                    category = group
                    selection = nil
                    custom = nil
                    focus = .search
                }
            }
        }
        .padding(.horizontal, metrics.space(12)).padding(.vertical, metrics.space(8))
    }

    private func modelList(_ rows: [Search.Row], selected: String?) -> some View {
        ScrollViewReader { scroll in
            ScrollView {
                LazyVStack(spacing: metrics.space(3)) {
                    let term = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                    let recent = rows.filter(\.isRecent)
                    if !recent.isEmpty {
                        recentStrip(recent, selected: selected).id("recent-models")
                    }
                    if (category == .all || category == .local), !splash.installedTiers.isEmpty,
                       rows.contains(where: { $0.tier != nil }) || term == "fast" || term == "deep" {
                        splashStrip(selected: recent.contains { $0.id == selected } ? nil : selected).id("splash-tiers")
                    }
                    ForEach(rows.filter { $0.tier == nil && !$0.isRecent }) { row in
                        modelRow(row, selected: row.id == selected)
                    }
                    if rows.isEmpty {
                        Text("Nenhum modelo encontrado").foregroundStyle(.secondary).padding()
                    }
                }
                .padding(.horizontal, metrics.space(12)).padding(.bottom, metrics.space(8))
            }
            // The rows fade at the edges instead of being sliced by the divider.
            .mask { ChatScrollEdgeMask(height: metrics.space(12)) }
            .onChange(of: selected) { _, id in
                if let row = rows.first(where: { $0.id == id }) {
                    if row.isRecent { scroll.scrollTo("recent-models", anchor: .top) }
                    else if row.tier != nil { scroll.scrollTo("splash-tiers", anchor: .top) }
                    else { scroll.scrollTo(row.id) }
                }
            }
        }
    }

    private func recentStrip(_ rows: [Search.Row], selected: String?) -> some View {
        VStack(alignment: .leading, spacing: metrics.space(4)) {
            Text("Recentes").font(metrics.font(.caption)).foregroundStyle(.secondary)
            HStack(spacing: metrics.space(6)) {
                ForEach(rows) { row in
                    let label = row.tier.map { $0 == .fast ? "Qwen4 Fast" : "Qwen3.8 Deep" }
                        ?? "\(row.provider) · \(row.name)"
                    Button { apply(row) } label: {
                        HStack(spacing: metrics.space(4)) {
                            Text(label).lineLimit(1).truncationMode(.middle)
                            if row.id == selected { Image(systemName: "return") }
                        }
                        .font(metrics.font(11, weight: .semibold))
                        .padding(.horizontal, metrics.space(6))
                        .frame(maxWidth: .infinity, minHeight: metrics.controlHeight(30))
                        .background(row.id == selected ? prismAccent.opacity(ChatStyle.Sidebar.selectedOpacity) : MiniBoxTheme.Obsidian.pressed, in: Capsule())
                        .overlay(Capsule().strokeBorder(row.id == selected ? prismAccent.opacity(0.4) : .clear))
                    }
                    .disabled(!canSelect(row))
                    .help(label)
                    .accessibilityAddTraits(row.id == selected ? .isSelected : [])
                }
            }
        }
        .padding(.bottom, metrics.space(6))
    }

    private func splashStrip(selected: String?) -> some View {
        VStack(spacing: metrics.space(6)) {
            HStack(spacing: metrics.space(8)) {
                ForEach(MiniBoxSplashTier.allCases) { tier in
                    let row = Search.Row(tier: tier)
                    let installed = splash.installedTiers.contains(tier)
                    let resident = splash.activeTier == tier && splash.switchingTo == nil
                    Button { apply(row) } label: {
                        MiniBoxPopoverCard(isSelected: selected == row.id, accent: prismAccent) {
                            VStack(alignment: .leading, spacing: metrics.space(5)) {
                                HStack(spacing: metrics.space(5)) {
                                    Image(systemName: tier == .fast ? "bolt.fill" : "brain")
                                        .foregroundStyle(tier == .fast ? MiniBoxTheme.signalAmber : Color.purple)
                                    Text("\(tier.tierName) · \(tier.displayName)")
                                        .font(metrics.font(13, weight: .semibold))
                                    Spacer(minLength: 0)
                                    if resident {
                                        Circle().fill(MiniBoxTheme.signalGreen).frame(width: 7, height: 7)
                                            .accessibilityLabel("Residente")
                                    }
                                }
                                Text(tier == .fast ? ":8000 · ~65–100 t/s · 1M ctx" : ":8001 · ~14–18 t/s · 256K ctx")
                                    .font(metrics.font(.caption)).foregroundStyle(.secondary)
                            }
                            .lineLimit(1).minimumScaleFactor(0.5)
                            .padding(metrics.space(10))
                        }
                    }
                    .id(row.id)
                    .disabled(!installed || splash.switchingTo != nil)
                    .help(installed ? tier.summary : "Não instalado")
                }
            }
            Text(splash.statusMessage ?? "Splash · 48 GB · um modelo por vez")
                .font(metrics.font(.caption)).foregroundStyle(.secondary)
        }
        .padding(.bottom, metrics.space(5))
    }

    private func modelRow(_ row: Search.Row, selected: Bool) -> some View {
        let backend = row.backend
        let current = backend == active.backend && row.model.id == active.model
        let symbol = row.isOwnServer ? "desktopcomputer" : backend.isLocal ? "cpu" : backend.usesHTTP ? "cloud" : "terminal"
        let badge = row.missingKey ? "Conectar" : current ? "Ativo" : row.isOwnServer ? "Sua rede" : row.category == .cli ? "CLI" : row.category.rawValue
        return HStack(spacing: metrics.space(6)) {
            Button { apply(row) } label: {
                HStack(spacing: metrics.space(8)) {
                    Image(systemName: symbol).frame(width: metrics.icon(18)).foregroundStyle(.secondary)
                    Text(row.provider).foregroundStyle(.secondary)
                    Text(row.name).font(metrics.font(13, weight: .medium))
                        .truncationMode(.middle).layoutPriority(1)
                    Spacer(minLength: 0)
                    if current { Image(systemName: "checkmark").foregroundStyle(.mint) }
                    Text(badge)
                        .font(metrics.font(10, weight: .semibold))
                        .foregroundStyle(row.missingKey ? MiniBoxTheme.signalAmber : MiniBoxTheme.Obsidian.ink)
                        .padding(.horizontal, metrics.space(8)).padding(.vertical, metrics.space(2))
                        .background(MiniBoxTheme.Obsidian.pressed, in: Capsule())
                        .fixedSize()
                    if selected { Image(systemName: "return").foregroundStyle(.secondary) }
                }
                .lineLimit(1)
                .frame(maxWidth: .infinity, minHeight: metrics.controlHeight(35))
                .contentShape(Rectangle())
            }
            .help(row.missingKey ? "Conecte \(backend.shortName) em Ajustes" : row.model.id)
            .accessibilityAddTraits(selected ? .isSelected : [])
            if backend.usesHTTP {
                let loading = state(for: profile(for: backend)).isLoading
                Button { Task { await refresh(backend, force: true) } } label: {
                    if loading {
                        ProgressView().controlSize(.mini)
                    } else {
                        Image(systemName: "arrow.clockwise").foregroundStyle(.secondary)
                    }
                }
                .frame(width: metrics.controlHeight(24), height: metrics.controlHeight(24))
                .disabled(loading)
                .miniBoxIconLabel(name: "Atualizar modelos de \(backend.shortName)", side: .bottom)
            }
        }
        .padding(.horizontal, metrics.space(8))
        .background(selected ? prismAccent.opacity(ChatStyle.Sidebar.selectedOpacity) : .clear,
                    in: RoundedRectangle(cornerRadius: metrics.corner(MiniBoxTheme.Radius.control), style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: metrics.corner(MiniBoxTheme.Radius.control), style: .continuous)
            .strokeBorder(selected ? prismAccent.opacity(0.4) : .clear))
    }

    private func apply(_ row: Search.Row) {
        if let tier = row.tier {
            session.switchSplash(to: tier)
        } else {
            var next = profile(for: row.backend)
            next.model = row.model.id
            if (row.backend == .customCLI && next.customCommand.isEmpty)
                || (row.backend == .openAICompatible && active.backend != .openAICompatible && !row.isOwnServer) {
                edit(next)
                return
            }
            applyProfile(next)
        }
        dismiss()
    }

    private func applyProfile(_ profile: PrismProfile) {
        var next = profile
        if let tier = MiniBoxSplashTier.from(profile: next) {
            next.endpointURL = tier.endpointURL
        } else if next.backend == .splashLocal, next.model == "auto", MiniBoxSplashTier.from(profile: active) != nil {
            next.endpointURL = next.backend.defaultEndpointURL
        }
        session.setProfileOverride(next)
        Search.remember(next)
    }

    private func edit(_ profile: PrismProfile) {
        custom = profile.sanitizedForSessionStorage()
        focus = profile.backend == .customCLI ? .command : profile.backend == .openAICompatible ? .endpoint : .model
    }

    private func customEditor(_ draft: Binding<PrismProfile>) -> some View {
        let backend = draft.wrappedValue.backend
        return ScrollView {
            VStack(alignment: .leading, spacing: metrics.space(8)) {
                Text(backend.displayName).font(metrics.font(.headline))
                if backend == .openAICompatible {
                    field("Endpoint URL", text: draft.endpointURL, target: .endpoint)
                } else if backend == .customCLI {
                    field("Comando CLI que lê stdin", text: draft.customCommand, target: .command)
                }
                field("ID do modelo", text: draft.model, target: .model)
            }
            .padding(.horizontal, metrics.space(14))
        }
        .onSubmit { finish() }
    }

    private func field(_ label: String, text: Binding<String>, target: Field) -> some View {
        VStack(alignment: .leading, spacing: metrics.space(3)) {
            Text(label).font(metrics.font(.caption)).foregroundStyle(.secondary)
            MiniBoxPopoverCard {
                TextField(label, text: text).textFieldStyle(.plain)
                    .font(metrics.font(.mono)).padding(metrics.space(8))
                    .focused($focus, equals: target)
            }
        }
    }

    private func finish() {
        if var custom {
            custom.model = custom.model.trimmingCharacters(in: .whitespacesAndNewlines)
            custom.endpointURL = custom.endpointURL.trimmingCharacters(in: .whitespacesAndNewlines)
            custom.customCommand = custom.customCommand.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !custom.model.isEmpty else { focus = .model; return }
            guard custom.backend != .customCLI || !custom.customCommand.isEmpty else { focus = .command; return }
            custom.effort = active.effort
            applyProfile(custom)
        }
        dismiss()
    }

    private var effortStrip: some View {
        let levels: [(PrismEffort, String)] = [(.low, PrismEffort.low.label), (.medium, PrismEffort.medium.label), (.high, PrismEffort.high.label), (.xhigh, PrismEffort.xhigh.label)]
        return HStack(spacing: metrics.space(6)) {
            Image(systemName: "brain").foregroundStyle(.secondary).help("Quanto pensar")
            ForEach(levels, id: \.0) { effort, label in
                MiniBoxPopoverSegment(label, selected: active.effort == effort, accent: prismAccent) {
                    var profile = active
                    profile.effort = effort
                    session.setProfileOverride(profile)
                }
            }
        }
        .padding(.horizontal, metrics.space(12)).padding(.vertical, metrics.space(8))
    }

    private var footer: some View {
        HStack(spacing: metrics.space(9)) {
            Button {
                if custom == nil { edit(active) } else { custom = nil; focus = .search }
            } label: {
                Label(metrics.text > 1.35 ? "ID / URL" : "ID / Endpoint customizado",
                      systemImage: custom == nil ? "plus" : "minus")
            }
            Spacer(minLength: 0)
            if session.profileOverride != nil {
                Button(metrics.text > 1.35 ? "Auto" : "Voltar para Auto") {
                    session.setProfileOverride(nil)
                    custom = nil
                    focus = .search
                }
            }
            Button {
                let tier = session.chatMode.routingTier
                let current = session.resolvedExecutionProfile(for: tier)
                PrismConfigStore.shared.routing[tier] = current
                ToastHUD.shared.show(title: "Padrão \(tier.shortLabel) atualizado", subtitle: current.badgeLabel,
                                     symbolName: "checkmark.circle.fill", accent: prismAccent)
            } label: { Image(systemName: "star") }
            .disabled(custom != nil)
            .miniBoxIconLabel(name: "Salvar como padrão para \(session.chatMode.routingTier.shortLabel)")
            Button("Concluído", action: finish).buttonStyle(ChatPrimaryButton()).help("Concluído (⌘M / Esc)")
        }
        .font(metrics.font(12, weight: .medium))
        .lineLimit(1).minimumScaleFactor(0.5)
        .padding(.horizontal, metrics.space(14)).padding(.bottom, metrics.space(12))
    }
}
