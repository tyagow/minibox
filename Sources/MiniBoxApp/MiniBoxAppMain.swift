import AppKit
import MiniBoxCatalog
import MiniBoxCore
import SnapShotTool
import SwiftUI
import TickerTool

@main
@MainActor
final class MiniBoxApplicationDelegate: NSObject, NSApplicationDelegate {
    private let registry = MiniAppRegistry()
    private let settingsNavigation = SettingsNavigationModel()
    private let palette = CommandPaletteController()
    private lazy var center = MiniBoxCenterController { [registry] in MiniBoxCatalog.centerActions(in: registry) }
    private lazy var navigation = MainNavigation(registry: registry, questions: { [registry] in
        (registry.app(withID: "ticker") as? TickerMiniApp)?.store.pendingActionItems.count ?? 0
    })
    private lazy var main = MainWindowController(navigation: navigation) { [unowned self] in mainView }
    private lazy var statusMenu = StatusMenuController(registry: registry, commands: commands)
    /// The news, and mini-apps of other people that have a view but no place in the rail.
    private var otherWindows: [String: NSWindow] = [:]

    static func main() {
        if CommandLine.arguments.contains("--smoke-check") { Foundation.exit(SmokeCheck.run()) }
        let app = NSApplication.shared
        let delegate = MiniBoxApplicationDelegate()
        app.delegate = delegate
        app.run()
    }

    private lazy var commands = AppCommands(
        open: { [unowned self] in main.show($0) },
        toggleWindow: { [unowned self] in main.toggle() },
        search: { [unowned self] in palette.toggle() },
        center: { [unowned self] in center.toggleAtPointer() },
        toggleDot: { [unowned self] in center.isDotVisible.toggle() },
        checkForUpdates: { [unowned self] in checkForUpdates() },
        installUpdate: { MiniBoxUpdater.shared.downloadAndInstallUpdate() },
        news: { [unowned self] in showNews() },
        quit: {
            HotkeyManager.shared.unregisterAll()
            NSApp.terminate(nil)
        }
    )

    private var mainView: AnyView {
        let view = MainWindowView(navigation: navigation, updater: .shared, onSearch: commands.search) { [unowned self] in
            MainSettingsPage(registry: registry, navigation: settingsNavigation, onDockPolicyChanged: applyDockPolicy,
                             onMenuBarStyleChanged: { self.statusMenu.refreshIcon() }, onOpenChangelog: commands.news)
        }
        return AnyView(view.miniBoxDisplay())
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        AppPreferences.registerDefaults()
        applyDockPolicy(showInDock: UserDefaults.standard.bool(forKey: AppPreferences.showInDockKey))
        NSApp.mainMenu = .main(commands: commands)

        registry.onOpenStandaloneWindow = { [weak self] app in
            guard let view = app.makeMainView() else { return }
            self?.showWindow(app.id, title: app.name, size: NSSize(width: 900, height: 640), view: view)
        }
        commands.shortcuts.forEach(registry.registerSystemShortcut)
        AppRegistration.registerAll(into: registry)
        (registry.app(withID: "snapshot") as? SnapShotMiniApp)?.onOpenGallery = { [weak self] in self?.main.show(.snapshot) }
        (registry.app(withID: "ticker") as? TickerMiniApp)?.onOpenConnections = { [weak self] in self?.showSettings(.agentSkills) }
        registry.registerURLHandler(host: "stream") { [weak self] url in
            guard let invite = TickerRemoteStreamInvite.parse(url.absoluteString) else { return false }
            TickerRemoteStreamManager.shared.pendingInvite = invite
            self?.showSettings(.agentSkills)
            return true
        }
        AppSearch.register(registry: registry, navigation: navigation, commands: commands)

        statusMenu.onCount = { [weak self] in self?.center.badge = $0 }
        statusMenu.start()
        Task { await MiniBoxSplashTierState.shared.refresh() }
        MiniBoxUpdater.shared.onStateDidChange = { [weak self] in self?.statusMenu.refreshIcon() }
        MiniBoxUpdater.shared.startBackgroundChecks()
        center.ideas = { [registry] in MiniBoxCatalog.screenIdeas(in: registry) }
        center.start()

        if UserDefaults.standard.bool(forKey: AppPreferences.openHubOnLaunchKey) { main.show() }
    }

    /// The app stays in the menu bar.
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    func application(_ application: NSApplication, open urls: [URL]) {
        for url in urls { _ = registry.handleURL(url) }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag { main.show() }
        return true
    }

    private func applyDockPolicy(showInDock: Bool) {
        NSApp.setActivationPolicy(showInDock ? .regular : .accessory)
    }

    private func showSettings(_ pane: SettingsPane) {
        settingsNavigation.selectedPane = pane
        main.show(.settings)
    }

    private func checkForUpdates() {
        Task {
            await MiniBoxUpdater.shared.checkForUpdates(userInitiated: true)
            if MiniBoxUpdater.shared.state.availableRelease != nil { showSettings(.general) }
        }
    }

    private func showNews() {
        showWindow("news", title: "Novidades", size: NSSize(width: 620, height: 520), view: AnyView(ChangelogSheetView { [weak self] in
            self?.otherWindows["news"]?.close()
        }))
    }

    private func showWindow(_ id: String, title: String, size: NSSize, view: AnyView) {
        let window = otherWindows[id] ?? {
            let window = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: [.titled, .closable, .miniaturizable, .resizable],
                                  backing: .buffered, defer: false)
            window.title = title
            window.isReleasedWhenClosed = false
            window.minSize = NSSize(width: size.width * 0.9, height: size.height * 0.85)
            window.center()
            window.contentView = NSHostingView(rootView: view)
            MiniBoxWindowDragInstaller.install(on: window)
            return window
        }()
        otherWindows[id] = window
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
    }
}
