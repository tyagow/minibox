import MiniBoxCore

/// What the app itself can do. The menu bar, the main menu and the search call the same functions.
@MainActor
struct AppCommands {
    var open: @MainActor (MainPlace?) -> Void = { _ in }
    var toggleWindow: @MainActor () -> Void = {}
    var search: @MainActor () -> Void = {}
    var arrange: @MainActor () -> Void = { MiniBoxWindowPolicy.shared.arrange() }
    var center: @MainActor () -> Void = {}
    var toggleDot: @MainActor () -> Void = {}
    var checkForUpdates: @MainActor () -> Void = {}
    var installUpdate: @MainActor () -> Void = {}
    var news: @MainActor () -> Void = {}
    var quit: @MainActor () -> Void = {}

    /// The global shortcuts of the app. Registered one time, and the smoke check reads the same list.
    var shortcuts: [MiniAppShortcutAction] {
        [
            MiniAppShortcutAction(id: MiniAppRegistry.openHubActionID, title: "Abrir ou esconder o MiniBox",
                                  symbolName: "macwindow", defaultHotkey: MiniAppRegistry.defaultOpenHubHotkey, perform: toggleWindow),
            MiniAppShortcutAction(id: MiniBoxCommandSearch.openPaletteActionID, title: "Buscar em tudo",
                                  symbolName: "magnifyingglass", defaultHotkey: .cmdShiftK, perform: search),
            MiniAppShortcutAction(id: MiniBoxCenterController.openActionID, title: "Central: todas as ações",
                                  symbolName: "circle.hexagongrid.fill", defaultHotkey: MiniBoxCenterController.defaultHotkey, perform: center)
        ]
    }
}
