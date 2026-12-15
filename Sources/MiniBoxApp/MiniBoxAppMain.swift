import AppKit
import DiskSweepTool
import MiniBoxCatalog
import MiniBoxCore
import PrismTool
import SnapShotTool
import SwiftUI
import TickerTool

@main
@MainActor
final class MiniBoxApplicationDelegate: NSObject, NSApplicationDelegate {
    private let registry = MiniAppRegistry()
    private let palette = CommandPaletteController()
    private lazy var center: MiniBoxCenterController = MiniBoxCenterController { [unowned self] in
        MiniBoxCatalog.centerActions(in: self.registry) { [unowned self] place in self.main.show(MainPlace(rawValue: place)) }
    }
    private lazy var settingsNavigation = SettingsNavigationModel(registry: registry, center: center)
    private lazy var navigation = MainNavigation(
        registry: registry,
        questions: { [registry] in
            (registry.app(withID: "ticker") as? TickerMiniApp)?.store.pendingActionItems.count ?? 0
        },
        problems: { [unowned self] in self.settingsNavigation.problemCount }
    )
    private lazy var main = MainWindowController(navigation: navigation, routeKey: { [unowned self] event, window in
        MainRadarKeys.route(event, in: window, place: navigation.place,
                            radar: (registry.app(withID: "ticker") as? TickerMiniApp)?.mainRadar)
    }) { [unowned self] in mainView }
    private lazy var statusMenu = StatusMenuController(registry: registry, commands: commands)
    /// The news, and mini-apps of other people that have a view but no place in the rail.
    private var otherWindows: [String: NSWindow] = [:]
    /// Observers of the Image Studio bus, kept for the life of the app.
    private var imageStudioTokens: [NSObjectProtocol] = []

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
        let view = MainWindowView(
            navigation: navigation,
            updater: .shared,
            onSearch: commands.search,
            onDiskHealth: { [weak self] in
                (self?.registry.app(withID: "disk-sweep") as? DiskSweepMiniApp)?.openWindow()
            }
        ) { [unowned self] in
            SettingsHome(navigation: settingsNavigation)
                .safeAreaInset(edge: .bottom, spacing: 0) { MobileSettingsView() }
        }
        return AnyView(view.miniBoxDisplay())
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        AppPreferences.registerDefaults()
        applyDockPolicy(showInDock: UserDefaults.standard.bool(forKey: AppPreferences.showInDockKey))
        NSApp.mainMenu = .main(commands: commands)
        NSApp.windowsMenu = NSApp.mainMenu?.item(withTitle: "Janela")?.submenu

        registry.onOpenStandaloneWindow = { [weak self] app in
            guard let view = app.makeMainView() else { return }
            self?.showWindow(app.id, title: app.name, size: NSSize(width: 904, height: 640), view: view)
        }
        commands.shortcuts.forEach(registry.registerSystemShortcut)
        AppRegistration.registerAll(into: registry)
        (registry.app(withID: "ticker") as? TickerMiniApp)?.startServices()
        if UserDefaults.standard.bool(forKey: TickerMobileOperatorServer.enabledKey) {
            let port = UserDefaults.standard.object(forKey: TickerMobileOperatorServer.portKey) as? Int ?? 4790
            TickerMobileOperatorServer.shared.start(port: port)
        }
        (registry.app(withID: "snapshot") as? SnapShotMiniApp)?.onOpenGallery = { [weak self] in self?.main.show(.snapshot) }
        (registry.app(withID: "prism") as? PrismMiniApp)?.onOpenMainWindow = { [weak self] in self?.main.show(.chat) }
        if let diskSweep = registry.app(withID: "disk-sweep") as? DiskSweepMiniApp {
            diskSweep.onOpenMainWindow = { [weak self, weak diskSweep] in
                guard let self, let diskSweep, let view = diskSweep.makeMainView() else { return }
                self.showWindow(diskSweep.id, title: diskSweep.name, size: NSSize(width: 860, height: 700), view: view)
            }
            diskSweep.onPostRadarReport = { [weak registry] report in
                guard let ticker = registry?.app(withID: "ticker") as? TickerMiniApp else { return }
                _ = ticker.store.post(
                    text: report.headline,
                    details: report.summary,
                    fullContent: report.markdown,
                    source: "Saúde do Mac",
                    channel: "system",
                    messageType: report.isAlert ? "alert" : "report",
                    priority: report.isAlert ? .urgent : .normal,
                    dedupeKey: report.dedupeKey,
                    symbolName: report.symbolName
                )
            }
            diskSweep.startBackgroundMonitor()
        }
        (registry.app(withID: "prism") as? PrismMiniApp)?.latestCaptureForStudio = { [weak self] in
            (self?.registry.app(withID: "snapshot") as? SnapShotMiniApp)?.latestStudioHandoff()
        }
        wireImageStudio()
        if let tickerApp = registry.app(withID: "ticker") as? TickerMiniApp {
            tickerApp.onOpenConnections = { [weak self] in self?.showSettings(.agents) }
            tickerApp.onOpenAISettings = { [weak self] in self?.showSettings(.ai) }
            // Silently keep already-connected managed agent SKILL.md files synced with this release.
            let mcpPort = tickerApp.config.mcpPort
            Task.detached(priority: .utility) {
                _ = MiniBoxAgentSkillInstaller(serverPort: mcpPort).syncOutdatedManagedSkills()
            }
        }
        settingsNavigation.context.openChat = { [weak self] in self?.main.show(.chat) }
        registry.registerURLHandler(host: "stream") { [weak self] url in
            guard let invite = TickerRemoteStreamInvite.parse(url.absoluteString) else { return false }
            TickerRemoteStreamManager.shared.pendingInvite = invite
            self?.showSettings(.radar, entry: "radar-team")
            return true
        }
        AppSearch.register(registry: registry, navigation: navigation, commands: commands)
        settingsNavigation.registerSearch { [weak self] in self?.main.show(.settings) }

        statusMenu.onStatus = { [weak self] count, problem in
            self?.center.badge = count
            self?.center.warning = problem
        }
        statusMenu.start()
        Task { await MiniBoxSplashTierState.shared.refresh() }
        MiniBoxUpdater.shared.onStateDidChange = { [weak self] in self?.statusMenu.refreshIcon() }
        MiniBoxUpdater.shared.startBackgroundChecks()
        center.ideas = { [registry] in MiniBoxCatalog.screenIdeas(in: registry) }
        center.start()

        if UserDefaults.standard.bool(forKey: AppPreferences.openHubOnLaunchKey) { main.show() }
    }

    func applicationWillTerminate(_ notification: Notification) {
        (registry.app(withID: "ticker") as? TickerMiniApp)?.mcpServer.stop()
        TickerMobileOperatorServer.shared.stop()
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

    /// SnapShot sends a picture on the bus; the Chat page opens with it in the Image Studio.
    private func wireImageStudio() {
        SnapShotActions.registerEntityActions()
        imageStudioTokens.append(MiniBoxImageStudioBus.addReceiver { [weak self] handoff in
            guard let self, let prism = self.registry.app(withID: "prism") as? PrismMiniApp else { return }
            self.main.show(.chat)
            prism.openImageStudio(handoff)
        })
        imageStudioTokens.append(NotificationCenter.default.addObserver(
            forName: MiniBoxImageStudioBus.openImageSettingsNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.showSettings(.ai, entry: MiniBoxImageStudioBus.imageSettingsEntryID) }
        })
    }

    private func showSettings(_ pane: SettingsPane, entry: String? = nil, details: Bool = false) {
        settingsNavigation.open(pane, entry: entry, details: details)
        main.show(.settings)
    }

    private func checkForUpdates() {
        Task {
            await MiniBoxUpdater.shared.checkForUpdates(userInitiated: true)
            if MiniBoxUpdater.shared.state.availableRelease != nil { showSettings(.display, entry: "version") }
        }
    }

    private func showNews() {
        showSettings(.display, entry: "version", details: true)
    }

    private func showWindow(_ id: String, title: String, size: NSSize, view: AnyView) {
        let window = otherWindows[id] ?? {
            // Centered on the pointer's monitor. A saved place then goes through MiniBoxWindowPlacement in install(_:).
            let home = MiniBoxWindowPlacement.pointerScreen ?? MiniBoxWindowPlacement.screens.first
                ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
            let window = MiniBoxPlacedWindow(contentRect: MiniBoxWindowPlacement.centered(size, in: home),
                                             styleMask: MiniBoxWindowPolicy.style.subtracting(.fullSizeContentView),
                                             backing: .buffered, defer: false)
            window.title = title
            MiniBoxWindowShellHost.prepare(window)
            let host = NSHostingView(rootView: view.miniBoxWindowShell(.system))
            host.sizingOptions = []
            window.contentView = host
            MiniBoxWindowPolicy.shared.install(window, key: "minibox.\(id).standalone", minimum: CGSize(width: 640, height: 480))
            MiniBoxWindowDragInstaller.install(on: window)
            return window
        }()
        otherWindows[id] = window
        MiniBoxWindowPolicy.shared.show(window, on: MiniBoxWindowPolicy.currentScreen)
    }
}
