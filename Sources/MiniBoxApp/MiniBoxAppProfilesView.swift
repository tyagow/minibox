import AppKit
import MiniBoxCore
import Observation
import SwiftUI
import UniformTypeIdentifiers

/// Hub Studio view for configuring the MiniBox Universal Hover Widget and per-app macOS profiles.
/// Users can pick any running app, any installed app in `/Applications`, or any `.app` bundle via Finder.
struct MiniBoxAppProfilesView: View {
    let onResetWidgetPosition: () -> Void
    let onToggleWidgetVisibility: () -> Void

    @Bindable private var contextStore = MiniBoxAppContextStore.shared
    @State private var selectedProfileID: UUID?
    @State private var searchQuery = ""
    @State private var showingAddAppSheet = false
    @State private var discoveredApps: [MiniBoxInstalledApp] = []
    @State private var appPickerSearch = ""
    @State private var channelDraft = ""

    private var filteredProfiles: [MiniBoxAppHoverProfile] {
        let q = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return contextStore.profiles }
        return contextStore.profiles.filter {
            $0.appName.lowercased().contains(q)
                || $0.bundleIdentifier.lowercased().contains(q)
                || $0.ruleSummary.lowercased().contains(q)
        }
    }

    private var selectedProfileIndex: Int? {
        guard let id = selectedProfileID else { return nil }
        return contextStore.profiles.firstIndex(where: { $0.id == id })
    }

    var body: some View {
        VStack(spacing: 0) {
            headerBar

            Rectangle()
                .fill(MiniBoxTheme.hairline)
                .frame(height: 1)

            HStack(spacing: 0) {
                profileListPane
                    .frame(width: 290)

                Rectangle()
                    .fill(MiniBoxTheme.hairline)
                    .frame(width: 1)

                profileInspectorPane
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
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

    private var headerBar: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .center, spacing: 12) {
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 8) {
                        Text("Hover Widget & Perfis por App")
                            .font(.system(size: 18, weight: .bold))
                            .tracking(-0.3)

                        Text("v2.7 OS")
                            .font(.system(size: 10, weight: .bold, design: .monospaced))
                            .foregroundStyle(MiniBoxTheme.signalAmber)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 2.5)
                            .background(Capsule().fill(MiniBoxTheme.signalAmber.opacity(0.14)))
                    }

                    Text("Transforma o MiniBox no seu widget flutuante universal com auto-hide + hover e regras automáticas para qualquer aplicativo do macOS.")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                }

                Spacer()

                Button {
                    discoveredApps = MiniBoxAppContextStore.discoverInstalledApps()
                    appPickerSearch = ""
                    showingAddAppSheet = true
                } label: {
                    Label("Adicionar App", systemImage: "plus")
                        .font(.system(size: 12, weight: .semibold))
                        .padding(.horizontal, 12)
                        .padding(.vertical, 7)
                        .background(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .fill(MiniBoxTheme.vermilion)
                        )
                        .foregroundStyle(.white)
                }
                .buttonStyle(.plain)
            }

            HStack(spacing: 10) {
                Toggle(isOn: Binding(
                    get: { contextStore.universalWidgetEnabled },
                    set: { newValue in
                        contextStore.universalWidgetEnabled = newValue
                        onToggleWidgetVisibility()
                    }
                )) {
                    Label("Widget Universal", systemImage: "macwindow.on.rectangle")
                        .font(.system(size: 11.5, weight: .medium))
                }
                .toggleStyle(.switch)
                .controlSize(.small)

                Divider().frame(height: 16)

                Toggle(isOn: $contextStore.universalWidgetAutoHide) {
                    Text("Auto-Hide (Hover)")
                        .font(.system(size: 11.5, weight: .medium))
                }
                .toggleStyle(.switch)
                .controlSize(.small)

                Divider().frame(height: 16)

                Toggle(isOn: $contextStore.isContextEngineEnabled) {
                    Text("Automação por App")
                        .font(.system(size: 11.5, weight: .medium))
                }
                .toggleStyle(.switch)
                .controlSize(.small)

                Divider().frame(height: 16)

                Toggle(isOn: $contextStore.autoSwitchTickerLayout) {
                    Text("Mudar layout Ticker no ⌘Tab")
                        .font(.system(size: 11.5, weight: .medium))
                }
                .toggleStyle(.switch)
                .controlSize(.small)
                .help("Desligado por padrão para evitar layout shift no Ticker ao trocar de aplicativo")

                Spacer()

                if !contextStore.lastExternalAppName.isEmpty {
                    Button {
                        if let created = contextStore.ensureProfileForCurrentApp() {
                            selectedProfileID = created.id
                            syncChannelDraft(for: created)
                        }
                    } label: {
                        HStack(spacing: 5) {
                            Circle()
                                .fill(MiniBoxTheme.signalGreen)
                                .frame(width: 6, height: 6)
                            Text("App ativo: \(contextStore.lastExternalAppName)")
                                .font(.system(size: 11, weight: .semibold))
                            Image(systemName: "slider.horizontal.3")
                                .font(.system(size: 10))
                        }
                        .padding(.horizontal, 9)
                        .padding(.vertical, 5)
                        .background(
                            Capsule(style: .continuous)
                                .fill(MiniBoxTheme.subtleFill)
                        )
                        .overlay(
                            Capsule(style: .continuous)
                                .strokeBorder(MiniBoxTheme.hairline, lineWidth: 0.75)
                        )
                    }
                    .buttonStyle(.plain)
                    .help("Abrir ou criar perfil para o aplicativo atualmente ativo")
                }

                Button("Resetar Posição") {
                    onResetWidgetPosition()
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 16)
    }

    // MARK: - Left Profile List

    private var profileListPane: some View {
        VStack(spacing: 0) {
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
                TextField("Filtrar apps configurados…", text: $searchQuery)
                    .textFieldStyle(.plain)
                    .font(.system(size: 12))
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
                Text("\(contextStore.profiles.count) apps")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.secondary)
                Spacer()
                Button("Restaurar presets") {
                    contextStore.resetStarterProfiles()
                    selectedProfileID = contextStore.profiles.first?.id
                    if let first = contextStore.profiles.first {
                        syncChannelDraft(for: first)
                    }
                }
                .buttonStyle(.plain)
                .font(.system(size: 11, weight: .medium))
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
            selectedProfileID = profile.id
            syncChannelDraft(for: profile)
        } label: {
            HStack(spacing: 9) {
                appIconView(path: profile.appPath, bundleID: profile.bundleIdentifier, symbol: profile.symbolName, size: 26)
                    .opacity(profile.isEnabled ? 1.0 : 0.45)

                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 5) {
                        Text(profile.appName)
                            .font(.system(size: 12.5, weight: .semibold))
                            .foregroundStyle(profile.isEnabled ? .primary : .secondary)
                            .lineLimit(1)

                        if isActiveNow {
                            Circle()
                                .fill(MiniBoxTheme.signalGreen)
                                .frame(width: 6, height: 6)
                        }
                    }

                    Text(profile.ruleSummary)
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }

                Spacer(minLength: 4)

                if !profile.isEnabled {
                    Text("OFF")
                        .font(.system(size: 9, weight: .bold, design: .monospaced))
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
        if let idx = selectedProfileIndex, contextStore.profiles.indices.contains(idx) {
            let profile = contextStore.profiles[idx]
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
                                .font(.system(size: 17, weight: .bold))
                            Text(profile.bundleIdentifier.isEmpty ? "Correspondência por nome do app" : profile.bundleIdentifier)
                                .font(.system(size: 11, design: .monospaced))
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
                                .font(.system(size: 12, weight: .semibold))
                        }
                        .toggleStyle(.switch)

                        Button(role: .destructive) {
                            let idToDelete = profile.id
                            contextStore.deleteProfile(id: idToDelete)
                            selectedProfileID = contextStore.profiles.first?.id
                            if let next = contextStore.profiles.first {
                                syncChannelDraft(for: next)
                            }
                        } label: {
                            Image(systemName: "trash")
                                .font(.system(size: 12))
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        .help("Remover perfil deste aplicativo")
                    }

                    Divider()

                    // 1. Ticker HUD Behavior
                    VStack(alignment: .leading, spacing: 8) {
                        Text("COMPORTAMENTO DO TICKER HUD AO ENTRAR NESTE APP")
                            .font(.system(size: 10.5, weight: .bold, design: .monospaced))
                            .foregroundStyle(.secondary)

                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 138), spacing: 8)], spacing: 8) {
                            ForEach(MiniBoxAppTickerBehavior.allCases) { behavior in
                                let selected = profile.tickerBehavior == behavior
                                Button {
                                    updateProfile(profile) { $0.tickerBehavior = behavior }
                                } label: {
                                    HStack(spacing: 7) {
                                        Image(systemName: behavior.symbolName)
                                            .font(.system(size: 11.5, weight: .semibold))
                                            .foregroundStyle(selected ? MiniBoxTheme.vermilion : .secondary)
                                        Text(behavior.displayName)
                                            .font(.system(size: 11.5, weight: selected ? .semibold : .medium))
                                            .lineLimit(1)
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
                            .font(.system(size: 10.5, weight: .bold, design: .monospaced))
                            .foregroundStyle(.secondary)

                        Toggle(isOn: Binding(
                            get: { profile.enableDND },
                            set: { newVal in
                                updateProfile(profile) { $0.enableDND = newVal }
                            }
                        )) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Ativar DND Automático (Não Perturbe)")
                                    .font(.system(size: 12.5, weight: .semibold))
                                Text("Silencia sons e promoções do Ticker enquanto este app estiver em foco, restaurando ao sair.")
                                    .font(.system(size: 11))
                                    .foregroundStyle(.secondary)
                            }
                        }
                        .toggleStyle(.switch)

                        Toggle(isOn: Binding(
                            get: { profile.showUniversalWidget },
                            set: { newVal in
                                updateProfile(profile) { $0.showUniversalWidget = newVal }
                            }
                        )) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Mostrar MiniBox Universal Hover Widget neste app")
                                    .font(.system(size: 12.5, weight: .semibold))
                                Text("Desative para apps em tela cheia onde você prefere zero overlays (ex.: apresentações ou vídeo).")
                                    .font(.system(size: 11))
                                    .foregroundStyle(.secondary)
                            }
                        }
                        .toggleStyle(.switch)
                    }

                    // 3. Quick Chat Pi Workspace Binding
                    VStack(alignment: .leading, spacing: 8) {
                        Text("PASTA DO PROJETO PARA QUICK CHAT (⚡ PI FULL POWER)")
                            .font(.system(size: 10.5, weight: .bold, design: .monospaced))
                            .foregroundStyle(.secondary)

                        HStack(spacing: 8) {
                            Image(systemName: "folder.fill")
                                .foregroundStyle(MiniBoxTheme.signalAmber)
                            Text(profile.defaultWorkspacePath ?? "Nenhuma pasta vinculada (usa projeto padrão do Quick Chat)")
                                .font(.system(size: 12, design: profile.defaultWorkspacePath != nil ? .monospaced : .default))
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
                            .font(.system(size: 10.5, weight: .bold, design: .monospaced))
                            .foregroundStyle(.secondary)

                        VStack(alignment: .leading, spacing: 4) {
                            Text("Canais em destaque (separados por vírgula)")
                                .font(.system(size: 11.5, weight: .medium))
                            TextField("ex.: deploys, agents, ci", text: $channelDraft)
                                .textFieldStyle(.roundedBorder)
                                .onSubmit {
                                    commitChannelDraft(for: profile)
                                }
                                .onChange(of: channelDraft) { _, _ in
                                    commitChannelDraft(for: profile)
                                }
                        }

                        VStack(alignment: .leading, spacing: 4) {
                            Text("Prompt rápido sugerido no Hover Widget (envia como rascunho seguro para o ⚡ Pi)")
                                .font(.system(size: 11.5, weight: .medium))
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
                    .font(.system(size: 32))
                    .foregroundStyle(.secondary)
                Text("Selecione ou adicione um aplicativo")
                    .font(.system(size: 14, weight: .semibold))
                Text("Configure como o MiniBox Hover Widget, o Ticker HUD e o Quick Chat ⚡ Pi se comportam em cada app do seu Mac.")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 360)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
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
                        .font(.system(size: 15, weight: .bold))
                    Text("Escolha um app em execução, instalado em /Applications ou selecione qualquer .app no Finder.")
                        .font(.system(size: 11.5))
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
                            selectedProfileID = saved.id
                            syncChannelDraft(for: saved)
                            showingAddAppSheet = false
                        } label: {
                            HStack(spacing: 10) {
                                appIconView(path: app.path, bundleID: app.bundleIdentifier, symbol: "app", size: 26)
                                VStack(alignment: .leading, spacing: 1) {
                                    HStack(spacing: 6) {
                                        Text(app.name)
                                            .font(.system(size: 12.5, weight: .semibold))
                                        if app.isRunning {
                                            Text("ABERTO")
                                                .font(.system(size: 8.5, weight: .bold, design: .monospaced))
                                                .foregroundStyle(MiniBoxTheme.signalGreen)
                                                .padding(.horizontal, 5)
                                                .padding(.vertical, 1.5)
                                                .background(Capsule().fill(MiniBoxTheme.signalGreen.opacity(0.14)))
                                        }
                                    }
                                    Text(app.bundleIdentifier)
                                        .font(.system(size: 10.5, design: .monospaced))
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
                    .font(.system(size: size * 0.55, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .frame(width: size, height: size)
                    .background(
                        RoundedRectangle(cornerRadius: size * 0.22, style: .continuous)
                            .fill(MiniBoxTheme.subtleFill)
                    )
            }
        }
    }

    private func syncRequestedSelection() {
        if let requested = contextStore.requestedFocusProfileID,
           let match = contextStore.profiles.first(where: { $0.id == requested }) {
            selectedProfileID = match.id
            syncChannelDraft(for: match)
            contextStore.requestedFocusProfileID = nil
            return
        }
        if selectedProfileID == nil, let first = contextStore.profiles.first {
            selectedProfileID = first.id
            syncChannelDraft(for: first)
        } else if let currentID = selectedProfileID,
                  let current = contextStore.profiles.first(where: { $0.id == currentID }) {
            syncChannelDraft(for: current)
        }
    }

    private func syncChannelDraft(for profile: MiniBoxAppHoverProfile) {
        channelDraft = profile.focusChannels.joined(separator: ", ")
    }

    private func commitChannelDraft(for profile: MiniBoxAppHoverProfile) {
        let parsed = channelDraft
            .split(whereSeparator: { $0 == "," || $0 == " " || $0 == ";" })
            .map(String.init)
        updateProfile(profile) { $0.focusChannels = MiniBoxAppHoverProfile.normalizeChannels(parsed) }
    }

    private func updateProfile(_ current: MiniBoxAppHoverProfile, mutate: (inout MiniBoxAppHoverProfile) -> Void) {
        var copy = current
        mutate(&copy)
        _ = contextStore.upsertProfile(copy)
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
            selectedProfileID = saved.id
            syncChannelDraft(for: saved)
            showingAddAppSheet = false
        }
    }
}
