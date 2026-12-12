import AppKit
import MiniBoxCore
import PrismTool
import SnapShotTool
import SwiftUI
import TickerTool

@main
@MainActor
final class MiniBoxApplicationDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private let registry = MiniAppRegistry()
    private let commandPalette = CommandPaletteController()
    private let settingsNavigation = SettingsNavigationModel()
    private var statusItem: NSStatusItem?
    private weak var tickerToggleItem: NSMenuItem?
    private var pendingCount = 0
    private var hubWindow: NSWindow?
    private var settingsWindow: NSWindow?
    private var changelogWindow: NSWindow?
    private var standaloneWindows: [String: NSWindow] = [:]

    // Retain action callbacks for dynamic NSMenuItems
    private var menuActionMap: [Int: @MainActor () -> Void] = [:]

    static func main() {
        if CommandLine.arguments.contains("--smoke-check") {
            let code = runDeterministicSmokeCheck()
            Foundation.exit(code)
        }
        let app = NSApplication.shared
        let delegate = MiniBoxApplicationDelegate()
        app.delegate = delegate
        app.run()
    }

    /// Headless pre-deploy binary verification (`dist/MiniBox.app/Contents/MacOS/MiniBox --smoke-check`).
    /// Runs before `NSApplication.shared` (zero windows, zero port binds, zero Carbon hotkeys, isolated defaults)
    /// to prove the compiled & signed binary boots, links cleanly, passes all MiniApp contracts, has zero
    /// hotkey collisions (including system shortcuts), and exposes valid MCP tool schemas & SF Symbols.
    private static func runDeterministicSmokeCheck() -> Int32 {
        let start = Date()
        var errors: [String] = []

        let suiteName = "com.tiago.minibox.smoke-check.\(UUID().uuidString)"
        let isolatedDefaults = UserDefaults(suiteName: suiteName) ?? .standard
        defer { isolatedDefaults.removePersistentDomain(forName: suiteName) }

        let registry = MiniAppRegistry(defaults: isolatedDefaults, registerSystemHotkeys: false)
        registry.registerSystemShortcut(
            MiniAppShortcutAction(
                id: MiniAppRegistry.openHubActionID,
                title: "Open / Toggle MiniBox Hub",
                symbolName: "square.grid.2x2.fill",
                defaultHotkey: MiniAppRegistry.defaultOpenHubHotkey
            ) {}
        )
        registry.registerSystemShortcut(
            MiniAppShortcutAction(
                id: MiniBoxCommandSearch.openPaletteActionID,
                title: "Command Palette",
                symbolName: "magnifyingglass",
                defaultHotkey: .cmdShiftK
            ) {}
        )
        AppRegistration.registerAll(into: registry)

        if registry.apps.isEmpty {
            errors.append("No mini-apps registered in MiniBoxCatalog.")
        }

        // 1. Validate every registered MiniApp against MiniAppContractValidator
        let violations = MiniAppContractValidator.validate(registry.apps)
        for violation in violations {
            errors.append("Contract violation \(violation.description)")
        }

        // 2. Check cross-collision between system shortcuts and all mini-app hotkeys
        var seenHotkeys: [HotkeyDescriptor: String] = [:]
        for sys in registry.systemShortcuts {
            if NSImage(systemSymbolName: sys.symbolName, accessibilityDescription: nil) == nil {
                errors.append("Missing SF Symbol '\(sys.symbolName)' on system shortcut '\(sys.id)'")
            }
            if let hk = sys.defaultHotkey {
                if let prior = seenHotkeys[hk] {
                    errors.append("System shortcut '\(sys.id)' (\(hk.displayString)) collides with '\(prior)'")
                } else {
                    seenHotkeys[hk] = sys.id
                }
            }
        }
        for app in registry.apps {
            if let hk = app.defaultHotkey {
                if let prior = seenHotkeys[hk] {
                    errors.append("Mini-app '\(app.id)' primary hotkey \(hk.displayString) collides with '\(prior)'")
                } else {
                    seenHotkeys[hk] = app.id
                }
            }
            for sc in app.additionalShortcuts {
                if !sc.symbolName.isEmpty, NSImage(systemSymbolName: sc.symbolName, accessibilityDescription: nil) == nil {
                    errors.append("Missing SF Symbol '\(sc.symbolName)' on shortcut '\(sc.id)'")
                }
                if let hk = sc.defaultHotkey {
                    if let prior = seenHotkeys[hk] {
                        errors.append("Shortcut '\(sc.id)' (\(hk.displayString)) collides with '\(prior)'")
                    } else {
                        seenHotkeys[hk] = sc.id
                    }
                }
            }
        }

        // 3. Validate every registered MCP tool has non-empty metadata & valid JSON schema
        let mcpTools = MiniBoxMCPRegistry.shared.tools
        for tool in mcpTools {
            if tool.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                errors.append("MCP tool registered with empty name (owner: \(tool.ownerAppID))")
            }
            if tool.description.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                errors.append("MCP tool '\(tool.name)' has empty description")
            }
            guard let data = tool.inputSchemaJSON.data(using: .utf8),
                  (try? JSONSerialization.jsonObject(with: data)) is [String: Any] else {
                errors.append("MCP tool '\(tool.name)' has invalid JSON inputSchema")
                continue
            }
        }

        // 4. Validate app bundle metadata when running from an assembled .app bundle
        let bundle = Bundle.main
        let isAppBundle = bundle.bundlePath.hasSuffix(".app")
        let bundleID = bundle.bundleIdentifier ?? ""
        let version = (bundle.infoDictionary?["CFBundleShortVersionString"] as? String) ?? ""
        if isAppBundle {
            if bundleID != "com.tiago.minibox" {
                errors.append("Unexpected CFBundleIdentifier '\(bundleID)' (expected 'com.tiago.minibox')")
            }
            if version.range(of: #"^\d+\.\d+\.\d+$"#, options: .regularExpression) == nil {
                errors.append("Invalid CFBundleShortVersionString '\(version)' (expected SemVer X.Y.Z)")
            }
        }

        let elapsedMs = Int((Date().timeIntervalSince(start) * 1000).rounded())
        let payload: [String: Any] = [
            "status": errors.isEmpty ? "ok" : "failed",
            "bundleId": bundleID,
            "version": version,
            "isAppBundle": isAppBundle,
            "miniApps": registry.apps.map(\.id),
            "mcpTools": mcpTools.count,
            "hotkeys": seenHotkeys.count,
            "startupMs": elapsedMs,
            "errors": errors
        ]
        if let jsonData = try? JSONSerialization.data(withJSONObject: payload, options: [.sortedKeys]),
           let jsonString = String(data: jsonData, encoding: .utf8) {
            // minibox-audit:ignore HYGIENE-001 -- intentional machine-readable CLI smoke-check stdout
            print(jsonString)
        }
        return errors.isEmpty ? 0 : 1
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        AppPreferences.registerDefaults()
        applyDockPolicy(showInDock: UserDefaults.standard.bool(forKey: AppPreferences.showInDockKey))
        setupMainMenuBar()

        registry.onOpenStandaloneWindow = { [weak self] app in
            self?.openStandaloneWindow(for: app)
        }
        registry.registerSystemShortcut(
            MiniAppShortcutAction(
                id: MiniAppRegistry.openHubActionID,
                title: "Open / Toggle MiniBox Hub",
                symbolName: "square.grid.2x2.fill",
                defaultHotkey: MiniAppRegistry.defaultOpenHubHotkey
            ) { [weak self] in
                self?.toggleHubWindow()
            }
        )
        registry.registerSystemShortcut(
            MiniAppShortcutAction(
                id: MiniBoxCommandSearch.openPaletteActionID,
                title: "Command Palette",
                symbolName: "magnifyingglass",
                defaultHotkey: .cmdShiftK
            ) { [weak self] in
                self?.toggleCommandPalette()
            }
        )
        AppRegistration.registerAll(into: registry)
        registry.registerURLHandler(host: "stream") { [weak self] url in
            guard let invite = TickerRemoteStreamInvite.parse(url.absoluteString) else {
                return false
            }
            TickerRemoteStreamManager.shared.pendingInvite = invite
            TickerConfigStore.shared.activeTab = .warRoom
            self?.showHubWindow()
            NotificationCenter.default.post(name: MiniAppRegistry.selectToolNotification, object: "ticker")
            return true
        }
        registerShellCommandSearchProviders()
        setupStatusItem()
        Task { await MiniBoxSplashTierState.shared.refresh() }

        MiniBoxUpdater.shared.onStateDidChange = { [weak self] in
            self?.refreshStatusItemAppearance()
        }
        MiniBoxUpdater.shared.startBackgroundChecks()

        if UserDefaults.standard.bool(forKey: AppPreferences.openHubOnLaunchKey) {
            showHubWindow()
        }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        // Keep running in the top Menu Bar after closing Hub/Gallery/Settings windows.
        false
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        for url in urls {
            _ = registry.handleURL(url)
        }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag {
            showHubWindow()
        }
        return true
    }

    // MARK: - Top Menu Bar Status Item

    private func setupStatusItem() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        item.isVisible = true
        item.autosaveName = "com.tiago.minibox.statusitem"
        self.statusItem = item
        observePendingDecisions()

        let menu = NSMenu()
        menu.delegate = self
        item.menu = menu
    }

    private func observePendingDecisions() {
        pendingCount = withObservationTracking {
            guard registry.isEnabled("ticker"), let ticker = registry.app(withID: "ticker") as? TickerMiniApp else { return 0 }
            return ticker.feedSnapshot.pending
        } onChange: { [weak self] in
            Task { @MainActor in self?.observePendingDecisions() }
        }
        tickerToggleItem?.badge = pendingCount > 0 ? NSMenuItemBadge(count: pendingCount) : nil
        refreshStatusItemAppearance()
    }

    func refreshStatusItemAppearance() {
        guard let button = statusItem?.button else { return }
        let showTitle = UserDefaults.standard.bool(forKey: AppPreferences.showMenuBarTitleKey)
        let updaterState = MiniBoxUpdater.shared.state
        let availableRelease = updaterState.availableRelease

        let symbolName = availableRelease != nil ? "arrow.down.circle.fill" : "camera.viewfinder"
        let config = NSImage.SymbolConfiguration(pointSize: 14, weight: .semibold)
        let image = NSImage(
            systemSymbolName: symbolName,
            accessibilityDescription: availableRelease != nil ? "MiniBox Update Available" : "MiniBox"
        )?.withSymbolConfiguration(config)
        image?.isTemplate = true
        button.image = image
        button.imagePosition = showTitle ? .imageLeading : .imageOnly
        if let release = availableRelease {
            button.title = showTitle ? " MiniBox •" : ""
            button.toolTip = "MiniBox \(release.version.displayTag) available — Click to update"
        } else {
            button.title = showTitle ? " MiniBox" : ""
            button.toolTip = "MiniBox \(MiniBoxUpdater.shared.currentVersion.displayTag) — Click for SnapShot, Prism, Digest & Ticker"
        }
        if showTitle && pendingCount > 0 { button.title += " · \(pendingCount)" }
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        menuActionMap.removeAll()
        var nextTag = 100

        let versionTag = MiniBoxUpdater.shared.currentVersion.displayTag
        let headerItem = NSMenuItem(title: "MiniBox Suite  ·  \(versionTag)", action: nil, keyEquivalent: "")
        headerItem.isEnabled = false
        menu.addItem(headerItem)

        // Live Update Banner inside Menu Bar dropdown when a new version is available or installing
        switch MiniBoxUpdater.shared.state {
        case .available(let release):
            let updateItem = NSMenuItem(
                title: "Update to \(release.version.displayTag) & Relaunch",
                action: #selector(installAvailableUpdate),
                keyEquivalent: ""
            )
            updateItem.target = self
            updateItem.image = NSImage(systemSymbolName: "arrow.down.circle.fill", accessibilityDescription: nil)
            menu.addItem(updateItem)

            let notesItem = NSMenuItem(
                title: "What's New in \(release.version.displayTag)…",
                action: #selector(showChangelogWindow),
                keyEquivalent: ""
            )
            notesItem.target = self
            notesItem.image = NSImage(systemSymbolName: "doc.text", accessibilityDescription: nil)
            menu.addItem(notesItem)
        case .downloading(let release, let progress, _, _):
            let pct = Int((progress * 100).rounded())
            let progressItem = NSMenuItem(
                title: "Downloading \(release.version.displayTag)… \(pct)%",
                action: nil,
                keyEquivalent: ""
            )
            progressItem.isEnabled = false
            progressItem.image = NSImage(systemSymbolName: "arrow.down.circle", accessibilityDescription: nil)
            menu.addItem(progressItem)
        case .verifying(let release):
            let item = NSMenuItem(title: "Verifying \(release.version.displayTag)…", action: nil, keyEquivalent: "")
            item.isEnabled = false
            menu.addItem(item)
        case .installing(let release), .readyToRelaunch(let release):
            let item = NSMenuItem(title: "Installing \(release.version.displayTag) & Relaunching…", action: nil, keyEquivalent: "")
            item.isEnabled = false
            menu.addItem(item)
        case .idle, .checking, .upToDate, .error:
            break
        }

        menu.addItem(.separator())

        @discardableResult
        func addAction(_ title: String, _ symbol: String? = nil, shortcut: HotkeyDescriptor? = nil,
                       to destination: NSMenu, perform: @escaping @MainActor () -> Void) -> NSMenuItem {
            let item = NSMenuItem(title: title, action: #selector(handleDynamicMenuAction(_:)),
                                  keyEquivalent: shortcut?.keyEquivalent ?? "")
            if let shortcut { item.keyEquivalentModifierMask = shortcut.modifierFlags }
            item.target = self
            item.tag = nextTag
            if let symbol { item.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil) }
            menuActionMap[nextTag] = perform
            nextTag += 1
            destination.addItem(item)
            return item
        }

        if registry.isEnabled("ticker"), let ticker = registry.app(withID: "ticker") as? TickerMiniApp {
            let hud = ticker.hudController
            menu.addItem(.sectionHeader(title: "Ticker HUD"))
            let toggle = addAction(hud.isVisible ? "Ocultar Ticker" : "Mostrar Ticker", ticker.symbolName,
                                   shortcut: registry.hotkey(for: ticker), to: menu) { hud.toggleHUD() }
            let pending = ticker.feedSnapshot.pending
            toggle.badge = pending > 0 ? NSMenuItemBadge(count: pending) : nil
            tickerToggleItem = toggle
            addAction("Pílula", "capsule", to: menu) { hud.applySurfacePreset(.pill) }
            addAction("Barra", "rectangle.compress.vertical", to: menu) { hud.applySurfacePreset(.strip) }
            addAction("Inbox", "rectangle.stack", to: menu) { hud.applySurfacePreset(.inbox) }
            addAction("Split", "rectangle.split.2x1", to: menu) { hud.applySurfacePreset(.split) }
            addAction(hud.isMaximized ? "Restaurar" : "Maximizar",
                      hud.isMaximized ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right",
                      to: menu) { hud.toggleMaximize() }
            menu.addItem(.separator())
        }

        let splash = MiniBoxSplashTierState.shared
        var tierItems: [MiniBoxSplashTier: NSMenuItem] = [:]
        if !splash.installedTiers.isEmpty {
            menu.addItem(.sectionHeader(title: "IA local · Splash 48 GB"))
            for tier in MiniBoxSplashTier.allCases where splash.installedTiers.contains(tier) {
                let label = tier == .fast ? "⚡ Fast · Qwen4" : "🧠 Deep · Qwen3.8"
                let item = addAction(splash.switchingTo == tier ? "\(label) · Ativando…" : label, to: menu) {
                    Task { await AppRegistration.switchSplashTier(tier) }
                }
                tierItems[tier] = item
                item.state = splash.activeTier == tier ? .on : .off
                if splash.switchingTo != nil { item.action = nil }
            }
            menu.addItem(.separator())
        }
        // Inference can change the resident model independently of a manual switch.
        Task { [tierItems] in
            await splash.refresh()
            for (tier, item) in tierItems {
                item.state = splash.activeTier == tier ? .on : .off
            }
        }

        menu.addItem(.sectionHeader(title: "Ferramentas rápidas"))
        let more = NSMenu(title: "Mais ações")
        for app in registry.enabledApps {
            let actions = app.menuActions
            if app.id != "ticker" {
                let appID = app.id
                addAction(app.name, app.symbolName, shortcut: registry.hotkey(for: app), to: menu) { [weak self] in
                    if let primary = actions.first { primary.perform() } else { self?.registry.launch(appID) }
                }
            }
            var hasSection = false
            for action in actions.dropFirst() {
                let extra = app.additionalShortcuts.first { $0.id == action.id }
                let shortcut = extra.flatMap { registry.hotkey(for: $0) }
                switch action.id {
                case PrismMiniApp.spatialStageActionID:
                    addAction("Orbit", action.symbolName, shortcut: shortcut, to: menu, perform: action.perform)
                case PrismMiniApp.audioBriefActionID:
                    addAction("AudioBrief", action.symbolName, shortcut: shortcut, to: menu, perform: action.perform)
                default:
                    if !hasSection {
                        more.addItem(.sectionHeader(title: app.name))
                        hasSection = true
                    }
                    addAction(action.title, action.symbolName, shortcut: shortcut, to: more, perform: action.perform)
                }
            }
        }
        let paletteShortcut = registry.hotkey(forActionID: MiniBoxCommandSearch.openPaletteActionID, defaultHotkey: .cmdShiftK)
        addAction("Command Palette…", "magnifyingglass", shortcut: paletteShortcut, to: menu) { [weak self] in
            self?.toggleCommandPalette()
        }
        if !more.items.isEmpty {
            let item = NSMenuItem(title: more.title, action: nil, keyEquivalent: "")
            item.submenu = more
            menu.addItem(item)
        }

        // Recent screenshots submenu for SnapShot directly in the top bar
        if registry.isEnabled("snapshot") {
            SnapShotStorage.shared.reload()
            let recent = Array(SnapShotStorage.shared.items.prefix(8))
            if !recent.isEmpty {
                let recentMenuItem = NSMenuItem(title: "Recent Screenshots", action: nil, keyEquivalent: "")
                recentMenuItem.image = NSImage(systemSymbolName: "clock.arrow.circlepath", accessibilityDescription: nil)
                let submenu = NSMenu(title: "Recent Screenshots")
                for shot in recent {
                    addAction("\(shot.filename) (\(shot.dimensionsLabel))", to: submenu) {
                        if let cg = SnapShotStorage.shared.loadCGImage(for: shot) {
                            ScreenCaptureService.copyToClipboard(cg)
                            ToastHUD.shared.show(
                                title: "Copied to Clipboard",
                                subtitle: shot.filename,
                                symbolName: "doc.on.clipboard.fill",
                                accent: .green
                            )
                        }
                    }
                }
                recentMenuItem.submenu = submenu
                menu.addItem(recentMenuItem)
            }
        }

        menu.addItem(.separator())

        let hubShortcut = registry.hotkey(
            forActionID: MiniAppRegistry.openHubActionID,
            defaultHotkey: MiniAppRegistry.defaultOpenHubHotkey
        )
        let hubItem = NSMenuItem(
            title: "Open MiniBox Hub…",
            action: #selector(showHubWindow),
            keyEquivalent: hubShortcut?.keyEquivalent ?? ""
        )
        if let hubShortcut {
            hubItem.keyEquivalentModifierMask = hubShortcut.modifierFlags
        }
        hubItem.target = self
        hubItem.image = NSImage(systemSymbolName: "square.grid.2x2", accessibilityDescription: nil)
        menu.addItem(hubItem)

        let profilesItem = NSMenuItem(
            title: "Per-App Hover Profiles…",
            action: #selector(showAppHoverProfiles),
            keyEquivalent: ""
        )
        profilesItem.target = self
        profilesItem.image = NSImage(systemSymbolName: "app.badge.checkmark", accessibilityDescription: nil)
        menu.addItem(profilesItem)

        let shortcutsItem = NSMenuItem(title: "Change Shortcut & Settings…", action: #selector(showSettingsWindow), keyEquivalent: ",")
        shortcutsItem.target = self
        shortcutsItem.image = NSImage(systemSymbolName: "command.square", accessibilityDescription: nil)
        menu.addItem(shortcutsItem)

        let checkUpdatesItem = NSMenuItem(title: "Check for Updates…", action: #selector(checkForUpdatesNow), keyEquivalent: "")
        checkUpdatesItem.target = self
        checkUpdatesItem.image = NSImage(systemSymbolName: "arrow.triangle.2.circlepath", accessibilityDescription: nil)
        menu.addItem(checkUpdatesItem)

        let changelogItem = NSMenuItem(title: "What's New & Changelog…", action: #selector(showChangelogWindow), keyEquivalent: "")
        changelogItem.target = self
        changelogItem.image = NSImage(systemSymbolName: "list.bullet.rectangle", accessibilityDescription: nil)
        menu.addItem(changelogItem)

        menu.addItem(.separator())

        let quitItem = NSMenuItem(title: "Quit MiniBox", action: #selector(quitApp), keyEquivalent: "q")
        quitItem.target = self
        menu.addItem(quitItem)
    }

    @objc private func handleDynamicMenuAction(_ sender: NSMenuItem) {
        menuActionMap[sender.tag]?()
    }

    // MARK: - Command Palette & Search Providers

    @objc func toggleCommandPalette() {
        commandPalette.toggle()
    }

    private func registerShellCommandSearchProviders() {
        MiniBoxCommandSearch.shared.registerProvider(id: "minibox.shell.actions") { [weak self] query in
            guard let self else { return [] }
            var results: [MiniBoxSearchResult] = []

            // 1. Enabled mini-app primary actions + menu actions with live hotkeys
            for app in self.registry.enabledApps {
                let appID = app.id
                let primaryHotkey = self.registry.hotkey(for: app)?.displayString
                let primaryTitle = app.name
                let primarySubtitle = app.tagline

                if let score = MiniBoxCommandSearch.matchScore(
                    query: query,
                    title: primaryTitle,
                    subtitle: primarySubtitle,
                    extra: "\(app.id) \(app.category.rawValue) open launch"
                ) {
                    results.append(
                        MiniBoxSearchResult(
                            id: "action.app.\(appID)",
                            title: primaryTitle,
                            subtitle: primarySubtitle,
                            category: .action,
                            symbolName: app.symbolName,
                            accent: app.accentColor,
                            badge: primaryHotkey,
                            score: score + 10
                        ) { [weak self] in
                            self?.registry.launch(appID)
                        }
                    )
                }

                for (index, action) in app.menuActions.enumerated() {
                    let liveHotkey: String?
                    if index == 0 {
                        liveHotkey = primaryHotkey ?? action.shortcutHint
                    } else if let extra = app.additionalShortcuts.first(where: { $0.id == action.id }) {
                        liveHotkey = self.registry.hotkey(for: extra)?.displayString ?? action.shortcutHint
                    } else {
                        liveHotkey = action.shortcutHint
                    }

                    if let score = MiniBoxCommandSearch.matchScore(
                        query: query,
                        title: action.title,
                        subtitle: app.name,
                        extra: "\(app.id) \(app.tagline) \(action.id)"
                    ) {
                        results.append(
                            MiniBoxSearchResult(
                                id: "action.menu.\(appID).\(action.id)",
                                title: action.title,
                                subtitle: "\(app.name) · \(app.category.rawValue)",
                                category: .action,
                                symbolName: action.symbolName,
                                accent: app.accentColor,
                                badge: liveHotkey,
                                score: score + (index == 0 ? 4 : 0),
                                perform: action.perform
                            )
                        )
                    }
                }
            }

            // 2. Shell actions
            let hubHotkey = self.registry.hotkey(
                forActionID: MiniAppRegistry.openHubActionID,
                defaultHotkey: MiniAppRegistry.defaultOpenHubHotkey
            )?.displayString ?? "⌘⇧M"

            let hubTitle = "Open MiniBox Hub (\(hubHotkey))"
            if let score = MiniBoxCommandSearch.matchScore(
                query: query,
                title: hubTitle,
                subtitle: "Show or focus the MiniBox Hub window",
                extra: "hub home launcher dashboard window"
            ) {
                results.append(
                    MiniBoxSearchResult(
                        id: "action.shell.hub",
                        title: hubTitle,
                        subtitle: "Show or focus the MiniBox Hub window",
                        category: .action,
                        symbolName: "square.grid.2x2.fill",
                        accent: MiniBoxTheme.vermilion,
                        badge: hubHotkey,
                        score: score + 6
                    ) { [weak self] in
                        self?.showHubWindow()
                    }
                )
            }

            if let score = MiniBoxCommandSearch.matchScore(
                query: query,
                title: "Configure Per-App Hover Profiles",
                subtitle: "Customize Ticker HUD, DND, and ⚡ Pi project folders for any macOS app",
                extra: "hover app profile rules zoom cursor xcode chrome slack dnd workspace"
            ) {
                results.append(
                    MiniBoxSearchResult(
                        id: "action.shell.app-profiles",
                        title: "Configure Per-App Hover Profiles",
                        subtitle: "Customize Ticker HUD, DND, and ⚡ Pi project folders for any macOS app",
                        category: .action,
                        symbolName: "app.badge.checkmark",
                        accent: MiniBoxTheme.vermilion,
                        badge: "\(MiniBoxAppContextStore.shared.profiles.count) apps",
                        score: score + 6
                    ) { [weak self] in
                        self?.showAppHoverProfiles()
                    }
                )
            }

            if let score = MiniBoxCommandSearch.matchScore(
                query: query,
                title: "Open MiniBox Settings",
                subtitle: "Configure shortcuts, installed mini-apps, and general preferences",
                extra: "preferences shortcuts hotkeys config"
            ) {
                results.append(
                    MiniBoxSearchResult(
                        id: "action.shell.settings",
                        title: "Open MiniBox Settings",
                        subtitle: "Configure shortcuts, installed mini-apps, and general preferences",
                        category: .action,
                        symbolName: "gearshape.fill",
                        accent: MiniBoxTheme.vermilion,
                        badge: "⌘,",
                        score: score + 4
                    ) { [weak self] in
                        self?.openSettingsWindow(pane: .shortcuts)
                    }
                )
            }

            if let score = MiniBoxCommandSearch.matchScore(
                query: query,
                title: "Configure AI Providers & Fallback",
                subtitle: "Manage shared cloud API keys and automatic Local → Cloud fallback",
                extra: "ai openai anthropic claude gemini openrouter splash ollama lm studio fallback key vault"
            ) {
                results.append(
                    MiniBoxSearchResult(
                        id: "action.shell.ai-providers",
                        title: "Configure AI Providers & Fallback",
                        subtitle: "Manage shared cloud API keys and automatic Local → Cloud fallback",
                        category: .action,
                        symbolName: "key.horizontal.fill",
                        accent: Color(red: 0.36, green: 0.44, blue: 0.96),
                        badge: "AI",
                        score: score + 4
                    ) { [weak self] in
                        self?.openSettingsWindow(pane: .aiProviders)
                    }
                )
            }

            if let release = MiniBoxUpdater.shared.state.availableRelease,
               let score = MiniBoxCommandSearch.matchScore(
                   query: query,
                   title: "Install MiniBox \(release.version.displayTag) Update",
                   subtitle: release.shortSummary,
                   extra: "update upgrade download relaunch new version release"
               ) {
                results.append(
                    MiniBoxSearchResult(
                        id: "action.shell.install-update",
                        title: "Install MiniBox \(release.version.displayTag) Update",
                        subtitle: release.shortSummary,
                        category: .action,
                        symbolName: "arrow.down.circle.fill",
                        accent: MiniBoxTheme.signalGreen,
                        badge: release.version.displayTag,
                        score: score + 20
                    ) { [weak self] in
                        self?.installAvailableUpdate()
                    }
                )
            }

            if let score = MiniBoxCommandSearch.matchScore(
                query: query,
                title: "Check for Updates",
                subtitle: "Check GitHub Releases for a newer version of MiniBox (current: \(MiniBoxUpdater.shared.currentVersion.displayTag))",
                extra: "update upgrade version release github auto-update"
            ) {
                results.append(
                    MiniBoxSearchResult(
                        id: "action.shell.check-updates",
                        title: "Check for Updates",
                        subtitle: "Current version: \(MiniBoxUpdater.shared.currentVersion.displayTag)",
                        category: .action,
                        symbolName: "arrow.triangle.2.circlepath",
                        accent: MiniBoxTheme.signalGreen,
                        badge: MiniBoxUpdater.shared.currentVersion.displayTag,
                        score: score + 3
                    ) { [weak self] in
                        self?.checkForUpdatesNow()
                    }
                )
            }

            if let score = MiniBoxCommandSearch.matchScore(
                query: query,
                title: "What's New & Changelog",
                subtitle: "View MiniBox release history (installed: \(MiniBoxUpdater.shared.currentVersion.displayTag))",
                extra: "changelog whats new release notes version history updates"
            ) {
                results.append(
                    MiniBoxSearchResult(
                        id: "action.shell.changelog",
                        title: "What's New & Changelog",
                        subtitle: "Installed version: \(MiniBoxUpdater.shared.currentVersion.displayTag)",
                        category: .action,
                        symbolName: "list.bullet.rectangle",
                        accent: MiniBoxTheme.vermilion,
                        badge: MiniBoxUpdater.shared.currentVersion.displayTag,
                        score: score + 3
                    ) { [weak self] in
                        self?.showChangelogWindow()
                    }
                )
            }

            return results
        }

        MiniBoxCommandSearch.shared.registerProvider(id: "minibox.shell.screenshots") { query in
            let shots = Array(SnapShotStorage.shared.items.prefix(25))
            var results: [MiniBoxSearchResult] = []
            for shot in shots {
                let subtitle = "\(shot.fileSizeLabel) · Click or press Return to copy PNG"
                if let score = MiniBoxCommandSearch.matchScore(
                    query: query,
                    title: shot.filename,
                    subtitle: shot.dimensionsLabel,
                    extra: "screenshot capture png snapshot image"
                ) {
                    results.append(
                        MiniBoxSearchResult(
                            id: "screenshot.\(shot.id)",
                            title: shot.filename,
                            subtitle: subtitle,
                            category: .screenshot,
                            symbolName: "photo.fill",
                            accent: Color(red: 1.0, green: 0.34, blue: 0.25),
                            badge: shot.dimensionsLabel,
                            score: score
                        ) {
                            if let cg = SnapShotStorage.shared.loadCGImage(for: shot) {
                                ScreenCaptureService.copyToClipboard(cg)
                                ToastHUD.shared.show(
                                    title: "Copied to Clipboard",
                                    subtitle: shot.filename,
                                    symbolName: "doc.on.clipboard.fill",
                                    accent: MiniBoxTheme.signalGreen
                                )
                            }
                        }
                    )
                }
            }
            return results
        }
    }

    // MARK: - Windows

    @objc func toggleHubWindow() {
        if let existing = hubWindow, existing.isVisible, NSApp.isActive, existing.isKeyWindow {
            existing.orderOut(nil)
            return
        }
        showHubWindow()
    }

    @objc func showHubWindow() {
        if let existing = hubWindow {
            NSApp.activate(ignoringOtherApps: true)
            existing.makeKeyAndOrderFront(nil)
            return
        }

        let view = LauncherHubView(
            registry: registry,
            onOpenSettings: { [weak self] in self?.showSettingsWindow() },
            onOpenCommandPalette: { [weak self] in self?.toggleCommandPalette() },
            onOpenChangelog: { [weak self] in self?.showChangelogWindow() },
            onPopOutTool: { [weak self] app in self?.openStandaloneWindow(for: app) },
            onResetWidgetPosition: { [weak self] in (self?.registry.app(withID: "ticker") as? TickerMiniApp)?.hudController.resetFloatingPosition() }
        )

        let visible = NSScreen.main?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let defaultWidth = min(1160, max(980, visible.width * 0.88))
        let defaultHeight = min(740, max(640, visible.height * 0.86))

        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: defaultWidth, height: defaultHeight),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        window.title = "MiniBox"
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.isReleasedWhenClosed = false
        window.minSize = NSSize(width: 980, height: 640)
        window.center()
        window.setFrameAutosaveName("MiniBoxHubWindowV2")
        window.contentView = NSHostingView(rootView: view.miniBoxDisplay(.hub).miniBoxWindowDragHandle(headerHeight: 44))
        MiniBoxWindowDragInstaller.install(on: window)

        self.hubWindow = window
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
    }

    @objc func showSettingsWindow() {
        openSettingsWindow(pane: .shortcuts)
    }

    @objc func showAppHoverProfiles() {
        showHubWindow()
        NotificationCenter.default.post(name: MiniBoxAppContextStore.openProfilesNotification, object: nil)
    }

    func openSettingsWindow(pane: SettingsPane) {
        settingsNavigation.selectedPane = pane

        if let existing = settingsWindow {
            NSApp.activate(ignoringOtherApps: true)
            existing.makeKeyAndOrderFront(nil)
            return
        }

        let view = SettingsView(
            registry: registry,
            navigation: settingsNavigation,
            onDockPolicyChanged: { [weak self] showInDock in
                self?.applyDockPolicy(showInDock: showInDock)
            },
            onMenuBarStyleChanged: { [weak self] in
                self?.refreshStatusItemAppearance()
            },
            onOpenChangelog: { [weak self] in
                self?.showChangelogWindow()
            }
        )

        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 700, height: 560),
            styleMask: [.titled, .closable, .resizable],
            backing: .buffered,
            defer: false
        )
        window.title = "MiniBox Settings"
        window.isReleasedWhenClosed = false
        window.minSize = NSSize(width: 660, height: 520)
        window.center()
        window.contentView = NSHostingView(rootView: view)
        MiniBoxWindowDragInstaller.install(on: window)

        self.settingsWindow = window
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
    }

    private func openStandaloneWindow(for app: any MiniApp) {
        guard let view = app.makeMainView() else { return }

        if let existing = standaloneWindows[app.id] {
            NSApp.activate(ignoringOtherApps: true)
            existing.makeKeyAndOrderFront(nil)
            return
        }

        let visible = NSScreen.main?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let width = min(980, max(820, visible.width * 0.80))
        let height = min(680, max(560, visible.height * 0.80))

        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: width, height: height),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        window.title = "\(app.name) — MiniBox"
        window.isReleasedWhenClosed = false
        window.minSize = NSSize(width: 820, height: 560)
        window.center()
        window.contentView = NSHostingView(rootView: view)
        MiniBoxWindowDragInstaller.install(on: window)

        standaloneWindows[app.id] = window
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
    }

    private func applyDockPolicy(showInDock: Bool) {
        NSApp.setActivationPolicy(showInDock ? .regular : .accessory)
    }

    @objc func showChangelogWindow() {
        if let existing = changelogWindow {
            NSApp.activate(ignoringOtherApps: true)
            existing.makeKeyAndOrderFront(nil)
            Task { await MiniBoxUpdater.shared.loadChangelog(force: false) }
            return
        }

        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 620, height: 520),
            styleMask: [.titled, .closable, .resizable],
            backing: .buffered,
            defer: false
        )
        window.title = "What's New — MiniBox \(MiniBoxUpdater.shared.currentVersion.displayTag)"
        window.isReleasedWhenClosed = false
        window.minSize = NSSize(width: 560, height: 440)
        window.center()

        let view = ChangelogSheetView { [weak window] in
            window?.close()
        }
        window.contentView = NSHostingView(rootView: view)
        MiniBoxWindowDragInstaller.install(on: window)

        self.changelogWindow = window
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
    }

    @objc private func checkForUpdatesNow() {
        Task {
            await MiniBoxUpdater.shared.checkForUpdates(userInitiated: true)
            if MiniBoxUpdater.shared.state.availableRelease != nil {
                openSettingsWindow(pane: .general)
            }
        }
    }

    @objc private func installAvailableUpdate() {
        MiniBoxUpdater.shared.downloadAndInstallUpdate()
    }

    @objc private func openReleaseNotes() {
        MiniBoxUpdater.shared.openReleasePage()
    }

    @objc private func quitApp() {
        HotkeyManager.shared.unregisterAll()
        NSApp.terminate(nil)
    }

    /// Standard AppKit Edit/Window menu so Cmd+C/V/X/A/Z work inside text fields in Hub & Settings.
    private func setupMainMenuBar() {
        let mainMenu = NSMenu()

        let appMenuItem = NSMenuItem()
        let appMenu = NSMenu(title: "MiniBox")
        appMenu.addItem(withTitle: "Check for Updates…", action: #selector(checkForUpdatesNow), keyEquivalent: "").target = self
        appMenu.addItem(withTitle: "What's New & Changelog…", action: #selector(showChangelogWindow), keyEquivalent: "").target = self
        appMenu.addItem(withTitle: "Command Palette…", action: #selector(toggleCommandPalette), keyEquivalent: "k").target = self
        appMenu.addItem(withTitle: "Settings…", action: #selector(showSettingsWindow), keyEquivalent: ",").target = self
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "Hide MiniBox", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h").target = NSApp
        appMenu.addItem(withTitle: "Quit MiniBox", action: #selector(quitApp), keyEquivalent: "q").target = self
        appMenuItem.submenu = appMenu
        mainMenu.addItem(appMenuItem)

        let editMenuItem = NSMenuItem()
        let editMenu = NSMenu(title: "Edit")
        editMenu.addItem(withTitle: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
        editMenu.addItem(withTitle: "Redo", action: Selector(("redo:")), keyEquivalent: "Z")
        editMenu.addItem(.separator())
        editMenu.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        editMenu.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        editMenu.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        editMenu.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editMenuItem.submenu = editMenu
        mainMenu.addItem(editMenuItem)

        let windowMenuItem = NSMenuItem()
        let windowMenu = NSMenu(title: "Window")
        windowMenu.addItem(withTitle: "Close Window", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        windowMenuItem.submenu = windowMenu
        mainMenu.addItem(windowMenuItem)

        NSApp.mainMenu = mainMenu
    }
}
