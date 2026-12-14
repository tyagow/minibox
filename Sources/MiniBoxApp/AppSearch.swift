import MiniBoxCore
import SnapShotTool
import SwiftUI
import TickerTool

/// What the app adds to the search: the places, the actions of each mini-app, its own actions and the captures.
@MainActor
enum AppSearch {
    static func register(registry: MiniAppRegistry, navigation: MainNavigation, commands: AppCommands, captures: SnapShotStorage = .shared) {
        MiniBoxCommandSearch.shared.registerProvider(id: "minibox.shell.actions") { query in
            actions(registry: registry, navigation: navigation, commands: commands, update: MiniBoxUpdater.shared.state)
                .compactMap { $0.matching(query) }
        }
        MiniBoxCommandSearch.shared.registerProvider(id: "minibox.shell.screenshots") { query in
            guard registry.isEnabled("snapshot") else { return [] }
            return captures.items.prefix(25).enumerated().compactMap { index, item in capture(item, weight: -index).matching(query) }
        }
    }

    /// One thing to find, with the other words people use for it.
    struct Entry {
        let id: String
        let title: String
        let subtitle: String
        var words = ""
        var category = MiniBoxSearchCategory.action
        let symbol: String
        var color = MiniBoxTheme.Obsidian.ink
        var badge: String?
        var weight = 0
        let perform: @MainActor () -> Void

        @MainActor func matching(_ query: String) -> MiniBoxSearchResult? {
            MiniBoxCommandSearch.matchScore(query: query, title: title, subtitle: subtitle, extra: words).map { score in
                MiniBoxSearchResult(id: id, title: title, subtitle: subtitle, category: category, symbolName: symbol, accent: color,
                                    badge: badge, score: score + weight, perform: perform)
            }
        }
    }

    static func actions(registry: MiniAppRegistry, navigation: MainNavigation, commands: AppCommands, update: MiniBoxUpdateState) -> [Entry] {
        let places = (navigation.tools + [.settings]).map { place in
            Entry(id: "place.\(place.rawValue)", title: "Ir para \(place.name)", subtitle: place.phrase, words: "abrir janela minibox",
                  symbol: place.symbol, color: place.color, badge: place.shortcutLabel, weight: 6) { commands.open(place) }
        }
        let tools = registry.enabledApps.flatMap { app in
            let color = MainPlace.allCases.first { $0.appID == app.id }?.color ?? app.accentColor
            return app.menuActions.enumerated().map { index, action in
                let extra = app.additionalShortcuts.first { $0.id == action.id }
                let hotkey = index == 0 ? registry.hotkey(for: app) : extra.flatMap { registry.hotkey(for: $0) }
                return Entry(id: "action.\(action.id)", title: action.title, subtitle: app.name, words: "\(app.tagline) \(action.id)",
                             symbol: action.symbolName, color: color, badge: hotkey?.displayString, weight: index == 0 ? 10 : 4, perform: action.perform)
            }
        }
        let version = MiniBoxUpdater.shared.currentVersion.displayTag
        var own = [
            Entry(id: "action.arrange", title: "Organizar janelas", subtitle: "Juntar as janelas nesta tela",
                  words: "alinhar arrumar monitores lado a lado", symbol: "square.grid.2x2", perform: commands.arrange),
            Entry(id: "action.center", title: "Central: todas as ações", subtitle: "Abre em volta do ponteiro", words: "menu círculo ponto",
                  symbol: "circle.hexagongrid.fill", badge: hotkey(commands.shortcuts[2], registry), weight: 4, perform: commands.center),
            Entry(id: "action.dot", title: "Mostrar ou esconder o ponto da Central", subtitle: "O ponto na borda da tela", words: "dot",
                  symbol: "smallcircle.filled.circle", weight: 1, perform: commands.toggleDot),
            Entry(
                id: "action.fluid-mode",
                title: MiniBoxPresentationModeStore.shared.mode.toggleLabel,
                subtitle: "Alterna entre janelas fluidas independentes e janela única",
                words: "livre fluido clássico janelas soltas spatial fluid",
                symbol: MiniBoxPresentationModeStore.shared.mode.symbolName,
                weight: 5
            ) {
                if let radar = registry.app(withID: "ticker") as? TickerMiniApp {
                    radar.hudController.togglePresentationMode()
                } else {
                    MiniBoxPresentationModeStore.shared.toggle()
                }
            },
            Entry(id: "action.news", title: "Novidades do MiniBox", subtitle: "Versão \(version)", words: "changelog versão histórico",
                  symbol: "list.bullet.rectangle", weight: 2, perform: commands.news),
            Entry(id: "action.update", title: "Procurar atualização", subtitle: "Versão \(version)", words: "update atualizar versão nova",
                  symbol: "arrow.triangle.2.circlepath", weight: 3, perform: commands.checkForUpdates),
        ] + MiniBoxTransparency.allCases.map { step in
            Entry(id: "action.style.\(step.rawValue)", title: "Trocar estilo: \(step.title)", subtitle: step.detail,
                  words: "estilo tema aparência transparência transparente opaco menos vidro fosco sólido janelas",
                  symbol: step.symbol, badge: MiniBoxAppearance.shared.preset == step ? "agora" : nil, weight: 4) {
                MiniBoxAppearance.shared.preset = step
            }
        }
        if let notice = UpdateNotice(update), !notice.isWorking {
            own.append(Entry(id: "action.install", title: notice.detail, subtitle: "Versão nova pronta", words: "update atualizar",
                             symbol: "arrow.down.circle.fill", color: MiniBoxTheme.signalGreen, weight: 20, perform: commands.installUpdate))
        }
        return places + tools + own
    }

    /// A lower weight for an older capture, so the newest comes first.
    static func capture(_ item: SavedScreenshot, weight: Int = 0) -> Entry {
        Entry(id: "screenshot.\(item.id)", title: item.momentLabel, subtitle: "Copiar · \(item.dimensionsLabel) · \(item.fileSizeLabel)",
              words: "\(item.filename) print foto tela imagem screenshot", category: .screenshot, symbol: "photo",
              color: MainPlace.snapshot.color, weight: weight) { SnapShotActions.copy(item) }
    }

    private static func hotkey(_ action: MiniAppShortcutAction, _ registry: MiniAppRegistry) -> String? {
        registry.hotkey(for: action)?.displayString
    }
}
