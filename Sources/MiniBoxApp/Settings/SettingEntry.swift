import Foundation
import MiniBoxCore
import SwiftUI

/// The eleven places of Settings, in the order of the list.
enum SettingsPane: String, CaseIterable, Identifiable {
    case ai, agents, radar, chat, voice
    case style, snapshot, shortcuts, permissions, display, advanced

    static let veto: [Self] = [.ai, .agents, .radar, .chat, .voice]
    static let miniBox: [Self] = [.style, .snapshot, .shortcuts, .permissions, .display, .advanced]

    var id: String { rawValue }

    var title: String {
        switch self {
        case .ai: "IA"
        case .agents: "Agentes"
        case .radar: "Radar"
        case .chat: "Chat"
        case .voice: "Voz"
        case .style: "Estilo e tema"
        case .snapshot: "SnapShot"
        case .shortcuts: "Atalhos"
        case .permissions: "Permissões"
        case .display: "Tela, início e versão"
        case .advanced: "Avançado"
        }
    }

    var symbol: String {
        switch self {
        case .ai: "cpu"
        case .agents: "link"
        case .radar: "dot.radiowaves.left.and.right"
        case .chat: "bubble.left.fill"
        case .voice: "waveform"
        case .style: "paintpalette"
        case .snapshot: "camera.viewfinder"
        case .shortcuts: "keyboard"
        case .permissions: "hand.raised"
        case .display: "macwindow"
        case .advanced: "wrench.adjustable"
        }
    }

    var color: Color {
        switch self {
        case .radar: MiniBoxTheme.PlaceAccent.radar.color
        case .chat: MiniBoxTheme.PlaceAccent.chat.color
        case .snapshot: MiniBoxTheme.PlaceAccent.snapshot.color
        default: SettingsLook.muted
        }
    }
}

/// What a setting is doing now, in one sentence.
struct SettingState: Equatable {
    enum Kind { case plain, good, off, problem, busy }
    var kind = Kind.plain
    var text: String

    static func plain(_ text: String) -> Self { .init(kind: .plain, text: text) }
    static func good(_ text: String) -> Self { .init(kind: .good, text: text) }
    static func off(_ text: String) -> Self { .init(kind: .off, text: text) }
    static func problem(_ text: String) -> Self { .init(kind: .problem, text: text) }
    static func busy(_ text: String) -> Self { .init(kind: .busy, text: text) }
}

struct SettingOption: Identifiable, Equatable {
    let id: String
    let title: String
}

struct SettingChoice {
    var options: [SettingOption]
    var selected: String
    var set: @MainActor (String) -> Void
}

struct SettingButton {
    enum Style { case normal, quiet, go, fix }
    typealias Revert = @MainActor () -> Void
    var title: String
    var symbol: String?
    var style = Style.normal
    var isEnabled = true
    var help: String?
    /// Returns how to go back, when there is a way back.
    var perform: @MainActor () -> Revert?
}

struct SettingField {
    var placeholder: String
    var value: String
    var button: String
    var width: CGFloat = 200
    /// Returns what is wrong with the text, or nil when it was accepted.
    var commit: @MainActor (String) -> String?
}

enum SettingControl {
    case toggle(Bool, @MainActor (Bool) -> Void)
    case segments(SettingChoice)
    case menu(SettingChoice)
    case button(SettingButton)
    case field(SettingField)
    case note(String, @MainActor (String) -> Void)
    case shortcut(id: String)
    case timing(seconds: Double?)
    case caption(String)
    /// Opens the details of the row.
    case disclose(open: String, close: String)

    static func button(_ title: String, symbol: String? = nil, style: SettingButton.Style = .normal,
                       isEnabled: Bool = true, help: String? = nil,
                       perform: @escaping @MainActor () -> SettingButton.Revert?) -> Self {
        .button(.init(title: title, symbol: symbol, style: style, isEnabled: isEnabled, help: help, perform: perform))
    }
}

/// One setting. It feeds its pane, the search and the command palette, so a new setting is an entry and not a screen.
@MainActor
struct SettingEntry: Identifiable {
    let id: String
    let pane: SettingsPane
    let group: String
    let title: String
    /// Words people may type, the names of older versions included.
    let words: String
    var isWide = false
    /// The control is beside its use. The search finds it here and goes there.
    var livesElsewhere = false
    var state: SettingState
    var controls: [SettingControl] = []
    var details: (@MainActor () -> AnyView)?

    var isProblem: Bool { state.kind == .problem }

    private var haystack: String { Self.fold("\(title) \(group) \(pane.title) \(words)") }

    func matches(_ query: String) -> Bool {
        let wanted = Self.fold(query).split(whereSeparator: \.isWhitespace)
        let text = haystack
        return !wanted.isEmpty && wanted.allSatisfy { text.contains($0) }
    }

    /// No accents and no capitals, so "memoria" finds "Memória".
    static func fold(_ text: String) -> String {
        text.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: Locale(identifier: "pt_BR"))
    }
}

struct SettingGroup: Identifiable {
    let pane: SettingsPane
    let title: String
    var entries: [SettingEntry]
    var id: String { pane.rawValue + title }

    /// Keeps the order of the list. Neighbours with the same pane and group stay together.
    @MainActor static func of(_ entries: [SettingEntry]) -> [Self] {
        var groups: [Self] = []
        for entry in entries {
            if let last = groups.indices.last, groups[last].pane == entry.pane, groups[last].title == entry.group {
                groups[last].entries.append(entry)
            } else {
                groups.append(.init(pane: entry.pane, title: entry.group, entries: [entry]))
            }
        }
        return groups
    }
}
