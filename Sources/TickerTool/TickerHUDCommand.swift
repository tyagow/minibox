import Foundation
import MiniBoxCore

/// One explicit change to the Radar window, typed, spoken or sent by an agent.
public struct TickerHUDCommand: Equatable, Sendable {
    public var presentation: TickerHUDPresentation?
    public var isVisible: Bool?
    public var focusFilter: TickerFocusFilter?
    public var dndEnabled: Bool?
    public var muteChannels: [String] = []
    public var unmuteChannels: [String] = []
    public var autoPromote: Bool?
    public var readingScale: Double?
    public var density: MiniBoxVisualDensity?
    public var filterRuleKind: MiniBoxFilterRule.Kind?
    public var filterRuleText: String?

    public init() {}

    public var hasChanges: Bool { self != Self() }

    public var summary: String {
        var parts: [String] = []
        if let presentation { parts.append("Vista: \(presentation.title)") }
        if let isVisible { parts.append(isVisible ? "Radar visível" : "Radar escondido") }
        if let focusFilter { parts.append("Filtro: \(focusFilter.displayName)") }
        if let dndEnabled { parts.append(dndEnabled ? "Não perturbe: ativo" : "Não perturbe: desativado") }
        if !muteChannels.isEmpty { parts.append("Silenciar: " + muteChannels.map { "#" + $0 }.joined(separator: ", ")) }
        if !unmuteChannels.isEmpty { parts.append("Reativar: " + unmuteChannels.map { "#" + $0 }.joined(separator: ", ")) }
        if let autoPromote { parts.append(autoPromote ? "Abrir decisões: ativo" : "Abrir decisões: desativado") }
        if let readingScale { parts.append("Texto: \(Int((readingScale * 100).rounded()))%") }
        if let density { parts.append("Espaçamento: \(density.label)") }
        if let kind = filterRuleKind, let text = filterRuleText {
            parts.append("\(kind == .show ? "Sempre mostrar" : "Filtrar"): \(text)")
        }
        return parts.joined(separator: " · ")
    }

    // MARK: - Typed and spoken commands

    /// Matches complete commands only. A question or any other sentence returns nil and goes to Prism.
    public static func parse(_ text: String, currentScale: Double) -> Self? {
        if let sizing = sizing(text, currentScale: currentScale) { return sizing }
        let folded = fold(text)
        var command = Self()
        switch folded {
        case "barra", "modo barra", "abre a barra", "strip", "strip mode", "modo strip", "bar",
             "pilula", "modo pilula", "abre a pilula", "pill", "pill mode", "calm pill", "modo calmo":
            command.presentation = .bar
        case "inbox", "modo inbox", "abre o inbox", "abre inbox", "abrir inbox", "open inbox", "open the inbox", "inbox mode",
             "lista", "modo lista", "list", "list view":
            command.presentation = .list
        case "colunas", "modo colunas", "lado a lado", "columns", "split", "modo split", "split view": command.presentation = .columns
        case "foco", "modo foco", "uma por vez", "focus", "focus mode": command.presentation = .focus
        case "novidades", "o que mudou", "what changed": command.presentation = .recap
        case "caminhos", "mostra os caminhos", "paths": command.presentation = .paths
        // The Filtro lens is gone (2026-12-15): the Lista ends with the same "Filtradas" section.
        case "filtro", "o que foi cortado", "what was filtered": command.presentation = .list
        case "esconde o radar", "esconde radar", "esconder radar", "esconde o ticker", "esconde ticker", "esconder ticker",
             "oculta o ticker", "oculta ticker", "ocultar ticker", "hide radar", "hide ticker", "hide the ticker":
            command.isVisible = false
        case "mostra o radar", "mostra radar", "mostrar radar", "mostra o ticker", "mostra ticker", "mostrar ticker",
             "show radar", "show ticker", "show the ticker":
            command.isVisible = true
        case "dnd", "modo dnd", "ativa dnd", "ativar dnd", "liga dnd", "ligar dnd", "nao perturbe", "modo silencioso",
             "silencia tudo", "silenciar tudo", "enable dnd", "turn on dnd", "do not disturb", "quiet mode", "mute all":
            command.dndEnabled = true
        case "desativa dnd", "desativar dnd", "desliga dnd", "desligar dnd", "sem dnd", "sair do dnd",
             "reativar som", "reativar sons", "disable dnd", "turn off dnd", "unmute all":
            command.dndEnabled = false
        case "so alertas", "so urgentes", "so criticos", "mostra so alertas", "mostrar so alertas",
             "mostra so urgentes", "mostra so criticos", "only alerts", "only urgent":
            command.focusFilter = .breakingAndPinned
        case "so nao lidos", "mostra so nao lidos", "unread only", "only unread":
            command.focusFilter = .unreadOnly
        case "mostra tudo", "mostrar tudo", "show all", "show everything":
            command.focusFilter = .all
        default:
            let mute = /(silencia|silenciar|muta|mutar|mute|reativa|reativar|desmuta|desmutar|unmute)\s+(?:o\s+)?(?:(?:canal|channel)\s+#?|#)([\p{L}\p{N}_-]+)/
            if let match = folded.wholeMatch(of: mute) {
                let channel = TickerItem.normalizeChannel(String(match.2))
                if ["silencia", "silenciar", "muta", "mutar", "mute"].contains(match.1) { command.muteChannels = [channel] }
                else { command.unmuteChannels = [channel] }
                return command
            }
            if let rule = parseFilterRule(raw: text, folded: folded) {
                command.filterRuleKind = rule.kind
                command.filterRuleText = rule.text
                return command
            }
            return nil
        }
        return command
    }

    private static func parseFilterRule(raw: String, folded: String) -> (kind: MiniBoxFilterRule.Kind, text: String)? {
        let prefixes: [(String, MiniBoxFilterRule.Kind)] = [
            ("sempre mostrar ", .show), ("nunca esconder ", .show), ("nunca filtrar ", .show),
            ("always show ", .show), ("never hide ", .show),
            ("sempre filtrar ", .hide), ("nunca mostrar ", .hide),
            ("filtrar ", .hide), ("esconder ", .hide), ("ignorar ", .hide),
            ("always hide ", .hide), ("always filter ", .hide)
        ]
        for (prefix, kind) in prefixes where folded.hasPrefix(prefix) {
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: ".!")))
            let dropCount = min(trimmed.count, prefix.count)
            let subject = String(trimmed.dropFirst(dropCount)).trimmingCharacters(in: .whitespacesAndNewlines)
            guard subject.count >= 4 else { return nil }
            return (kind, subject)
        }
        return nil
    }

    /// Text size commands alone. These are safe while a reply draft is open.
    static func sizing(_ text: String, currentScale: Double) -> Self? {
        let folded = fold(text)
        let base = MiniBoxDisplayScale.clamp(currentScale)
        var command = Self()
        switch folded {
        case "aumenta a fonte", "aumenta fonte", "aumentar fonte", "fonte maior", "texto maior",
             "increase font", "increase font size", "bigger text", "larger font", "zoom in":
            command.readingScale = base + 0.2
        case "diminui a fonte", "diminui fonte", "diminuir fonte", "fonte menor", "texto menor",
             "decrease font", "decrease font size", "smaller text", "smaller font", "zoom out":
            command.readingScale = base - 0.1
        case "tudo maior", "everything bigger", "make everything bigger":
            command.readingScale = base + 0.2
            command.density = .spacious
        case "mais espacoso", "modo amplo", "more spacious", "spacious mode": command.density = .spacious
        case "modo compacto", "compact mode": command.density = .compact
        case "modo xl", "xl mode": command.density = .xl
        case "tamanho normal", "normal size", "reset zoom":
            command.readingScale = 1
            command.density = .balanced
        default:
            guard let match = folded.wholeMatch(of: /(?:fonte|texto|zoom|font(?: size)?|text size)\s+(?:em |to )?([0-9]+(?:[.,][0-9]+)?)\s*(?:%|por cento|percent)?/),
                  let number = Double(match.1.replacingOccurrences(of: ",", with: ".")), number.isFinite else { return nil }
            command.readingScale = number / 100
        }
        command.readingScale = command.readingScale.map(MiniBoxDisplayScale.clamp)
        return command
    }

    private static func fold(_ text: String) -> String {
        text.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: .current)
            .trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: ".!")))
            .replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
    }

    // MARK: - Agent commands

    /// Reads `ticker_set_hud_layout` arguments. `rejected` names each argument that had no effect.
    static func parse(arguments: [String: Any], currentScale: Double) -> (command: Self, rejected: [String]) {
        var command = (arguments["instruction"] as? String).flatMap { parse($0, currentScale: currentScale) } ?? Self()
        var rejected = command.hasChanges || arguments["instruction"] == nil ? [] : ["instruction"]
        for (name, value) in arguments where name != "instruction" {
            let text = value as? String
            var accepted = false
            switch name {
            case "view_mode":
                if let mode = text.flatMap(TickerHUDPresentation.init(agentName:)) { command.presentation = mode; accepted = true }
            case "focus_filter":
                let names: [String: TickerFocusFilter] = ["all": .all, "unread": .unreadOnly, "breaking": .breakingAndPinned,
                                                          "urgent": .breakingAndPinned, "pinned": .breakingAndPinned]
                if let filter = names[text?.lowercased() ?? ""] { command.focusFilter = filter; accepted = true }
            case "dnd_enabled":
                if let flag = value as? Bool { command.dndEnabled = flag; accepted = true }
            case "auto_promote_interactive_to_inbox":
                if let flag = value as? Bool { command.autoPromote = flag; accepted = true }
            case "reading_scale":
                if let scale = (value as? NSNumber)?.doubleValue, scale.isFinite {
                    command.readingScale = MiniBoxDisplayScale.clamp(scale)
                    accepted = true
                }
            case "density":
                let retired = ["slim": "compact", "editorial": "spacious"]
                let name = text?.lowercased() ?? ""
                if let density = MiniBoxVisualDensity(rawValue: retired[name] ?? name) { command.density = density; accepted = true }
            case "mute_channels", "unmute_channels":
                let channels = (value as? [String] ?? [])
                    .map { $0.trimmingCharacters(in: .whitespaces.union(CharacterSet(charactersIn: "#"))) }
                    .filter { !$0.isEmpty }
                    .map(TickerItem.normalizeChannel)
                if !channels.isEmpty {
                    if name == "mute_channels" { command.muteChannels = channels } else { command.unmuteChannels = channels }
                    accepted = true
                }
            default: break
            }
            if !accepted { rejected.append(name) }
        }
        return (command, rejected.sorted())
    }

    // MARK: - Preferences

    /// Applies every field except the window state, which belongs to `TickerHUDController`.
    @MainActor func applyPreferences(config: TickerConfigStore, urgency: TickerUrgencyStore) {
        if let focusFilter { config.focusFilter = focusFilter }
        if let dndEnabled { urgency.dndEnabled = dndEnabled }
        if let autoPromote { config.autoPromoteInteractiveToInbox = autoPromote }
        if readingScale != nil || density != nil { config.displayScale.set(readingScale: readingScale, density: density) }
        muteChannels.forEach { config.setChannelMuted($0, muted: true) }
        unmuteChannels.forEach { config.setChannelMuted($0, muted: false) }
    }
}

/// What "Desfazer comando" puts back after the last command.
struct TickerHUDUndo {
    let focusFilter: TickerFocusFilter
    let dndEnabled: Bool
    let mutedChannels: Set<String>
    let autoPromote: Bool
    let scale: MiniBoxDisplayScale.Preference
    let presentation: TickerHUDPresentation?
    let addedRuleID: UUID?

    /// `presentation` is set only when the command changes the window state.
    @MainActor init(config: TickerConfigStore, urgency: TickerUrgencyStore, presentation: TickerHUDPresentation?, addedRuleID: UUID? = nil) {
        focusFilter = config.focusFilter
        dndEnabled = urgency.dndEnabled
        mutedChannels = config.mutedChannels
        autoPromote = config.autoPromoteInteractiveToInbox
        scale = config.displayScale.preference
        self.presentation = presentation
        self.addedRuleID = addedRuleID
    }

    @MainActor func restore(config: TickerConfigStore, urgency: TickerUrgencyStore) {
        config.focusFilter = focusFilter
        urgency.dndEnabled = dndEnabled
        config.mutedChannels = mutedChannels
        config.autoPromoteInteractiveToInbox = autoPromote
        config.displayScale.replace(with: scale)
    }
}
