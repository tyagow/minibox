import AppKit
import Foundation
import MiniBoxCore
import Observation
import SwiftUI

// MARK: - Restorable HUD Layout Snapshot (1-Click Undo)

public struct TickerHUDLayoutSnapshot: Codable, Equatable, Sendable {
    public var viewMode: TickerHUDViewMode
    public var focusFilter: TickerFocusFilter
    public var dndEnabled: Bool
    public var mutedChannels: [String]
    public var pinnedChannels: [String]
    public var density: TickerDensity
    public var urgencyRules: [TickerUrgencyRule]
    public var autoPromoteInteractiveToInbox: Bool
    public var fontSize: Double
    public var readingScale: Double
    public var opacity: Double
    public var floatingWidgets: [TickerFloatingWidgetSpec]
    public var autoHideOnIdle: Bool

    public init(
        viewMode: TickerHUDViewMode,
        focusFilter: TickerFocusFilter,
        dndEnabled: Bool,
        mutedChannels: [String],
        pinnedChannels: [String],
        density: TickerDensity,
        urgencyRules: [TickerUrgencyRule],
        autoPromoteInteractiveToInbox: Bool,
        fontSize: Double = TickerConfigStore.defaultFontSize,
        readingScale: Double = 1.0,
        opacity: Double = TickerConfigStore.defaultOpacity,
        floatingWidgets: [TickerFloatingWidgetSpec] = [],
        autoHideOnIdle: Bool = false
    ) {
        self.viewMode = viewMode
        self.focusFilter = focusFilter
        self.dndEnabled = dndEnabled
        self.mutedChannels = mutedChannels.sorted()
        self.pinnedChannels = pinnedChannels.sorted()
        self.density = density
        self.urgencyRules = urgencyRules
        self.autoPromoteInteractiveToInbox = autoPromoteInteractiveToInbox
        self.fontSize = fontSize
        self.readingScale = readingScale
        self.opacity = opacity
        self.floatingWidgets = floatingWidgets
        self.autoHideOnIdle = autoHideOnIdle
    }

    private enum CodingKeys: String, CodingKey {
        case viewMode
        case focusFilter
        case dndEnabled
        case mutedChannels
        case pinnedChannels
        case density
        case urgencyRules
        case autoPromoteInteractiveToInbox
        case fontSize
        case readingScale
        case opacity
        case floatingWidgets
        case autoHideOnIdle
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.viewMode = try c.decodeIfPresent(TickerHUDViewMode.self, forKey: .viewMode) ?? .strip
        self.focusFilter = try c.decodeIfPresent(TickerFocusFilter.self, forKey: .focusFilter) ?? .all
        self.dndEnabled = try c.decodeIfPresent(Bool.self, forKey: .dndEnabled) ?? false
        self.mutedChannels = try c.decodeIfPresent([String].self, forKey: .mutedChannels) ?? []
        self.pinnedChannels = try c.decodeIfPresent([String].self, forKey: .pinnedChannels) ?? []
        self.density = try c.decodeIfPresent(TickerDensity.self, forKey: .density) ?? .compact
        self.urgencyRules = try c.decodeIfPresent([TickerUrgencyRule].self, forKey: .urgencyRules) ?? []
        self.autoPromoteInteractiveToInbox = try c.decodeIfPresent(Bool.self, forKey: .autoPromoteInteractiveToInbox) ?? true
        self.fontSize = try c.decodeIfPresent(Double.self, forKey: .fontSize) ?? TickerConfigStore.defaultFontSize
        self.readingScale = try c.decodeIfPresent(Double.self, forKey: .readingScale) ?? 1.0
        self.opacity = try c.decodeIfPresent(Double.self, forKey: .opacity) ?? TickerConfigStore.defaultOpacity
        self.floatingWidgets = try c.decodeIfPresent([TickerFloatingWidgetSpec].self, forKey: .floatingWidgets) ?? []
        self.autoHideOnIdle = try c.decodeIfPresent(Bool.self, forKey: .autoHideOnIdle) ?? false
    }
}

// MARK: - Declarative Dynamic HUD Layout Plan

public struct TickerHUDLayoutPlan: Codable, Equatable, Sendable {
    public var summary: String
    public var viewMode: TickerHUDViewMode?
    public var focusFilter: TickerFocusFilter?
    public var dndEnabled: Bool?
    public var density: TickerDensity?
    public var muteChannels: [String]?
    public var unmuteChannels: [String]?
    public var pinChannels: [String]?
    public var unpinChannels: [String]?
    public var upsertUrgencyRules: [TickerUrgencyRule]?
    public var autoPromoteInteractiveToInbox: Bool?
    public var fontSizeDelta: Double?
    public var readingScale: Double?
    public var opacity: Double?
    public var upsertWidgets: [TickerFloatingWidgetSpec]?
    public var removeWidgetTitles: [String]?
    public var hideAllWidgets: Bool?
    public var autoHideOnIdle: Bool?

    public init(
        summary: String,
        viewMode: TickerHUDViewMode? = nil,
        focusFilter: TickerFocusFilter? = nil,
        dndEnabled: Bool? = nil,
        density: TickerDensity? = nil,
        muteChannels: [String]? = nil,
        unmuteChannels: [String]? = nil,
        pinChannels: [String]? = nil,
        unpinChannels: [String]? = nil,
        upsertUrgencyRules: [TickerUrgencyRule]? = nil,
        autoPromoteInteractiveToInbox: Bool? = nil,
        fontSizeDelta: Double? = nil,
        readingScale: Double? = nil,
        opacity: Double? = nil,
        upsertWidgets: [TickerFloatingWidgetSpec]? = nil,
        removeWidgetTitles: [String]? = nil,
        hideAllWidgets: Bool? = nil,
        autoHideOnIdle: Bool? = nil
    ) {
        self.summary = summary
        self.viewMode = viewMode
        self.focusFilter = focusFilter
        self.dndEnabled = dndEnabled
        self.density = density
        self.muteChannels = muteChannels
        self.unmuteChannels = unmuteChannels
        self.pinChannels = pinChannels
        self.unpinChannels = unpinChannels
        self.upsertUrgencyRules = upsertUrgencyRules
        self.autoPromoteInteractiveToInbox = autoPromoteInteractiveToInbox
        self.fontSizeDelta = fontSizeDelta.flatMap { $0.isFinite ? min(max($0, -8.0), 8.0) : nil }
        self.readingScale = readingScale.flatMap { $0.isFinite ? min(max($0, 0.85), 1.35) : nil }
        self.opacity = opacity.flatMap { $0.isFinite ? min(max($0, 0.15), 1.0) : nil }
        self.upsertWidgets = upsertWidgets
        self.removeWidgetTitles = removeWidgetTitles
        self.hideAllWidgets = hideAllWidgets
        self.autoHideOnIdle = autoHideOnIdle
    }

    public var hasChanges: Bool {
        viewMode != nil
            || focusFilter != nil
            || dndEnabled != nil
            || density != nil
            || !(muteChannels?.isEmpty ?? true)
            || !(unmuteChannels?.isEmpty ?? true)
            || !(pinChannels?.isEmpty ?? true)
            || !(unpinChannels?.isEmpty ?? true)
            || !(upsertUrgencyRules?.isEmpty ?? true)
            || autoPromoteInteractiveToInbox != nil
            || (fontSizeDelta != nil && abs(fontSizeDelta ?? 0) > 0.01)
            || readingScale != nil
            || opacity != nil
            || !(upsertWidgets?.isEmpty ?? true)
            || !(removeWidgetTitles?.isEmpty ?? true)
            || hideAllWidgets != nil
            || autoHideOnIdle != nil
    }

    public var changeBadges: [String] {
        var chips: [String] = []
        if let viewMode {
            chips.append("Modo: \(viewMode.displayName)")
        }
        if let focusFilter {
            chips.append("Filtro: \(focusFilter.displayName)")
        }
        if let dndEnabled {
            chips.append(dndEnabled ? "DND: Ativo" : "DND: Desativado")
        }
        if let density {
            chips.append("Densidade: \(density.displayName)")
        }
        if let readingScale {
            let safeScale = readingScale.isFinite ? min(max(readingScale, 0.85), 1.35) : 1.0
            chips.append("Leitura: \(Int((safeScale * 100.0).rounded()))%")
        }
        if let opacity {
            let safeOpacity = opacity.isFinite ? min(max(opacity, 0.15), 1.0) : 0.90
            chips.append("Opacidade: \(Int((safeOpacity * 100.0).rounded()))%")
        }
        if let delta = fontSizeDelta, delta.isFinite, abs(delta) > 0.01 {
            let safeDelta = min(max(delta, -8.0), 8.0)
            chips.append(safeDelta > 0 ? "Fonte +\(String(format: "%.1f", safeDelta))pt" : "Fonte \(String(format: "%.1f", safeDelta))pt")
        }
        if let autoPromoteInteractiveToInbox {
            chips.append(autoPromoteInteractiveToInbox ? "Auto-Inbox: ON" : "Auto-Inbox: OFF")
        }
        if let autoHideOnIdle {
            chips.append(autoHideOnIdle ? "Auto-Hide: ON" : "Auto-Hide: OFF")
        }
        if let widgets = upsertWidgets, !widgets.isEmpty {
            for w in widgets.prefix(2) {
                chips.append("+ Widget: \(w.title)")
            }
        }
        if let removed = removeWidgetTitles, !removed.isEmpty {
            chips.append("Remover widget: \(removed.joined(separator: ", "))")
        }
        if hideAllWidgets == true {
            chips.append("Ocultar widgets")
        } else if hideAllWidgets == false {
            chips.append("Mostrar widgets")
        }
        if let mute = muteChannels, !mute.isEmpty {
            chips.append("Mutar: \(mute.map { "#\($0)" }.joined(separator: ", "))")
        }
        if let unmute = unmuteChannels, !unmute.isEmpty {
            chips.append("Desmutar: \(unmute.map { "#\($0)" }.joined(separator: ", "))")
        }
        if let pin = pinChannels, !pin.isEmpty {
            chips.append("Fixar: \(pin.map { "#\($0)" }.joined(separator: ", "))")
        }
        if let rules = upsertUrgencyRules, !rules.isEmpty {
            for rule in rules.prefix(4) {
                let soundText = rule.sound == .none ? "Silencioso" : rule.sound.displayName
                chips.append("\(rule.matchValue) → \(soundText)")
            }
            if rules.count > 4 {
                chips.append("+\(rules.count - 4) regra(s)")
            }
        }
        return chips
    }

    // MARK: - Strict + Loose JSON Extraction & Parsing

    public static func parse(from rawText: String) -> TickerHUDLayoutPlan? {
        let stripped = MiniBoxAIRunner.stripThinkBlocks(rawText)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !stripped.isEmpty else { return nil }

        guard let jsonString = extractJSONObjectString(from: stripped),
              let data = jsonString.data(using: .utf8),
              let dict = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return nil
        }

        return parse(from: dict)
    }

    public static func parse(from dict: [String: Any]) -> TickerHUDLayoutPlan? {
        let rawSummary = (dict["summary"] as? String)
            ?? (dict["resumo"] as? String)
            ?? ""

        let viewMode = parseViewMode(dict["viewMode"] ?? dict["view_mode"] ?? dict["mode"])
        let focusFilter = parseFocusFilter(dict["focusFilter"] ?? dict["focus_filter"] ?? dict["filter"])
        let dndEnabled = parseBool(dict["dndEnabled"] ?? dict["dnd_enabled"] ?? dict["dnd"])
        let density = parseDensity(dict["density"])
        let muteChannels = parseChannelList(dict["muteChannels"] ?? dict["mute_channels"])
        let unmuteChannels = parseChannelList(dict["unmuteChannels"] ?? dict["unmute_channels"])
        let pinChannels = parseChannelList(dict["pinChannels"] ?? dict["pin_channels"])
        let unpinChannels = parseChannelList(dict["unpinChannels"] ?? dict["unpin_channels"])
        let autoPromote = parseBool(dict["autoPromoteInteractiveToInbox"] ?? dict["auto_promote_interactive_to_inbox"])
        let fontSizeDelta = parseDouble(dict["fontSizeDelta"] ?? dict["font_size_delta"])
        let readingScale = parseDouble(dict["readingScale"] ?? dict["reading_scale"])
        let opacity = parseDouble(dict["opacity"])
        let hideAllWidgets = parseBool(dict["hideAllWidgets"] ?? dict["hide_all_widgets"])
        let autoHideOnIdle = parseBool(dict["autoHideOnIdle"] ?? dict["auto_hide_on_idle"])

        let widgetsRaw = (dict["upsertWidgets"] as? [[String: Any]])
            ?? (dict["upsert_widgets"] as? [[String: Any]])
            ?? (dict["widgets"] as? [[String: Any]])
        let parsedWidgets = widgetsRaw?.compactMap(TickerFloatingWidgetSpec.parse(from:))
        let nonEmptyWidgets = (parsedWidgets?.isEmpty == false) ? parsedWidgets : nil

        let removeWidgetsRaw = (dict["removeWidgetTitles"] as? [Any])
            ?? (dict["remove_widget_titles"] as? [Any])
        let removeWidgetTitles = removeWidgetsRaw?
            .compactMap { $0 as? String }
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        let nonEmptyRemoveTitles = (removeWidgetTitles?.isEmpty == false) ? removeWidgetTitles : nil

        let rulesRaw = (dict["upsertUrgencyRules"] as? [[String: Any]])
            ?? (dict["upsert_urgency_rules"] as? [[String: Any]])
            ?? (dict["urgencyRules"] as? [[String: Any]])
            ?? (dict["urgency_rules"] as? [[String: Any]])
        let parsedRules = rulesRaw?.compactMap(parseUrgencyRule(from:))
        let nonEmptyRules = (parsedRules?.isEmpty == false) ? parsedRules : nil

        let summary = rawSummary.trimmingCharacters(in: .whitespacesAndNewlines)
        let plan = TickerHUDLayoutPlan(
            summary: summary.isEmpty ? "Ajuste dinâmico de layout do Ticker HUD" : summary,
            viewMode: viewMode,
            focusFilter: focusFilter,
            dndEnabled: dndEnabled,
            density: density,
            muteChannels: muteChannels,
            unmuteChannels: unmuteChannels,
            pinChannels: pinChannels,
            unpinChannels: unpinChannels,
            upsertUrgencyRules: nonEmptyRules,
            autoPromoteInteractiveToInbox: autoPromote,
            fontSizeDelta: fontSizeDelta,
            readingScale: readingScale,
            opacity: opacity,
            upsertWidgets: nonEmptyWidgets,
            removeWidgetTitles: nonEmptyRemoveTitles,
            hideAllWidgets: hideAllWidgets,
            autoHideOnIdle: autoHideOnIdle
        )

        guard plan.hasChanges || !summary.isEmpty else { return nil }
        return plan
    }

    private static func extractJSONObjectString(from text: String) -> String? {
        // 1. Check fenced ```json ... ``` or ``` ... ``` blocks first
        if let fenceStart = text.range(of: "```") {
            let afterStart = text[fenceStart.upperBound...]
            if let newline = afterStart.firstIndex(of: "\n") {
                let body = afterStart[afterStart.index(after: newline)...]
                if let fenceEnd = body.range(of: "```") {
                    let candidate = String(body[..<fenceEnd.lowerBound])
                        .trimmingCharacters(in: .whitespacesAndNewlines)
                    if let balanced = extractFirstBalancedBraces(from: candidate) {
                        return balanced
                    }
                }
            }
        }
        // 2. Fallback: first balanced `{ ... }` object in text
        return extractFirstBalancedBraces(from: text)
    }

    private static func extractFirstBalancedBraces(from text: String) -> String? {
        guard let startIdx = text.firstIndex(of: "{") else { return nil }
        var depth = 0
        var inString = false
        var escaped = false
        var idx = startIdx

        while idx < text.endIndex {
            let ch = text[idx]
            if inString {
                if escaped {
                    escaped = false
                } else if ch == "\\" {
                    escaped = true
                } else if ch == "\"" {
                    inString = false
                }
            } else {
                if ch == "\"" {
                    inString = true
                } else if ch == "{" {
                    depth += 1
                } else if ch == "}" {
                    depth -= 1
                    if depth == 0 {
                        return String(text[startIdx...idx])
                    }
                }
            }
            idx = text.index(after: idx)
        }
        return nil
    }

    public static func parseViewMode(_ value: Any?) -> TickerHUDViewMode? {
        guard let raw = (value as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased(),
              !raw.isEmpty else {
            return nil
        }
        if let exact = TickerHUDViewMode(rawValue: raw) {
            return exact
        }
        switch raw {
        case "strip", "billboard", "billboard_strip", "bar", "faixa", "barra", "radar":
            return .strip
        case "inbox_stack", "inboxstack", "inbox", "stack", "ai_inbox", "ai_inbox_stack", "pilha", "triagem":
            return .inboxStack
        case "board", "kanban", "columns", "colunas", "command_board", "split", "mapa", "mapa_ia", "clusters", "causa_raiz":
            return .board
        case "focus", "zen", "zen_focus", "single", "um_por_vez", "1_por_vez", "decisoes":
            return .focus
        case "calm_pill", "calmpill", "pill", "calm", "minimal", "foco":
            return .calmPill
        default:
            return nil
        }
    }

    public static func parseFocusFilter(_ value: Any?) -> TickerFocusFilter? {
        guard let raw = (value as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased(),
              !raw.isEmpty else {
            return nil
        }
        if let exact = TickerFocusFilter(rawValue: raw) {
            return exact
        }
        switch raw {
        case "all", "todos", "tudo":
            return .all
        case "unread", "unreadonly", "unread_only", "nao_lidos":
            return .unreadOnly
        case "breaking", "urgent", "pinned", "focus", "breakingandpinned", "breaking_and_pinned", "urgente", "fixados":
            return .breakingAndPinned
        default:
            return nil
        }
    }

    public static func parseDensity(_ value: Any?) -> TickerDensity? {
        guard let raw = (value as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased(),
              !raw.isEmpty else {
            return nil
        }
        if let exact = TickerDensity(rawValue: raw) {
            return exact
        }
        switch raw {
        case "slim", "fino", "thin":
            return .slim
        case "compact", "compacto", "normal", "default":
            return .compact
        case "editorial", "spacious", "comfortable", "confortavel", "large", "grande":
            return .editorial
        default:
            return nil
        }
    }

    public static func parseSoundChoice(_ value: Any?) -> TickerSoundChoice? {
        guard let raw = (value as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines),
              !raw.isEmpty else {
            return nil
        }
        if let exact = TickerSoundChoice(rawValue: raw) {
            return exact
        }
        let lower = raw.lowercased()
        if ["none", "silent", "silencioso", "off", "mute", "mudo"].contains(lower) {
            return TickerSoundChoice.none
        }
        return TickerSoundChoice.allCases.first(where: { $0.rawValue.lowercased() == lower })
    }

    private static func parseUrgencyRule(from dict: [String: Any]) -> TickerUrgencyRule? {
        let rawKind = (dict["matchKind"] as? String)
            ?? (dict["match_kind"] as? String)
            ?? (dict["kind"] as? String)
            ?? ""
        let kind: TickerUrgencyMatchKind
        switch rawKind.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
        case "template":
            kind = .template
        case "channel", "canal":
            kind = .channel
        case "message_type", "messagetype", "type", "tipo":
            kind = .messageType
        case "priority", "prioridade":
            kind = .priority
        default:
            return nil
        }

        guard let rawValue = ((dict["matchValue"] as? String)
            ?? (dict["match_value"] as? String)
            ?? (dict["value"] as? String))?.trimmingCharacters(in: .whitespacesAndNewlines),
              !rawValue.isEmpty else {
            return nil
        }

        let cleanValue = (kind == .channel && rawValue.hasPrefix("#"))
            ? String(rawValue.dropFirst())
            : rawValue
        let name = ((dict["name"] as? String) ?? "\(kind.displayName): \(cleanValue)")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let sound = parseSoundChoice(dict["sound"]) ?? .ping
        let wakeHUD = parseBool(dict["wakeHUD"] ?? dict["wake_hud"]) ?? (sound != .none)
        let promote = parseBool(dict["promoteToFocus"] ?? dict["promote_to_focus"]) ?? wakeHUD
        let isEnabled = parseBool(dict["isEnabled"] ?? dict["is_enabled"]) ?? true
        let id = (dict["id"] as? String).flatMap(UUID.init(uuidString:)) ?? UUID()

        return TickerUrgencyRule(
            id: id,
            name: name.isEmpty ? "\(kind.displayName): \(cleanValue)" : name,
            matchKind: kind,
            matchValue: cleanValue,
            sound: sound,
            wakeHUD: wakeHUD,
            promoteToFocus: promote,
            isEnabled: isEnabled
        )
    }

    private static func parseBool(_ value: Any?) -> Bool? {
        if let b = value as? Bool { return b }
        if let n = value as? NSNumber {
            // Avoid treating arbitrary integers as bool unless 0/1
            if n === kCFBooleanTrue { return true }
            if n === kCFBooleanFalse { return false }
        }
        if let s = value as? String {
            switch s.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
            case "true", "yes", "sim", "on", "1": return true
            case "false", "no", "nao", "não", "off", "0": return false
            default: return nil
            }
        }
        return nil
    }

    private static func parseDouble(_ value: Any?) -> Double? {
        if let d = value as? Double, d.isFinite { return d }
        if let i = value as? Int { return Double(i) }
        if let s = value as? String, let d = Double(s), d.isFinite { return d }
        return nil
    }

    private static func parseChannelList(_ value: Any?) -> [String]? {
        guard let arr = value as? [Any] else { return nil }
        let cleaned = arr
            .compactMap { $0 as? String }
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .map { $0.hasPrefix("#") ? String($0.dropFirst()) : $0 }
            .map { TickerItem.normalizeChannel($0) }
            .filter { !$0.isEmpty }
        return cleaned.isEmpty ? nil : Array(NSOrderedSet(array: cleaned)) as? [String] ?? cleaned
    }
}

// MARK: - 4 Contextual Built-In Presets

public enum TickerHUDPreset: String, CaseIterable, Identifiable, Codable, Sendable {
    case aiInbox = "ai_inbox"
    case calmFocus = "calm_focus"
    case devopsRadar = "devops_radar"
    case meetingSilent = "meeting_silent"

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .aiInbox: return "AI Inbox (Ações)"
        case .calmFocus: return "Foco Calmo"
        case .devopsRadar: return "Radar DevOps (Strip)"
        case .meetingSilent: return "Reunião / Silencioso"
        }
    }

    public var shortTag: String {
        switch self {
        case .aiInbox: return "Inbox"
        case .calmFocus: return "Calmo"
        case .devopsRadar: return "DevOps"
        case .meetingSilent: return "Reunião"
        }
    }

    public var subtitle: String {
        switch self {
        case .aiInbox:
            return "Cards interativos de IA em destaque · Glass p/ aprovações, Pop p/ decisões, Hero p/ críticos."
        case .calmFocus:
            return "Calm Pill discreta · apenas aprovações e críticos acordam com som suave."
        case .devopsRadar:
            return "Strip compacto contínuo · monitoramento ao vivo com Hero (breaking) e Ping (urgent)."
        case .meetingSilent:
            return "Calm Pill + Não Perturbe total · zero sons e zero interrupções durante reuniões."
        }
    }

    public var symbolName: String {
        switch self {
        case .aiInbox: return "bolt.horizontal.circle.fill"
        case .calmFocus: return "leaf.fill"
        case .devopsRadar: return "waveform.path.ecg"
        case .meetingSilent: return "bell.slash.fill"
        }
    }

    public var accentColor: Color {
        switch self {
        case .aiInbox: return MiniBoxTheme.vermilion
        case .calmFocus: return MiniBoxTheme.signalGreen
        case .devopsRadar: return TickerTheme.accent
        case .meetingSilent: return TickerTheme.urgent
        }
    }

    public var layoutPlan: TickerHUDLayoutPlan {
        switch self {
        case .aiInbox:
            return TickerHUDLayoutPlan(
                summary: "AI Inbox ativo · ações de IA priorizadas com sons distintos (Glass/Pop/Hero)",
                viewMode: .inboxStack,
                focusFilter: .all,
                dndEnabled: false,
                upsertUrgencyRules: [
                    TickerUrgencyRule(
                        name: "Aprovações",
                        matchKind: .template,
                        matchValue: "approval",
                        sound: .glass,
                        wakeHUD: true,
                        promoteToFocus: true,
                        isEnabled: true
                    ),
                    TickerUrgencyRule(
                        name: "Decisões / Perguntas",
                        matchKind: .template,
                        matchValue: "decision",
                        sound: .pop,
                        wakeHUD: true,
                        promoteToFocus: true,
                        isEnabled: true
                    ),
                    TickerUrgencyRule(
                        name: "Crítico (Breaking)",
                        matchKind: .priority,
                        matchValue: "breaking",
                        sound: .hero,
                        wakeHUD: true,
                        promoteToFocus: true,
                        isEnabled: true
                    )
                ],
                autoPromoteInteractiveToInbox: true
            )

        case .calmFocus:
            return TickerHUDLayoutPlan(
                summary: "Foco Calmo · Calm Pill filtrada para urgentes, só aprovações e críticos acordam",
                viewMode: .calmPill,
                focusFilter: .breakingAndPinned,
                dndEnabled: false,
                upsertUrgencyRules: [
                    TickerUrgencyRule(
                        name: "Aprovações",
                        matchKind: .template,
                        matchValue: "approval",
                        sound: .glass,
                        wakeHUD: true,
                        promoteToFocus: true,
                        isEnabled: true
                    ),
                    TickerUrgencyRule(
                        name: "Crítico (Breaking)",
                        matchKind: .priority,
                        matchValue: "breaking",
                        sound: .tink,
                        wakeHUD: true,
                        promoteToFocus: true,
                        isEnabled: true
                    ),
                    TickerUrgencyRule(
                        name: "Urgente",
                        matchKind: .priority,
                        matchValue: "urgent",
                        sound: .none,
                        wakeHUD: false,
                        promoteToFocus: false,
                        isEnabled: true
                    ),
                    TickerUrgencyRule(
                        name: "Informativo (Normal)",
                        matchKind: .priority,
                        matchValue: "normal",
                        sound: .none,
                        wakeHUD: false,
                        promoteToFocus: false,
                        isEnabled: true
                    )
                ],
                autoPromoteInteractiveToInbox: false
            )

        case .devopsRadar:
            return TickerHUDLayoutPlan(
                summary: "Radar DevOps · Strip compacto ao vivo com Hero (breaking) e Ping (urgent)",
                viewMode: .strip,
                focusFilter: .all,
                dndEnabled: false,
                density: .compact,
                upsertUrgencyRules: [
                    TickerUrgencyRule(
                        name: "Crítico (Breaking)",
                        matchKind: .priority,
                        matchValue: "breaking",
                        sound: .hero,
                        wakeHUD: true,
                        promoteToFocus: true,
                        isEnabled: true
                    ),
                    TickerUrgencyRule(
                        name: "Urgente",
                        matchKind: .priority,
                        matchValue: "urgent",
                        sound: .ping,
                        wakeHUD: true,
                        promoteToFocus: true,
                        isEnabled: true
                    )
                ],
                autoPromoteInteractiveToInbox: true
            )

        case .meetingSilent:
            return TickerHUDLayoutPlan(
                summary: "Reunião / Silencioso · Calm Pill com Não Perturbe total ativado",
                viewMode: .calmPill,
                dndEnabled: true,
                autoPromoteInteractiveToInbox: false
            )
        }
    }

    public static func fromLooseIdentifier(_ raw: String) -> TickerHUDPreset? {
        let cleaned = raw
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
            .replacingOccurrences(of: "-", with: "_")
            .replacingOccurrences(of: " ", with: "_")
        if let exact = TickerHUDPreset(rawValue: cleaned) {
            return exact
        }
        switch cleaned {
        case "aiinbox", "inbox", "inbox_stack", "acoes", "ações":
            return .aiInbox
        case "calmfocus", "foco_calmo", "calmo", "calm", "deep_work":
            return .calmFocus
        case "devopsradar", "radar_devops", "devops", "radar", "strip":
            return .devopsRadar
        case "meetingsilent", "reuniao", "reunião", "silencioso", "silent", "meeting", "dnd":
            return .meetingSilent
        default:
            return nil
        }
    }
}

public struct TickerHUDPresetSuggestion: Equatable, Sendable {
    public let preset: TickerHUDPreset
    public let reason: String

    public init(preset: TickerHUDPreset, reason: String) {
        self.preset = preset
        self.reason = reason
    }
}

public struct TickerDraftReply: Equatable, Sendable {
    public let actionID: String
    public let note: String
    public let confidenceLabel: String

    public init(actionID: String, note: String, confidenceLabel: String) {
        self.actionID = actionID
        self.note = note.trimmingCharacters(in: .whitespacesAndNewlines)
        self.confidenceLabel = confidenceLabel.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

// MARK: - Shared Undo State (1-Click Rollback Across HUD & Mission Control)

@MainActor
@Observable
public final class TickerHUDAssistantUndoStore {
    public static let shared = TickerHUDAssistantUndoStore()

    public private(set) var lastSnapshot: TickerHUDLayoutSnapshot?
    public private(set) var lastAppliedSummary: String?
    public private(set) var lastAppliedAt: Date?

    public var canUndo: Bool {
        lastSnapshot != nil
    }

    public func record(snapshot: TickerHUDLayoutSnapshot, summary: String) {
        lastSnapshot = snapshot
        lastAppliedSummary = summary
        lastAppliedAt = Date()
    }

    public func clear() {
        lastSnapshot = nil
        lastAppliedSummary = nil
        lastAppliedAt = nil
    }
}

// MARK: - Real Dynamic HUD Assistant Engine

public enum TickerHUDAssistantEngine {

    // MARK: Context-Aware Preset Suggestion

    @MainActor
    public static func suggestPreset(
        store: TickerStore,
        modeStore: TickerHUDModeStore,
        urgencyStore: TickerUrgencyStore
    ) -> TickerHUDPresetSuggestion {
        let pendingCount = store.pendingActionItems.count
        if pendingCount > 0 {
            let reason = pendingCount == 1
                ? "1 ação de IA esperando sua decisão → AI Inbox"
                : "\(pendingCount) ações de IA esperando sua decisão → AI Inbox"
            return TickerHUDPresetSuggestion(preset: .aiInbox, reason: reason)
        }

        let active = store.activeItems
        let unreadBreaking = active.filter { !$0.isRead && $0.priority == .breaking }.count
        let unreadUrgent = active.filter { !$0.isRead && $0.priority == .urgent }.count

        if unreadBreaking > 0 {
            let reason = unreadBreaking == 1
                ? "1 alerta crítico sem leitura → Radar DevOps"
                : "\(unreadBreaking) alertas críticos sem leitura → Radar DevOps"
            return TickerHUDPresetSuggestion(preset: .devopsRadar, reason: reason)
        }

        if unreadUrgent >= 2 {
            return TickerHUDPresetSuggestion(
                preset: .devopsRadar,
                reason: "\(unreadUrgent) alertas urgentes ativos → Radar DevOps"
            )
        }

        if urgencyStore.dndEnabled && modeStore.viewMode == .calmPill {
            return TickerHUDPresetSuggestion(
                preset: .calmFocus,
                reason: "Não Perturbe ativo e fila limpa → Foco Calmo"
            )
        }

        return TickerHUDPresetSuggestion(
            preset: .calmFocus,
            reason: "Tudo tranquilo agora → Foco Calmo"
        )
    }

    // MARK: AI Natural-Language Planner + Deterministic Offline Fallback

    @MainActor
    public static func plan(
        instruction: String,
        config: TickerConfigStore = .shared,
        store: TickerStore = .shared,
        modeStore: TickerHUDModeStore = .shared,
        urgencyStore: TickerUrgencyStore = .shared,
        allowAI: Bool = true
    ) async -> TickerHUDLayoutPlan {
        let trimmed = instruction.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return TickerHUDLayoutPlan(summary: "Nenhuma instrução informada.")
        }

        guard allowAI else {
            return parseDeterministicFallback(for: trimmed)
        }

        let channels = store.distinctChannels.prefix(15).joined(separator: ", ")
        let muted = config.mutedChannels.sorted().joined(separator: ", ")
        let currentRules = urgencyStore.rules.prefix(8).map { rule in
            "\(rule.matchKind.rawValue)=\(rule.matchValue) -> sound:\(rule.sound.rawValue), wake:\(rule.wakeHUD)"
        }.joined(separator: "; ")

        let systemPrompt = """
        You are the MiniBox Ticker HUD Layout Director.
        Convert the user's PT-BR or English request into ONE strict JSON object representing `TickerHUDLayoutPlan`.
        Respond with ONLY valid JSON (no prose, no markdown explanation).
        Schema (all fields optional except `summary`):
        {
          "summary": "crisp 1-line summary in PT-BR",
          "viewMode": "strip" | "inbox_stack" | "calm_pill",
          "focusFilter": "all" | "unread" | "breaking",
          "dndEnabled": true | false,
          "density": "slim" | "compact" | "editorial",
          "muteChannels": ["channel-slug"],
          "unmuteChannels": ["channel-slug"],
          "pinChannels": ["channel-slug"],
          "unpinChannels": ["channel-slug"],
          "autoPromoteInteractiveToInbox": true | false,
          "autoHideOnIdle": true | false,
          "fontSizeDelta": number,
          "readingScale": 0.85..1.35,
          "opacity": 0.25..1.0,
          "hideAllWidgets": true | false,
          "removeWidgetTitles": ["widget title or channel"],
          "upsertWidgets": [
            {
              "title": "Deploys",
              "isVisible": true,
              "channels": ["deploys"],
              "priorities": ["breaking", "urgent"],
              "onlyPendingActions": false,
              "messageTypes": ["deploy"],
              "searchQuery": "",
              "compactness": "comfortable" | "compact",
              "opacity": 0.96,
              "accentHex": "#3D9EE0"
            }
          ],
          "upsertUrgencyRules": [
            {
              "name": "Rule Label",
              "matchKind": "template" | "channel" | "message_type" | "priority",
              "matchValue": "approval" | "decision" | "breaking" | "urgent" | "normal" | "<slug>",
              "sound": "none" | "Glass" | "Hero" | "Ping" | "Pop" | "Purr" | "Submarine" | "Tink" | "Basso" | "Funk",
              "wakeHUD": true | false,
              "promoteToFocus": true | false,
              "isEnabled": true | false
            }
          ]
        }
        Valid templates: approval, decision, diff_review, read_ack, progress.
        Use "breaking" for focusFilter when the user wants urgent/breaking/pinned/approvals only.
        """

        let userPrompt = """
        Live Ticker HUD State:
        - viewMode: \(modeStore.viewMode.rawValue)
        - focusFilter: \(config.focusFilter.rawValue)
        - dndEnabled: \(urgencyStore.dndEnabled)
        - density: \(config.density.rawValue)
        - fontSize: \(String(format: "%.1f", config.fontSize))
        - autoPromoteInteractiveToInbox: \(config.autoPromoteInteractiveToInbox)
        - autoHideOnIdle: \(config.autoHideOnIdle)
        - pendingActionItems: \(store.pendingActionItems.count)
        - activeItems: \(store.activeItems.count)
        - activeChannels: [\(channels)]
        - mutedChannels: [\(muted)]
        - rules: \(currentRules)

        User instruction:
        \(trimmed)
        """

        let profile = MiniBoxAIProfile(
            backend: .splashLocal,
            model: "auto",
            effort: .low,
            timeoutSeconds: 20
        )

        do {
            let result = try await MiniBoxAIRunner.shared.complete(
                profile: profile,
                systemPrompt: systemPrompt,
                userPrompt: userPrompt,
                temperature: 0.15,
                disableThinking: true,
                allowFallback: true
            )
            if let parsed = TickerHUDLayoutPlan.parse(from: result.text), parsed.hasChanges {
                return parsed
            }
        } catch {
            // Instant offline fallback below
        }

        return parseDeterministicFallback(for: trimmed)
    }

    /// Pure deterministic PT-BR & English instruction parser so HUD configuration ALWAYS works offline in <1ms.
    public static func parseDeterministicFallback(for instruction: String) -> TickerHUDLayoutPlan {
        let lower = instruction
            .folding(options: [.diacriticInsensitive, .caseInsensitive], locale: .current)
            .trimmingCharacters(in: .whitespacesAndNewlines)

        // Direct preset shortcut recognition when user names a preset clearly
        if (lower.contains("reuniao") || lower.contains("meeting")) && !lower.contains("desativ") && !lower.contains("sair") {
            return TickerHUDPreset.meetingSilent.layoutPlan
        }
        if lower.contains("radar devops") || (lower.contains("devops") && lower.contains("strip")) {
            return TickerHUDPreset.devopsRadar.layoutPlan
        }

        var viewMode: TickerHUDViewMode? = nil
        var focusFilter: TickerFocusFilter? = nil
        var dndEnabled: Bool? = nil
        var density: TickerDensity? = nil
        var muteChannels: [String] = []
        var unmuteChannels: [String] = []
        var rules: [TickerUrgencyRule] = []
        var autoPromote: Bool? = nil
        var fontSizeDelta: Double? = nil
        var readingScale: Double? = nil
        var opacity: Double? = nil
        var upsertWidgets: [TickerFloatingWidgetSpec] = []
        var removeWidgetTitles: [String] = []
        var hideAllWidgets: Bool? = nil
        var autoHideOnIdle: Bool? = nil

        // 0. Floating Widget voice/text commands (create, filter, hide, remove)
        if lower.contains("esconde widgets")
            || lower.contains("esconder widgets")
            || lower.contains("ocultar widgets")
            || lower.contains("esconde todos os widgets")
            || lower.contains("hide widgets")
            || lower.contains("hide all widgets") {
            hideAllWidgets = true
        } else if lower.contains("mostra widgets") || lower.contains("mostrar widgets") || lower.contains("show widgets") {
            hideAllWidgets = false
        } else if lower.contains("widget") {
            if lower.contains("esconde") || lower.contains("fecha") || lower.contains("remove") || lower.contains("apaga") || lower.contains("hide") || lower.contains("close") {
                if let target = extractWidgetTarget(from: lower) {
                    removeWidgetTitles.append(target)
                } else {
                    hideAllWidgets = true
                }
            } else if lower.contains("cria") || lower.contains("novo") || lower.contains("adiciona") || lower.contains("abre") || lower.contains("filtra") || lower.contains("create") || lower.contains("add") || lower.contains("filter") {
                if lower.contains("acao") || lower.contains("acoes") || lower.contains("action") || lower.contains("aprovac") {
                    var spec = TickerFloatingWidgetSpec.presetActions()
                    if lower.contains("breaking") || lower.contains("critico") {
                        spec.priorities = [.breaking]
                    }
                    upsertWidgets.append(spec)
                } else if lower.contains("urgente") || lower.contains("urgent") || lower.contains("critico") || lower.contains("breaking") {
                    var spec = TickerFloatingWidgetSpec.presetUrgent()
                    if lower.contains("breaking") && !lower.contains("urgente") {
                        spec.priorities = [.breaking]
                    }
                    upsertWidgets.append(spec)
                } else if let channelSlug = extractWidgetTarget(from: lower) {
                    var spec = TickerFloatingWidgetSpec.presetChannel(channelSlug)
                    if lower.contains("breaking") {
                        spec.priorities = [.breaking]
                    } else if lower.contains("urgente") || lower.contains("urgent") {
                        spec.priorities = [.breaking, .urgent]
                    }
                    upsertWidgets.append(spec)
                } else {
                    upsertWidgets.append(TickerFloatingWidgetSpec.presetActions())
                }
            }
        }

        // Opacity voice/text tuning
        if lower.contains("mais opaco") || lower.contains("menos transparente") || lower.contains("mais solido") || lower.contains("more opaque") {
            opacity = 0.96
        } else if lower.contains("mais transparente") || lower.contains("menos opaco") || lower.contains("more transparent") {
            opacity = 0.55
        }

        // 1. View Mode detection
        if lower.contains("board") || lower.contains("kanban") || lower.contains("colunas") || lower.contains("paralelo") {
            viewMode = .board
        } else if lower.contains("zen focus") || lower.contains("modo focus") || lower.contains("modo foco") || lower.contains("um por vez") || lower.contains("1 por vez") || lower == "focus" || lower == "zen" {
            viewMode = .focus
        } else if lower.contains("inbox") || lower.contains("stack") || lower.contains("pilha") || lower.contains("cards") {
            viewMode = .inboxStack
        } else if lower.contains("calm pill") || lower.contains("pill") || lower.contains("modo calmo") || lower.contains("foco calmo") || lower.contains("discreto") || lower.contains("minimal") {
            viewMode = .calmPill
        } else if lower.contains("strip") || lower.contains("faixa") || lower.contains("barra") || lower.contains("billboard") || lower.contains("scroll") {
            viewMode = .strip
        }

        // 2. DND / Silence detection
        let asksDisableDND = lower.contains("desativar dnd")
            || lower.contains("desligar dnd")
            || lower.contains("sem dnd")
            || lower.contains("reativar som")
            || lower.contains("reativar sons")
            || lower.contains("sair do dnd")
            || lower.contains("disable dnd")
            || lower.contains("turn off dnd")

        let asksSilenceRestOnly = lower.contains("silencia o resto")
            || lower.contains("silenciar o resto")
            || lower.contains("resto silencioso")
            || lower.contains("mute rest")
            || lower.contains("silence the rest")

        let asksGlobalDND = lower.contains("ativar dnd")
            || lower.contains("ligar dnd")
            || lower.contains("nao perturbe")
            || lower.contains("enable dnd")
            || lower.contains("do not disturb")
            || lower.contains("silencia tudo")
            || lower.contains("silenciar tudo")
            || lower.contains("sem barulho")
            || lower.contains("modo silencioso")
            || (lower.contains("silencioso") && !asksSilenceRestOnly && detectSoundChoice(in: lower) == nil)
            || lower == "dnd"

        if asksDisableDND {
            dndEnabled = false
        } else if asksGlobalDND {
            dndEnabled = true
        }

        // 3. Focus filter detection
        if lower.contains("nao lido") || lower.contains("unread") {
            focusFilter = .unreadOnly
        } else if lower.contains("so urgente")
            || lower.contains("apenas urgente")
            || lower.contains("so critico")
            || lower.contains("so aprov")
            || lower.contains("apenas aprov")
            || lower.contains("so mostra")
            || lower.contains("so me avisa")
            || lower.contains("apenas mostra")
            || lower.contains("only urgent")
            || lower.contains("only approval")
            || lower.contains("breaking")
            || lower.contains("foco")
            || lower.contains("pinned")
            || lower.contains("fixado")
            || asksSilenceRestOnly {
            focusFilter = .breakingAndPinned
        } else if lower.contains("mostrar tudo") || lower.contains("mostra tudo") || lower.contains("todos") || lower.contains("show all") {
            focusFilter = .all
        }

        // 4. Density & readability
        if lower.contains("slim") || lower.contains("fino") || lower.contains("estreito") {
            density = .slim
        } else if lower.contains("editorial") || lower.contains("confortavel") || lower.contains("espacoso") || lower.contains("melhor de ler") || lower.contains("fonte maior") || lower.contains("aumenta a fonte") || lower.contains("aumentar fonte") || lower.contains("texto maior") || lower.contains("bigger") {
            density = .editorial
            if lower.contains("fonte") || lower.contains("texto") || lower.contains("ler") || lower.contains("bigger") {
                fontSizeDelta = 1.5
                readingScale = 1.2
            }
        } else if lower.contains("compact") || lower.contains("compacto") {
            density = .compact
        } else if lower.contains("diminui a fonte") || lower.contains("diminuir fonte") || lower.contains("fonte menor") || lower.contains("texto menor") || lower.contains("smaller") {
            fontSizeDelta = -1.0
            readingScale = 0.9
        }

        // 5. Sound & Urgency rules extraction
        let detectedSound = detectSoundChoice(in: lower)
        let mentionsApproval = lower.contains("aprovac") || lower.contains("approval")
        let mentionsDecision = lower.contains("decis") || lower.contains("decision") || lower.contains("pergunta")
        let mentionsDeploy = lower.contains("deploy")
        let mentionsBreaking = lower.contains("breaking") || lower.contains("critico") || lower.contains("incidente")
        let mentionsUrgent = lower.contains("urgente") || lower.contains("urgent")

        if mentionsApproval && (detectedSound != nil || asksSilenceRestOnly || lower.contains("so aprov")) {
            let sound = detectedSound ?? .glass
            rules.append(
                TickerUrgencyRule(
                    name: "Aprovações",
                    matchKind: .template,
                    matchValue: "approval",
                    sound: sound,
                    wakeHUD: sound != .none,
                    promoteToFocus: true,
                    isEnabled: true
                )
            )
            if dndEnabled == nil { dndEnabled = false }
        }

        if mentionsDecision && (detectedSound != nil || asksSilenceRestOnly) {
            let sound = detectedSound ?? .pop
            rules.append(
                TickerUrgencyRule(
                    name: "Decisões / Perguntas",
                    matchKind: .template,
                    matchValue: "decision",
                    sound: sound,
                    wakeHUD: sound != .none,
                    promoteToFocus: true,
                    isEnabled: true
                )
            )
            if dndEnabled == nil { dndEnabled = false }
        }

        if mentionsDeploy && (detectedSound != nil || asksSilenceRestOnly || lower.contains("so aprov")) {
            let sound = detectedSound ?? .glass
            rules.append(
                TickerUrgencyRule(
                    name: "Deploys",
                    matchKind: .channel,
                    matchValue: "deploys",
                    sound: sound,
                    wakeHUD: sound != .none,
                    promoteToFocus: true,
                    isEnabled: true
                )
            )
            if dndEnabled == nil { dndEnabled = false }
        }

        if mentionsBreaking, let sound = detectedSound {
            rules.append(
                TickerUrgencyRule(
                    name: "Crítico (Breaking)",
                    matchKind: .priority,
                    matchValue: "breaking",
                    sound: sound,
                    wakeHUD: sound != .none,
                    promoteToFocus: true,
                    isEnabled: true
                )
            )
            if dndEnabled == nil { dndEnabled = false }
        }

        if mentionsUrgent, let sound = detectedSound {
            rules.append(
                TickerUrgencyRule(
                    name: "Urgente",
                    matchKind: .priority,
                    matchValue: "urgent",
                    sound: sound,
                    wakeHUD: sound != .none,
                    promoteToFocus: true,
                    isEnabled: true
                )
            )
            if dndEnabled == nil { dndEnabled = false }
        }

        if asksSilenceRestOnly {
            rules.append(
                TickerUrgencyRule(
                    name: "Informativo (Normal)",
                    matchKind: .priority,
                    matchValue: "normal",
                    sound: .none,
                    wakeHUD: false,
                    promoteToFocus: false,
                    isEnabled: true
                )
            )
            if !mentionsUrgent {
                rules.append(
                    TickerUrgencyRule(
                        name: "Urgente",
                        matchKind: .priority,
                        matchValue: "urgent",
                        sound: .none,
                        wakeHUD: false,
                        promoteToFocus: false,
                        isEnabled: true
                    )
                )
            }
        }

        // 6. Explicit #channel mute/unmute parsing
        let tokens = lower.split(whereSeparator: { $0.isWhitespace || $0 == "," || $0 == ";" }).map(String.init)
        let isUnmuteIntent = lower.contains("desmut") || lower.contains("unmute") || lower.contains("reativar canal")
        let isMuteIntent = !isUnmuteIntent && (lower.contains("mutar") || lower.contains("mute") || lower.contains("silenciar canal") || lower.contains("silencia #"))
        for token in tokens where token.hasPrefix("#") && token.count > 1 {
            let slug = TickerItem.normalizeChannel(String(token.dropFirst()))
            if isUnmuteIntent {
                unmuteChannels.append(slug)
            } else if isMuteIntent {
                muteChannels.append(slug)
            }
        }

        // 7. Auto-promote toggle
        if lower.contains("auto abrir") || lower.contains("auto-abrir") || lower.contains("promover acoes") {
            autoPromote = true
        } else if lower.contains("nao abrir sozinho") || lower.contains("sem auto abrir") {
            autoPromote = false
        }

        // 8. Auto-Hide on Hover toggle
        let asksDisableAutoHide = lower.contains("desativa auto hide")
            || lower.contains("desativar auto hide")
            || lower.contains("desliga auto hide")
            || lower.contains("desligar auto hide")
            || lower.contains("sem auto hide")
            || lower.contains("desativa auto-hide")
            || lower.contains("desativar auto-hide")
            || lower.contains("desliga auto-hide")
            || lower.contains("desligar auto-hide")
            || lower.contains("sem auto-hide")
            || lower.contains("disable auto hide")
            || lower.contains("disable auto-hide")
            || lower.contains("turn off auto hide")
            || lower.contains("fixar inbox")
            || lower.contains("fixa inbox")
            || lower.contains("manter inbox aberto")
            || lower.contains("manter aberto")
            || lower.contains("sempre aberto")
            || lower.contains("pin inbox")

        let asksEnableAutoHide = lower.contains("auto hide")
            || lower.contains("auto-hide")
            || lower.contains("autohide")
            || lower.contains("esconder sozinho")
            || lower.contains("esconde sozinho")
            || lower.contains("ocultar sozinho")
            || lower.contains("oculta sozinho")
            || lower.contains("mostrar no hover")
            || lower.contains("mostra no hover")
            || lower.contains("expandir no hover")
            || lower.contains("expande no hover")
            || lower.contains("abrir no hover")
            || lower.contains("abre no hover")
            || lower.contains("recolher sozinho")

        if asksDisableAutoHide {
            autoHideOnIdle = false
        } else if asksEnableAutoHide {
            autoHideOnIdle = true
        }

        // Fallback default if nothing specific matched: switch to calmPill for "calmo", or inboxStack for "acoes"
        let hasAnyWidgetChange = !upsertWidgets.isEmpty || !removeWidgetTitles.isEmpty || hideAllWidgets != nil
        if viewMode == nil && focusFilter == nil && dndEnabled == nil && density == nil && rules.isEmpty && muteChannels.isEmpty && unmuteChannels.isEmpty && autoPromote == nil && autoHideOnIdle == nil && fontSizeDelta == nil && readingScale == nil && opacity == nil && !hasAnyWidgetChange {
            if lower.contains("acao") || lower.contains("acoes") || lower.contains("action") {
                viewMode = .inboxStack
            } else if lower.contains("calmo") || lower.contains("calm") {
                viewMode = .calmPill
                focusFilter = .breakingAndPinned
            } else {
                viewMode = .inboxStack
            }
        }

        var parts: [String] = []
        if let viewMode { parts.append("modo \(viewMode.displayName)") }
        if let focusFilter { parts.append("filtro \(focusFilter.displayName)") }
        if let dndEnabled { parts.append(dndEnabled ? "DND ativado" : "DND desativado") }
        if let density { parts.append("densidade \(density.displayName)") }
        if let readingScale { parts.append("leitura \(Int((readingScale * 100).rounded()))%") }
        if let opacity { parts.append("opacidade \(Int((opacity * 100).rounded()))%") }
        if let autoHideOnIdle { parts.append(autoHideOnIdle ? "auto-hide no hover ativado" : "auto-hide desativado") }
        if !upsertWidgets.isEmpty { parts.append("widget \(upsertWidgets.map(\.title).joined(separator: ", "))") }
        if !removeWidgetTitles.isEmpty { parts.append("remover widget \(removeWidgetTitles.joined(separator: ", "))") }
        if let hideAllWidgets { parts.append(hideAllWidgets ? "widgets ocultos" : "widgets visíveis") }
        if !rules.isEmpty { parts.append("\(rules.count) regra(s) de som/urgência") }
        if !muteChannels.isEmpty { parts.append("mutar \(muteChannels.map { "#\($0)" }.joined(separator: ", "))") }
        if !unmuteChannels.isEmpty { parts.append("desmutar \(unmuteChannels.map { "#\($0)" }.joined(separator: ", "))") }
        if let fontSizeDelta, readingScale == nil { parts.append(fontSizeDelta > 0 ? "fonte maior" : "fonte menor") }

        let summary = parts.isEmpty
            ? "Ajuste do Ticker HUD aplicado"
            : "HUD: \(parts.joined(separator: " · "))"

        return TickerHUDLayoutPlan(
            summary: summary,
            viewMode: viewMode,
            focusFilter: focusFilter,
            dndEnabled: dndEnabled,
            density: density,
            muteChannels: muteChannels.isEmpty ? nil : muteChannels,
            unmuteChannels: unmuteChannels.isEmpty ? nil : unmuteChannels,
            upsertUrgencyRules: rules.isEmpty ? nil : rules,
            autoPromoteInteractiveToInbox: autoPromote,
            fontSizeDelta: fontSizeDelta,
            readingScale: readingScale,
            opacity: opacity,
            upsertWidgets: upsertWidgets.isEmpty ? nil : upsertWidgets,
            removeWidgetTitles: removeWidgetTitles.isEmpty ? nil : removeWidgetTitles,
            hideAllWidgets: hideAllWidgets,
            autoHideOnIdle: autoHideOnIdle
        )
    }

    private static func extractWidgetTarget(from lower: String) -> String? {
        let stopWords: Set<String> = [
            "cria", "criar", "novo", "nova", "adiciona", "adicionar", "abre", "abrir",
            "esconde", "esconder", "fecha", "fechar", "remove", "remover", "apaga", "apagar",
            "filtra", "filtrar", "widget", "widgets", "um", "uma", "o", "a", "os", "as",
            "de", "do", "da", "dos", "das", "para", "pra", "pro", "so", "apenas", "only",
            "for", "the", "create", "add", "hide", "close", "remove", "filter", "canal",
            "channel", "com", "breaking", "urgente", "urgent", "flutuante"
        ]
        // Prefer explicit #channel mention first
        let words = lower
            .components(separatedBy: CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "#-_")).inverted)
            .filter { !$0.isEmpty }
        if let hashed = words.first(where: { $0.hasPrefix("#") && $0.count > 1 }) {
            return TickerItem.normalizeChannel(String(hashed.dropFirst()))
        }
        // Otherwise take first meaningful word after "widget"
        if let widgetIdx = words.firstIndex(where: { $0.hasPrefix("widget") }) {
            let tail = words.suffix(from: widgetIdx + 1)
            if let meaningful = tail.first(where: { !stopWords.contains($0) && $0.count >= 2 }) {
                return TickerItem.normalizeChannel(meaningful)
            }
        }
        return nil
    }

    private static func detectSoundChoice(in lower: String) -> TickerSoundChoice? {
        for choice in TickerSoundChoice.allCases where choice != .none {
            let token = choice.rawValue.lowercased()
            if lower.contains(token) {
                return choice
            }
        }
        return nil
    }

    // MARK: Atomic Apply & Instant 1-Click Undo

    @MainActor
    public static func captureSnapshot(
        config: TickerConfigStore,
        modeStore: TickerHUDModeStore,
        urgencyStore: TickerUrgencyStore,
        deckStore: TickerWidgetDeckStore = .shared
    ) -> TickerHUDLayoutSnapshot {
        TickerHUDLayoutSnapshot(
            viewMode: modeStore.viewMode,
            focusFilter: config.focusFilter,
            dndEnabled: urgencyStore.dndEnabled,
            mutedChannels: Array(config.mutedChannels).sorted(),
            pinnedChannels: Array(config.pinnedChannels).sorted(),
            density: config.density,
            urgencyRules: urgencyStore.rules,
            autoPromoteInteractiveToInbox: config.autoPromoteInteractiveToInbox,
            fontSize: config.fontSize,
            readingScale: config.readingScale,
            opacity: config.opacity,
            floatingWidgets: deckStore.widgets,
            autoHideOnIdle: config.autoHideOnIdle
        )
    }

    @MainActor
    @discardableResult
    public static func apply(
        plan: TickerHUDLayoutPlan,
        config: TickerConfigStore,
        modeStore: TickerHUDModeStore,
        urgencyStore: TickerUrgencyStore,
        deckStore: TickerWidgetDeckStore = .shared,
        recordUndo: Bool = true
    ) -> TickerHUDLayoutSnapshot {
        let snapshot = captureSnapshot(
            config: config,
            modeStore: modeStore,
            urgencyStore: urgencyStore,
            deckStore: deckStore
        )

        if let viewMode = plan.viewMode {
            modeStore.viewMode = viewMode
        }
        if let focusFilter = plan.focusFilter {
            config.focusFilter = focusFilter
        }
        if let dndEnabled = plan.dndEnabled {
            urgencyStore.dndEnabled = dndEnabled
        }
        if let density = plan.density {
            config.density = density
        }
        if let autoPromote = plan.autoPromoteInteractiveToInbox {
            config.autoPromoteInteractiveToInbox = autoPromote
        }
        if let autoHide = plan.autoHideOnIdle {
            config.autoHideOnIdle = autoHide
        }
        if let delta = plan.fontSizeDelta, abs(delta) > 0.01 {
            config.fontSize = min(max(config.fontSize + delta, 10.5), 16.5)
        }
        if let readingScale = plan.readingScale {
            config.readingScale = readingScale
        }
        if let opacity = plan.opacity {
            config.opacity = opacity
        }
        if let muteChannels = plan.muteChannels {
            for ch in muteChannels {
                config.setChannelMuted(ch, muted: true)
            }
        }
        if let unmuteChannels = plan.unmuteChannels {
            for ch in unmuteChannels {
                config.setChannelMuted(ch, muted: false)
            }
        }
        if let pinChannels = plan.pinChannels {
            for ch in pinChannels {
                config.setChannelPinned(ch, pinned: true)
            }
        }
        if let unpinChannels = plan.unpinChannels {
            for ch in unpinChannels {
                config.setChannelPinned(ch, pinned: false)
            }
        }
        if let hideAll = plan.hideAllWidgets {
            deckStore.setAllVisible(!hideAll)
        }
        if let removeTitles = plan.removeWidgetTitles {
            for title in removeTitles {
                deckStore.removeWidgets(matchingTitle: title)
            }
        }
        if let widgetsToUpsert = plan.upsertWidgets {
            for widget in widgetsToUpsert {
                deckStore.upsertWidget(widget)
            }
        }
        if let incomingRules = plan.upsertUrgencyRules, !incomingRules.isEmpty {
            var updatedRules = urgencyStore.rules
            for incoming in incomingRules {
                let normalizedTarget = normalizeRuleMatchValue(incoming.matchValue, kind: incoming.matchKind)
                if let existingIndex = updatedRules.firstIndex(where: { existing in
                    existing.matchKind == incoming.matchKind
                        && normalizeRuleMatchValue(existing.matchValue, kind: existing.matchKind) == normalizedTarget
                }) {
                    let preservedID = updatedRules[existingIndex].id
                    updatedRules[existingIndex] = TickerUrgencyRule(
                        id: preservedID,
                        name: incoming.name,
                        matchKind: incoming.matchKind,
                        matchValue: incoming.matchValue,
                        sound: incoming.sound,
                        wakeHUD: incoming.wakeHUD,
                        promoteToFocus: incoming.promoteToFocus,
                        isEnabled: incoming.isEnabled
                    )
                } else {
                    updatedRules.insert(incoming, at: 0)
                }
            }
            urgencyStore.rules = updatedRules
        }

        if recordUndo {
            TickerHUDAssistantUndoStore.shared.record(snapshot: snapshot, summary: plan.summary)
        }

        return snapshot
    }

    @MainActor
    public static func restore(
        snapshot: TickerHUDLayoutSnapshot,
        config: TickerConfigStore,
        modeStore: TickerHUDModeStore,
        urgencyStore: TickerUrgencyStore,
        deckStore: TickerWidgetDeckStore = .shared
    ) {
        modeStore.viewMode = snapshot.viewMode
        config.focusFilter = snapshot.focusFilter
        urgencyStore.dndEnabled = snapshot.dndEnabled
        config.mutedChannels = Set(snapshot.mutedChannels.map { TickerItem.normalizeChannel($0) })
        config.pinnedChannels = Set(snapshot.pinnedChannels.map { TickerItem.normalizeChannel($0) })
        config.density = snapshot.density
        urgencyStore.rules = snapshot.urgencyRules
        config.autoPromoteInteractiveToInbox = snapshot.autoPromoteInteractiveToInbox
        config.fontSize = snapshot.fontSize
        config.readingScale = snapshot.readingScale
        config.opacity = snapshot.opacity
        config.autoHideOnIdle = snapshot.autoHideOnIdle
        deckStore.replaceAll(snapshot.floatingWidgets)
    }

    private static func normalizeRuleMatchValue(_ raw: String, kind: TickerUrgencyMatchKind) -> String {
        let cleaned = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if kind == .channel {
            let noHash = cleaned.hasPrefix("#") ? String(cleaned.dropFirst()) : cleaned
            return TickerItem.normalizeChannel(noHash)
        }
        return cleaned
    }

    // MARK: - Voice / Natural-Language Card Reply Drafting

    public static func draftReply(
        for item: TickerItem,
        instruction: String,
        allowAI: Bool = true
    ) async -> TickerDraftReply? {
        guard let interaction = item.interaction,
              !interaction.actions.isEmpty else {
            return nil
        }
        let trimmed = instruction.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        let actions = interaction.actions
        let validActionIDs = Set(actions.map(\.id))

        if allowAI && !TickerInteractionRuntime.isRunningTests {
            let actionsSpec = actions.map { action in
                "- id=\"\(action.id)\" | label=\"\(action.label)\" | style=\(action.style.rawValue) | requires_input=\(action.requiresInput)"
            }.joined(separator: "\n")

            let systemPrompt = """
            Você traduz uma instrução curta em voz ou texto do Tiago em uma resposta estruturada para um card interativo do MiniBox Ticker.
            REGRAS:
            - Escolha EXCLUSIVAMENTE um `action_id` exato da lista fornecida. NUNCA invente um novo `action_id`.
            - Extraia em `note` apenas a justificativa ou instrução complementar limpa (string vazia "" se o usuário só escolheu a ação).
            - Responda APENAS com um único objeto JSON válido:
            {"action_id":"<id exato>","note":"<nota limpa ou vazia>","confidence_label":"Alta|Média"}
            """

            let userPrompt = """
            Card: \(item.text)
            Canal: #\(item.channel)
            Ações disponíveis:
            \(actionsSpec)

            Instrução do usuário:
            \(trimmed)
            """

            let profile = MiniBoxAIProfile(
                backend: .splashLocal,
                model: "auto",
                effort: .low,
                timeoutSeconds: 12
            )

            if let result = try? await MiniBoxAIRunner.shared.complete(
                profile: profile,
                systemPrompt: systemPrompt,
                userPrompt: userPrompt,
                temperature: 0.1,
                disableThinking: true,
                allowFallback: true
            ),
               let parsed = parseDraftReplyJSON(result.text, validActionIDs: validActionIDs) {
                return parsed
            }
        }

        return deterministicDraftReply(actions: actions, instruction: trimmed)
    }

    private static func parseDraftReplyJSON(
        _ raw: String,
        validActionIDs: Set<String>
    ) -> TickerDraftReply? {
        let stripped = MiniBoxAIRunner.stripThinkBlocks(raw)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard let start = stripped.firstIndex(of: "{"),
              let end = stripped.lastIndex(of: "}"),
              start < end,
              let data = String(stripped[start...end]).data(using: .utf8),
              let dict = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let rawID = (dict["action_id"] as? String) ?? (dict["actionID"] as? String) else {
            return nil
        }

        let cleanedID = rawID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard validActionIDs.contains(cleanedID) else { return nil }

        let note = ((dict["note"] as? String) ?? (dict["input_text"] as? String) ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let confidence = ((dict["confidence_label"] as? String) ?? (dict["confidence"] as? String) ?? "IA")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return TickerDraftReply(
            actionID: cleanedID,
            note: note,
            confidenceLabel: confidence.isEmpty ? "IA" : confidence
        )
    }

    private static func deterministicDraftReply(
        actions: [TickerCardAction],
        instruction: String
    ) -> TickerDraftReply? {
        guard !actions.isEmpty else { return nil }
        let folded = foldForMatching(instruction)

        // 1. Direct match against exact action ID or action label
        for action in actions {
            let foldedLabel = foldForMatching(action.label)
            let foldedID = foldForMatching(action.id.replacingOccurrences(of: "_", with: " "))
            if !foldedLabel.isEmpty && matchesPhrase(foldedLabel, in: folded) {
                let note = extractReplyNote(from: instruction, matchedPhrase: foldedLabel)
                return TickerDraftReply(actionID: action.id, note: note, confidenceLabel: "Alta")
            }
            if !foldedID.isEmpty && matchesPhrase(foldedID, in: folded) {
                let note = extractReplyNote(from: instruction, matchedPhrase: foldedID)
                return TickerDraftReply(actionID: action.id, note: note, confidenceLabel: "Alta")
            }
        }

        // 2. Semantic intent buckets mapped strictly onto existing actions on the card
        let buckets: [(triggers: [String], actionHints: [String], fallbackStyle: TickerActionStyle?)] = [
            (
                triggers: [
                    "pedir ajustes", "pedir ajuste", "request changes", "ajustes", "ajuste",
                    "ajustar", "alteracao", "alterar", "corrigir", "correcao", "mudar", "revisar", "changes"
                ],
                actionHints: ["change", "ajust", "edit", "fix", "revis", "review"],
                fallbackStyle: nil
            ),
            (
                triggers: [
                    "nao aprovar", "nao aprovo", "rejeitar", "rejeito", "rejeita", "reject",
                    "recusar", "recuso", "recusa", "negar", "nego", "deny", "cancelar",
                    "cancel", "abortar", "abort", "bloquear"
                ],
                actionHints: ["reject", "rejeit", "deny", "recus", "neg", "cancel", "abort"],
                fallbackStyle: .destructive
            ),
            (
                triggers: [
                    "perguntar depois", "adiar", "adia", "adiado", "defer", "segurar", "segura",
                    "hold", "pausar", "pause", "depois", "later", "esperar", "aguardar", "snooze"
                ],
                actionHints: ["defer", "adiar", "hold", "segur", "later", "depois", "pause", "paus"],
                fallbackStyle: nil
            ),
            (
                triggers: [
                    "aprovar", "aprovo", "aprovado", "approve", "approved", "pode ir",
                    "pode seguir", "manda bala", "lgtm", "confirmar", "confirmo", "confirm",
                    "aceitar", "aceito", "accept", "ship", "sim"
                ],
                actionHints: ["approve", "aprov", "confirm", "accept", "ship", "merge"],
                fallbackStyle: .primary
            ),
            (
                triggers: [
                    "li e entendi", "entendi", "entendido", "ciente", "acknowledge", "ack",
                    "ok", "beleza", "valeu", "feito", "recebido", "combinado", "tudo certo"
                ],
                actionHints: ["ack", "ok", "entendi", "confirm", "approve"],
                fallbackStyle: .primary
            )
        ]

        for bucket in buckets {
            if let matchedTrigger = bucket.triggers.first(where: { matchesPhrase($0, in: folded) }) {
                if let matchedAction = actions.first(where: { action in
                    let hay = foldForMatching("\(action.id) \(action.label)")
                    return bucket.actionHints.contains(where: { hay.contains($0) })
                }) {
                    let note = extractReplyNote(from: instruction, matchedPhrase: matchedTrigger)
                    return TickerDraftReply(actionID: matchedAction.id, note: note, confidenceLabel: "Alta")
                }
                if let style = bucket.fallbackStyle,
                   let styledAction = actions.first(where: { $0.style == style }) {
                    let note = extractReplyNote(from: instruction, matchedPhrase: matchedTrigger)
                    return TickerDraftReply(actionID: styledAction.id, note: note, confidenceLabel: "Média")
                }
            }
        }

        // 3. Partial word match against distinctive words of each action label
        let stopWords: Set<String> = ["de", "do", "da", "dos", "das", "e", "ou", "para", "com", "the", "and", "or", "to"]
        for action in actions {
            let labelWords = foldForMatching(action.label)
                .split(whereSeparator: { !$0.isLetter && !$0.isNumber })
                .map(String.init)
                .filter { $0.count >= 3 && !stopWords.contains($0) }
            if let hit = labelWords.first(where: { matchesPhrase($0, in: folded) }) {
                let note = extractReplyNote(from: instruction, matchedPhrase: hit)
                return TickerDraftReply(actionID: action.id, note: note, confidenceLabel: "Média")
            }
        }

        // 4. Safe fallback to existing primary (or first) action with full instruction preserved as note
        let fallbackAction = actions.first(where: { $0.style == .primary }) ?? actions[0]
        return TickerDraftReply(
            actionID: fallbackAction.id,
            note: instruction.trimmingCharacters(in: .whitespacesAndNewlines),
            confidenceLabel: "Sugestão"
        )
    }

    private static func foldForMatching(_ text: String) -> String {
        text.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: .current)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func matchesPhrase(_ phrase: String, in foldedText: String) -> Bool {
        guard !phrase.isEmpty else { return false }
        let escaped = NSRegularExpression.escapedPattern(for: phrase)
        let pattern = "(?<![\\p{L}\\p{N}])\(escaped)(?![\\p{L}\\p{N}])"
        guard let regex = try? NSRegularExpression(pattern: pattern, options: []) else {
            return foldedText.contains(phrase)
        }
        let range = NSRange(foldedText.startIndex..., in: foldedText)
        return regex.firstMatch(in: foldedText, options: [], range: range) != nil
    }

    private static func extractReplyNote(from raw: String, matchedPhrase: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "" }

        let foldedTrimmed = foldForMatching(trimmed)
        var remainder = trimmed

        if foldedTrimmed == matchedPhrase {
            return ""
        }

        // Strip leading matched phrase when instruction starts with the action verb/label
        if foldedTrimmed.hasPrefix(matchedPhrase) {
            let afterIdx = foldedTrimmed.index(foldedTrimmed.startIndex, offsetBy: matchedPhrase.count)
            let isBoundary = afterIdx == foldedTrimmed.endIndex
                || (!foldedTrimmed[afterIdx].isLetter && !foldedTrimmed[afterIdx].isNumber)
            if isBoundary {
                // Advance the same number of characters in original string (UTF-16/Character safe via prefix count)
                let dropCount = matchedPhrase.count
                if trimmed.count >= dropCount {
                    remainder = String(trimmed.dropFirst(dropCount))
                }
            }
        }

        // Strip leading punctuation / connectors like ":", "-", "—", ",", ";"
        let leadSeparators = CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: ":-—–,;."))
        remainder = remainder.trimmingCharacters(in: leadSeparators)

        // Strip optional filler lead-ins like "com nota:", "nota:", "dizendo:"
        let lowerRem = foldForMatching(remainder)
        for filler in ["com nota ", "com nota:", "nota:", "nota ", "dizendo:", "dizendo "] {
            if lowerRem.hasPrefix(filler), remainder.count >= filler.count {
                remainder = String(remainder.dropFirst(filler.count)).trimmingCharacters(in: leadSeparators)
                break
            }
        }

        return remainder.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

// MARK: - HUD Director Studio (Spacious, Resizable Obsidian Glass Window)

public enum TickerHUDDirectorTab: String, CaseIterable, Identifiable, Sendable {
    case views
    case widgets
    case urgency

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .views: return "Visualizações"
        case .widgets: return "Widgets & Filtros"
        case .urgency: return "Urgência & Sons"
        }
    }

    public var symbolName: String {
        switch self {
        case .views: return "rectangle.3.group"
        case .widgets: return "square.grid.2x2"
        case .urgency: return "bell.badge"
        }
    }
}

@MainActor
public struct TickerHUDAssistantPopover: View {
    @Bindable var store: TickerStore
    @Bindable var config: TickerConfigStore
    @Bindable var modeStore: TickerHUDModeStore
    @Bindable var urgencyStore: TickerUrgencyStore
    @Bindable var undoStore: TickerHUDAssistantUndoStore
    @Bindable var deckStore: TickerWidgetDeckStore
    var embeddedInWindow: Bool
    var onSelectViewMode: ((TickerHUDViewMode) -> Void)?
    var onLayoutApplied: (() -> Void)?
    var onClose: (() -> Void)?

    @State private var activeTab: TickerHUDDirectorTab
    @State private var instructionText = ""
    @State private var isPlanning = false
    @State private var plannedDraft: TickerHUDLayoutPlan?
    @State private var lastStatusMessage: String?
    @State private var voiceController = TickerVoiceInputController()
    @FocusState private var isInputFocused: Bool

    public init(
        store: TickerStore = .shared,
        config: TickerConfigStore = .shared,
        modeStore: TickerHUDModeStore = .shared,
        urgencyStore: TickerUrgencyStore = .shared,
        undoStore: TickerHUDAssistantUndoStore = .shared,
        deckStore: TickerWidgetDeckStore = .shared,
        initialTab: TickerHUDDirectorTab = .views,
        embeddedInWindow: Bool = false,
        onSelectViewMode: ((TickerHUDViewMode) -> Void)? = nil,
        onLayoutApplied: (() -> Void)? = nil,
        onClose: (() -> Void)? = nil
    ) {
        self.store = store
        self.config = config
        self.modeStore = modeStore
        self.urgencyStore = urgencyStore
        self.undoStore = undoStore
        self.deckStore = deckStore
        self.embeddedInWindow = embeddedInWindow
        self.onSelectViewMode = onSelectViewMode
        self.onLayoutApplied = onLayoutApplied
        self.onClose = onClose
        self._activeTab = State(initialValue: initialTab)
    }

    private var accentColor: Color {
        config.accentSwatch.color
    }

    public var body: some View {
        VStack(spacing: 0) {
            directorTitleBar
            Rectangle()
                .fill(Color.white.opacity(0.08))
                .frame(height: 1)

            // Hero Command Composer (Voice + Natural Language)
            commandComposerSection
                .padding(.horizontal, 20)
                .padding(.top, 14)
                .padding(.bottom, 10)

            // Main Tab Content (Spacious, Fluid, Resizable)
            ScrollView(.vertical, showsIndicators: true) {
                VStack(alignment: .leading, spacing: 16) {
                    if let plan = plannedDraft {
                        planPreviewBanner(plan)
                            .transition(.opacity.combined(with: .move(edge: .top)))
                    }

                    if let lastStatusMessage {
                        HStack(spacing: 6) {
                            Image(systemName: "checkmark.circle.fill")
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(MiniBoxTheme.signalGreen)
                            Text(lastStatusMessage)
                                .font(.system(size: 11.5, weight: .medium))
                                .foregroundStyle(.white.opacity(0.76))
                                .lineLimit(2)
                            Spacer()
                        }
                    }

                    switch activeTab {
                    case .views:
                        viewsGalleryTab
                    case .widgets:
                        widgetsAndFiltersTab
                    case .urgency:
                        urgencyTab
                    }
                }
                .padding(.horizontal, 20)
                .padding(.top, 4)
                .padding(.bottom, 20)
            }
        }
        .frame(
            minWidth: embeddedInWindow ? 560 : 520,
            maxWidth: .infinity,
            minHeight: embeddedInWindow ? 420 : 480,
            maxHeight: .infinity
        )
        .onAppear {
            voiceController.onTranscript = { text, isFinal in
                instructionText = text
                if isFinal && !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    runPlanner()
                }
            }
        }
        .onChange(of: voiceController.state) { _, newState in
            TickerHUDRuntimeState.shared.isVoiceListening = newState.isListening
        }
        .onDisappear {
            if voiceController.state.isListening || voiceController.state == .requestingPermission {
                voiceController.stopListening(commitFinal: false)
            }
            TickerHUDRuntimeState.shared.isVoiceListening = false
        }
    }

    // MARK: - Unified 38pt Titlebar (Natively Draggable)

    private var directorTitleBar: some View {
        HStack(spacing: 8) {
            if embeddedInWindow {
                Color.clear.frame(width: 68, height: 1)
            }

            HStack(spacing: 6) {
                Image(systemName: "sparkles")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(accentColor)
                    .allowsHitTesting(false)
                Text("Ticker HUD")
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.92))
                    .allowsHitTesting(false)
            }

            Spacer(minLength: 8)

            // Clean 3-Tab Segmented Switcher
            HStack(spacing: 2) {
                ForEach(TickerHUDDirectorTab.allCases) { tab in
                    let isSelected = (activeTab == tab)
                    Button {
                        withAnimation(.easeOut(duration: 0.14)) {
                            activeTab = tab
                        }
                    } label: {
                        HStack(spacing: 4.5) {
                            Image(systemName: tab.symbolName)
                                .font(.system(size: 10, weight: .semibold))
                            Text(tab.title)
                                .font(.system(size: 11, weight: isSelected ? .semibold : .medium))
                        }
                        .foregroundStyle(isSelected ? .white : .white.opacity(0.60))
                        .padding(.horizontal, 10)
                        .frame(height: 24)
                        .background(
                            RoundedRectangle(cornerRadius: 6.5, style: .continuous)
                                .fill(isSelected ? Color.white.opacity(0.13) : Color.clear)
                        )
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(2)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(Color.white.opacity(0.05))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(Color.white.opacity(0.08), lineWidth: 0.65)
            )

            Spacer(minLength: 8)

            if undoStore.canUndo {
                Button {
                    performUndo()
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "arrow.uturn.backward")
                            .font(.system(size: 9.5, weight: .semibold))
                        Text("Desfazer")
                            .font(.system(size: 10.5, weight: .semibold))
                    }
                    .foregroundStyle(TickerTheme.urgent)
                    .padding(.horizontal, 9)
                    .frame(height: 24)
                    .background(Capsule().fill(TickerTheme.urgent.opacity(0.16)))
                    .overlay(Capsule().strokeBorder(TickerTheme.urgent.opacity(0.38), lineWidth: 0.65))
                }
                .buttonStyle(.plain)
            }

            if !embeddedInWindow, let onClose {
                Button(action: onClose) {
                    Image(systemName: "xmark")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.65))
                        .frame(width: 24, height: 24)
                        .background(Circle().fill(Color.white.opacity(0.07)))
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 12)
        .frame(height: 38)
        .background(TickerHeaderDragArea())
    }

    // MARK: - Elevated Obsidian Command Composer (Voice + Text)

    private var commandComposerSection: some View {
        let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
        let trimmed = instructionText.trimmingCharacters(in: .whitespacesAndNewlines)
        let isListening = voiceController.state.isListening

        return VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .center, spacing: 10) {
                TextField(
                    isListening
                        ? "🎙️ Ouvindo (\(voiceController.language.shortLabel))… fale como quer configurar o HUD"
                        : "Peça em linguagem natural: ex. \"modo board\", \"foco 1 por vez\", \"cria widget só deploys\", \"ativa DND\"…",
                    text: $instructionText,
                    axis: .vertical
                )
                .textFieldStyle(.plain)
                .font(.system(size: 13))
                .foregroundStyle(.white.opacity(0.95))
                .lineLimit(1...3)
                .focused($isInputFocused)
                .onSubmit {
                    if isListening {
                        voiceController.stopListening(commitFinal: true)
                    } else if !trimmed.isEmpty && !isPlanning {
                        runPlanner()
                    }
                }

                HStack(spacing: 6) {
                    if isListening {
                        Button {
                            voiceController.toggleLanguage()
                        } label: {
                            Text(voiceController.language.shortLabel)
                                .font(.system(size: 9.5, weight: .bold, design: .monospaced))
                                .foregroundStyle(.white.opacity(0.88))
                                .padding(.horizontal, 6.5)
                                .frame(height: 26)
                                .background(Capsule().fill(Color.white.opacity(0.11)))
                        }
                        .buttonStyle(.plain)
                    }

                    Button {
                        voiceController.toggleListening()
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: isListening ? "stop.fill" : "mic.fill")
                                .font(.system(size: isListening ? 9.5 : 11, weight: .semibold))
                            if isListening {
                                Text("Parar")
                                    .font(.system(size: 10.5, weight: .semibold))
                            }
                        }
                        .foregroundStyle(isListening ? .white : .white.opacity(0.75))
                        .padding(.horizontal, isListening ? 9 : 0)
                        .frame(minWidth: 28)
                        .frame(height: 28)
                        .background(
                            Capsule().fill(
                                isListening ? MiniBoxTheme.vermilion : Color.white.opacity(0.07)
                            )
                        )
                        .overlay(
                            Capsule().strokeBorder(
                                isListening ? MiniBoxTheme.vermilion.opacity(0.8) : Color.white.opacity(0.10),
                                lineWidth: 0.65
                            )
                        )
                    }
                    .buttonStyle(.plain)

                    Button {
                        if isListening {
                            voiceController.stopListening(commitFinal: true)
                        } else {
                            runPlanner()
                        }
                    } label: {
                        if isPlanning {
                            ProgressView()
                                .controlSize(.small)
                                .frame(width: 28, height: 28)
                        } else {
                            Image(systemName: "arrow.up")
                                .font(.system(size: 12, weight: .bold))
                                .foregroundStyle(trimmed.isEmpty ? .white.opacity(0.28) : Color(red: 0.06, green: 0.065, blue: 0.08))
                                .frame(width: 28, height: 28)
                                .background(
                                    Circle().fill(
                                        trimmed.isEmpty ? Color.white.opacity(0.06) : Color.white.opacity(0.94)
                                    )
                                )
                        }
                    }
                    .buttonStyle(.plain)
                    .disabled((trimmed.isEmpty && !isListening) || isPlanning)
                }
            }
            .padding(.horizontal, 13)
            .padding(.vertical, 10)
            .background(shape.fill(Color(red: 0.095, green: 0.102, blue: 0.128).opacity(0.92)))
            .overlay(
                shape.strokeBorder(
                    isListening ? MiniBoxTheme.vermilion.opacity(0.65) : (isInputFocused ? Color.white.opacity(0.22) : Color.white.opacity(0.11)),
                    lineWidth: isListening ? 1.0 : 0.75
                )
            )

            if let voiceError = voiceController.state.errorMessage {
                HStack(spacing: 6) {
                    Image(systemName: "mic.slash.fill")
                        .font(.system(size: 10.5))
                    Text(voiceError)
                        .font(.system(size: 11, weight: .medium))
                }
                .foregroundStyle(TickerTheme.urgent)
            }
        }
    }

    // MARK: - Plan Preview Banner

    private func planPreviewBanner(_ plan: TickerHUDLayoutPlan) -> some View {
        let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)
        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: "sparkles")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(accentColor)
                Text(plan.summary)
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(.white)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 8)
                Button("Cancelar") {
                    withAnimation(.easeOut(duration: 0.14)) {
                        plannedDraft = nil
                    }
                }
                .buttonStyle(.plain)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.white.opacity(0.60))

                Button {
                    applyPlan(plan)
                } label: {
                    Text("Aplicar")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(Color(red: 0.06, green: 0.065, blue: 0.08))
                        .padding(.horizontal, 12)
                        .frame(height: 26)
                        .background(Capsule().fill(Color.white.opacity(0.94)))
                }
                .buttonStyle(.plain)
            }

            if !plan.changeBadges.isEmpty {
                HStack(spacing: 6) {
                    ForEach(plan.changeBadges.prefix(5), id: \.self) { badge in
                        Text(badge)
                            .font(.system(size: 10, weight: .medium))
                            .foregroundStyle(.white.opacity(0.84))
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3.5)
                            .background(Capsule().fill(accentColor.opacity(0.16)))
                    }
                }
            }
        }
        .padding(12)
        .background(shape.fill(accentColor.opacity(0.09)))
        .overlay(shape.strokeBorder(accentColor.opacity(0.32), lineWidth: 0.8))
    }

    // MARK: - Tab 1: Visualizações (5 Views + Visual Wireframes + Clear Cognitive Rationale)

    private var viewsGalleryTab: some View {
        let columns = [
            GridItem(.flexible(), spacing: 12),
            GridItem(.flexible(), spacing: 12)
        ]

        return VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 3) {
                Text("Escolha a visualização para o seu momento")
                    .font(.system(size: 13.5, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.92))
                Text("Cada modo resolve uma carga cognitiva diferente e lembra sua própria posição e tamanho na tela.")
                    .font(.system(size: 11.5))
                    .foregroundStyle(.white.opacity(0.48))
            }

            LazyVGrid(columns: columns, spacing: 12) {
                ForEach(TickerHUDViewMode.allCases) { mode in
                    viewModeGalleryCard(mode)
                }
            }

            quickTuningFooterBar
        }
    }

    private func viewModeGalleryCard(_ mode: TickerHUDViewMode) -> some View {
        let isActive = (modeStore.viewMode == mode)
        let shape = RoundedRectangle(cornerRadius: 13, style: .continuous)
        let modeAccent: Color = {
            switch mode {
            case .board: return Color(red: 0.98, green: 0.72, blue: 0.26)
            case .focus: return MiniBoxTheme.signalGreen
            case .inboxStack: return accentColor
            case .strip: return Color(red: 0.32, green: 0.78, blue: 0.98)
            case .calmPill: return Color.white.opacity(0.75)
            }
        }()

        return Button {
            selectMode(mode)
        } label: {
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .top, spacing: 10) {
                    TickerViewWireframe(mode: mode, accent: modeAccent, isActive: isActive)
                        .frame(width: 66, height: 44)

                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 6) {
                            Text(mode.displayName)
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(.white)
                                .lineLimit(1)
                            Spacer(minLength: 4)
                            if isActive {
                                Text("Ativo")
                                    .font(.system(size: 9.5, weight: .bold))
                                    .foregroundStyle(Color(red: 0.05, green: 0.06, blue: 0.08))
                                    .padding(.horizontal, 7)
                                    .padding(.vertical, 2)
                                    .background(Capsule().fill(Color.white.opacity(0.92)))
                            }
                        }

                        Text(mode.cognitiveRole)
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(isActive ? modeAccent : .white.opacity(0.72))
                            .lineLimit(1)
                    }
                }

                Text(mode.rationale)
                    .font(.system(size: 11))
                    .foregroundStyle(.white.opacity(0.52))
                    .lineSpacing(2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(13)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                shape.fill(
                    isActive
                        ? modeAccent.opacity(0.13)
                        : Color.white.opacity(0.045)
                )
            )
            .overlay(
                shape.strokeBorder(
                    isActive ? modeAccent.opacity(0.58) : Color.white.opacity(0.09),
                    lineWidth: isActive ? 1.1 : 0.7
                )
            )
            .contentShape(shape)
        }
        .buttonStyle(.plain)
    }

    private var quickTuningFooterBar: some View {
        let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)
        return VStack(spacing: 10) {
            HStack(spacing: 14) {
                HStack(spacing: 5) {
                    Text("Leitura")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.white.opacity(0.58))
                    Button {
                        config.readingScale = max(0.85, config.readingScale - 0.05)
                        onLayoutApplied?()
                    } label: {
                        Text("A−")
                            .font(.system(size: 10.5, weight: .semibold))
                            .foregroundStyle(.white.opacity(0.86))
                            .frame(width: 26, height: 24)
                            .background(RoundedRectangle(cornerRadius: 6).fill(Color.white.opacity(0.07)))
                    }
                    .buttonStyle(.plain)

                    Text("\(Int((config.readingScale * 100).rounded()))%")
                        .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                        .foregroundStyle(.white.opacity(0.84))
                        .frame(width: 38)

                    Button {
                        config.readingScale = min(1.35, config.readingScale + 0.05)
                        onLayoutApplied?()
                    } label: {
                        Text("A+")
                            .font(.system(size: 10.5, weight: .semibold))
                            .foregroundStyle(.white.opacity(0.86))
                            .frame(width: 26, height: 24)
                            .background(RoundedRectangle(cornerRadius: 6).fill(Color.white.opacity(0.07)))
                    }
                    .buttonStyle(.plain)
                }

                Rectangle().fill(Color.white.opacity(0.08)).frame(width: 1, height: 18)

                HStack(spacing: 4) {
                    Button {
                        config.inboxCompactCards = false
                        onLayoutApplied?()
                    } label: {
                        Text("Confortável")
                            .font(.system(size: 10.5, weight: !config.inboxCompactCards ? .semibold : .medium))
                            .foregroundStyle(!config.inboxCompactCards ? .white : .white.opacity(0.55))
                            .padding(.horizontal, 9)
                            .frame(height: 24)
                            .background(Capsule().fill(!config.inboxCompactCards ? Color.white.opacity(0.14) : Color.clear))
                    }
                    .buttonStyle(.plain)

                    Button {
                        config.inboxCompactCards = true
                        onLayoutApplied?()
                    } label: {
                        Text("Compacto")
                            .font(.system(size: 10.5, weight: config.inboxCompactCards ? .semibold : .medium))
                            .foregroundStyle(config.inboxCompactCards ? .white : .white.opacity(0.55))
                            .padding(.horizontal, 9)
                            .frame(height: 24)
                            .background(Capsule().fill(config.inboxCompactCards ? Color.white.opacity(0.14) : Color.clear))
                    }
                    .buttonStyle(.plain)
                }

                Spacer(minLength: 6)

                Toggle("Auto-Hide", isOn: $config.autoHideOnIdle)
                    .toggleStyle(.switch)
                    .controlSize(.mini)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.white.opacity(0.74))
            }

            HStack(spacing: 10) {
                Text("Opacidade")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.white.opacity(0.58))
                Slider(value: $config.opacity, in: 0.25...1.0)
                    .controlSize(.small)
                    .tint(accentColor)
                Text("\(Int((config.opacity * 100).rounded()))%")
                    .font(.system(size: 10.5, design: .monospaced))
                    .foregroundStyle(.white.opacity(0.60))
                    .frame(width: 36, alignment: .trailing)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 11)
        .background(shape.fill(Color.white.opacity(0.04)))
        .overlay(shape.strokeBorder(Color.white.opacity(0.08), lineWidth: 0.7))
    }

    // MARK: - Tab 2: Widgets Flutuantes & Filtros do Inbox

    private var widgetsAndFiltersTab: some View {
        let shape = RoundedRectangle(cornerRadius: 13, style: .continuous)
        let channels = store.distinctChannels.isEmpty
            ? ["deploys", "alerts", "agents", "cloud-security"]
            : store.distinctChannels

        return VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 8) {
                Text("Filtro Global do Ticker")
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.90))
                HStack(spacing: 6) {
                    ForEach(TickerFocusFilter.allCases) { filter in
                        let isSelected = (config.focusFilter == filter)
                        Button {
                            config.focusFilter = filter
                            onLayoutApplied?()
                        } label: {
                            Text(filter.displayName)
                                .font(.system(size: 11.5, weight: isSelected ? .semibold : .medium))
                                .foregroundStyle(isSelected ? Color(red: 0.05, green: 0.06, blue: 0.08) : .white.opacity(0.76))
                                .padding(.horizontal, 12)
                                .frame(height: 28)
                                .background(
                                    Capsule().fill(isSelected ? Color.white.opacity(0.92) : Color.white.opacity(0.06))
                                )
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(shape.fill(Color.white.opacity(0.04)))
            .overlay(shape.strokeBorder(Color.white.opacity(0.08), lineWidth: 0.7))

            VStack(alignment: .leading, spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Criar Widget Flutuante Independente")
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.90))
                    Text("Cada widget pode ser arrastado e redimensionado para qualquer monitor com filtro próprio.")
                        .font(.system(size: 11))
                        .foregroundStyle(.white.opacity(0.48))
                }

                HStack(spacing: 8) {
                    widgetSpawnButton(title: "+ Só Ações", symbol: "bolt.fill", accent: Color(red: 0.98, green: 0.72, blue: 0.26)) {
                        deckStore.addWidget(TickerFloatingWidgetSpec.presetActions(offsetIndex: deckStore.widgets.count))
                        onLayoutApplied?()
                    }
                    widgetSpawnButton(title: "+ Só Críticos", symbol: "exclamationmark.triangle.fill", accent: TickerTheme.breaking) {
                        deckStore.addWidget(TickerFloatingWidgetSpec.presetUrgent(offsetIndex: deckStore.widgets.count))
                        onLayoutApplied?()
                    }
                }

                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(channels, id: \.self) { ch in
                            widgetSpawnButton(title: "+ #\(ch)", symbol: "number", accent: accentColor) {
                                deckStore.addWidget(TickerFloatingWidgetSpec.presetChannel(ch, offsetIndex: deckStore.widgets.count))
                                onLayoutApplied?()
                            }
                        }
                    }
                }
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(shape.fill(Color.white.opacity(0.04)))
            .overlay(shape.strokeBorder(Color.white.opacity(0.08), lineWidth: 0.7))

            VStack(alignment: .leading, spacing: 8) {
                Text("Widgets Ativos (\(deckStore.widgets.count))")
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.90))

                if deckStore.widgets.isEmpty {
                    Text("Nenhum widget flutuante criado ainda — clique em qualquer opção acima para destacar um canal ou fila.")
                        .font(.system(size: 11.5))
                        .foregroundStyle(.white.opacity(0.45))
                        .padding(.vertical, 6)
                } else {
                    ForEach(deckStore.widgets) { widget in
                        activeWidgetRow(widget)
                    }
                }
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(shape.fill(Color.white.opacity(0.04)))
            .overlay(shape.strokeBorder(Color.white.opacity(0.08), lineWidth: 0.7))
        }
    }

    private func activeWidgetRow(_ widget: TickerFloatingWidgetSpec) -> some View {
        let summaryText = widget.filterSummaryChips.isEmpty
            ? "Todos os itens"
            : widget.filterSummaryChips.joined(separator: " · ")
        let dotColor: Color = widget.isVisible ? widget.accentColor : Color.white.opacity(0.25)

        return HStack(spacing: 10) {
            Circle()
                .fill(dotColor)
                .frame(width: 8, height: 8)

            VStack(alignment: .leading, spacing: 2) {
                Text(widget.title)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.white.opacity(widget.isVisible ? 0.94 : 0.45))
                Text(summaryText)
                    .font(.system(size: 10.5))
                    .foregroundStyle(.white.opacity(0.46))
                    .lineLimit(1)
            }

            Spacer()

            Button(widget.isVisible ? "Ocultar" : "Mostrar") {
                deckStore.setVisible(id: widget.id, visible: !widget.isVisible)
                onLayoutApplied?()
            }
            .buttonStyle(.plain)
            .font(.system(size: 11, weight: .medium))
            .foregroundStyle(.white.opacity(0.80))
            .padding(.horizontal, 10)
            .frame(height: 25)
            .background(Capsule().fill(Color.white.opacity(0.08)))

            Button {
                deckStore.removeWidget(id: widget.id)
                onLayoutApplied?()
            } label: {
                Image(systemName: "trash")
                    .font(.system(size: 10.5))
                    .foregroundStyle(.white.opacity(0.55))
                    .frame(width: 26, height: 25)
                    .background(Circle().fill(Color.white.opacity(0.06)))
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.white.opacity(0.045)))
    }

    private func widgetSpawnButton(title: String, symbol: String, accent: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Image(systemName: symbol)
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(accent)
                Text(title)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.90))
            }
            .padding(.horizontal, 11)
            .frame(height: 28)
            .background(Capsule().fill(accent.opacity(0.14)))
            .overlay(Capsule().strokeBorder(accent.opacity(0.36), lineWidth: 0.7))
        }
        .buttonStyle(.plain)
    }

    // MARK: - Tab 3: Urgência, Sons & DND

    private var urgencyTab: some View {
        TickerQuickUrgencyPopover(
            config: config,
            urgencyStore: urgencyStore,
            embeddedInDirector: true,
            onClose: nil
        )
    }

    // MARK: - Actions

    private func selectMode(_ mode: TickerHUDViewMode) {
        if let onSelectViewMode {
            onSelectViewMode(mode)
        } else {
            modeStore.viewMode = mode
            onLayoutApplied?()
        }
    }

    private func runPlanner() {
        let query = instructionText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return }
        isPlanning = true
        lastStatusMessage = nil

        Task { @MainActor in
            let plan = await TickerHUDAssistantEngine.plan(
                instruction: query,
                config: config,
                store: store,
                modeStore: modeStore,
                urgencyStore: urgencyStore
            )
            withAnimation(.easeOut(duration: 0.16)) {
                plannedDraft = plan
                isPlanning = false
            }
        }
    }

    private func applyPlan(_ plan: TickerHUDLayoutPlan) {
        TickerHUDAssistantEngine.apply(
            plan: plan,
            config: config,
            modeStore: modeStore,
            urgencyStore: urgencyStore,
            deckStore: deckStore,
            recordUndo: true
        )
        if let targetMode = plan.viewMode {
            onSelectViewMode?(targetMode)
        }
        withAnimation(.easeOut(duration: 0.16)) {
            plannedDraft = nil
            instructionText = ""
            lastStatusMessage = "Aplicado: \(plan.summary)"
        }
        onLayoutApplied?()
        ToastHUD.shared.show(
            title: "HUD Atualizado",
            subtitle: plan.summary,
            symbolName: "sparkles",
            accent: accentColor
        )
    }

    private func performUndo() {
        guard let snapshot = undoStore.lastSnapshot else { return }
        TickerHUDAssistantEngine.restore(
            snapshot: snapshot,
            config: config,
            modeStore: modeStore,
            urgencyStore: urgencyStore,
            deckStore: deckStore
        )
        undoStore.clear()
        withAnimation(.easeOut(duration: 0.16)) {
            lastStatusMessage = "Layout anterior restaurado."
        }
        onLayoutApplied?()
        ToastHUD.shared.show(
            title: "HUD Restaurado",
            subtitle: "Alteração anterior desfeita",
            symbolName: "arrow.uturn.backward.circle.fill",
            accent: TickerTheme.urgent
        )
    }
}

// MARK: - Miniature Visual Wireframes for Each Ticker View Mode

private struct TickerViewWireframe: View {
    let mode: TickerHUDViewMode
    let accent: Color
    let isActive: Bool

    var body: some View {
        let frameShape = RoundedRectangle(cornerRadius: 8, style: .continuous)
        let primaryFill = isActive ? accent.opacity(0.75) : Color.white.opacity(0.36)
        let subtleFill = Color.white.opacity(isActive ? 0.18 : 0.12)

        ZStack {
            frameShape
                .fill(Color.black.opacity(0.38))
            frameShape
                .strokeBorder(isActive ? accent.opacity(0.45) : Color.white.opacity(0.10), lineWidth: 0.7)

            switch mode {
            case .strip:
                VStack {
                    Capsule()
                        .fill(primaryFill)
                        .frame(width: 52, height: 7)
                        .padding(.top, 8)
                    Spacer()
                }
            case .inboxStack:
                VStack(spacing: 3.5) {
                    RoundedRectangle(cornerRadius: 2.5).fill(primaryFill).frame(width: 28, height: 8)
                    RoundedRectangle(cornerRadius: 2.5).fill(subtleFill).frame(width: 28, height: 8)
                    RoundedRectangle(cornerRadius: 2.5).fill(subtleFill).frame(width: 28, height: 7)
                }
                .frame(maxWidth: .infinity, alignment: .trailing)
                .padding(.trailing, 8)
            case .board:
                HStack(spacing: 3.5) {
                    RoundedRectangle(cornerRadius: 2.5).fill(primaryFill).frame(width: 15, height: 26)
                    RoundedRectangle(cornerRadius: 2.5).fill(subtleFill).frame(width: 15, height: 26)
                    RoundedRectangle(cornerRadius: 2.5).fill(subtleFill).frame(width: 15, height: 26)
                }
            case .focus:
                VStack(spacing: 3) {
                    RoundedRectangle(cornerRadius: 4).fill(primaryFill).frame(width: 38, height: 22)
                    HStack(spacing: 4) {
                        Circle().fill(primaryFill).frame(width: 3, height: 3)
                        Circle().fill(subtleFill).frame(width: 3, height: 3)
                        Circle().fill(subtleFill).frame(width: 3, height: 3)
                    }
                }
            case .calmPill:
                VStack {
                    HStack {
                        Spacer()
                        Capsule()
                            .fill(primaryFill)
                            .frame(width: 24, height: 7)
                            .padding(.top, 8)
                            .padding(.trailing, 8)
                    }
                    Spacer()
                }
            }
        }
    }
}

// MARK: - Quick Urgency, Sound & DND Popover (Direct from HUD 🔔)

@MainActor
public struct TickerQuickUrgencyPopover: View {
    @Bindable var config: TickerConfigStore
    @Bindable var urgencyStore: TickerUrgencyStore
    var embeddedInDirector: Bool
    var onClose: (() -> Void)?

    @State private var showNewRuleForm = false
    @State private var draftName = ""
    @State private var draftKind: TickerUrgencyMatchKind = .template
    @State private var draftValue = ""
    @State private var draftSound: TickerSoundChoice = .glass
    @State private var draftWakeHUD = true

    public init(
        config: TickerConfigStore = .shared,
        urgencyStore: TickerUrgencyStore = .shared,
        embeddedInDirector: Bool = false,
        onClose: (() -> Void)? = nil
    ) {
        self.config = config
        self.urgencyStore = urgencyStore
        self.embeddedInDirector = embeddedInDirector
        self.onClose = onClose
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            headerBar
            dndCard

            if showNewRuleForm {
                newRuleComposer
                    .transition(.opacity.combined(with: .move(edge: .top)))
            }

            if embeddedInDirector {
                VStack(spacing: 6) {
                    ForEach(urgencyStore.rules) { rule in
                        ruleRow(rule)
                    }
                }
            } else {
                ScrollView(.vertical) {
                    VStack(spacing: 6) {
                        ForEach(urgencyStore.rules) { rule in
                            ruleRow(rule)
                        }
                    }
                }
                .frame(maxHeight: 250)
            }

            if !config.mutedChannels.isEmpty {
                mutedChannelsStrip
            }
        }
        .padding(embeddedInDirector ? 0 : 14)
        .frame(width: embeddedInDirector ? nil : 452)
        .frame(maxWidth: embeddedInDirector ? .infinity : nil, alignment: .leading)
    }

    private var headerBar: some View {
        HStack(spacing: 8) {
            Image(systemName: urgencyStore.dndEnabled ? "bell.slash.fill" : "bell.badge.fill")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(urgencyStore.dndEnabled ? TickerTheme.urgent : TickerTheme.accent)

            VStack(alignment: .leading, spacing: 1) {
                Text("Urgência, Sons & DND")
                    .font(.system(size: 13.5, weight: .semibold))
                Text("Ajuste sons e wake por tipo direto do HUD")
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
            }

            Spacer(minLength: 4)

            Button {
                withAnimation(.easeOut(duration: 0.16)) {
                    showNewRuleForm.toggle()
                }
            } label: {
                HStack(spacing: 3.5) {
                    Image(systemName: showNewRuleForm ? "xmark" : "plus")
                        .font(.system(size: 9.5, weight: .bold))
                    Text(showNewRuleForm ? "Fechar" : "Nova Regra")
                        .font(.system(size: 11, weight: .semibold))
                }
                .foregroundStyle(TickerTheme.accent)
                .padding(.horizontal, 9)
                .padding(.vertical, 4.5)
                .background(Capsule().fill(TickerTheme.accent.opacity(0.14)))
            }
            .buttonStyle(.plain)

            if let onClose {
                Button(action: onClose) {
                    Image(systemName: "xmark")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .frame(width: 22, height: 22)
                        .background(Circle().fill(MiniBoxTheme.subtleFill))
                }
                .buttonStyle(.plain)
                .help("Fechar (Esc)")
            }
        }
        .background(TickerHeaderDragArea())
    }

    private var dndCard: some View {
        let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
        return HStack(spacing: 10) {
            Image(systemName: urgencyStore.dndEnabled ? "moon.zzz.fill" : "bell.fill")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(urgencyStore.dndEnabled ? TickerTheme.urgent : MiniBoxTheme.signalGreen)

            VStack(alignment: .leading, spacing: 1.5) {
                Text(urgencyStore.dndEnabled ? "Não Perturbe Ativado" : "Notificações e Sons Ativos")
                    .font(.system(size: 12, weight: .semibold))
                Text(
                    urgencyStore.dndEnabled
                        ? "Todos os sons e wakes automáticos estão silenciados."
                        : "Regras abaixo controlam som e abertura do HUD."
                )
                .font(.system(size: 10.5))
                .foregroundStyle(.secondary)
            }

            Spacer(minLength: 6)

            Toggle("", isOn: $urgencyStore.dndEnabled)
                .toggleStyle(.switch)
                .controlSize(.small)
                .labelsHidden()
        }
        .padding(.horizontal, 11)
        .padding(.vertical, 9)
        .background(
            shape.fill(
                urgencyStore.dndEnabled
                    ? TickerTheme.urgent.opacity(0.12)
                    : MiniBoxTheme.subtleFill
            )
        )
        .overlay(
            shape.strokeBorder(
                urgencyStore.dndEnabled
                    ? TickerTheme.urgent.opacity(0.38)
                    : MiniBoxTheme.hairline,
                lineWidth: 0.85
            )
        )
    }

    private var newRuleComposer: some View {
        let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
        let canAdd = !draftName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && !draftValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty

        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                TextField("Nome (ex: Deploys)", text: $draftName)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: 11.5))

                Picker("", selection: $draftKind) {
                    ForEach(TickerUrgencyMatchKind.allCases) { kind in
                        Text(kind.displayName).tag(kind)
                    }
                }
                .labelsHidden()
                .frame(width: 96)

                TextField("valor", text: $draftValue)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: 11.5, design: .monospaced))
                    .frame(width: 104)
            }

            HStack(spacing: 8) {
                Picker("", selection: $draftSound) {
                    ForEach(TickerSoundChoice.allCases) { choice in
                        Text(choice.displayName).tag(choice)
                    }
                }
                .labelsHidden()
                .frame(width: 112)

                Button {
                    urgencyStore.playSound(draftSound)
                } label: {
                    HStack(spacing: 3) {
                        Text("Testar")
                            .font(.system(size: 10, weight: .semibold))
                        Image(systemName: "play.fill")
                            .font(.system(size: 8.5))
                    }
                    .foregroundStyle(draftSound == .none ? Color.secondary.opacity(0.5) : TickerTheme.accent)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 4)
                    .background(Capsule().fill(MiniBoxTheme.subtleFill))
                }
                .buttonStyle(.plain)
                .disabled(draftSound == .none)

                Toggle("Wake HUD", isOn: $draftWakeHUD)
                    .toggleStyle(.checkbox)
                    .font(.system(size: 11))

                Spacer()

                Button {
                    let rule = TickerUrgencyRule(
                        name: draftName,
                        matchKind: draftKind,
                        matchValue: draftValue,
                        sound: draftSound,
                        wakeHUD: draftWakeHUD,
                        promoteToFocus: draftWakeHUD,
                        isEnabled: true
                    )
                    urgencyStore.addRule(rule)
                    draftName = ""
                    draftValue = ""
                    withAnimation(.easeOut(duration: 0.14)) {
                        showNewRuleForm = false
                    }
                } label: {
                    Text("Adicionar")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(Capsule().fill(canAdd ? TickerTheme.accent : TickerTheme.accent.opacity(0.45)))
                }
                .buttonStyle(.plain)
                .disabled(!canAdd)
            }
        }
        .padding(10)
        .background(shape.fill(TickerTheme.accent.opacity(0.07)))
        .overlay(shape.strokeBorder(TickerTheme.accent.opacity(0.28), lineWidth: 0.85))
    }

    private func ruleRow(_ rule: TickerUrgencyRule) -> some View {
        let shape = RoundedRectangle(cornerRadius: 8, style: .continuous)
        return HStack(spacing: 7) {
            Toggle("", isOn: Binding(
                get: { rule.isEnabled },
                set: { newVal in
                    var updated = rule
                    updated.isEnabled = newVal
                    urgencyStore.updateRule(updated)
                }
            ))
            .toggleStyle(.switch)
            .controlSize(.mini)
            .labelsHidden()

            VStack(alignment: .leading, spacing: 1.5) {
                Text(rule.name)
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(rule.isEnabled ? .primary : .secondary)
                    .lineLimit(1)
                Text("\(rule.matchKind.displayName): \(rule.matchValue)")
                    .font(.system(size: 9.5, weight: .medium, design: .monospaced))
                    .foregroundStyle(TickerTheme.accent)
                    .lineLimit(1)
            }
            .frame(minWidth: 120, alignment: .leading)

            Spacer(minLength: 4)

            Picker("", selection: Binding(
                get: { rule.sound },
                set: { newSound in
                    var updated = rule
                    updated.sound = newSound
                    urgencyStore.updateRule(updated)
                }
            )) {
                ForEach(TickerSoundChoice.allCases) { choice in
                    Text(choice.displayName).tag(choice)
                }
            }
            .labelsHidden()
            .controlSize(.small)
            .frame(width: 96)

            Button {
                urgencyStore.playSound(rule.sound)
            } label: {
                Image(systemName: "play.fill")
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(rule.sound == .none ? Color.secondary.opacity(0.45) : TickerTheme.accent)
                    .frame(width: 22, height: 22)
                    .background(Circle().fill(MiniBoxTheme.subtleFill))
            }
            .buttonStyle(.plain)
            .disabled(rule.sound == .none)
            .help("Testar som '\(rule.sound.displayName)'")

            Button {
                urgencyStore.deleteRule(id: rule.id)
            } label: {
                Image(systemName: "trash")
                    .font(.system(size: 9.5, weight: .medium))
                    .foregroundStyle(MiniBoxTheme.signalRed.opacity(0.85))
                    .frame(width: 22, height: 22)
                    .background(Circle().fill(MiniBoxTheme.subtleFill))
            }
            .buttonStyle(.plain)
            .help("Remover regra")
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 6.5)
        .background(shape.fill(MiniBoxTheme.subtleFill.opacity(0.7)))
        .overlay(shape.strokeBorder(MiniBoxTheme.hairline, lineWidth: 0.65))
        .opacity(rule.isEnabled ? 1.0 : 0.58)
    }

    private var mutedChannelsStrip: some View {
        HStack(spacing: 6) {
            Text("MUTADOS:")
                .font(.system(size: 8.5, weight: .bold, design: .monospaced))
                .foregroundStyle(.secondary)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 5) {
                    ForEach(Array(config.mutedChannels).sorted(), id: \.self) { ch in
                        Button {
                            config.setChannelMuted(ch, muted: false)
                        } label: {
                            HStack(spacing: 3) {
                                Text("#\(ch)")
                                    .font(.system(size: 10, weight: .medium, design: .monospaced))
                                Image(systemName: "xmark")
                                    .font(.system(size: 8, weight: .bold))
                            }
                            .foregroundStyle(TickerTheme.urgent)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 3)
                            .background(Capsule().fill(TickerTheme.urgent.opacity(0.12)))
                        }
                        .buttonStyle(.plain)
                        .help("Desmutar #\(ch)")
                    }
                }
            }
        }
    }
}
