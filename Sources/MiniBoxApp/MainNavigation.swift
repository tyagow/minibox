import AppKit
import MiniBoxCore
import Observation
import SwiftUI
import TickerTool

/// The places of the main window, in the order of the pills: Radar · Chat · Estúdio · SnapShot · Replay, then Ajustes.
enum MainPlace: String, CaseIterable, Identifiable {
    case radar, chat, studio, snapshot, replay, settings

    var id: String { rawValue }

    /// The mini-app that fills this place.
    var appID: String? {
        switch self {
        case .radar: "ticker"
        case .chat, .studio: "prism"
        case .snapshot, .replay: "snapshot"
        case .settings: nil
        }
    }

    var name: String {
        switch self {
        case .radar: "Radar"
        case .chat: "Chat"
        case .studio: "Estúdio"
        case .snapshot: "SnapShot"
        case .replay: "Replay"
        case .settings: "Ajustes"
        }
    }

    var phrase: String {
        switch self {
        case .radar: "as IAs chamam você"
        case .chat: "você pergunta"
        case .studio: "você cria e refaz imagens"
        case .snapshot: "suas capturas de tela"
        case .replay: "volte no tempo na sua tela"
        case .settings: "tudo do MiniBox num lugar só"
        }
    }

    var symbol: String {
        switch self {
        case .radar: "dot.radiowaves.left.and.right"
        case .chat: "bubble.left.fill"
        case .studio: "wand.and.stars"
        case .snapshot: "camera.viewfinder"
        case .replay: "clock.arrow.circlepath"
        case .settings: "slider.horizontal.3"
        }
    }

    var color: Color {
        switch self {
        case .radar: TickerTheme.radar
        case .chat, .studio: Color(red: 0.73, green: 0.67, blue: 1)
        case .snapshot, .replay: Color(red: 0.45, green: 0.80, blue: 0.91)
        case .settings: MiniBoxTheme.Obsidian.ink
        }
    }

    var shortcut: (key: String, modifiers: NSEvent.ModifierFlags) {
        switch self {
        case .radar: ("1", .control)
        case .chat: ("2", .control)
        case .studio: ("3", .control)
        case .snapshot: ("4", .control)
        case .replay: ("5", .control)
        case .settings: (",", .command)
        }
    }

    var shortcutLabel: String { (shortcut.modifiers == .control ? "⌃" : "⌘") + shortcut.key }
}

/// Where the user is in the main window, and what the rail counts.
@MainActor @Observable
final class MainNavigation {
    static let key = "minibox.main.place"

    let registry: MiniAppRegistry
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let questions: () -> Int
    @ObservationIgnored private let problems: () -> Int
    private var chosen: MainPlace { didSet { defaults.set(chosen.rawValue, forKey: Self.key) } }

    init(registry: MiniAppRegistry, defaults: UserDefaults = .standard,
         questions: @escaping () -> Int = { 0 }, problems: @escaping () -> Int = { 0 }) {
        self.registry = registry
        self.defaults = defaults
        self.questions = questions
        self.problems = problems
        chosen = defaults.string(forKey: Self.key).flatMap(MainPlace.init) ?? .radar
    }

    /// An app that is off has no place.
    var tools: [MainPlace] {
        MainPlace.allCases.filter { place in place.appID.map { registry.isEnabled($0) && registry.app(withID: $0) != nil } ?? false }
    }

    var place: MainPlace { chosen == .settings || tools.contains(chosen) ? chosen : tools.first ?? .settings }

    func open(_ place: MainPlace) { chosen = place }

    /// Questions that wait for the user, and settings that need a repair.
    func count(_ place: MainPlace) -> Int {
        switch place {
        case .radar: registry.isEnabled("ticker") ? questions() : 0
        case .settings: problems()
        case .chat, .studio, .snapshot, .replay: 0
        }
    }
}

/// A new version, in the few words that the rail and the menu have room for.
struct UpdateNotice: Equatable {
    let title: String
    let detail: String
    let isWorking: Bool

    init?(_ state: MiniBoxUpdateState) {
        switch state {
        case .available(let release):
            (title, detail, isWorking) = ("Atualizar", "Instalar a versão \(release.version.displayTag) e reabrir", false)
        case .downloading(_, let progress, _, _):
            let percent = Int((progress * 100).rounded())
            (title, detail, isWorking) = ("\(percent)%", "Baixando a versão nova: \(percent)%", true)
        case .verifying, .installing, .readyToRelaunch:
            (title, detail, isWorking) = ("Instalando", "Instalando a versão nova…", true)
        case .idle, .checking, .upToDate, .error:
            return nil
        }
    }
}
