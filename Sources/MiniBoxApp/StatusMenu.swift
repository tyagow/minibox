import AppKit
import MiniBoxCore
import PrismTool
import SnapShotTool
import TickerTool

/// One line of the menu in the menu bar.
@MainActor
struct MenuEntry {
    enum Kind { case action, separator, note }
    var kind = Kind.action
    var title = ""
    var symbol = ""
    var hotkey: HotkeyDescriptor?
    var key = ""
    var badge = 0
    var children: [MenuEntry] = []
    var perform: @MainActor () -> Void = {}

    static let separator = MenuEntry(kind: .separator)

    /// Short on purpose: start something, the Radar, the last captures, the app. Everything else is in the search.
    static func all(registry: MiniAppRegistry, commands: AppCommands, update: MiniBoxUpdateState, version: String,
                    captures: [SavedScreenshot]) -> [MenuEntry] {
        let groups = [updating(update, commands), direct(registry, commands), radar(registry), recent(captures, registry),
                      app(registry, commands, version: version)]
        return Array(groups.filter { !$0.isEmpty }.joined(separator: [.separator]))
    }

    private static func updating(_ state: MiniBoxUpdateState, _ commands: AppCommands) -> [MenuEntry] {
        guard let notice = UpdateNotice(state) else { return [] }
        return [MenuEntry(kind: notice.isWorking ? .note : .action, title: notice.detail, symbol: "arrow.down.circle.fill",
                          perform: commands.installUpdate)]
    }

    static let directIDs = ["prism", PrismMiniApp.anonymousActionID, PrismMiniApp.diagramActionID, PrismMiniApp.voiceChatActionID,
                            PrismMiniApp.selectionActionID, PrismMiniApp.audioBriefActionID, "snapshot.region"]

    private static func direct(_ registry: MiniAppRegistry, _ commands: AppCommands) -> [MenuEntry] {
        let actions = registry.enabledApps.flatMap { app in
            app.menuActions.enumerated().map { index, action in (app: app, action: action, isPrimary: index == 0) }
        }
        let tools = directIDs.compactMap { id -> MenuEntry? in
            guard let found = actions.first(where: { $0.action.id == id }) else { return nil }
            let extra = found.app.additionalShortcuts.first { $0.id == id }
            return MenuEntry(title: found.action.title, symbol: found.action.symbolName,
                             hotkey: found.isPrimary ? registry.hotkey(for: found.app) : extra.flatMap { registry.hotkey(for: $0) },
                             perform: found.action.perform)
        }
        let own = commands.shortcuts.filter { $0.id != MiniAppRegistry.openHubActionID }.map { action in
            MenuEntry(title: action.title, symbol: action.symbolName, hotkey: registry.hotkey(for: action), perform: action.perform)
        }
        return tools + own
    }

    static func serverProblems(_ registry: MiniAppRegistry) -> [String] {
        let radar = registry.app(withID: "ticker") as? TickerMiniApp
        return [radar?.mcpServer.status.problem, TickerMobileOperatorServer.sharedStatus.problem].compactMap { $0 }
    }

    private static func radar(_ registry: MiniAppRegistry) -> [MenuEntry] {
        let problems = serverProblems(registry).map { MenuEntry(kind: .note, title: $0, symbol: "exclamationmark.triangle.fill") }
        guard registry.isEnabled("ticker"), let radar = registry.app(withID: "ticker") as? TickerMiniApp else { return problems }
        let floating = radar.hudController
        return problems + [
            MenuEntry(title: floating.isVisible ? "Esconder o Radar" : "Mostrar o Radar", symbol: radar.symbolName,
                      hotkey: registry.hotkey(for: radar), badge: radar.store.pendingActionItems.count, perform: floating.toggleHUD),
            MenuEntry(title: "Conectar uma IA (copia a instrução)", symbol: "person.wave.2", perform: floating.copyAgentInstruction)
        ]
    }

    private static func recent(_ captures: [SavedScreenshot], _ registry: MiniAppRegistry) -> [MenuEntry] {
        guard registry.isEnabled("snapshot"), !captures.isEmpty else { return [] }
        let items = captures.prefix(8).map { item in
            MenuEntry(title: "\(item.ageLabel) · \(item.dimensionsLabel)", symbol: "photo") {
                SnapShotActions.copy(item)
            }
        }
        return [MenuEntry(title: "Copiar uma captura recente", symbol: "photo.stack", children: items)]
    }

    private static func app(_ registry: MiniAppRegistry, _ commands: AppCommands, version: String) -> [MenuEntry] {
        let hotkey = registry.hotkey(forActionID: MiniAppRegistry.openHubActionID, defaultHotkey: MiniAppRegistry.defaultOpenHubHotkey)
        return [
            MenuEntry(title: "Abrir o Veto", symbol: "macwindow", hotkey: hotkey) { commands.open(nil) },
            MenuEntry(title: MainPlace.studio.name, symbol: MainPlace.studio.symbol) { commands.open(.studio) },
            MenuEntry(title: MainPlace.replay.name, symbol: MainPlace.replay.symbol) { commands.open(.replay) },
            MenuEntry(title: "Organizar janelas", symbol: "square.grid.2x2", perform: commands.arrange),
            MenuEntry(title: "Ajustes…", symbol: MainPlace.settings.symbol, key: ",") { commands.open(.settings) },
            MenuEntry(title: "Versão \(version) · procurar outra", symbol: "arrow.triangle.2.circlepath", perform: commands.checkForUpdates),
            MenuEntry(title: "Sair do MiniBox", symbol: "power", key: "q", perform: commands.quit)
        ]
    }
}

/// The icon in the menu bar and its menu.
@MainActor
final class StatusMenuController: NSObject, NSMenuDelegate {
    private let registry: MiniAppRegistry
    private let commands: AppCommands
    private var statusItem: NSStatusItem?
    var onStatus: ((Int, String?) -> Void)?
    private var problem: String?
    private var pending = 0

    init(registry: MiniAppRegistry, commands: AppCommands) {
        self.registry = registry
        self.commands = commands
        super.init()
    }

    func start() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        item.isVisible = true
        item.autosaveName = "com.tiago.minibox.statusitem"
        let menu = NSMenu()
        menu.delegate = self
        item.menu = menu
        statusItem = item
        observeQuestions()
    }

    private var unseen = 0

    private func observeQuestions() {
        pending = withObservationTracking {
            problem = MenuEntry.serverProblems(registry).first
            guard registry.isEnabled("ticker"), let radar = registry.app(withID: "ticker") as? TickerMiniApp else { return 0 }
            let items = radar.store.pendingActionItems
            unseen = items.filter { !$0.isRead }.count
            return items.count
        } onChange: { [weak self] in
            Task { @MainActor in self?.observeQuestions() }
        }
        // The dot counts only what the user has not seen yet; reading an item clears it there.
        onStatus?(pending == 0 ? 0 : unseen, problem)
        refreshIcon()
    }

    func refreshIcon() {
        guard let button = statusItem?.button else { return }
        let update = UpdateNotice(MiniBoxUpdater.shared.state)
        let showsTitle = UserDefaults.standard.bool(forKey: AppPreferences.showMenuBarTitleKey)
        let symbol = problem != nil ? "exclamationmark.triangle.fill" : (update == nil ? "camera.viewfinder" : "arrow.down.circle.fill")
        let image = NSImage(systemSymbolName: symbol, accessibilityDescription: problem ?? update?.detail ?? "Veto")
        button.image = image?.withSymbolConfiguration(.init(pointSize: 14, weight: .semibold))
        button.image?.isTemplate = true
        button.imagePosition = showsTitle ? .imageLeading : .imageOnly
        button.title = showsTitle ? " Veto" + (pending > 0 ? " · \(pending)" : "") : ""
        button.toolTip = problem ?? update?.detail ?? "Veto \(MiniBoxUpdater.shared.currentVersion.displayTag) · Radar, Chat e SnapShot"
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        if registry.isEnabled("snapshot") { SnapShotStorage.shared.reload() }
        let entries = MenuEntry.all(registry: registry, commands: commands, update: MiniBoxUpdater.shared.state,
                                    version: MiniBoxUpdater.shared.currentVersion.displayTag, captures: SnapShotStorage.shared.items)
        menu.items = entries.map(Self.item)
    }

    private static func item(_ entry: MenuEntry) -> NSMenuItem {
        guard entry.kind != .separator else { return .separator() }
        let item = ActionMenuItem(entry)
        if !entry.symbol.isEmpty { item.image = NSImage(systemSymbolName: entry.symbol, accessibilityDescription: nil) }
        if let hotkey = entry.hotkey { item.keyEquivalentModifierMask = hotkey.modifierFlags }
        if entry.badge > 0 { item.badge = NSMenuItemBadge(count: entry.badge) }
        if !entry.children.isEmpty {
            let submenu = NSMenu(title: entry.title)
            submenu.items = entry.children.map(Self.item)
            item.submenu = submenu
        }
        return item
    }
}

/// A menu item that keeps its own action.
@MainActor
final class ActionMenuItem: NSMenuItem {
    private let perform: @MainActor () -> Void

    init(_ entry: MenuEntry) {
        perform = entry.perform
        // Keep the original quit command in MenuEntry, and apply the display name at the AppKit boundary.
        let title = entry.title == "Sair do MiniBox" ? "Sair do Veto" : entry.title
        super.init(title: title, action: entry.kind == .note ? nil : #selector(run),
                   keyEquivalent: entry.hotkey?.keyEquivalent ?? entry.key)
        target = self
    }

    convenience init(_ title: String, key: String = "", modifiers: NSEvent.ModifierFlags = .command, perform: @escaping @MainActor () -> Void) {
        self.init(MenuEntry(title: title, key: key, perform: perform))
        keyEquivalentModifierMask = modifiers
    }

    @available(*, unavailable) required init(coder: NSCoder) {
        perform = {}
        super.init(coder: coder)
    }

    @objc private func run() { perform() }
}

extension NSMenu {
    /// The menu of the app. Copy, paste and undo in text fields need it, also while the app has no icon in the Dock.
    @MainActor static func main(commands: AppCommands) -> NSMenu {
        let app = NSMenu(title: "Veto")
        app.items = [
            ActionMenuItem("Buscar em tudo…", key: "k", perform: commands.search),
            ActionMenuItem("Ajustes…", key: ",") { commands.open(.settings) },
            ActionMenuItem("Procurar atualização…", perform: commands.checkForUpdates),
            ActionMenuItem("Novidades…", perform: commands.news),
            .separator(),
            ActionMenuItem("Esconder o Veto", key: "h") { NSApp.hide(nil) },
            ActionMenuItem("Sair do Veto", key: "q", perform: commands.quit)
        ]
        let edit = NSMenu(title: "Editar")
        for (title, action, key) in [("Desfazer", "undo:", "z"), ("Refazer", "redo:", "Z"), ("Recortar", "cut:", "x"), ("Copiar", "copy:", "c"),
                                     ("Colar", "paste:", "v"), ("Selecionar tudo", "selectAll:", "a")] {
            edit.addItem(withTitle: title, action: Selector((action)), keyEquivalent: key)
        }
        let go = NSMenu(title: "Ir")
        go.items = MainPlace.allCases.filter { $0 != .settings }.map { place in
            ActionMenuItem(place.name, key: place.shortcut.key, modifiers: place.shortcut.modifiers) { commands.open(place) }
        }
        let window = NSMenu(title: "Janela")
        let arrange = ActionMenuItem("Organizar janelas", perform: commands.arrange)
        arrange.image = NSImage(systemSymbolName: "square.grid.2x2", accessibilityDescription: nil)
        window.addItem(arrange)
        window.addItem(withTitle: "Ampliar", action: #selector(NSWindow.performZoom(_:)), keyEquivalent: "")
        window.addItem(withTitle: "Fechar a janela", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        window.addItem(withTitle: "Minimizar", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")

        let main = NSMenu()
        main.items = [app, edit, go, window].map { menu in
            let item = NSMenuItem(title: menu.title, action: nil, keyEquivalent: "")
            item.submenu = menu
            return item
        }
        return main
    }
}
