import AppKit
import MiniBoxCore
import Observation
import ServiceManagement
import SwiftUI

enum AppPreferences {
    static let showInDockKey = "minibox.showInDock"
    static let openHubOnLaunchKey = "minibox.openHubOnLaunch"
    static let showMenuBarTitleKey = "minibox.showMenuBarTitle"

    static func registerDefaults() {
        UserDefaults.standard.register(defaults: [
            showInDockKey: false,
            openHubOnLaunchKey: true,
            showMenuBarTitleKey: true
        ])
    }
}

enum SettingsPane: Hashable {
    case shortcuts
    case aiProviders
    case agentSkills
    case general
    case appSettings(String)
}

@MainActor
@Observable
final class SettingsNavigationModel {
    var selectedPane: SettingsPane = .shortcuts
}

struct SettingsView: View {
    let registry: MiniAppRegistry
    @Bindable var navigation: SettingsNavigationModel
    let onDockPolicyChanged: (Bool) -> Void
    let onMenuBarStyleChanged: () -> Void
    let onOpenChangelog: () -> Void

    @AppStorage(AppPreferences.showInDockKey) private var showInDock = false
    @AppStorage(AppPreferences.openHubOnLaunchKey) private var openHubOnLaunch = true
    @AppStorage(AppPreferences.showMenuBarTitleKey) private var showMenuBarTitle = true
    @Bindable private var aiKeyVault = MiniBoxAIKeyVault.shared
    @Bindable private var fallbackStore = MiniBoxAIFallbackStore.shared
    @Bindable private var updater = MiniBoxUpdater.shared
    @State private var launchAtLogin = SMAppService.mainApp.status == .enabled
    @State private var loginItemError: String?
    @State private var keyDrafts: [MiniBoxAIKeyProvider: String] = [:]
    @State private var revealedProviders: Set<MiniBoxAIKeyProvider> = []

    private var appsWithSettings: [any MiniApp] {
        registry.apps.filter { $0.makeSettingsView() != nil }
    }

    var body: some View {
        VStack(spacing: 0) {
            tabStrip

            Rectangle()
                .fill(MiniBoxTheme.hairline)
                .frame(height: 1)

            Group {
                switch navigation.selectedPane {
                case .shortcuts:
                    miniAppsTab
                case .aiProviders:
                    aiProvidersTab
                case .agentSkills:
                    MiniBoxAgentConnectView()
                case .general:
                    generalTab
                case .appSettings(let id):
                    if let app = registry.app(withID: id), let customView = app.makeSettingsView() {
                        customView
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    } else {
                        miniAppsTab
                    }
                }
            }
            .id(navigation.selectedPane)
            .transition(.opacity)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(MiniBoxTheme.canvasBackground)
        }
        .frame(minWidth: 660, minHeight: 520)
        .animation(MiniBoxTheme.stageTransitionAnimation, value: navigation.selectedPane)
        .onAppear {
            for provider in MiniBoxAIKeyProvider.allCases {
                keyDrafts[provider] = aiKeyVault.savedKey(for: provider)
            }
        }
    }

    // MARK: - Studio Tab Strip

    private var tabStrip: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 4) {
                SettingsTabButton(
                    title: "Shortcuts & Apps",
                    symbolName: "command.square",
                    accent: MiniBoxTheme.vermilion,
                    isSelected: navigation.selectedPane == .shortcuts
                ) {
                    navigation.selectedPane = .shortcuts
                }

                SettingsTabButton(
                    title: "AI Providers",
                    symbolName: "key.horizontal",
                    accent: Color(red: 0.36, green: 0.44, blue: 0.96),
                    isSelected: navigation.selectedPane == .aiProviders
                ) {
                    navigation.selectedPane = .aiProviders
                }

                SettingsTabButton(
                    title: "Agentes & Skills",
                    symbolName: "bubble.left.and.bubble.right",
                    accent: MiniBoxTheme.vermilion,
                    isSelected: navigation.selectedPane == .agentSkills
                ) {
                    navigation.selectedPane = .agentSkills
                }

                SettingsTabButton(
                    title: "General",
                    symbolName: "gearshape",
                    accent: MiniBoxTheme.vermilion,
                    isSelected: navigation.selectedPane == .general
                ) {
                    navigation.selectedPane = .general
                }

                if !appsWithSettings.isEmpty {
                    Rectangle()
                        .fill(MiniBoxTheme.hairline)
                        .frame(width: 1, height: 18)
                        .padding(.horizontal, 4)

                    ForEach(appsWithSettings, id: \.id) { app in
                        SettingsTabButton(
                            title: app.name,
                            symbolName: app.symbolName,
                            accent: app.accentColor,
                            isSelected: navigation.selectedPane == .appSettings(app.id)
                        ) {
                            navigation.selectedPane = .appSettings(app.id)
                        }
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(MiniBoxTheme.subtleFill.opacity(0.65))
    }

    // MARK: - AI Providers Key Vault Pane

    private var fallbackBackends: [MiniBoxAIBackend] {
        MiniBoxAIBackend.allCases.filter { !$0.isLocal }
    }

    private var aiProvidersTab: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: MiniBoxTheme.spaceLG) {
                VStack(alignment: .leading, spacing: MiniBoxTheme.spaceSM) {
                    MiniAppSectionHeader("Automatic Local → Cloud Fallback")
                    localToCloudFallbackCard
                }

                VStack(alignment: .leading, spacing: MiniBoxTheme.spaceSM) {
                    MiniAppSectionHeader("Shared AI Provider Keys")

                    Text("Configure cloud API keys once here (or export them in your shell environment). Every MiniBox mini-app — Prism Card, Visuals, Audio Brief, Digest, and future community apps — automatically shares these credentials alongside local servers (Splash, Ollama, LM Studio) and CLI harnesses (Codex, Claude, Pi).")
                        .font(MiniBoxTheme.fontRowSubtitle)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)

                    VStack(spacing: 12) {
                        ForEach(MiniBoxAIKeyProvider.allCases) { provider in
                            aiProviderKeyCard(provider)
                        }
                    }
                    .padding(.top, 2)
                }
            }
            .padding(22)
        }
    }

    private var localToCloudFallbackCard: some View {
        let profile = fallbackStore.fallbackProfile
        let readiness = fallbackReadinessStatus(for: profile.backend)

        let backendBinding = Binding<MiniBoxAIBackend>(
            get: { fallbackStore.fallbackProfile.backend },
            set: { newBackend in
                var updated = fallbackStore.fallbackProfile
                updated.backend = newBackend
                updated.endpointURL = newBackend.defaultEndpointURL
                updated.apiKeyEnvVar = newBackend.defaultAPIKeyEnvVar
                updated.model = MiniBoxModelCatalog.shared.preferredDefaultModel(
                    for: newBackend,
                    endpointURL: updated.endpointURL,
                    apiKey: updated.apiKey,
                    apiKeyEnvVar: updated.apiKeyEnvVar
                )
                fallbackStore.fallbackProfile = updated
            }
        )

        let modelBinding = Binding<String>(
            get: { fallbackStore.fallbackProfile.model },
            set: { newModel in
                var updated = fallbackStore.fallbackProfile
                updated.model = newModel
                fallbackStore.fallbackProfile = updated
            }
        )

        let effortBinding = Binding<MiniBoxAIEffort>(
            get: { fallbackStore.fallbackProfile.effort },
            set: { newEffort in
                var updated = fallbackStore.fallbackProfile
                updated.effort = newEffort
                fallbackStore.fallbackProfile = updated
            }
        )

        return MiniAppSurface(cornerRadius: MiniBoxTheme.radiusMD, padding: 14, elevated: true) {
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .top, spacing: 12) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Auto-fallback to cloud when local server is offline")
                            .font(MiniBoxTheme.fontRowTitle)
                        Text("When Splash, Ollama, or LM Studio isn't running, MiniBox seamlessly switches to the cloud provider below (or any configured key below) instead of failing.")
                            .font(MiniBoxTheme.fontRowSubtitle)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }

                    Spacer(minLength: 10)

                    Toggle("", isOn: $fallbackStore.isEnabled)
                        .toggleStyle(.switch)
                        .controlSize(.small)
                        .labelsHidden()
                }

                if fallbackStore.isEnabled {
                    Rectangle()
                        .fill(MiniBoxTheme.hairline)
                        .frame(height: 1)

                    HStack(spacing: 12) {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("Fallback Provider")
                                .font(.system(size: 10.5, weight: .semibold))
                                .foregroundStyle(.secondary)

                            Picker("Fallback Provider", selection: backendBinding) {
                                ForEach(fallbackBackends) { backend in
                                    Text(backend.displayName).tag(backend)
                                }
                            }
                            .labelsHidden()
                            .pickerStyle(.menu)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        }

                        VStack(alignment: .leading, spacing: 4) {
                            Text("Effort")
                                .font(.system(size: 10.5, weight: .semibold))
                                .foregroundStyle(.secondary)

                            Picker("Effort", selection: effortBinding) {
                                ForEach(MiniBoxAIEffort.allCases) { effort in
                                    Text(effort.label).tag(effort)
                                }
                            }
                            .labelsHidden()
                            .pickerStyle(.menu)
                            .frame(width: 112)
                        }
                    }

                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text("Model")
                                .font(.system(size: 10.5, weight: .semibold))
                                .foregroundStyle(.secondary)

                            Spacer()

                            HStack(spacing: 5) {
                                Circle()
                                    .fill(readiness.isReady ? MiniBoxTheme.signalGreen : MiniBoxTheme.signalAmber)
                                    .frame(width: 6, height: 6)
                                Text(readiness.label)
                                    .font(.system(size: 10, weight: .semibold, design: .monospaced))
                                    .foregroundStyle(readiness.isReady ? MiniBoxTheme.signalGreen : MiniBoxTheme.signalAmber)
                            }
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(
                                Capsule(style: .continuous)
                                    .fill(
                                        (readiness.isReady ? MiniBoxTheme.signalGreen : MiniBoxTheme.signalAmber)
                                            .opacity(0.12)
                                    )
                            )
                        }

                        MiniBoxModelPicker(
                            backend: profile.backend,
                            model: modelBinding,
                            endpointURL: profile.endpointURL,
                            apiKey: profile.apiKey,
                            apiKeyEnvVar: profile.apiKeyEnvVar
                        )
                    }
                }
            }
        }
    }

    private func fallbackReadinessStatus(for backend: MiniBoxAIBackend) -> (isReady: Bool, label: String) {
        if let vaultProvider = backend.vaultProvider {
            let source = aiKeyVault.keySource(for: vaultProvider)
            if source.isConfigured {
                return (true, "Ready · \(source.badgeText)")
            }
            if let alternate = MiniBoxAIKeyProvider.allCases.first(where: { aiKeyVault.keySource(for: $0).isConfigured }) {
                return (false, "No \(vaultProvider.displayName) key · auto-uses \(alternate.displayName)")
            }
            return (false, "Missing \(vaultProvider.displayName) key — add below")
        }
        if backend.usesHTTP {
            return (true, "Ready · Custom HTTP")
        }
        return (true, "Ready · Local CLI Harness")
    }

    private func aiProviderKeyCard(_ provider: MiniBoxAIKeyProvider) -> some View {
        let source = aiKeyVault.keySource(for: provider)
        let isRevealed = revealedProviders.contains(provider)
        let binding = Binding<String>(
            get: { keyDrafts[provider] ?? aiKeyVault.savedKey(for: provider) },
            set: { newValue in
                keyDrafts[provider] = newValue
                aiKeyVault.setSavedKey(newValue, for: provider)
            }
        )

        return MiniAppSurface(cornerRadius: MiniBoxTheme.radiusMD, padding: 14, elevated: true) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 10) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(provider.displayName)
                            .font(MiniBoxTheme.fontRowTitle)
                        Text("\(provider.defaultBaseURL) · env: \(provider.defaultEnvVar)")
                            .font(MiniBoxTheme.fontMonoCaption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }

                    Spacer()

                    HStack(spacing: 5) {
                        Circle()
                            .fill(source.isConfigured ? MiniBoxTheme.signalGreen : Color.secondary.opacity(0.4))
                            .frame(width: 6, height: 6)
                        Text(source.badgeText)
                            .font(.system(size: 10, weight: .semibold, design: .monospaced))
                            .foregroundStyle(source.isConfigured ? MiniBoxTheme.signalGreen : .secondary)
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(
                        Capsule().fill(
                            source.isConfigured
                                ? MiniBoxTheme.signalGreen.opacity(0.12)
                                : MiniBoxTheme.subtleFill
                        )
                    )
                }

                HStack(spacing: 8) {
                    Group {
                        if isRevealed {
                            TextField(provider.placeholderKey, text: binding)
                        } else {
                            SecureField(provider.placeholderKey, text: binding)
                        }
                    }
                    .textFieldStyle(.roundedBorder)
                    .font(MiniBoxTheme.fontMonoMeta)

                    MiniAppIconButton(
                        symbolName: isRevealed ? "eye.slash" : "eye",
                        help: isRevealed ? "Hide key" : "Reveal key",
                        size: 26
                    ) {
                        if isRevealed {
                            revealedProviders.remove(provider)
                        } else {
                            revealedProviders.insert(provider)
                        }
                    }

                    if !aiKeyVault.savedKey(for: provider).isEmpty {
                        MiniAppActionButton("Clear", variant: .ghost, size: .compact) {
                            keyDrafts[provider] = ""
                            aiKeyVault.setSavedKey("", for: provider)
                        }
                    }
                }
            }
        }
    }

    // MARK: - Shortcuts & Mini-Apps Pane

    private var miniAppsTab: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: MiniBoxTheme.spaceMD) {
                if !registry.systemShortcuts.isEmpty {
                    MiniAppSectionHeader("MiniBox Shell")

                    VStack(spacing: 10) {
                        ForEach(registry.systemShortcuts) { action in
                            systemShortcutCard(action)
                        }
                    }
                }

                MiniAppSectionHeader("Installed Mini-Apps", count: registry.apps.count)

                VStack(spacing: 12) {
                    ForEach(registry.apps, id: \.id) { app in
                        miniAppSettingsCard(app)
                    }
                }
            }
            .padding(22)
        }
    }

    private func systemShortcutCard(_ action: MiniAppShortcutAction) -> some View {
        let hotkey = registry.hotkey(for: action)
        let isRegistered = registry.isHotkeyRegistered(for: action.id)

        return MiniAppSurface(cornerRadius: MiniBoxTheme.radiusMD, elevated: true) {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 12) {
                    ZStack {
                        RoundedRectangle(cornerRadius: MiniBoxTheme.radiusSM, style: .continuous)
                            .fill(MiniBoxTheme.vermilion.opacity(0.14))
                            .overlay(
                                RoundedRectangle(cornerRadius: MiniBoxTheme.radiusSM, style: .continuous)
                                    .strokeBorder(MiniBoxTheme.vermilion.opacity(0.28), lineWidth: 0.75)
                            )
                        Image(systemName: action.symbolName)
                            .font(.system(size: 13.5, weight: .semibold))
                            .foregroundStyle(MiniBoxTheme.vermilion)
                    }
                    .frame(width: 30, height: 30)

                    VStack(alignment: .leading, spacing: 2) {
                        Text(action.title)
                            .font(MiniBoxTheme.fontRowTitle)
                        Text(systemShortcutSubtitle(for: action))
                            .font(MiniBoxTheme.fontRowSubtitle)
                            .foregroundStyle(.secondary)
                    }

                    Spacer(minLength: 8)

                    ShortcutRecorderView(
                        hotkey: hotkey,
                        defaultHotkey: action.defaultHotkey,
                        conflictCheck: { candidate in
                            registry.conflictingActionTitle(for: candidate, excluding: action.id)
                        },
                        isRegisteredCheck: {
                            registry.isHotkeyRegistered(for: action.id)
                        },
                        onChange: { newHotkey in
                            registry.setHotkey(newHotkey, for: action.id)
                        },
                        onReset: {
                            registry.resetHotkey(for: action.id)
                        }
                    )
                }

                if hotkey != nil {
                    shortcutStatusRow(isRegistered: isRegistered)
                        .padding(.leading, 42)
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
        }
    }

    private func systemShortcutSubtitle(for action: MiniAppShortcutAction) -> String {
        switch action.id {
        case MiniBoxCommandSearch.openPaletteActionID:
            return "Search Prism, Digest, Screenshots, Ticker, and run actions from anywhere."
        case MiniAppRegistry.openHubActionID:
            return "Summon or hide the MiniBox Hub from anywhere on macOS."
        default:
            return "Trigger \(action.title) from anywhere on macOS."
        }
    }

    private func miniAppSettingsCard(_ app: any MiniApp) -> some View {
        let isEnabled = registry.isEnabled(app.id)
        let hotkey = registry.hotkey(for: app)
        let isRegistered = registry.isHotkeyRegistered(for: app.id)

        return MiniAppSurface(cornerRadius: MiniBoxTheme.radiusMD, elevated: true) {
            VStack(alignment: .leading, spacing: 0) {
                // Primary Mini-App Row
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 12) {
                        ZStack {
                            RoundedRectangle(cornerRadius: MiniBoxTheme.radiusSM, style: .continuous)
                                .fill(app.accentColor.opacity(isEnabled ? 0.14 : 0.06))
                                .overlay(
                                    RoundedRectangle(cornerRadius: MiniBoxTheme.radiusSM, style: .continuous)
                                        .strokeBorder(app.accentColor.opacity(isEnabled ? 0.28 : 0.10), lineWidth: 0.75)
                                )
                            Image(systemName: app.symbolName)
                                .font(.system(size: 13.5, weight: .semibold))
                                .foregroundStyle(isEnabled ? app.accentColor : Color.secondary)
                        }
                        .frame(width: 30, height: 30)

                        VStack(alignment: .leading, spacing: 2) {
                            HStack(spacing: 6) {
                                Text(app.name)
                                    .font(MiniBoxTheme.fontRowTitle)
                                Text(app.category.rawValue)
                                    .font(.system(size: 10, weight: .medium))
                                    .foregroundStyle(.secondary)
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 1.5)
                                    .background(
                                        Capsule(style: .continuous)
                                            .fill(MiniBoxTheme.subtleFill)
                                    )
                            }
                            Text(app.tagline)
                                .font(MiniBoxTheme.fontRowSubtitle)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }

                        Spacer(minLength: 8)

                        ShortcutRecorderView(
                            hotkey: hotkey,
                            defaultHotkey: app.defaultHotkey,
                            conflictCheck: { candidate in
                                registry.conflictingActionTitle(for: candidate, excluding: app.id)
                            },
                            isRegisteredCheck: {
                                registry.isHotkeyRegistered(for: app.id)
                            },
                            onChange: { newHotkey in
                                registry.setHotkey(newHotkey, for: app.id)
                            },
                            onReset: {
                                registry.resetHotkey(for: app.id)
                            }
                        )
                        .opacity(isEnabled ? 1.0 : 0.45)
                        .disabled(!isEnabled)

                        Toggle("", isOn: Binding(
                            get: { registry.isEnabled(app.id) },
                            set: { registry.setEnabled($0, for: app.id) }
                        ))
                        .toggleStyle(.switch)
                        .controlSize(.small)
                        .labelsHidden()
                    }

                    if hotkey != nil && isEnabled {
                        shortcutStatusRow(isRegistered: isRegistered)
                            .padding(.leading, 42)
                    }
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 12)

                // Additional Shortcuts
                if !app.additionalShortcuts.isEmpty {
                    ForEach(app.additionalShortcuts) { action in
                        let actionHotkey = registry.hotkey(for: action)
                        let actionActive = registry.isHotkeyRegistered(for: action.id)

                        Rectangle()
                            .fill(MiniBoxTheme.hairline)
                            .frame(height: 1)
                            .padding(.leading, 44)

                        VStack(alignment: .leading, spacing: 4) {
                            HStack(spacing: 10) {
                                Image(systemName: action.symbolName)
                                    .font(.system(size: 11.5, weight: .medium))
                                    .foregroundStyle(.secondary)
                                    .frame(width: 18)

                                Text(action.title)
                                    .font(.system(size: 12, weight: .medium))
                                    .foregroundStyle(isEnabled ? Color.primary.opacity(0.9) : Color.secondary)

                                Spacer(minLength: 8)

                                ShortcutRecorderView(
                                    hotkey: actionHotkey,
                                    defaultHotkey: action.defaultHotkey,
                                    conflictCheck: { candidate in
                                        registry.conflictingActionTitle(for: candidate, excluding: action.id)
                                    },
                                    isRegisteredCheck: {
                                        registry.isHotkeyRegistered(for: action.id)
                                    },
                                    onChange: { newHotkey in
                                        registry.setHotkey(newHotkey, for: action.id)
                                    },
                                    onReset: {
                                        registry.resetHotkey(for: action.id)
                                    }
                                )
                                .opacity(isEnabled ? 1.0 : 0.45)
                                .disabled(!isEnabled)
                            }

                            if actionHotkey != nil && isEnabled {
                                shortcutStatusRow(isRegistered: actionActive)
                                    .padding(.leading, 28)
                            }
                        }
                        .padding(.leading, 26)
                        .padding(.trailing, 14)
                        .padding(.vertical, 9)
                    }
                }
            }
        }
    }

    private func shortcutStatusRow(isRegistered: Bool) -> some View {
        HStack(spacing: 6) {
            Circle()
                .fill(isRegistered ? MiniBoxTheme.signalGreen : MiniBoxTheme.signalAmber)
                .frame(width: 5.5, height: 5.5)
            Text(isRegistered
                ? "Active system-wide"
                : "May be reserved by macOS or another app — click to rebind")
                .font(.system(size: 10.5, weight: .medium))
                .foregroundStyle(isRegistered ? Color.secondary.opacity(0.85) : MiniBoxTheme.signalAmber)
        }
    }

    // MARK: - General Pane

    private var generalTab: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: MiniBoxTheme.spaceLG) {
                softwareUpdatesSection

                VStack(alignment: .leading, spacing: MiniBoxTheme.spaceSM) {
                    MiniAppSectionHeader("Top Menu Bar & Dock")

                    MiniAppSurface(cornerRadius: MiniBoxTheme.radiusMD, elevated: true) {
                        VStack(spacing: 0) {
                            preferenceToggleRow(
                                title: "Show \"MiniBox\" label in menu bar",
                                subtitle: "Displays the suite name beside the menu bar icon",
                                isOn: $showMenuBarTitle
                            )
                            .onChange(of: showMenuBarTitle) { _, _ in
                                onMenuBarStyleChanged()
                            }

                            hairlineDivider

                            preferenceToggleRow(
                                title: "Show MiniBox icon in Dock",
                                subtitle: "Keeps MiniBox visible in the Dock and App Switcher",
                                isOn: $showInDock
                            )
                            .onChange(of: showInDock) { _, newValue in
                                onDockPolicyChanged(newValue)
                            }

                            hairlineDivider

                            preferenceToggleRow(
                                title: "Open MiniBox Hub on launch",
                                subtitle: "Show the Hub window automatically when starting MiniBox",
                                isOn: $openHubOnLaunch
                            )

                            hairlineDivider

                            preferenceToggleRow(
                                title: "Launch MiniBox at login",
                                subtitle: "Start silently in the menu bar when you log into macOS",
                                isOn: Binding(
                                    get: { launchAtLogin },
                                    set: { newValue in
                                        updateLaunchAtLogin(enabled: newValue)
                                    }
                                )
                            )

                            if let loginItemError {
                                hairlineDivider
                                HStack(alignment: .top, spacing: 8) {
                                    Image(systemName: "exclamationmark.triangle.fill")
                                        .font(.system(size: 11))
                                        .foregroundStyle(MiniBoxTheme.signalAmber)
                                        .padding(.top, 1)
                                    Text(loginItemError)
                                        .font(.system(size: 11))
                                        .foregroundStyle(MiniBoxTheme.signalAmber)
                                    Spacer()
                                }
                                .padding(.horizontal, 14)
                                .padding(.vertical, 9)
                                .background(MiniBoxTheme.signalAmber.opacity(0.08))
                            }
                        }
                    }
                }

                VStack(alignment: .leading, spacing: MiniBoxTheme.spaceSM) {
                    MiniAppSectionHeader("Automation & Deep Links") {
                        MiniAppActionButton(
                            "Copy Commands",
                            symbolName: "doc.on.doc",
                            variant: .ghost,
                            size: .compact
                        ) {
                            copyDeepLinks()
                        }
                    }

                    MiniAppSurface(cornerRadius: MiniBoxTheme.radiusMD, padding: 14, elevated: true) {
                        VStack(alignment: .leading, spacing: 10) {
                            Text("Trigger any registered mini-app from Terminal, Raycast, Alfred, or Apple Shortcuts:")
                                .font(MiniBoxTheme.fontRowSubtitle)
                                .foregroundStyle(.secondary)

                            Text(deepLinkCommands)
                                .font(MiniBoxTheme.fontMonoMeta)
                                .foregroundStyle(.primary.opacity(0.88))
                                .textSelection(.enabled)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(10)
                                .background(
                                    RoundedRectangle(cornerRadius: MiniBoxTheme.radiusSM, style: .continuous)
                                        .fill(MiniBoxTheme.subtleFill)
                                )
                                .overlay(
                                    RoundedRectangle(cornerRadius: MiniBoxTheme.radiusSM, style: .continuous)
                                        .strokeBorder(MiniBoxTheme.hairline, lineWidth: 0.75)
                                )
                        }
                    }
                }
            }
            .padding(22)
        }
    }

    private var softwareUpdatesSection: some View {
        VStack(alignment: .leading, spacing: MiniBoxTheme.spaceSM) {
            MiniAppSectionHeader("Software Updates") {
                HStack(spacing: 6) {
                    MiniAppActionButton(
                        "Changelog",
                        symbolName: "list.bullet.rectangle",
                        variant: .ghost,
                        size: .compact
                    ) {
                        onOpenChangelog()
                    }

                    MiniAppActionButton(
                        "GitHub",
                        symbolName: "arrow.up.right",
                        variant: .ghost,
                        size: .compact
                    ) {
                        updater.openReleasePage()
                    }
                }
            }

            MiniAppSurface(cornerRadius: MiniBoxTheme.radiusMD, elevated: true) {
                VStack(spacing: 0) {
                    HStack(alignment: .center, spacing: 12) {
                        VStack(alignment: .leading, spacing: 3) {
                            HStack(spacing: 8) {
                                Text("MiniBox \(updater.currentVersion.displayTag)")
                                    .font(MiniBoxTheme.fontRowTitle)
                                updateStatusPill
                            }
                            Text(updateStatusSubtitle)
                                .font(MiniBoxTheme.fontRowSubtitle)
                                .foregroundStyle(.secondary)
                        }

                        Spacer(minLength: 10)

                        if let release = updater.state.availableRelease, !updater.state.isBusy {
                            MiniAppActionButton(
                                release.canAutoInstall ? "Update & Relaunch" : "Download",
                                symbolName: "arrow.down.circle.fill",
                                variant: .primary,
                                size: .compact
                            ) {
                                updater.downloadAndInstallUpdate()
                            }
                        } else if case .downloading = updater.state {
                            MiniAppActionButton("Cancel", variant: .ghost, size: .compact) {
                                updater.cancelUpdate()
                            }
                        } else {
                            MiniAppActionButton(
                                updater.state == .checking ? "Checking…" : "Check Now",
                                symbolName: "arrow.triangle.2.circlepath",
                                variant: .secondary,
                                size: .compact
                            ) {
                                Task {
                                    await updater.checkForUpdates(userInitiated: true)
                                }
                            }
                            .disabled(updater.state.isBusy)
                        }
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 12)

                    if case .downloading(_, let progress, let received, let total) = updater.state {
                        hairlineDivider
                        VStack(alignment: .leading, spacing: 6) {
                            ProgressView(value: progress, total: 1.0)
                                .progressViewStyle(.linear)
                                .tint(MiniBoxTheme.signalGreen)
                            HStack {
                                Text("\(Int((progress * 100).rounded()))%")
                                    .font(MiniBoxTheme.fontMonoMeta)
                                    .foregroundStyle(.secondary)
                                Spacer()
                                let recvStr = ByteCountFormatter.string(fromByteCount: received, countStyle: .file)
                                if total > 0 {
                                    let totalStr = ByteCountFormatter.string(fromByteCount: total, countStyle: .file)
                                    Text("\(recvStr) / \(totalStr)")
                                        .font(MiniBoxTheme.fontMonoMeta)
                                        .foregroundStyle(.secondary)
                                } else {
                                    Text(recvStr)
                                        .font(MiniBoxTheme.fontMonoMeta)
                                        .foregroundStyle(.secondary)
                                }
                            }
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 10)
                    }

                    if case .available(let release) = updater.state, !release.releaseNotes.isEmpty {
                        hairlineDivider
                        VStack(alignment: .leading, spacing: 6) {
                            HStack {
                                Text("What's New in \(release.version.displayTag)")
                                    .font(.system(size: 11, weight: .semibold))
                                    .foregroundStyle(.secondary)
                                Spacer()
                                Button("Skip This Version") {
                                    updater.skipAvailableVersion()
                                }
                                .buttonStyle(.plain)
                                .font(.system(size: 11, weight: .medium))
                                .foregroundStyle(.secondary)
                            }
                            ScrollView {
                                Text(release.releaseNotes)
                                    .font(.system(size: 11.5))
                                    .foregroundStyle(.primary.opacity(0.86))
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .textSelection(.enabled)
                            }
                            .frame(maxHeight: 110)
                            .padding(8)
                            .background(
                                RoundedRectangle(cornerRadius: MiniBoxTheme.radiusSM, style: .continuous)
                                    .fill(MiniBoxTheme.subtleFill)
                            )
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 10)
                    }

                    if case .error(let message) = updater.state {
                        hairlineDivider
                        HStack(alignment: .top, spacing: 8) {
                            Image(systemName: "exclamationmark.triangle.fill")
                                .font(.system(size: 11))
                                .foregroundStyle(MiniBoxTheme.signalAmber)
                                .padding(.top, 1)
                            Text(message)
                                .font(.system(size: 11))
                                .foregroundStyle(MiniBoxTheme.signalAmber)
                            Spacer()
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 9)
                        .background(MiniBoxTheme.signalAmber.opacity(0.08))
                    }

                    hairlineDivider

                    preferenceToggleRow(
                        title: "Automatically check for updates",
                        subtitle: "Checks GitHub Releases on launch and every 30 minutes in the background",
                        isOn: $updater.autoCheckEnabled
                    )

                    hairlineDivider

                    preferenceToggleRow(
                        title: "Automatically download & install updates",
                        subtitle: "Downloads, verifies SHA-256, and relaunches MiniBox when a new version ships",
                        isOn: $updater.autoInstallEnabled
                    )
                }
            }
        }
    }

    @ViewBuilder
    private var updateStatusPill: some View {
        switch updater.state {
        case .available(let release):
            statusBadge("\(release.version.displayTag) available", color: MiniBoxTheme.signalGreen)
        case .downloading(_, let progress, _, _):
            statusBadge("Downloading \(Int((progress * 100).rounded()))%", color: MiniBoxTheme.signalGreen)
        case .verifying:
            statusBadge("Verifying", color: MiniBoxTheme.signalGreen)
        case .installing, .readyToRelaunch:
            statusBadge("Installing", color: MiniBoxTheme.signalGreen)
        case .checking:
            statusBadge("Checking…", color: .secondary)
        case .upToDate:
            statusBadge("Up to date", color: MiniBoxTheme.signalGreen)
        case .error:
            statusBadge("Check failed", color: MiniBoxTheme.signalAmber)
        case .idle:
            EmptyView()
        }
    }

    private func statusBadge(_ label: String, color: Color) -> some View {
        Text(label)
            .font(.system(size: 10, weight: .semibold))
            .foregroundStyle(color)
            .padding(.horizontal, 7)
            .padding(.vertical, 2)
            .background(Capsule().fill(color.opacity(0.14)))
    }

    private var updateStatusSubtitle: String {
        switch updater.state {
        case .available(let release):
            return release.shortSummary
        case .downloading(let release, _, _, _):
            return "Downloading \(release.assetName ?? "update archive") from GitHub Releases…"
        case .verifying(let release):
            return "Verifying SHA-256 checksum for \(release.version.displayTag)…"
        case .installing(let release), .readyToRelaunch(let release):
            return "Swapping MiniBox.app to \(release.version.displayTag) and relaunching…"
        case .checking:
            return "Contacting GitHub Releases (tyagow/minibox)…"
        case .error:
            return "Unable to reach GitHub Releases — click Check Now to retry."
        case .upToDate(_, let checkedAt):
            let rel = RelativeDateTimeFormatter().localizedString(for: checkedAt, relativeTo: Date())
            return "You're on the latest version · Checked \(rel)"
        case .idle:
            if let last = updater.lastCheckedAt {
                let rel = RelativeDateTimeFormatter().localizedString(for: last, relativeTo: Date())
                return "Last checked \(rel) · Source: GitHub Releases"
            }
            return "Checks GitHub Releases (tyagow/minibox) for updates"
        }
    }

    private var deepLinkCommands: String {
        var lines: [String] = []
        for app in registry.apps {
            lines.append("open minibox://run/\(app.id)")
            for action in app.additionalShortcuts {
                lines.append("open minibox://run/\(action.id)")
            }
        }
        if lines.isEmpty {
            return "open minibox://run/snapshot"
        }
        return lines.joined(separator: "\n")
    }

    private func copyDeepLinks() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(deepLinkCommands, forType: .string)
        ToastHUD.shared.show(
            title: "Deep Links Copied",
            subtitle: "Ready for Terminal or Raycast",
            symbolName: "terminal.fill",
            accent: MiniBoxTheme.signalGreen
        )
    }

    private func preferenceToggleRow(
        title: String,
        subtitle: String,
        isOn: Binding<Bool>
    ) -> some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(MiniBoxTheme.fontRowTitle)
                Text(subtitle)
                    .font(MiniBoxTheme.fontRowSubtitle)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 12)
            Toggle("", isOn: isOn)
                .toggleStyle(.switch)
                .controlSize(.small)
                .labelsHidden()
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }

    private var hairlineDivider: some View {
        Rectangle()
            .fill(MiniBoxTheme.hairline)
            .frame(height: 1)
            .padding(.leading, 14)
    }

    private func updateLaunchAtLogin(enabled: Bool) {
        do {
            if enabled {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
            launchAtLogin = SMAppService.mainApp.status == .enabled
            loginItemError = nil
        } catch {
            launchAtLogin = SMAppService.mainApp.status == .enabled
            loginItemError = "Could not update Login Item (requires MiniBox.app in /Applications): \(error.localizedDescription)"
        }
    }
}

// MARK: - Studio Settings Tab Button

private struct SettingsTabButton: View {
    let title: String
    let symbolName: String
    let accent: Color
    let isSelected: Bool
    let action: () -> Void

    @State private var isHovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Image(systemName: symbolName)
                    .font(.system(size: 11.5, weight: isSelected ? .semibold : .medium))
                    .foregroundStyle(isSelected ? accent : (isHovering ? .primary : .secondary))
                Text(title)
                    .font(.system(size: 12, weight: isSelected ? .semibold : .medium))
                    .foregroundStyle(isSelected ? Color.primary : Color.primary.opacity(isHovering ? 0.9 : 0.72))
                    .lineLimit(1)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(
                RoundedRectangle(cornerRadius: MiniBoxTheme.radiusSM, style: .continuous)
                    .fill(
                        isSelected
                            ? MiniBoxTheme.subtleHover
                            : (isHovering ? MiniBoxTheme.subtleFill : Color.clear)
                    )
            )
            .overlay(
                RoundedRectangle(cornerRadius: MiniBoxTheme.radiusSM, style: .continuous)
                    .strokeBorder(
                        isSelected ? MiniBoxTheme.hairlineStrong : Color.clear,
                        lineWidth: 0.75
                    )
            )
            .contentShape(RoundedRectangle(cornerRadius: MiniBoxTheme.radiusSM, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            withAnimation(MiniBoxTheme.hoverAnimation) {
                isHovering = hovering
            }
        }
    }
}
