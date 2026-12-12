import AppKit
import MiniBoxCore
import Observation
import SwiftUI
import UniformTypeIdentifiers

/// Hub Studio view for configuring the MiniBox Universal Hover Widget and per-app macOS profiles.
/// Users can pick any running app, any installed app in `/Applications`, or any `.app` bundle via Finder.
struct MiniBoxAppProfilesView: View {
    @Environment(\.miniboxScale) private var metrics
    let onResetWidgetPosition: () -> Void

    @Bindable private var contextStore = MiniBoxAppContextStore.shared
    @State private var selectedProfileID: UUID?
    @State private var searchQuery = ""
    @State private var showingAddAppSheet = false
    @State private var discoveredApps: [MiniBoxInstalledApp] = []
    @State private var appPickerSearch = ""
    @State private var choosingProfile = false

    private var filteredProfiles: [MiniBoxAppHoverProfile] {
        let q = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return contextStore.profiles }
        return contextStore.profiles.filter { profile in
            [profile.appName, profile.bundleIdentifier, profile.ruleSummary,
             profile.defaultWorkspacePath ?? "", profile.quickPromptHint ?? "",
             profile.focusChannels.map { "#\($0)" }.joined(separator: " ")]
                .contains { $0.localizedStandardContains(q) }
        }
    }

    private var selectedProfile: MiniBoxAppHoverProfile? {
        contextStore.profiles.first { $0.id == selectedProfileID }
    }

    var body: some View {
        GeometryReader { geometry in
            let listWidth = min(geometry.size.width * 0.34, metrics.space(258))
            let compact = geometry.size.width - listWidth < max(440, 420 * metrics.text)
            VStack(spacing: 0) {
                headerBar(compact: compact)
                Divider()
                HStack(spacing: 0) {
                    if !compact {
                        profileListPane.frame(width: listWidth)
                        Divider()
                    }
                    profileInspectorPane
                        .id(selectedProfileID)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
        }
        .background(MiniBoxTheme.canvasBackground)
        .onAppear {
            syncRequestedSelection()
        }
        .onChange(of: contextStore.requestedFocusProfileID) { _, _ in
            syncRequestedSelection()
        }
        .sheet(isPresented: $showingAddAppSheet) {
            addAnyAppSheet
        }
    }

    // MARK: - Top Control Header

    private func headerBar(compact: Bool) -> some View {
        HStack(spacing: metrics.space(10)) {
            if compact {
                Button {
                    choosingProfile = true
                } label: {
                    Label(selectedProfile?.appName ?? "Buscar perfil", systemImage: "magnifyingglass")
                        .lineLimit(1)
                }
                .help("Buscar e selecionar perfil")
                .popover(isPresented: $choosingProfile, arrowEdge: .bottom) {
                    profileListPane.frame(width: metrics.space(286), height: 390)
                }
            } else {
                Text("Perfis por app").font(metrics.font(.title))
            }
            Spacer(minLength: 0)
            Menu {
                Toggle("Automação por app", isOn: $contextStore.isContextEngineEnabled)
                Toggle("Mudar layout e filtros do Ticker no ⌘Tab", isOn: $contextStore.autoSwitchTickerLayout)
                Divider()
                if !contextStore.lastExternalAppName.isEmpty {
                    Button("Editar app ativo · \(contextStore.lastExternalAppName)") {
                        if let profile = contextStore.ensureProfileForCurrentApp() {
                            select(profile)
                        }
                    }
                }
                Button("Redefinir posição", action: onResetWidgetPosition)
            } label: {
                Label(contextStore.isContextEngineEnabled ? "Automação" : "Automação pausada",
                      systemImage: "slider.horizontal.3")
            }
            .fixedSize()
            Button {
                discoveredApps = MiniBoxAppContextStore.discoverInstalledApps()
                appPickerSearch = ""
                showingAddAppSheet = true
            } label: {
                Label("Adicionar app", systemImage: "plus")
            }
            .buttonStyle(.borderedProminent)
            .fixedSize()
        }
        .font(metrics.font(.callout))
        .padding(.horizontal, metrics.space(14))
        .padding(.vertical, metrics.space(10))
    }

    // MARK: - Left Profile List

    private var profileListPane: some View {
        VStack(spacing: 0) {
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass")
                    .font(metrics.font(11.5))
                    .foregroundStyle(.secondary)
                TextField("Buscar perfil ou canal…", text: $searchQuery)
                    .onSubmit { if let first = filteredProfiles.first { select(first) } }
                    .textFieldStyle(.plain)
                    .font(metrics.font(12))
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(MiniBoxTheme.subtleFill)
            )
            .padding(12)

            ScrollView {
                LazyVStack(spacing: 5) {
                    if filteredProfiles.isEmpty {
                        Text("Nenhum perfil encontrado").foregroundStyle(.secondary)
                    }
                    ForEach(filteredProfiles) { profile in
                        profileListRow(profile)
                    }
                }
                .padding(.horizontal, 10)
                .padding(.bottom, 12)
            }

            Rectangle()
                .fill(MiniBoxTheme.hairline)
                .frame(height: 1)

            HStack {
                Text("\(filteredProfiles.count) apps")
                    .font(metrics.font(11, weight: .medium))
                    .foregroundStyle(.secondary)
                Spacer()
                Button("Restaurar presets") {
                    contextStore.resetStarterProfiles()
                    searchQuery = ""
                    selectedProfileID = contextStore.profiles.first?.id
                }
                .buttonStyle(.plain)
                .font(metrics.font(11, weight: .medium))
                .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 9)
        }
    }

    private func profileListRow(_ profile: MiniBoxAppHoverProfile) -> some View {
        let isSelected = selectedProfileID == profile.id
        let isActiveNow = contextStore.activeProfile?.id == profile.id

        return Button {
            select(profile)
        } label: {
            HStack(spacing: 9) {
                appIconView(path: profile.appPath, bundleID: profile.bundleIdentifier, symbol: profile.symbolName, size: 26)
                    .opacity(profile.isEnabled ? 1.0 : 0.45)

                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 5) {
                        Text(profile.appName)
                            .font(metrics.font(12.5, weight: .semibold))
                            .foregroundStyle(profile.isEnabled ? .primary : .secondary)
                            .lineLimit(1)

                        if isActiveNow {
                            Circle()
                                .fill(MiniBoxTheme.signalGreen)
                                .frame(width: 6, height: 6)
                        }
                    }

                    Text(profile.ruleSummary)
                        .font(metrics.font(10.5))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }

                Spacer(minLength: 4)

                if !profile.isEnabled {
                    Text("OFF")
                        .font(metrics.font(9, weight: .bold, design: .monospaced))
                        .foregroundStyle(.secondary)
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .background(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(isSelected ? MiniBoxTheme.vermilion.opacity(0.14) : Color.clear)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .strokeBorder(isSelected ? MiniBoxTheme.vermilion.opacity(0.35) : Color.clear, lineWidth: 1)
            )
            .contentShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
        }
        .buttonStyle(.plain)
    }

    // MARK: - Right Profile Inspector

    @ViewBuilder
    private var profileInspectorPane: some View {
        if let profile = selectedProfile {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    // Identity card
                    HStack(spacing: 14) {
                        appIconView(
                            path: profile.appPath,
                            bundleID: profile.bundleIdentifier,
                            symbol: profile.symbolName,
                            size: 44
                        )

                        VStack(alignment: .leading, spacing: 3) {
                            Text(profile.appName)
                                .font(metrics.font(17, weight: .bold))
                            Text(profile.bundleIdentifier.isEmpty ? "Correspondência por nome do app" : profile.bundleIdentifier)
                                .font(metrics.font(11, design: .monospaced))
                                .foregroundStyle(.secondary)
                        }

                        Spacer()

                        Toggle(isOn: Binding(
                            get: { profile.isEnabled },
                            set: { newVal in
                                updateProfile(profile) { $0.isEnabled = newVal }
                            }
                        )) {
                            Text(profile.isEnabled ? "Ativo" : "Pausado")
                                .font(metrics.font(12, weight: .semibold))
                        }
                        .toggleStyle(.switch)

                        Button(role: .destructive) {
                            let idToDelete = profile.id
                            contextStore.deleteProfile(id: idToDelete)
                            selectedProfileID = contextStore.profiles.first?.id
                        } label: {
                            Image(systemName: "trash")
                                .font(metrics.font(12))
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        .help("Remover perfil deste aplicativo")
                    }

                    effectivePreview(profile)

                    // 1. Ticker HUD Behavior
                    VStack(alignment: .leading, spacing: 8) {
                        Text("COMPORTAMENTO DO TICKER HUD AO ENTRAR NESTE APP")
                            .font(metrics.font(10.5, weight: .bold, design: .monospaced))
                            .foregroundStyle(.secondary)

                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 152 * metrics.text), spacing: 8)], spacing: 8) {
                            ForEach(MiniBoxAppTickerBehavior.allCases) { behavior in
                                let selected = profile.tickerBehavior == behavior
                                Button {
                                    updateProfile(profile) { $0.tickerBehavior = behavior }
                                } label: {
                                    HStack(spacing: 7) {
                                        Image(systemName: behavior.symbolName)
                                            .font(metrics.font(11.5, weight: .semibold))
                                            .foregroundStyle(selected ? MiniBoxTheme.vermilion : .secondary)
                                        Text(behavior.displayName)
                                            .font(metrics.font(11.5, weight: selected ? .semibold : .medium))
                                            .fixedSize(horizontal: false, vertical: true)
                                        Spacer(minLength: 0)
                                    }
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 8)
                                    .background(
                                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                                            .fill(selected ? MiniBoxTheme.vermilion.opacity(0.14) : MiniBoxTheme.subtleFill)
                                    )
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                                            .strokeBorder(selected ? MiniBoxTheme.vermilion.opacity(0.45) : MiniBoxTheme.hairline, lineWidth: 1)
                                    )
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }

                    // 2. DND & Widget Visibility
                    VStack(alignment: .leading, spacing: 10) {
                        Text("SILÊNCIO & VISIBILIDADE")
                            .font(metrics.font(10.5, weight: .bold, design: .monospaced))
                            .foregroundStyle(.secondary)

                        Toggle(isOn: Binding(
                            get: { profile.enableDND },
                            set: { newVal in
                                updateProfile(profile) { $0.enableDND = newVal }
                            }
                        )) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Ativar DND Automático (Não Perturbe)")
                                    .font(metrics.font(12.5, weight: .semibold))
                                Text("Silencia sons e promoções do Ticker enquanto este app estiver em foco, restaurando ao sair.")
                                    .font(metrics.font(11))
                                    .foregroundStyle(.secondary)
                            }
                        }
                        .toggleStyle(.switch)

                    }

                    // 3. Quick Chat Pi Workspace Binding
                    VStack(alignment: .leading, spacing: 8) {
                        Text("PASTA DO PROJETO PARA QUICK CHAT (⚡ PI FULL POWER)")
                            .font(metrics.font(10.5, weight: .bold, design: .monospaced))
                            .foregroundStyle(.secondary)

                        HStack(spacing: 8) {
                            Image(systemName: "folder.fill")
                                .foregroundStyle(MiniBoxTheme.signalAmber)
                            Text(profile.defaultWorkspacePath ?? "Nenhuma pasta vinculada (usa projeto padrão do Quick Chat)")
                                .font(metrics.font(12, design: profile.defaultWorkspacePath != nil ? .monospaced : .default))
                                .foregroundStyle(profile.defaultWorkspacePath != nil ? .primary : .secondary)
                                .lineLimit(1)
                                .truncationMode(.middle)

                            Spacer()

                            Button("Escolher Pasta…") {
                                pickWorkspaceFolder(for: profile)
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)

                            if profile.defaultWorkspacePath != nil {
                                Button("Limpar") {
                                    updateProfile(profile) { $0.defaultWorkspacePath = nil }
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.small)
                            }
                        }
                        .padding(10)
                        .background(
                            RoundedRectangle(cornerRadius: 9, style: .continuous)
                                .fill(MiniBoxTheme.subtleFill)
                        )
                    }

                    // 4. Focus Channels & Quick Prompt Hint
                    VStack(alignment: .leading, spacing: 10) {
                        Text("CANAIS EM FOCO & AÇÃO RÁPIDA NO HOVER")
                            .font(metrics.font(10.5, weight: .bold, design: .monospaced))
                            .foregroundStyle(.secondary)

                        ProfileChannelsEditor(channels: profile.focusChannels) { channels in
                            updateProfile(profile) { $0.focusChannels = channels }
                        }

                        VStack(alignment: .leading, spacing: 4) {
                            Text("Prompt rápido sugerido no MiniBox (envia como rascunho seguro para o ⚡ Pi)")
                                .font(metrics.font(11.5, weight: .medium))
                            TextField(
                                "ex.: Revise o diff atual ou explique o erro neste repositório",
                                text: Binding(
                                    get: { profile.quickPromptHint ?? "" },
                                    set: { newVal in
                                        updateProfile(profile) { $0.quickPromptHint = newVal }
                                    }
                                )
                            )
                            .textFieldStyle(.roundedBorder)
                        }
                    }
                }
                .padding(22)
            }
        } else {
            VStack(spacing: 10) {
                Image(systemName: "app.badge.checkmark")
                    .font(metrics.font(32))
                    .foregroundStyle(.secondary)
                Text("Selecione ou adicione um aplicativo")
                    .font(metrics.font(14, weight: .semibold))
                Text("Configure como o painel MiniBox e o Quick Chat ⚡ Pi se comportam em cada app do seu Mac.")
                    .font(metrics.font(12))
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 360)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    // Read only the selected rules. Simulating activation would change the real HUD and DND.
    private func effectivePreview(_ profile: MiniBoxAppHoverProfile) -> some View {
        let effective = contextStore.isContextEngineEnabled && profile.isEnabled ? profile : nil
        let layout = contextStore.autoSwitchTickerLayout ? effective?.tickerBehavior ?? .keep : .keep
        let channels = (contextStore.autoSwitchTickerLayout ? effective?.focusChannels ?? [] : []).map { "#\($0)" }.joined(separator: "  ")
        let prompt = effective?.quickPromptHint?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return MiniAppSurface(padding: 12, elevated: true) {
            VStack(alignment: .leading, spacing: metrics.space(6)) {
                Label("Prévia ao ativar \(profile.appName)", systemImage: "eye")
                    .font(metrics.font(.headline))
                if effective == nil {
                    Text(profile.isEnabled ? "Automação por app desligada" : "Perfil pausado")
                        .foregroundStyle(MiniBoxTheme.signalAmber)
                }
                Grid(alignment: .topLeading, horizontalSpacing: 14, verticalSpacing: metrics.space(5)) {
                    previewRow("Ticker", layout.displayName + (effective != nil && !contextStore.autoSwitchTickerLayout
                        ? " · troca automática desligada" : ""))
                    previewRow("DND", effective?.enableDND == true ? "Ativar enquanto estiver em foco" : "Usar ajuste global")
                    previewRow("Projeto Pi", effective?.defaultWorkspacePath ?? "Padrão do Quick Chat")
                    previewRow("Canais", channels.isEmpty ? "Sem filtro do perfil" : channels)
                    previewRow("Quick Chat", prompt.isEmpty ? "Sem sugestão" : prompt)
                }
                .textSelection(.enabled)
            }
            .font(metrics.font(.callout))
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func previewRow(_ label: String, _ value: String) -> some View {
        GridRow {
            Text(label).foregroundStyle(.secondary).fixedSize()
            Text(value).fixedSize(horizontal: false, vertical: true)
        }
    }

    // MARK: - Add Any App Sheet

    private var filteredDiscoveredApps: [MiniBoxInstalledApp] {
        let q = appPickerSearch.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return discoveredApps }
        return discoveredApps.filter {
            $0.name.lowercased().contains(q) || $0.bundleIdentifier.lowercased().contains(q)
        }
    }

    private var addAnyAppSheet: some View {
        VStack(spacing: 0) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Adicionar Qualquer App do macOS")
                        .font(metrics.font(15, weight: .bold))
                    Text("Escolha um app em execução, instalado em /Applications ou selecione qualquer .app no Finder.")
                        .font(metrics.font(11.5))
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button("Escolher .app no Finder…") {
                    pickAppBundleInFinder()
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
            }
            .padding(16)

            Divider()

            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(.secondary)
                TextField("Buscar por nome ou bundle ID…", text: $appPickerSearch)
                    .textFieldStyle(.plain)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(MiniBoxTheme.subtleFill)

            Divider()

            ScrollView {
                LazyVStack(spacing: 4) {
                    ForEach(filteredDiscoveredApps) { app in
                        Button {
                            let saved = contextStore.findOrCreateProfile(
                                bundleIdentifier: app.bundleIdentifier,
                                appName: app.name,
                                appPath: app.path.isEmpty ? nil : app.path,
                                symbolName: "app.badge.checkmark"
                            )
                            select(saved)
                            showingAddAppSheet = false
                        } label: {
                            HStack(spacing: 10) {
                                appIconView(path: app.path, bundleID: app.bundleIdentifier, symbol: "app", size: 26)
                                VStack(alignment: .leading, spacing: 1) {
                                    HStack(spacing: 6) {
                                        Text(app.name)
                                            .font(metrics.font(12.5, weight: .semibold))
                                        if app.isRunning {
                                            Text("ABERTO")
                                                .font(metrics.font(8.5, weight: .bold, design: .monospaced))
                                                .foregroundStyle(MiniBoxTheme.signalGreen)
                                                .padding(.horizontal, 5)
                                                .padding(.vertical, 1.5)
                                                .background(Capsule().fill(MiniBoxTheme.signalGreen.opacity(0.14)))
                                        }
                                    }
                                    Text(app.bundleIdentifier)
                                        .font(metrics.font(10.5, design: .monospaced))
                                        .foregroundStyle(.secondary)
                                }
                                Spacer()
                                Image(systemName: "plus.circle")
                                    .foregroundStyle(.secondary)
                            }
                            .padding(.horizontal, 12)
                            .padding(.vertical, 7)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.vertical, 6)
            }

            Divider()

            HStack {
                Spacer()
                Button("Fechar") {
                    showingAddAppSheet = false
                }
                .keyboardShortcut(.cancelAction)
            }
            .padding(12)
        }
        .frame(width: 520, height: 460)
    }

    // MARK: - Helpers

    private func appIconView(path: String?, bundleID: String?, symbol: String, size: CGFloat) -> some View {
        Group {
            if let image = MiniBoxAppContextStore.appIcon(forPath: path, bundleIdentifier: bundleID) {
                Image(nsImage: image)
                    .resizable()
                    .interpolation(.high)
                    .frame(width: size, height: size)
                    .clipShape(RoundedRectangle(cornerRadius: size * 0.22, style: .continuous))
            } else {
                Image(systemName: symbol)
                    .font(metrics.font(size * 0.55, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .frame(width: size, height: size)
                    .background(
                        RoundedRectangle(cornerRadius: size * 0.22, style: .continuous)
                            .fill(MiniBoxTheme.subtleFill)
                    )
            }
        }
    }

    private func select(_ profile: MiniBoxAppHoverProfile) {
        selectedProfileID = profile.id
        choosingProfile = false
        searchQuery = ""
    }

    private func syncRequestedSelection() {
        if let requested = contextStore.requestedFocusProfileID,
           let match = contextStore.profiles.first(where: { $0.id == requested }) {
            select(match)
            contextStore.requestedFocusProfileID = nil
        } else if selectedProfile == nil {
            selectedProfileID = contextStore.profiles.first?.id
        }
    }

    private func updateProfile(_ current: MiniBoxAppHoverProfile, mutate: (inout MiniBoxAppHoverProfile) -> Void) {
        guard var copy = selectedProfile, copy.id == current.id else { return }
        mutate(&copy)
        if copy != selectedProfile { contextStore.upsertProfile(copy) }
    }

    private func pickWorkspaceFolder(for profile: MiniBoxAppHoverProfile) {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.prompt = "Vincular Pasta"
        panel.message = "Escolha a pasta de projeto padrão para o Quick Chat ⚡ Pi quando \(profile.appName) estiver ativo."
        if let existing = profile.defaultWorkspacePath {
            panel.directoryURL = URL(fileURLWithPath: existing)
        }
        if panel.runModal() == .OK, let url = panel.url {
            updateProfile(profile) { $0.defaultWorkspacePath = url.path }
        }
    }

    private func pickAppBundleInFinder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = false
        panel.canChooseFiles = true
        panel.allowsMultipleSelection = false
        panel.allowedContentTypes = [.application]
        panel.directoryURL = URL(fileURLWithPath: "/Applications", isDirectory: true)
        panel.prompt = "Adicionar App"
        if panel.runModal() == .OK, let url = panel.url,
           let parsed = MiniBoxAppContextStore.profileFromAppURL(url) {
            let saved = contextStore.findOrCreateProfile(
                bundleIdentifier: parsed.bundleIdentifier,
                appName: parsed.appName,
                appPath: parsed.appPath,
                symbolName: parsed.symbolName
            )
            select(saved)
            showingAddAppSheet = false
        }
    }
}

private struct ProfileChannelsEditor: View {
    @Environment(\.miniboxScale) private var metrics
    let channels: [String]
    let apply: ([String]) -> Void
    @State private var draft: String?

    private var normalized: [String] {
        guard let draft else { return channels }
        let names = draft.split { $0.isWhitespace || $0 == "," || $0 == ";" }.map(String.init)
        return MiniBoxAppHoverProfile.normalizeChannels(names)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text("Canais em foco · separe por vírgula, espaço ou ponto e vírgula")
                .font(metrics.font(.callout))
            HStack {
                TextField("deploys, agents, ci", text: Binding(
                    get: { draft ?? channels.joined(separator: ", ") },
                    set: { draft = $0 }
                ))
                .textFieldStyle(.roundedBorder)
                .onSubmit(commit)
                Button("Aplicar", action: commit).disabled(draft == nil)
            }
            if draft != nil {
                Text(normalized.isEmpty ? "Remover filtro de canais" : "Salvar como #\(normalized.joined(separator: "  #"))")
                    .font(metrics.font(.caption)).foregroundStyle(.secondary)
            }
        }
    }

    private func commit() {
        if normalized != channels { apply(normalized) }
        draft = nil
    }
}
