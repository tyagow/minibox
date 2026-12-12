import Foundation
import MiniBoxCore
import Observation

/// Where the user is in Settings. The host window keeps one for the life of the app, so `problemCount` works
/// before the screen opens the first time.
@MainActor @Observable
final class SettingsNavigationModel {
    let context: SettingsContext
    var pane: SettingsPane = .ai {
        didSet { if pane != oldValue { opened = nil } }
    }
    var query = ""
    /// The entry to scroll to and to light up for a moment.
    var target: String?
    /// The entry whose details are open.
    var opened: String?

    init(context: SettingsContext) { self.context = context }

    convenience init(registry: MiniAppRegistry, center: MiniBoxCenterController) {
        self.init(context: .init(registry: registry, center: center))
    }

    var entries: [SettingEntry] { context.entries }
    /// How many things do not work until the user does something.
    var problemCount: Int { entries.filter(\.isProblem).count }

    func open(_ pane: SettingsPane, entry: String? = nil, details: Bool = false) {
        query = ""
        self.pane = pane
        target = entry
        if details { opened = entry }
    }

    func open(_ entry: SettingEntry) { open(entry.pane, entry: entry.id) }

    /// Goes to the next problem after the one shown now, and from the last one back to the first.
    func openNextProblem() {
        let problems = entries.filter(\.isProblem)
        let next = problems.firstIndex { $0.id == target }.map { ($0 + 1) % problems.count } ?? 0
        if problems.indices.contains(next) { open(problems[next]) }
    }

    func results(_ query: String) -> [SettingEntry] { entries.filter { $0.matches(query) } }

    /// Puts the settings in the command palette. `show` brings the window with Settings to the front.
    func registerSearch(show: @escaping @MainActor () -> Void) {
        MiniBoxCommandSearch.shared.registerProvider(id: "settings") { [weak self] query in
            guard let self, query.count >= 2 else { return [] }
            let wanted = SettingEntry.fold(query)
            return results(query).prefix(12).map { entry in
                MiniBoxSearchResult(
                    id: "setting.\(entry.id)", title: entry.title, subtitle: "Ajustes, \(entry.pane.title) · \(entry.state.text)",
                    category: .action, symbolName: entry.pane.symbol, accent: entry.pane.color, badge: "Ajustes",
                    score: SettingEntry.fold(entry.title).contains(wanted) ? 75 : 56) { [weak self] in
                    self?.open(entry)
                    show()
                }
            }
        }
    }
}
