import CryptoKit
import Foundation
import MiniBoxCore
import Observation
import Security
import SwiftUI

// MARK: - Test Environment Helper

enum TickerInteractionRuntime {
    static var isRunningTests: Bool {
        let env = ProcessInfo.processInfo.environment
        let procName = ProcessInfo.processInfo.processName.lowercased()
        return env["XCTestConfigurationFilePath"] != nil
            || env["XCTestBundlePath"] != nil
            || procName.contains("xctest")
            || procName.contains("testing-helper")
            || procName.hasSuffix("packagetests")
    }

    static func stableID(prefix: String, seed: String) -> String {
        var hash: UInt64 = 14_695_981_039_346_656_037
        for byte in seed.utf8 {
            hash ^= UInt64(byte)
            hash = hash &* 1_099_511_628_211
        }
        return "\(prefix)-\(String(hash, radix: 16, uppercase: false))"
    }

    static func slugify(_ raw: String, fallback: String) -> String {
        let folded = raw
            .folding(options: [.diacriticInsensitive, .caseInsensitive], locale: .current)
            .lowercased()
        var out = ""
        var prevDash = false
        for scalar in folded.unicodeScalars {
            if CharacterSet.alphanumerics.contains(scalar) {
                out.unicodeScalars.append(scalar)
                prevDash = false
            } else if !prevDash && !out.isEmpty {
                out.append("_")
                prevDash = true
            }
        }
        let trimmed = out.trimmingCharacters(in: CharacterSet(charactersIn: "_"))
        return trimmed.isEmpty ? fallback : String(trimmed.prefix(40))
    }

    static func iso8601String(from date: Date) -> String {
        ISO8601DateFormatter().string(from: date)
    }

    static func parseBool(_ value: Any?) -> Bool? {
        if let b = value as? Bool { return b }
        if let n = value as? NSNumber { return n.boolValue }
        if let s = value as? String {
            switch s.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
            case "true", "1", "yes", "on": return true
            case "false", "0", "no", "off": return false
            default: return nil
            }
        }
        return nil
    }

    static func parseDouble(_ value: Any?) -> Double? {
        if let d = value as? Double { return d }
        if let i = value as? Int { return Double(i) }
        if let n = value as? NSNumber { return n.doubleValue }
        if let s = value as? String { return Double(s.trimmingCharacters(in: .whitespacesAndNewlines)) }
        return nil
    }

    static func nonEmptyString(_ value: Any?) -> String? {
        guard let raw = value as? String else { return nil }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    static func sanitizeProgress(_ rawValue: Double) -> Double {
        rawValue.isFinite ? min(1.0, max(0.0, rawValue)) : 0.0
    }
}

// MARK: - Declarative Native Widget Blocks

public enum TickerCalloutTone: String, CaseIterable, Codable, Equatable, Sendable {
    case info
    case success
    case warning
    case critical

    public var color: Color {
        switch self {
        case .info: return TickerTheme.accent
        case .success: return MiniBoxTheme.signalGreen
        case .warning: return MiniBoxTheme.signalAmber
        case .critical: return MiniBoxTheme.signalCritical
        }
    }

    public var symbolName: String {
        switch self {
        case .info: return "info.circle.fill"
        case .success: return "checkmark.circle.fill"
        case .warning: return "exclamationmark.triangle.fill"
        case .critical: return "exclamationmark.octagon.fill"
        }
    }

    public static func normalized(from raw: String?) -> TickerCalloutTone {
        guard let raw else { return .info }
        switch raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
        case "success", "ok", "good", "positive", "green":
            return .success
        case "warning", "warn", "caution", "amber", "yellow":
            return .warning
        case "critical", "error", "danger", "alert", "destructive", "red":
            return .critical
        default:
            return .info
        }
    }
}

public struct TickerKeyValueRow: Identifiable, Codable, Equatable, Sendable {
    public var label: String
    public var value: String
    public var badge: String?

    public var id: String { "\(label):\(value):\(badge ?? "")" }

    public init(label: String, value: String, badge: String? = nil) {
        self.label = label.trimmingCharacters(in: .whitespacesAndNewlines)
        self.value = value.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanedBadge = badge?.trimmingCharacters(in: .whitespacesAndNewlines)
        self.badge = (cleanedBadge?.isEmpty == false) ? cleanedBadge : nil
    }

    private enum CodingKeys: String, CodingKey {
        case label, key, name, value, badge
    }

    public init(from decoder: Decoder) throws {
        // Support compact tuple arrays: ["Branch", "main"] or ["Branch", "main", "ok"]
        if var arrayContainer = try? decoder.unkeyedContainer() {
            let first = (try? arrayContainer.decode(String.self)) ?? ""
            let second = (try? arrayContainer.decode(String.self)) ?? ""
            let third = try? arrayContainer.decodeIfPresent(String.self)
            self.init(label: first, value: second, badge: third)
            return
        }
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let rawLabel = try c.decodeIfPresent(String.self, forKey: .label)
            ?? c.decodeIfPresent(String.self, forKey: .key)
            ?? c.decodeIfPresent(String.self, forKey: .name)
            ?? ""
        let rawValue = try c.decodeIfPresent(String.self, forKey: .value) ?? ""
        let rawBadge = try c.decodeIfPresent(String.self, forKey: .badge)
        self.init(label: rawLabel, value: rawValue, badge: rawBadge)
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(label, forKey: .label)
        try c.encode(value, forKey: .value)
        try c.encodeIfPresent(badge, forKey: .badge)
    }

    public static func parse(from any: Any) -> TickerKeyValueRow? {
        if let pair = any as? [Any], pair.count >= 2 {
            let k = String(describing: pair[0]).trimmingCharacters(in: .whitespacesAndNewlines)
            let v = String(describing: pair[1]).trimmingCharacters(in: .whitespacesAndNewlines)
            guard !k.isEmpty || !v.isEmpty else { return nil }
            let badge = pair.count >= 3 ? TickerInteractionRuntime.nonEmptyString(pair[2]) : nil
            return TickerKeyValueRow(label: k, value: v, badge: badge)
        }
        if let dict = any as? [String: Any] {
            let label = TickerInteractionRuntime.nonEmptyString(dict["label"])
                ?? TickerInteractionRuntime.nonEmptyString(dict["key"])
                ?? TickerInteractionRuntime.nonEmptyString(dict["name"])
            let valueStr: String?
            if let s = dict["value"] as? String {
                valueStr = s.trimmingCharacters(in: .whitespacesAndNewlines)
            } else if let n = dict["value"] as? NSNumber {
                valueStr = n.stringValue
            } else {
                valueStr = nil
            }
            guard let label, let valueStr else { return nil }
            let badge = TickerInteractionRuntime.nonEmptyString(dict["badge"])
            return TickerKeyValueRow(label: label, value: valueStr, badge: badge)
        }
        return nil
    }

    public func toDictionary() -> [String: Any] {
        var dict: [String: Any] = [
            "label": label,
            "value": value
        ]
        if let badge { dict["badge"] = badge }
        return dict
    }
}

public struct TickerChecklistItem: Identifiable, Codable, Equatable, Sendable {
    public var id: String
    public var label: String
    public var checked: Bool

    public init(id: String? = nil, label: String, checked: Bool = false) {
        let cleanedLabel = label.trimmingCharacters(in: .whitespacesAndNewlines)
        self.label = cleanedLabel
        let cleanedID = id?.trimmingCharacters(in: .whitespacesAndNewlines)
        if let cleanedID, !cleanedID.isEmpty {
            self.id = cleanedID
        } else {
            self.id = TickerInteractionRuntime.stableID(prefix: "chk", seed: cleanedLabel)
        }
        self.checked = checked
    }

    private enum CodingKeys: String, CodingKey {
        case id, label, text, title, checked, done
    }

    public init(from decoder: Decoder) throws {
        if let single = try? decoder.singleValueContainer(),
           let text = try? single.decode(String.self) {
            self.init(id: nil, label: text, checked: false)
            return
        }
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let rawLabel = try c.decodeIfPresent(String.self, forKey: .label)
            ?? c.decodeIfPresent(String.self, forKey: .text)
            ?? c.decodeIfPresent(String.self, forKey: .title)
            ?? ""
        let rawID = try c.decodeIfPresent(String.self, forKey: .id)
        let rawChecked = try c.decodeIfPresent(Bool.self, forKey: .checked)
            ?? c.decodeIfPresent(Bool.self, forKey: .done)
            ?? false
        self.init(id: rawID, label: rawLabel, checked: rawChecked)
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(label, forKey: .label)
        try c.encode(checked, forKey: .checked)
    }

    public static func parse(from any: Any, index: Int = 0) -> TickerChecklistItem? {
        if let str = TickerInteractionRuntime.nonEmptyString(any) {
            return TickerChecklistItem(
                id: TickerInteractionRuntime.stableID(prefix: "chk", seed: "\(index):\(str)"),
                label: str,
                checked: false
            )
        }
        if let dict = any as? [String: Any] {
            let label = TickerInteractionRuntime.nonEmptyString(dict["label"])
                ?? TickerInteractionRuntime.nonEmptyString(dict["text"])
                ?? TickerInteractionRuntime.nonEmptyString(dict["title"])
            guard let label else { return nil }
            let id = TickerInteractionRuntime.nonEmptyString(dict["id"])
                ?? TickerInteractionRuntime.stableID(prefix: "chk", seed: "\(index):\(label)")
            let checked = TickerInteractionRuntime.parseBool(dict["checked"])
                ?? TickerInteractionRuntime.parseBool(dict["done"])
                ?? false
            return TickerChecklistItem(id: id, label: label, checked: checked)
        }
        return nil
    }

    public func toDictionary() -> [String: Any] {
        [
            "id": id,
            "label": label,
            "checked": checked
        ]
    }
}

public struct TickerChoiceOption: Identifiable, Codable, Equatable, Sendable {
    public var id: String
    public var label: String
    public var detail: String?

    public init(id: String? = nil, label: String, detail: String? = nil) {
        let cleanedLabel = label.trimmingCharacters(in: .whitespacesAndNewlines)
        self.label = cleanedLabel
        let cleanedDetail = detail?.trimmingCharacters(in: .whitespacesAndNewlines)
        self.detail = (cleanedDetail?.isEmpty == false) ? cleanedDetail : nil
        let cleanedID = id?.trimmingCharacters(in: .whitespacesAndNewlines)
        if let cleanedID, !cleanedID.isEmpty {
            self.id = cleanedID
        } else {
            self.id = TickerInteractionRuntime.slugify(
                cleanedLabel,
                fallback: TickerInteractionRuntime.stableID(prefix: "opt", seed: cleanedLabel)
            )
        }
    }

    private enum CodingKeys: String, CodingKey {
        case id, label, title, value, detail, description, subtitle
    }

    public init(from decoder: Decoder) throws {
        if let single = try? decoder.singleValueContainer(),
           let text = try? single.decode(String.self) {
            self.init(id: nil, label: text, detail: nil)
            return
        }
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let rawLabel = try c.decodeIfPresent(String.self, forKey: .label)
            ?? c.decodeIfPresent(String.self, forKey: .title)
            ?? c.decodeIfPresent(String.self, forKey: .value)
            ?? ""
        let rawID = try c.decodeIfPresent(String.self, forKey: .id)
        let rawDetail = try c.decodeIfPresent(String.self, forKey: .detail)
            ?? c.decodeIfPresent(String.self, forKey: .description)
            ?? c.decodeIfPresent(String.self, forKey: .subtitle)
        self.init(id: rawID, label: rawLabel, detail: rawDetail)
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(label, forKey: .label)
        try c.encodeIfPresent(detail, forKey: .detail)
    }

    public static func parse(from any: Any, index: Int = 0) -> TickerChoiceOption? {
        if let str = TickerInteractionRuntime.nonEmptyString(any) {
            let id = TickerInteractionRuntime.slugify(str, fallback: "opt_\(index)")
            return TickerChoiceOption(id: id, label: str, detail: nil)
        }
        if let dict = any as? [String: Any] {
            let label = TickerInteractionRuntime.nonEmptyString(dict["label"])
                ?? TickerInteractionRuntime.nonEmptyString(dict["title"])
                ?? TickerInteractionRuntime.nonEmptyString(dict["value"])
            guard let label else { return nil }
            let id = TickerInteractionRuntime.nonEmptyString(dict["id"])
                ?? TickerInteractionRuntime.slugify(label, fallback: "opt_\(index)")
            let detail = TickerInteractionRuntime.nonEmptyString(dict["detail"])
                ?? TickerInteractionRuntime.nonEmptyString(dict["description"])
                ?? TickerInteractionRuntime.nonEmptyString(dict["subtitle"])
            return TickerChoiceOption(id: id, label: label, detail: detail)
        }
        return nil
    }

    public func toDictionary() -> [String: Any] {
        var dict: [String: Any] = [
            "id": id,
            "label": label
        ]
        if let detail { dict["detail"] = detail }
        return dict
    }
}

public enum TickerWidgetBlock: Codable, Equatable, Sendable, Identifiable {
    case callout(id: String, tone: TickerCalloutTone, title: String?, body: String)
    case keyValue(id: String, title: String?, rows: [TickerKeyValueRow])
    case codeDiff(id: String, title: String?, language: String?, snippet: String)
    case progress(id: String, label: String, value: Double, detail: String?)
    case checklist(id: String, title: String?, items: [TickerChecklistItem])
    case choiceGroup(id: String, title: String?, options: [TickerChoiceOption], multiSelect: Bool)
    case textInput(id: String, label: String?, placeholder: String, multiline: Bool, defaultValue: String?)

    /// A field for the user. The other blocks only show facts.
    var isInput: Bool {
        switch self {
        case .checklist, .choiceGroup, .textInput: true
        case .callout, .keyValue, .codeDiff, .progress: false
        }
    }

    public var id: String {
        switch self {
        case .callout(let id, _, _, _): return id
        case .keyValue(let id, _, _): return id
        case .codeDiff(let id, _, _, _): return id
        case .progress(let id, _, _, _): return id
        case .checklist(let id, _, _): return id
        case .choiceGroup(let id, _, _, _): return id
        case .textInput(let id, _, _, _, _): return id
        }
    }

    public var blockType: String {
        switch self {
        case .callout: return "callout"
        case .keyValue: return "key_value"
        case .codeDiff: return "code_diff"
        case .progress: return "progress"
        case .checklist: return "checklist"
        case .choiceGroup: return "choice_group"
        case .textInput: return "text_input"
        }
    }

    private enum CodingKeys: String, CodingKey {
        case type, id
        case tone, title, body, text, message
        case rows, entries
        case language, lang, snippet, code, diff
        case label, value, percent, detail, subtitle
        case items
        case options, choices, multiSelect, multi_select
        case placeholder, multiline, defaultValue, default_value
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let rawType = (try c.decode(String.self, forKey: .type))
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
        let explicitID = try c.decodeIfPresent(String.self, forKey: .id)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let nonEmptyID = (explicitID?.isEmpty == false) ? explicitID : nil

        switch rawType {
        case "callout", "banner", "note":
            let rawTone = try c.decodeIfPresent(String.self, forKey: .tone)
            let tone = TickerCalloutTone.normalized(from: rawTone)
            let title = try c.decodeIfPresent(String.self, forKey: .title)
            let body = try c.decodeIfPresent(String.self, forKey: .body)
                ?? c.decodeIfPresent(String.self, forKey: .text)
                ?? c.decodeIfPresent(String.self, forKey: .message)
                ?? ""
            let id = nonEmptyID ?? TickerInteractionRuntime.stableID(
                prefix: "callout",
                seed: "\(tone.rawValue)|\(title ?? "")|\(body)"
            )
            self = .callout(id: id, tone: tone, title: title, body: body)

        case "key_value", "keyvalue", "kv", "fields":
            let title = try c.decodeIfPresent(String.self, forKey: .title)
            let rows = try c.decodeIfPresent([TickerKeyValueRow].self, forKey: .rows)
                ?? c.decodeIfPresent([TickerKeyValueRow].self, forKey: .entries)
                ?? []
            let seed = rows.map { "\($0.label)=\($0.value)" }.joined(separator: ";")
            let id = nonEmptyID ?? TickerInteractionRuntime.stableID(
                prefix: "kv",
                seed: "\(title ?? "")|\(seed)"
            )
            self = .keyValue(id: id, title: title, rows: rows)

        case "code_diff", "codediff", "code", "diff":
            let title = try c.decodeIfPresent(String.self, forKey: .title)
            let language = try c.decodeIfPresent(String.self, forKey: .language)
                ?? c.decodeIfPresent(String.self, forKey: .lang)
            let snippet = try c.decodeIfPresent(String.self, forKey: .snippet)
                ?? c.decodeIfPresent(String.self, forKey: .code)
                ?? c.decodeIfPresent(String.self, forKey: .diff)
                ?? c.decodeIfPresent(String.self, forKey: .body)
                ?? ""
            let id = nonEmptyID ?? TickerInteractionRuntime.stableID(
                prefix: "diff",
                seed: "\(title ?? "")|\(language ?? "")|\(snippet.prefix(120))"
            )
            self = .codeDiff(id: id, title: title, language: language, snippet: snippet)

        case "progress", "meter", "bar":
            let label = try c.decodeIfPresent(String.self, forKey: .label)
                ?? c.decodeIfPresent(String.self, forKey: .title)
                ?? "Progress"
            let rawValue: Double
            if let v = try c.decodeIfPresent(Double.self, forKey: .value) {
                rawValue = v
            } else if let pct = try c.decodeIfPresent(Double.self, forKey: .percent) {
                rawValue = pct / 100.0
            } else {
                rawValue = 0.0
            }
            let clamped = TickerInteractionRuntime.sanitizeProgress(rawValue)
            let detail = try c.decodeIfPresent(String.self, forKey: .detail)
                ?? c.decodeIfPresent(String.self, forKey: .subtitle)
            let id = nonEmptyID ?? TickerInteractionRuntime.stableID(
                prefix: "progress",
                seed: "\(label)|\(detail ?? "")"
            )
            self = .progress(id: id, label: label, value: clamped, detail: detail)

        case "checklist", "tasks", "todos":
            let title = try c.decodeIfPresent(String.self, forKey: .title)
                ?? c.decodeIfPresent(String.self, forKey: .label)
            let items = try c.decodeIfPresent([TickerChecklistItem].self, forKey: .items) ?? []
            let seed = items.map(\.id).joined(separator: ",")
            let id = nonEmptyID ?? TickerInteractionRuntime.stableID(
                prefix: "checklist",
                seed: "\(title ?? "")|\(seed)"
            )
            self = .checklist(id: id, title: title, items: items)

        case "choice_group", "choicegroup", "choices", "select", "radio":
            let title = try c.decodeIfPresent(String.self, forKey: .title)
                ?? c.decodeIfPresent(String.self, forKey: .label)
            let options = try c.decodeIfPresent([TickerChoiceOption].self, forKey: .options)
                ?? c.decodeIfPresent([TickerChoiceOption].self, forKey: .choices)
                ?? []
            let multi = try c.decodeIfPresent(Bool.self, forKey: .multi_select)
                ?? c.decodeIfPresent(Bool.self, forKey: .multiSelect)
                ?? false
            let seed = options.map(\.id).joined(separator: ",")
            let id = nonEmptyID ?? TickerInteractionRuntime.stableID(
                prefix: "choice",
                seed: "\(title ?? "")|\(seed)"
            )
            self = .choiceGroup(id: id, title: title, options: options, multiSelect: multi)

        case "text_input", "textinput", "input", "textarea":
            let label = try c.decodeIfPresent(String.self, forKey: .label)
                ?? c.decodeIfPresent(String.self, forKey: .title)
            let placeholder = try c.decodeIfPresent(String.self, forKey: .placeholder) ?? "Enter response…"
            let multiline = try c.decodeIfPresent(Bool.self, forKey: .multiline) ?? false
            let defaultValue = try c.decodeIfPresent(String.self, forKey: .default_value)
                ?? c.decodeIfPresent(String.self, forKey: .defaultValue)
            let id = nonEmptyID ?? TickerInteractionRuntime.stableID(
                prefix: "input",
                seed: "\(label ?? "")|\(placeholder)"
            )
            self = .textInput(
                id: id,
                label: label,
                placeholder: placeholder,
                multiline: multiline,
                defaultValue: defaultValue
            )

        default:
            throw DecodingError.dataCorruptedError(
                forKey: .type,
                in: c,
                debugDescription: "Unsupported TickerWidgetBlock type '\(rawType)'"
            )
        }
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(blockType, forKey: .type)
        try c.encode(id, forKey: .id)
        switch self {
        case .callout(_, let tone, let title, let body):
            try c.encode(tone, forKey: .tone)
            try c.encodeIfPresent(title, forKey: .title)
            try c.encode(body, forKey: .body)
        case .keyValue(_, let title, let rows):
            try c.encodeIfPresent(title, forKey: .title)
            try c.encode(rows, forKey: .rows)
        case .codeDiff(_, let title, let language, let snippet):
            try c.encodeIfPresent(title, forKey: .title)
            try c.encodeIfPresent(language, forKey: .language)
            try c.encode(snippet, forKey: .snippet)
        case .progress(_, let label, let value, let detail):
            try c.encode(label, forKey: .label)
            try c.encode(TickerInteractionRuntime.sanitizeProgress(value), forKey: .value)
            try c.encodeIfPresent(detail, forKey: .detail)
        case .checklist(_, let title, let items):
            try c.encodeIfPresent(title, forKey: .title)
            try c.encode(items, forKey: .items)
        case .choiceGroup(_, let title, let options, let multiSelect):
            try c.encodeIfPresent(title, forKey: .title)
            try c.encode(options, forKey: .options)
            try c.encode(multiSelect, forKey: .multi_select)
        case .textInput(_, let label, let placeholder, let multiline, let defaultValue):
            try c.encodeIfPresent(label, forKey: .label)
            try c.encode(placeholder, forKey: .placeholder)
            try c.encode(multiline, forKey: .multiline)
            try c.encodeIfPresent(defaultValue, forKey: .default_value)
        }
    }

    public static func parse(from dict: [String: Any]) -> TickerWidgetBlock? {
        guard let rawType = TickerInteractionRuntime.nonEmptyString(dict["type"])?.lowercased() else {
            return nil
        }
        let explicitID = TickerInteractionRuntime.nonEmptyString(dict["id"])

        switch rawType {
        case "callout", "banner", "note":
            let tone = TickerCalloutTone.normalized(from: dict["tone"] as? String)
            let title = TickerInteractionRuntime.nonEmptyString(dict["title"])
            let body = TickerInteractionRuntime.nonEmptyString(dict["body"])
                ?? TickerInteractionRuntime.nonEmptyString(dict["text"])
                ?? TickerInteractionRuntime.nonEmptyString(dict["message"])
            guard let body else { return nil }
            let id = explicitID ?? TickerInteractionRuntime.stableID(
                prefix: "callout",
                seed: "\(tone.rawValue)|\(title ?? "")|\(body)"
            )
            return .callout(id: id, tone: tone, title: title, body: body)

        case "key_value", "keyvalue", "kv", "fields":
            let title = TickerInteractionRuntime.nonEmptyString(dict["title"])
            let rawRows = (dict["rows"] as? [Any]) ?? (dict["entries"] as? [Any]) ?? []
            var rows = rawRows.compactMap(TickerKeyValueRow.parse(from:))
            if rows.isEmpty, let rowMap = dict["rows"] as? [String: Any] {
                rows = rowMap.keys.sorted().map { key in
                    TickerKeyValueRow(label: key, value: String(describing: rowMap[key] ?? ""))
                }
            }
            guard !rows.isEmpty else { return nil }
            let seed = rows.map { "\($0.label)=\($0.value)" }.joined(separator: ";")
            let id = explicitID ?? TickerInteractionRuntime.stableID(prefix: "kv", seed: "\(title ?? "")|\(seed)")
            return .keyValue(id: id, title: title, rows: rows)

        case "code_diff", "codediff", "code", "diff":
            let title = TickerInteractionRuntime.nonEmptyString(dict["title"])
            let language = TickerInteractionRuntime.nonEmptyString(dict["language"])
                ?? TickerInteractionRuntime.nonEmptyString(dict["lang"])
            let snippet = (dict["snippet"] as? String)
                ?? (dict["code"] as? String)
                ?? (dict["diff"] as? String)
                ?? (dict["body"] as? String)
            guard let snippet, !snippet.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                return nil
            }
            let id = explicitID ?? TickerInteractionRuntime.stableID(
                prefix: "diff",
                seed: "\(title ?? "")|\(language ?? "")|\(snippet.prefix(120))"
            )
            return .codeDiff(id: id, title: title, language: language, snippet: snippet)

        case "progress", "meter", "bar":
            let label = TickerInteractionRuntime.nonEmptyString(dict["label"])
                ?? TickerInteractionRuntime.nonEmptyString(dict["title"])
                ?? "Progress"
            let rawValue: Double
            if let v = TickerInteractionRuntime.parseDouble(dict["value"]) {
                rawValue = v
            } else if let pct = TickerInteractionRuntime.parseDouble(dict["percent"]) {
                rawValue = pct / 100.0
            } else {
                rawValue = 0.0
            }
            let clamped = TickerInteractionRuntime.sanitizeProgress(rawValue)
            let detail = TickerInteractionRuntime.nonEmptyString(dict["detail"])
                ?? TickerInteractionRuntime.nonEmptyString(dict["subtitle"])
            let id = explicitID ?? TickerInteractionRuntime.stableID(
                prefix: "progress",
                seed: "\(label)|\(detail ?? "")"
            )
            return .progress(id: id, label: label, value: clamped, detail: detail)

        case "checklist", "tasks", "todos":
            let title = TickerInteractionRuntime.nonEmptyString(dict["title"])
                ?? TickerInteractionRuntime.nonEmptyString(dict["label"])
            let rawItems = (dict["items"] as? [Any]) ?? []
            let items = rawItems.enumerated().compactMap { idx, element in
                TickerChecklistItem.parse(from: element, index: idx)
            }
            guard !items.isEmpty else { return nil }
            let seed = items.map(\.id).joined(separator: ",")
            let id = explicitID ?? TickerInteractionRuntime.stableID(
                prefix: "checklist",
                seed: "\(title ?? "")|\(seed)"
            )
            return .checklist(id: id, title: title, items: items)

        case "choice_group", "choicegroup", "choices", "select", "radio":
            let title = TickerInteractionRuntime.nonEmptyString(dict["title"])
                ?? TickerInteractionRuntime.nonEmptyString(dict["label"])
            let rawOptions = (dict["options"] as? [Any]) ?? (dict["choices"] as? [Any]) ?? []
            let options = rawOptions.enumerated().compactMap { idx, element in
                TickerChoiceOption.parse(from: element, index: idx)
            }
            guard !options.isEmpty else { return nil }
            let multi = TickerInteractionRuntime.parseBool(dict["multi_select"])
                ?? TickerInteractionRuntime.parseBool(dict["multiSelect"])
                ?? false
            let seed = options.map(\.id).joined(separator: ",")
            let id = explicitID ?? TickerInteractionRuntime.stableID(
                prefix: "choice",
                seed: "\(title ?? "")|\(seed)"
            )
            return .choiceGroup(id: id, title: title, options: options, multiSelect: multi)

        case "text_input", "textinput", "input", "textarea":
            let label = TickerInteractionRuntime.nonEmptyString(dict["label"])
                ?? TickerInteractionRuntime.nonEmptyString(dict["title"])
            let placeholder = TickerInteractionRuntime.nonEmptyString(dict["placeholder"]) ?? "Enter response…"
            let multiline = TickerInteractionRuntime.parseBool(dict["multiline"]) ?? false
            let defaultValue = TickerInteractionRuntime.nonEmptyString(dict["default_value"])
                ?? TickerInteractionRuntime.nonEmptyString(dict["defaultValue"])
            let id = explicitID ?? TickerInteractionRuntime.stableID(
                prefix: "input",
                seed: "\(label ?? "")|\(placeholder)"
            )
            return .textInput(
                id: id,
                label: label,
                placeholder: placeholder,
                multiline: multiline,
                defaultValue: defaultValue
            )

        default:
            return nil
        }
    }

    public static func parseArray(from raw: Any?) -> [TickerWidgetBlock] {
        guard let arr = raw as? [[String: Any]] else {
            if let anyArr = raw as? [Any] {
                return anyArr.compactMap { ($0 as? [String: Any]).flatMap(Self.parse(from:)) }
            }
            return []
        }
        return arr.compactMap(Self.parse(from:))
    }

    public func toDictionary() -> [String: Any] {
        var dict: [String: Any] = [
            "type": blockType,
            "id": id
        ]
        switch self {
        case .callout(_, let tone, let title, let body):
            dict["tone"] = tone.rawValue
            if let title { dict["title"] = title }
            dict["body"] = body
        case .keyValue(_, let title, let rows):
            if let title { dict["title"] = title }
            dict["rows"] = rows.map { $0.toDictionary() }
        case .codeDiff(_, let title, let language, let snippet):
            if let title { dict["title"] = title }
            if let language { dict["language"] = language }
            dict["snippet"] = snippet
        case .progress(_, let label, let value, let detail):
            dict["label"] = label
            dict["value"] = TickerInteractionRuntime.sanitizeProgress(value)
            if let detail { dict["detail"] = detail }
        case .checklist(_, let title, let items):
            if let title { dict["title"] = title }
            dict["items"] = items.map { $0.toDictionary() }
        case .choiceGroup(_, let title, let options, let multiSelect):
            if let title { dict["title"] = title }
            dict["options"] = options.map { $0.toDictionary() }
            dict["multi_select"] = multiSelect
        case .textInput(_, let label, let placeholder, let multiline, let defaultValue):
            if let label { dict["label"] = label }
            dict["placeholder"] = placeholder
            dict["multiline"] = multiline
            if let defaultValue { dict["default_value"] = defaultValue }
        }
        return dict
    }
}

// MARK: - Interactive Action & Response Models

public enum TickerActionStyle: String, CaseIterable, Codable, Equatable, Sendable {
    case primary
    case secondary
    case destructive

    public static func normalized(from raw: String?) -> TickerActionStyle {
        guard let raw else { return .secondary }
        switch raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
        case "primary", "default", "confirm", "approve", "accent":
            return .primary
        case "destructive", "danger", "delete", "reject", "critical":
            return .destructive
        default:
            return .secondary
        }
    }
}

public struct TickerCardAction: Identifiable, Codable, Equatable, Sendable {
    public var id: String
    public var label: String
    public var symbol: String?
    public var style: TickerActionStyle
    public var hotkey: String?
    public var requiresInput: Bool
    public var requiresConfirmation: Bool
    public var closesCard: Bool

    public init(
        id: String,
        label: String,
        symbol: String? = nil,
        style: TickerActionStyle = .secondary,
        hotkey: String? = nil,
        requiresInput: Bool = false,
        requiresConfirmation: Bool = false,
        closesCard: Bool = true
    ) {
        let cleanedLabel = label.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanedID = id.trimmingCharacters(in: .whitespacesAndNewlines)
        self.id = cleanedID.isEmpty
            ? TickerInteractionRuntime.slugify(cleanedLabel, fallback: "action")
            : cleanedID
        self.label = cleanedLabel.isEmpty ? self.id : cleanedLabel
        let cleanedSymbol = symbol?.trimmingCharacters(in: .whitespacesAndNewlines)
        self.symbol = (cleanedSymbol?.isEmpty == false) ? cleanedSymbol : nil
        self.style = style
        let cleanedHotkey = hotkey?.trimmingCharacters(in: .whitespacesAndNewlines)
        self.hotkey = (cleanedHotkey?.isEmpty == false) ? String(cleanedHotkey!.prefix(2)) : nil
        self.requiresInput = requiresInput
        self.requiresConfirmation = requiresConfirmation
        self.closesCard = closesCard
    }

    private enum CodingKeys: String, CodingKey {
        case id, label, title, symbol, icon, style, hotkey
        case requiresInput, requires_input
        case requiresConfirmation, requires_confirmation
        case closesCard, closes_card
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let label = try c.decodeIfPresent(String.self, forKey: .label)
            ?? c.decodeIfPresent(String.self, forKey: .title)
            ?? ""
        let rawID = try c.decodeIfPresent(String.self, forKey: .id) ?? ""
        let symbol = try c.decodeIfPresent(String.self, forKey: .symbol)
            ?? c.decodeIfPresent(String.self, forKey: .icon)
        let rawStyle = try c.decodeIfPresent(String.self, forKey: .style)
        let hotkey = try c.decodeIfPresent(String.self, forKey: .hotkey)
        let requiresInput = try c.decodeIfPresent(Bool.self, forKey: .requires_input)
            ?? c.decodeIfPresent(Bool.self, forKey: .requiresInput)
            ?? false
        let requiresConfirmation = try c.decodeIfPresent(Bool.self, forKey: .requires_confirmation)
            ?? c.decodeIfPresent(Bool.self, forKey: .requiresConfirmation)
            ?? false
        let closesCard = try c.decodeIfPresent(Bool.self, forKey: .closes_card)
            ?? c.decodeIfPresent(Bool.self, forKey: .closesCard)
            ?? true
        self.init(
            id: rawID,
            label: label,
            symbol: symbol,
            style: TickerActionStyle.normalized(from: rawStyle),
            hotkey: hotkey,
            requiresInput: requiresInput,
            requiresConfirmation: requiresConfirmation,
            closesCard: closesCard
        )
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(label, forKey: .label)
        try c.encodeIfPresent(symbol, forKey: .symbol)
        try c.encode(style, forKey: .style)
        try c.encodeIfPresent(hotkey, forKey: .hotkey)
        try c.encode(requiresInput, forKey: .requires_input)
        if requiresConfirmation {
            try c.encode(requiresConfirmation, forKey: .requires_confirmation)
        }
        try c.encode(closesCard, forKey: .closes_card)
    }

    public static func parse(from dict: [String: Any]) -> TickerCardAction? {
        let label = TickerInteractionRuntime.nonEmptyString(dict["label"])
            ?? TickerInteractionRuntime.nonEmptyString(dict["title"])
        let rawID = TickerInteractionRuntime.nonEmptyString(dict["id"])
        guard let effectiveLabel = label ?? rawID else { return nil }
        let id = rawID ?? TickerInteractionRuntime.slugify(effectiveLabel, fallback: "action")
        let symbol = TickerInteractionRuntime.nonEmptyString(dict["symbol"])
            ?? TickerInteractionRuntime.nonEmptyString(dict["icon"])
        let style = TickerActionStyle.normalized(from: dict["style"] as? String)
        let hotkey = TickerInteractionRuntime.nonEmptyString(dict["hotkey"])
        let requiresInput = TickerInteractionRuntime.parseBool(dict["requires_input"])
            ?? TickerInteractionRuntime.parseBool(dict["requiresInput"])
            ?? false
        let requiresConfirmation = TickerInteractionRuntime.parseBool(dict["requires_confirmation"])
            ?? TickerInteractionRuntime.parseBool(dict["requiresConfirmation"])
            ?? false
        let closesCard = TickerInteractionRuntime.parseBool(dict["closes_card"])
            ?? TickerInteractionRuntime.parseBool(dict["closesCard"])
            ?? true
        return TickerCardAction(
            id: id,
            label: effectiveLabel,
            symbol: symbol,
            style: style,
            hotkey: hotkey,
            requiresInput: requiresInput,
            requiresConfirmation: requiresConfirmation,
            closesCard: closesCard
        )
    }

    public static func parseArray(from raw: Any?) -> [TickerCardAction] {
        guard let anyArr = raw as? [Any] else { return [] }
        return anyArr.enumerated().compactMap { idx, element in
            if let str = TickerInteractionRuntime.nonEmptyString(element) {
                let id = TickerInteractionRuntime.slugify(str, fallback: "action_\(idx + 1)")
                let style: TickerActionStyle = idx == 0 ? .primary : .secondary
                return TickerCardAction(id: id, label: str, style: style, hotkey: idx < 9 ? "\(idx + 1)" : nil)
            }
            if let dict = element as? [String: Any] {
                return Self.parse(from: dict)
            }
            return nil
        }
    }

    public func toDictionary() -> [String: Any] {
        var dict: [String: Any] = [
            "id": id,
            "label": label,
            "style": style.rawValue,
            "requires_input": requiresInput,
            "closes_card": closesCard
        ]
        if let symbol { dict["symbol"] = symbol }
        if let hotkey { dict["hotkey"] = hotkey }
        return dict
    }
}

public struct TickerCardInputSpec: Codable, Equatable, Sendable {
    public var placeholder: String
    public var multiline: Bool
    public var submitLabel: String?

    public init(
        placeholder: String = "Add a note or response…",
        multiline: Bool = false,
        submitLabel: String? = nil
    ) {
        let cleaned = placeholder.trimmingCharacters(in: .whitespacesAndNewlines)
        self.placeholder = cleaned.isEmpty ? "Add a note or response…" : cleaned
        self.multiline = multiline
        let cleanedSubmit = submitLabel?.trimmingCharacters(in: .whitespacesAndNewlines)
        self.submitLabel = (cleanedSubmit?.isEmpty == false) ? cleanedSubmit : nil
    }

    private enum CodingKeys: String, CodingKey {
        case placeholder, multiline, submitLabel, submit_label
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let placeholder = try c.decodeIfPresent(String.self, forKey: .placeholder) ?? "Add a note or response…"
        let multiline = try c.decodeIfPresent(Bool.self, forKey: .multiline) ?? false
        let submitLabel = try c.decodeIfPresent(String.self, forKey: .submit_label)
            ?? c.decodeIfPresent(String.self, forKey: .submitLabel)
        self.init(placeholder: placeholder, multiline: multiline, submitLabel: submitLabel)
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(placeholder, forKey: .placeholder)
        try c.encode(multiline, forKey: .multiline)
        try c.encodeIfPresent(submitLabel, forKey: .submit_label)
    }

    public static func parse(from dict: [String: Any]) -> TickerCardInputSpec? {
        let placeholder = TickerInteractionRuntime.nonEmptyString(dict["placeholder"]) ?? "Add a note or response…"
        let multiline = TickerInteractionRuntime.parseBool(dict["multiline"]) ?? false
        let submitLabel = TickerInteractionRuntime.nonEmptyString(dict["submit_label"])
            ?? TickerInteractionRuntime.nonEmptyString(dict["submitLabel"])
        return TickerCardInputSpec(placeholder: placeholder, multiline: multiline, submitLabel: submitLabel)
    }

    public func toDictionary() -> [String: Any] {
        var dict: [String: Any] = [
            "placeholder": placeholder,
            "multiline": multiline
        ]
        if let submitLabel { dict["submit_label"] = submitLabel }
        return dict
    }
}

public enum TickerInteractionStatus: String, CaseIterable, Codable, Equatable, Sendable {
    case pending
    case viewed
    case responded
    case expired
    case cancelled

    public var isOpen: Bool {
        self == .pending || self == .viewed
    }

    public var isTerminal: Bool {
        !isOpen
    }

    public var displayName: String {
        switch self {
        case .pending: return "Pending"
        case .viewed: return "Viewed"
        case .responded: return "Responded"
        case .expired: return "Expired"
        case .cancelled: return "Cancelled"
        }
    }
}

extension TickerCardAction {
    /// Every local card accepts this answer, even when the agent did not offer it. It never counts as an approval.
    static let needMoreContext = TickerCardAction(id: "need_more_context", label: "Pedir contexto", closesCard: false)
    /// Sends the answers to decisions MiniBox read from the agent's prose. Accepted only with those answers.
    static let convertedDecisions = TickerCardAction(id: "submit_decisions", label: "Enviar decisões", style: .primary)
}

extension TickerInteractionState {
    func action(id: String) -> TickerCardAction? {
        actions.first { $0.id == id } ?? (id == TickerCardAction.needMoreContext.id ? .needMoreContext : nil)
    }
}

public struct TickerUserResponse: Identifiable, Codable, Equatable, Sendable {
    var asksForContext: Bool { actionID == TickerCardAction.needMoreContext.id }
    public let id: UUID
    public let actionID: String
    public let actionLabel: String
    public let inputText: String?
    public let formValues: [String: String]
    public let checkedIDs: [String: [String]]
    public let selectedChoices: [String: [String]]
    public let selectedVariantID: String?
    public let visualPins: [TickerParsedVisualPin]
    public let decisionAnswers: [String: TickerDecisionItemAnswer]
    /// Set only when MiniBox turned the agent's prose decisions into a sheet: `converted_from_text` for the agent.
    public let convertedDecisions: [TickerConvertedDecision]
    public let respondedAt: Date
    public let responder: String
    public let responderKind: String

    public init(
        id: UUID = UUID(),
        actionID: String,
        actionLabel: String,
        inputText: String? = nil,
        formValues: [String: String] = [:],
        checkedIDs: [String: [String]] = [:],
        selectedChoices: [String: [String]] = [:],
        selectedVariantID: String? = nil,
        visualPins: [TickerParsedVisualPin] = [],
        decisionAnswers: [String: TickerDecisionItemAnswer] = [:],
        convertedDecisions: [TickerConvertedDecision] = [],
        respondedAt: Date = Date(),
        responder: String = "Tiago",
        responderKind: String = "human"
    ) {
        self.id = id
        self.actionID = actionID.trimmingCharacters(in: .whitespacesAndNewlines)
        self.actionLabel = actionLabel.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanedInput = inputText?.trimmingCharacters(in: .whitespacesAndNewlines)
        self.inputText = (cleanedInput?.isEmpty == false) ? cleanedInput : nil
        self.formValues = formValues
        self.checkedIDs = checkedIDs
        self.selectedChoices = selectedChoices
        let cleanedVariant = selectedVariantID?.trimmingCharacters(in: .whitespacesAndNewlines)
        self.selectedVariantID = (cleanedVariant?.isEmpty == false) ? cleanedVariant : nil
        self.visualPins = visualPins
        self.decisionAnswers = decisionAnswers
        self.convertedDecisions = convertedDecisions
        self.respondedAt = respondedAt
        let cleanedResponder = responder.trimmingCharacters(in: .whitespacesAndNewlines)
        self.responderKind = responderKind
        self.responder = cleanedResponder.isEmpty ? "Tiago" : cleanedResponder
    }

    private enum CodingKeys: String, CodingKey {
        case id, actionID, actionLabel, inputText, formValues, checkedIDs, selectedChoices
        case selectedVariantID, visualPins, decisionAnswers, convertedDecisions
        case respondedAt, responder, responderKind
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        self.actionID = try c.decode(String.self, forKey: .actionID)
        self.actionLabel = try c.decodeIfPresent(String.self, forKey: .actionLabel) ?? actionID
        self.inputText = try c.decodeIfPresent(String.self, forKey: .inputText)
        self.formValues = try c.decodeIfPresent([String: String].self, forKey: .formValues) ?? [:]
        self.checkedIDs = try c.decodeIfPresent([String: [String]].self, forKey: .checkedIDs) ?? [:]
        self.selectedChoices = try c.decodeIfPresent([String: [String]].self, forKey: .selectedChoices) ?? [:]
        self.selectedVariantID = try c.decodeIfPresent(String.self, forKey: .selectedVariantID)
        self.visualPins = try c.decodeIfPresent([TickerParsedVisualPin].self, forKey: .visualPins) ?? []
        self.decisionAnswers = try c.decodeIfPresent([String: TickerDecisionItemAnswer].self, forKey: .decisionAnswers) ?? [:]
        self.convertedDecisions = try c.decodeIfPresent([TickerConvertedDecision].self, forKey: .convertedDecisions) ?? []
        self.respondedAt = try c.decodeIfPresent(Date.self, forKey: .respondedAt) ?? Date()
        self.responder = try c.decodeIfPresent(String.self, forKey: .responder) ?? "Tiago"
        self.responderKind = try c.decodeIfPresent(String.self, forKey: .responderKind) ?? "human"
    }

    public func toDictionary() -> [String: Any] {
        var dict: [String: Any] = [
            "id": id.uuidString,
            "action_id": actionID,
            "action_label": actionLabel,
            "form_values": formValues,
            "checked_ids": checkedIDs,
            "selected_choices": selectedChoices,
            "responded_at": TickerInteractionRuntime.iso8601String(from: respondedAt),
            "responder": responder,
            "responder_kind": responderKind
        ]
        if let inputText { dict["input_text"] = inputText }
        if let selectedVariantID { dict["selected_variant_id"] = selectedVariantID }
        if !visualPins.isEmpty {
            dict["visual_pins"] = visualPins.map { $0.toDictionary() }
        }
        if !decisionAnswers.isEmpty {
            dict["decision_answers"] = TickerDecisionSheetIngestion.serializeAnswers(decisionAnswers)
        }
        if !convertedDecisions.isEmpty {
            dict["converted_from_text"] = true
            dict["converted_decisions"] = convertedDecisions.map { $0.toDictionary() }
        }
        return dict
    }
}

public enum TickerAgentReceiptPhase: String, CaseIterable, Codable, Equatable, Sendable {
    case received
    case completed
    case failed

    public nonisolated static func normalized(from raw: String?) -> TickerAgentReceiptPhase? {
        guard let raw else { return nil }
        switch raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
        case "received":
            return .received
        case "completed":
            return .completed
        case "failed":
            return .failed
        default:
            return nil
        }
    }
}

public struct TickerAgentReceipt: Codable, Equatable, Sendable {
    public let phase: TickerAgentReceiptPhase
    public var declaredByAgent: Bool
    var hasExplicitDeclaration: Bool

    func allows(_ next: TickerAgentReceiptPhase) -> Bool {
        phase == .received || phase == next
    }
    public let detail: String?
    public let updatedAt: Date

    public static func == (lhs: TickerAgentReceipt, rhs: TickerAgentReceipt) -> Bool {
        lhs.phase == rhs.phase
            && lhs.declaredByAgent == rhs.declaredByAgent
            && lhs.detail == rhs.detail
            && lhs.updatedAt == rhs.updatedAt
    }

    public init(
        phase: TickerAgentReceiptPhase,
        declaredByAgent: Bool = false,
        detail: String? = nil,
        updatedAt: Date = Date()
    ) {
        self.phase = phase
        self.declaredByAgent = declaredByAgent
        self.hasExplicitDeclaration = true
        let cleaned = detail?.trimmingCharacters(in: .whitespacesAndNewlines)
        self.detail = (cleaned?.isEmpty == false) ? cleaned : nil
        self.updatedAt = updatedAt
    }

    private enum CodingKeys: String, CodingKey {
        case phase, declaredByAgent, detail, updatedAt, updated_at
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.phase = try c.decode(TickerAgentReceiptPhase.self, forKey: .phase)
        let explicitDeclared = try c.decodeIfPresent(Bool.self, forKey: .declaredByAgent)
        self.hasExplicitDeclaration = explicitDeclared != nil
        self.declaredByAgent = explicitDeclared ?? false
        let rawDetail = try c.decodeIfPresent(String.self, forKey: .detail)
        let cleaned = rawDetail?.trimmingCharacters(in: .whitespacesAndNewlines)
        self.detail = (cleaned?.isEmpty == false) ? cleaned : nil
        self.updatedAt = try c.decodeIfPresent(Date.self, forKey: .updatedAt)
            ?? c.decodeIfPresent(Date.self, forKey: .updated_at)
            ?? Date()
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(phase, forKey: .phase)
        try c.encode(declaredByAgent, forKey: .declaredByAgent)
        try c.encodeIfPresent(detail, forKey: .detail)
        try c.encode(updatedAt, forKey: .updatedAt)
    }

    public func toDictionary() -> [String: Any] {
        var dict: [String: Any] = [
            "phase": phase.rawValue,
            "declared_by_agent": declaredByAgent,
            "updated_at": TickerInteractionRuntime.iso8601String(from: updatedAt)
        ]
        if let detail { dict["detail"] = detail }
        return dict
    }
}

public enum TickerThreadRole: String, Codable, Equatable, Sendable {
    case agent
    case human
}

public struct TickerThreadMessage: Identifiable, Codable, Equatable, Sendable {
    public let id: UUID
    public let role: TickerThreadRole
    public let author: String
    public let text: String
    public let actionLabel: String?
    public let timestamp: Date

    public init(
        id: UUID = UUID(),
        role: TickerThreadRole,
        author: String,
        text: String,
        actionLabel: String? = nil,
        timestamp: Date = Date()
    ) {
        self.id = id
        self.role = role
        let cleanAuthor = author.trimmingCharacters(in: .whitespacesAndNewlines)
        self.author = cleanAuthor.isEmpty ? (role == .human ? "Tiago" : "Agente") : cleanAuthor
        self.text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanLabel = actionLabel?.trimmingCharacters(in: .whitespacesAndNewlines)
        self.actionLabel = (cleanLabel?.isEmpty == false) ? cleanLabel : nil
        self.timestamp = timestamp
    }

    public func toDictionary() -> [String: Any] {
        var dict: [String: Any] = [
            "id": id.uuidString,
            "role": role.rawValue,
            "author": author,
            "text": text,
            "timestamp": TickerInteractionRuntime.iso8601String(from: timestamp)
        ]
        if let actionLabel { dict["action_label"] = actionLabel }
        return dict
    }
}

public struct TickerReplyIdempotencyRecord: Codable, Equatable, Sendable {
    public let payloadHash: String
    public let resolved: Bool
    public let status: TickerInteractionStatus
    public let turnCount: Int

    public init(
        payloadHash: String,
        resolved: Bool,
        status: TickerInteractionStatus,
        turnCount: Int
    ) {
        self.payloadHash = payloadHash
        self.resolved = resolved
        self.status = status
        self.turnCount = turnCount
    }
}

public struct TickerInteractionState: Codable, Equatable, Sendable {
    public let interactionID: String
    public var status: TickerInteractionStatus
    public var templateID: String?
    public var provenance: String
    public var ownerPrincipalID: String
    public var idempotencyKey: String?
    public var payloadHash: String?
    public var expiresAt: Date?
    public var viewedAt: Date?
    public var actions: [TickerCardAction]
    public var blocks: [TickerWidgetBlock]
    public var input: TickerCardInputSpec?
    public var response: TickerUserResponse?
    public var callbackURL: String?
    public var agentReceipt: TickerAgentReceipt?
    public var deliveredToAgentAt: Date?
    public var deliveredVia: String?
    public var toSessionID: String?
    public var toOrigin: TickerReplyOrigin?
    public var questionRevision = UUID()
    public var questionDeliveredAt: Date?
    public var questionEscalatesAt: Date?
    public var escalatedToHumanAt: Date?
    var expiryDeliveredAt: Date?

    mutating func beginQuestion(at date: Date) {
        questionRevision = UUID()
        questionDeliveredAt = nil
        escalatedToHumanAt = nil
        expiryDeliveredAt = nil
        if toSessionID != nil {
            questionEscalatesAt = date.addingTimeInterval(min(60, (expiresAt?.timeIntervalSince(date) ?? 120) / 2))
        }
    }
    public var wakeRequestedAt: Date?
    public var wakeResult: String?
    /// Generation 5.1: how many wake attempts ran for the current response.
    public var wakeAttempts: Int = 0
    /// Generation 5.1: when the server next retries delivery for an answer without a receipt.
    public var nextRecoveryAt: Date?
    /// Generation 5.1: how many times the same response was handed to a listener again.
    public var redeliveryCount: Int = 0

    var hasReceipt: Bool { agentReceipt?.declaredByAgent == true }

    mutating func resetRecovery() {
        wakeRequestedAt = nil
        wakeResult = nil
        wakeAttempts = 0
        nextRecoveryAt = nil
        redeliveryCount = 0
        deliveredVia = nil
        deliveredToAgentAt = nil
        deliveryError = nil
        agentReceipt = nil
    }

    public var deliveryError: String?
    public var multiTurn: Bool
    public var requiresEvidence: Bool
    public var threadMessages: [TickerThreadMessage]
    public var handledReplyRecords: [String: TickerReplyIdempotencyRecord]
    public var decisionSheet: TickerParsedDecisionSheet?

    public init(
        interactionID: String = TickerInteractionState.generateInteractionID(),
        status: TickerInteractionStatus = .pending,
        templateID: String? = nil,
        provenance: String = "Local Agent",
        ownerPrincipalID: String = "local",
        idempotencyKey: String? = nil,
        payloadHash: String? = nil,
        expiresAt: Date? = nil,
        viewedAt: Date? = nil,
        actions: [TickerCardAction] = [],
        blocks: [TickerWidgetBlock] = [],
        input: TickerCardInputSpec? = nil,
        response: TickerUserResponse? = nil,
        callbackURL: String? = nil,
        agentReceipt: TickerAgentReceipt? = nil,
        deliveredToAgentAt: Date? = nil,
        deliveredVia: String? = nil,
        deliveryError: String? = nil,
        multiTurn: Bool = false,
        requiresEvidence: Bool = false,
        threadMessages: [TickerThreadMessage] = [],
        handledReplyRecords: [String: TickerReplyIdempotencyRecord] = [:],
        decisionSheet: TickerParsedDecisionSheet? = nil
    ) {
        let cleanedID = interactionID.trimmingCharacters(in: .whitespacesAndNewlines)
        self.interactionID = cleanedID.isEmpty ? Self.generateInteractionID() : cleanedID
        self.status = status
        let cleanedTemplate = templateID?.trimmingCharacters(in: .whitespacesAndNewlines)
        self.templateID = (cleanedTemplate?.isEmpty == false) ? cleanedTemplate : nil
        let cleanedProv = provenance.trimmingCharacters(in: .whitespacesAndNewlines)
        self.provenance = cleanedProv.isEmpty ? "Local Agent" : cleanedProv
        self.ownerPrincipalID = ownerPrincipalID.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanedIdem = idempotencyKey?.trimmingCharacters(in: .whitespacesAndNewlines)
        self.idempotencyKey = (cleanedIdem?.isEmpty == false) ? cleanedIdem : nil
        let cleanedHash = payloadHash?.trimmingCharacters(in: .whitespacesAndNewlines)
        self.payloadHash = (cleanedHash?.isEmpty == false) ? cleanedHash : nil
        self.expiresAt = expiresAt
        self.viewedAt = viewedAt
        self.actions = actions
        self.blocks = blocks
        self.input = input
        self.response = response
        let cleanedCallback = callbackURL?.trimmingCharacters(in: .whitespacesAndNewlines)
        self.callbackURL = (cleanedCallback?.isEmpty == false) ? cleanedCallback : nil
        self.agentReceipt = agentReceipt
        self.deliveredToAgentAt = deliveredToAgentAt
        let cleanedVia = deliveredVia?.trimmingCharacters(in: .whitespacesAndNewlines)
        self.deliveredVia = (cleanedVia?.isEmpty == false) ? cleanedVia : nil
        let cleanedErr = deliveryError?.trimmingCharacters(in: .whitespacesAndNewlines)
        self.deliveryError = (cleanedErr?.isEmpty == false) ? cleanedErr : nil
        self.multiTurn = multiTurn
        self.requiresEvidence = requiresEvidence
        self.threadMessages = threadMessages
        self.handledReplyRecords = handledReplyRecords
        self.decisionSheet = decisionSheet
    }

    private enum CodingKeys: String, CodingKey {
        case interactionID, status, templateID, provenance, ownerPrincipalID
        case idempotencyKey, payloadHash, expiresAt, viewedAt
        case actions, blocks, input, response, callbackURL, agentReceipt
        case questionRevision, questionDeliveredAt, questionEscalatesAt, escalatedToHumanAt, expiryDeliveredAt, toOrigin
        case toSessionID, wakeRequestedAt, wakeResult, wakeAttempts, nextRecoveryAt, redeliveryCount
        case deliveredToAgentAt, deliveredVia, deliveryError, multiTurn, requiresEvidence, threadMessages, handledReplyRecords
        case decisionSheet
    }

    private static let legacyTransportAutoAckDetails: Set<String> = [
        "Agente recebeu sua resposta",
        "Entregue via webhook callback",
        "Agente buscou sua resposta via REST",
        "Agente leu sua resposta via MCP",
        "Agente recebeu sua resposta no ticker_ask",
        "Agente recebeu ao vivo (SSE)"
    ]

    private static func isLegacyTransportAutoAckReceipt(_ receipt: TickerAgentReceipt, deliveredAt: Date) -> Bool {
        guard receipt.phase == .received,
              let detail = receipt.detail,
              legacyTransportAutoAckDetails.contains(detail) else { return false }
        return abs(receipt.updatedAt.timeIntervalSince(deliveredAt)) <= 1.0
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.interactionID = try c.decodeIfPresent(String.self, forKey: .interactionID)
            ?? Self.generateInteractionID()
        self.status = try c.decodeIfPresent(TickerInteractionStatus.self, forKey: .status) ?? .pending
        self.templateID = try c.decodeIfPresent(String.self, forKey: .templateID)
        self.provenance = try c.decodeIfPresent(String.self, forKey: .provenance) ?? "Local Agent"
        self.ownerPrincipalID = try c.decodeIfPresent(String.self, forKey: .ownerPrincipalID) ?? "local"
        self.idempotencyKey = try c.decodeIfPresent(String.self, forKey: .idempotencyKey)
        self.payloadHash = try c.decodeIfPresent(String.self, forKey: .payloadHash)
        self.expiresAt = try c.decodeIfPresent(Date.self, forKey: .expiresAt)
        self.viewedAt = try c.decodeIfPresent(Date.self, forKey: .viewedAt)
        self.actions = try c.decodeIfPresent([TickerCardAction].self, forKey: .actions) ?? []
        self.blocks = try c.decodeIfPresent([TickerWidgetBlock].self, forKey: .blocks) ?? []
        self.input = try c.decodeIfPresent(TickerCardInputSpec.self, forKey: .input)
        self.response = try c.decodeIfPresent(TickerUserResponse.self, forKey: .response)
        self.callbackURL = try c.decodeIfPresent(String.self, forKey: .callbackURL)
        var decodedReceipt = try c.decodeIfPresent(TickerAgentReceipt.self, forKey: .agentReceipt)
        let decodedDeliveredAt = try c.decodeIfPresent(Date.self, forKey: .deliveredToAgentAt)
        if var receipt = decodedReceipt, !receipt.hasExplicitDeclaration {
            // Legacy v3 migration:
            // - Terminal `.completed`/`.failed` receipts were always agent-declared.
            // - `.received` without a transport timestamp, with custom agent text, or recorded after delivery
            //   came from an explicit v3 agent report (`declaredByAgent = true`).
            // - `.received` stamped alongside `deliveredToAgentAt` with a v3 transport auto-ACK message stays transport-only.
            if let deliveredAt = decodedDeliveredAt,
               Self.isLegacyTransportAutoAckReceipt(receipt, deliveredAt: deliveredAt) {
                receipt.declaredByAgent = false
            } else {
                receipt.declaredByAgent = true
            }
            decodedReceipt = receipt
        }
        self.agentReceipt = decodedReceipt
        self.toSessionID = try c.decodeIfPresent(String.self, forKey: .toSessionID)
        toOrigin = try c.decodeIfPresent(TickerReplyOrigin.self, forKey: .toOrigin)
        questionRevision = try c.decodeIfPresent(UUID.self, forKey: .questionRevision) ?? UUID()
        questionDeliveredAt = try c.decodeIfPresent(Date.self, forKey: .questionDeliveredAt)
        questionEscalatesAt = try c.decodeIfPresent(Date.self, forKey: .questionEscalatesAt)
        escalatedToHumanAt = try c.decodeIfPresent(Date.self, forKey: .escalatedToHumanAt)
        expiryDeliveredAt = try c.decodeIfPresent(Date.self, forKey: .expiryDeliveredAt)
        self.wakeRequestedAt = try c.decodeIfPresent(Date.self, forKey: .wakeRequestedAt)
        self.wakeResult = try c.decodeIfPresent(String.self, forKey: .wakeResult)
        self.wakeAttempts = try c.decodeIfPresent(Int.self, forKey: .wakeAttempts) ?? 0
        self.nextRecoveryAt = try c.decodeIfPresent(Date.self, forKey: .nextRecoveryAt)
        self.redeliveryCount = try c.decodeIfPresent(Int.self, forKey: .redeliveryCount) ?? 0
        self.deliveredToAgentAt = decodedDeliveredAt
        self.deliveredVia = try c.decodeIfPresent(String.self, forKey: .deliveredVia)
        self.deliveryError = try c.decodeIfPresent(String.self, forKey: .deliveryError)
        self.multiTurn = try c.decodeIfPresent(Bool.self, forKey: .multiTurn) ?? false
        self.requiresEvidence = try c.decodeIfPresent(Bool.self, forKey: .requiresEvidence) ?? false
        self.threadMessages = try c.decodeIfPresent([TickerThreadMessage].self, forKey: .threadMessages) ?? []
        self.handledReplyRecords = try c.decodeIfPresent([String: TickerReplyIdempotencyRecord].self, forKey: .handledReplyRecords) ?? [:]
        self.decisionSheet = try c.decodeIfPresent(TickerParsedDecisionSheet.self, forKey: .decisionSheet)
    }

    /// Strict SSRF-safe validator for optional agent webhook callback URLs.
    /// Allows ONLY:
    /// - `http` or `https` on loopback (`localhost`, `127.0.0.1`, `::1`, `[::1]`)
    /// - `https` on Tailscale (`*.ts.net`, excluding bare `.ts.net` and any userinfo)
    /// Rejects all other schemes, hosts, IPs, metadata endpoints, and userinfo.
    public nonisolated static func validatedSafeCallbackURL(_ raw: String?) -> URL? {
        guard let raw else { return nil }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              let components = URLComponents(string: trimmed),
              components.user == nil,
              components.password == nil,
              let scheme = components.scheme?.lowercased(),
              let rawHost = components.host?.lowercased(),
              !rawHost.isEmpty else {
            return nil
        }

        let host = rawHost.hasSuffix(".") ? String(rawHost.dropLast()) : rawHost
        guard !host.isEmpty else { return nil }

        let isLoopback = (host == "localhost" || host == "127.0.0.1" || host == "::1" || host == "[::1]")
        if isLoopback {
            guard scheme == "http" || scheme == "https" else { return nil }
            return components.url
        }

        if scheme == "https",
           host.hasSuffix(".ts.net"),
           host != ".ts.net",
           !host.hasPrefix("."),
           !host.contains("..") {
            let prefix = String(host.dropLast(".ts.net".count))
            guard !prefix.isEmpty else { return nil }
            return components.url
        }

        return nil
    }

    public static func generateInteractionID() -> String {
        let raw = UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased()
        return "ix_\(raw.prefix(16))"
    }

    public static func computePayloadHash(
        text: String,
        details: String?,
        fullContent: String? = nil,
        source: String? = nil,
        channel: String? = nil,
        category: String? = nil,
        priority: TickerPriority? = nil,
        incidentStatus: TickerIncidentStatus? = nil,
        messageType: String? = nil,
        symbolName: String? = nil,
        expiresInSeconds: Int? = nil,
        dedupeKey: String? = nil,
        urlString: String? = nil,
        pinned: Bool = false,
        ttlMinutes: Int? = nil,
        visual: TickerVisualPayload? = nil,
        templateID: String?,
        blocks: [TickerWidgetBlock],
        actions: [TickerCardAction],
        input: TickerCardInputSpec?,
        callbackURL: String? = nil,
        multiTurn: Bool = false,
        decisionSheet: TickerParsedDecisionSheet? = nil,
        toSessionID: String? = nil
    ) -> String {
        struct FingerprintPayload: Encodable {
            let text: String
            let details: String?
            let fullContent: String?
            let source: String?
            let channel: String?
            let category: String?
            let priority: String?
            let incidentStatus: String?
            let messageType: String?
            let symbolName: String?
            let expiresInSeconds: Int?
            let dedupeKey: String?
            let urlString: String?
            let pinned: Bool
            let ttlMinutes: Int?
            let visual: TickerVisualPayload?
            let templateID: String?
            let blocks: [TickerWidgetBlock]
            let actions: [TickerCardAction]
            let input: TickerCardInputSpec?
            let callbackURL: String?
            /// Optional so `false` is omitted from JSON encoding, keeping pre-v3 legacy payload hashes byte-identical.
            let multiTurn: Bool?
            let decisionSheet: TickerParsedDecisionSheet?
            let toSessionID: String?
        }
        let payload = FingerprintPayload(
            text: text,
            details: details,
            fullContent: fullContent,
            source: source,
            channel: channel,
            category: category,
            priority: priority?.rawValue,
            incidentStatus: incidentStatus?.rawValue,
            messageType: messageType,
            symbolName: symbolName,
            expiresInSeconds: expiresInSeconds,
            dedupeKey: dedupeKey,
            urlString: urlString,
            pinned: pinned,
            ttlMinutes: ttlMinutes,
            visual: visual,
            templateID: templateID,
            blocks: blocks,
            actions: actions,
            input: input,
            callbackURL: callbackURL,
            multiTurn: multiTurn ? true : nil,
            decisionSheet: decisionSheet,
            toSessionID: toSessionID
        )
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let data = (try? encoder.encode(payload)) ?? Data(text.utf8)
        let digest = SHA256.hash(data: data)
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    public var isExpiredNow: Bool {
        isExpired(at: Date())
    }

    public func isExpired(at now: Date) -> Bool {
        guard status.isOpen, let expiresAt else { return false }
        return expiresAt <= now
    }

    public var effectiveStatus: TickerInteractionStatus {
        isExpiredNow ? .expired : status
    }

    public var isPendingAction: Bool {
        effectiveStatus.isOpen && !actions.isEmpty
    }

    public var isSafeBatchAckEligible: Bool {
        guard effectiveStatus.isOpen,
              templateID == "read_ack",
              input == nil else {
            return false
        }
        let hasNoInteractiveFormBlocks = blocks.allSatisfy { block in
            switch block {
            case .choiceGroup, .textInput, .checklist:
                return false
            case .callout, .keyValue, .codeDiff, .progress:
                return true
            }
        }
        guard hasNoInteractiveFormBlocks,
              let canonicalReadAckActions = TickerCardTemplate.builtInTemplates
                .first(where: { $0.id == "read_ack" })?.actions else {
            return false
        }
        return actions == canonicalReadAckActions
    }

    public func toDictionary() -> [String: Any] {
        var dict: [String: Any] = [
            "interaction_id": interactionID,
            "status": effectiveStatus.rawValue,
            "provenance": provenance,
            "owner_principal_id": ownerPrincipalID,
            "is_pending_action": isPendingAction,
            "actions": actions.map { $0.toDictionary() },
            "blocks": blocks.map { $0.toDictionary() }
        ]
        if let templateID { dict["template_id"] = templateID }
        if let idempotencyKey { dict["idempotency_key"] = idempotencyKey }
        if let payloadHash { dict["payload_hash"] = payloadHash }
        if let expiresAt { dict["expires_at"] = TickerInteractionRuntime.iso8601String(from: expiresAt) }
        if let viewedAt { dict["viewed_at"] = TickerInteractionRuntime.iso8601String(from: viewedAt) }
        if let input { dict["input"] = input.toDictionary() }
        if let response { dict["response"] = response.toDictionary() }
        if let callbackURL { dict["callback_url"] = callbackURL }
        if let agentReceipt { dict["agent_receipt"] = agentReceipt.toDictionary() }
        if let deliveredToAgentAt {
            dict["delivered_to_agent_at"] = TickerInteractionRuntime.iso8601String(from: deliveredToAgentAt)
        }
        if let deliveredVia { dict["delivered_via"] = deliveredVia }
        if let toSessionID { dict["to_session_id"] = toSessionID }
        dict["question_revision"] = questionRevision.uuidString
        dict["question_delivered_at"] = questionDeliveredAt.map(TickerInteractionRuntime.iso8601String)
        dict["escalated_to_human_at"] = escalatedToHumanAt.map(TickerInteractionRuntime.iso8601String)
        if let wakeRequestedAt { dict["wake_requested_at"] = TickerInteractionRuntime.iso8601String(from: wakeRequestedAt) }
        if let wakeResult { dict["wake_result"] = wakeResult }
        if wakeAttempts > 0 { dict["wake_attempts"] = wakeAttempts }
        if let nextRecoveryAt { dict["next_recovery_at"] = TickerInteractionRuntime.iso8601String(from: nextRecoveryAt) }
        if redeliveryCount > 0 { dict["redelivery_count"] = redeliveryCount }
        if let deliveryError { dict["delivery_error"] = deliveryError }
        if multiTurn { dict["multi_turn"] = true }
        if !threadMessages.isEmpty {
            dict["thread_messages"] = threadMessages.map { $0.toDictionary() }
        }
        return dict
    }
}

// MARK: - Declarative Card Template System

public struct TickerCardTemplate: Identifiable, Codable, Equatable, Sendable {
    public let id: String
    public var name: String
    public var description: String
    public var category: String
    public var isBuiltIn: Bool
    public var defaultPriority: TickerPriority
    public var blocks: [TickerWidgetBlock]
    public var actions: [TickerCardAction]
    public var input: TickerCardInputSpec?
    public let createdAt: Date

    public init(
        id: String,
        name: String,
        description: String = "",
        category: String = "general",
        isBuiltIn: Bool = false,
        defaultPriority: TickerPriority = .normal,
        blocks: [TickerWidgetBlock] = [],
        actions: [TickerCardAction] = [],
        input: TickerCardInputSpec? = nil,
        createdAt: Date = Date()
    ) {
        let cleanedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanedID = id.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        self.id = cleanedID.isEmpty
            ? TickerInteractionRuntime.slugify(cleanedName, fallback: "template")
            : cleanedID
        self.name = cleanedName.isEmpty ? self.id : cleanedName
        self.description = description.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanedCat = category.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        self.category = cleanedCat.isEmpty ? "general" : cleanedCat
        self.isBuiltIn = isBuiltIn
        self.defaultPriority = defaultPriority
        self.blocks = blocks
        self.actions = actions
        self.input = input
        self.createdAt = createdAt
    }

    public func toDictionary() -> [String: Any] {
        var dict: [String: Any] = [
            "id": id,
            "name": name,
            "description": description,
            "category": category,
            "is_built_in": isBuiltIn,
            "default_priority": defaultPriority.rawValue,
            "blocks": blocks.map { $0.toDictionary() },
            "actions": actions.map { $0.toDictionary() },
            "created_at": TickerInteractionRuntime.iso8601String(from: createdAt)
        ]
        if let input { dict["input"] = input.toDictionary() }
        return dict
    }

    public static func parse(from dict: [String: Any]) -> TickerCardTemplate? {
        let name = TickerInteractionRuntime.nonEmptyString(dict["name"])
        let rawID = TickerInteractionRuntime.nonEmptyString(dict["id"])
        guard let effectiveName = name ?? rawID else { return nil }
        let id = rawID ?? TickerInteractionRuntime.slugify(effectiveName, fallback: "custom_template")
        let description = TickerInteractionRuntime.nonEmptyString(dict["description"]) ?? ""
        let category = TickerInteractionRuntime.nonEmptyString(dict["category"]) ?? "custom"
        let priority = TickerPriority.normalized(
            from: (dict["default_priority"] as? String) ?? (dict["priority"] as? String)
        )
        let blocks = TickerWidgetBlock.parseArray(from: dict["blocks"])
        let actions = TickerCardAction.parseArray(from: dict["actions"])
        let input = (dict["input"] as? [String: Any]).flatMap(TickerCardInputSpec.parse(from:))
        return TickerCardTemplate(
            id: id,
            name: effectiveName,
            description: description,
            category: category,
            isBuiltIn: false,
            defaultPriority: priority,
            blocks: blocks,
            actions: actions,
            input: input
        )
    }

    public static let builtInTemplates: [TickerCardTemplate] = {
        let epoch = Date(timeIntervalSince1970: 1_767_225_600) // Stable 2026-01-01 timestamp for built-ins
        return [
            TickerCardTemplate(
                id: "approval",
                name: "Approval Gate",
                description: "Human-in-the-loop approval gate with Approve, Hold, and Reject (with required rationale).",
                category: "governance",
                isBuiltIn: true,
                defaultPriority: .breaking,
                blocks: [
                    .callout(
                        id: "approval-summary",
                        tone: .warning,
                        title: "Approval Required",
                        body: "Review the context below before approving, holding, or rejecting."
                    )
                ],
                actions: [
                    TickerCardAction(
                        id: "approve",
                        label: "Approve",
                        symbol: "checkmark.circle.fill",
                        style: .primary,
                        hotkey: "1",
                        requiresInput: false,
                        closesCard: true
                    ),
                    TickerCardAction(
                        id: "hold",
                        label: "Hold",
                        symbol: "pause.circle.fill",
                        style: .secondary,
                        hotkey: "2",
                        requiresInput: false,
                        closesCard: true
                    ),
                    TickerCardAction(
                        id: "reject",
                        label: "Reject",
                        symbol: "xmark.circle.fill",
                        style: .destructive,
                        hotkey: "3",
                        requiresInput: true,
                        closesCard: true
                    )
                ],
                input: TickerCardInputSpec(
                    placeholder: "Optional note (required when rejecting)…",
                    multiline: false,
                    submitLabel: nil
                ),
                createdAt: epoch
            ),
            TickerCardTemplate(
                id: "decision_sheet",
                name: "Decision Sheet",
                description: "Structured 1–12 decision batch (Praxis contract) with per-item recommendation, if_accept/if_opposite consequences, high-stakes safety rail, and single atomic Send returning decision_answers.",
                category: "decision",
                isBuiltIn: true,
                defaultPriority: .urgent,
                blocks: [],
                actions: [
                    TickerCardAction(
                        id: "submit_decisions",
                        label: "Enviar respostas",
                        symbol: "checkmark.seal.fill",
                        style: .primary,
                        hotkey: "1",
                        requiresInput: false,
                        closesCard: true
                    )
                ],
                input: TickerCardInputSpec(
                    placeholder: "Nota geral opcional sobre o pacote…",
                    multiline: false,
                    submitLabel: nil
                ),
                createdAt: epoch
            ),
            TickerCardTemplate(
                id: "visual_review",
                name: "Visual Mock Review",
                description: "Offline sandboxed HTML/SVG/PNG UI mock review with A/B/C/D variants and numbered pin comments (#1, #2, #3).",
                category: "design",
                isBuiltIn: true,
                defaultPriority: .urgent,
                blocks: [],
                actions: [
                    TickerCardAction(
                        id: "approve",
                        label: "Aprovar variante",
                        symbol: "checkmark.circle.fill",
                        style: .primary,
                        hotkey: "1",
                        requiresInput: false,
                        closesCard: true
                    ),
                    TickerCardAction(
                        id: "request_changes",
                        label: "Pedir ajustes",
                        symbol: "mappin.and.ellipse",
                        style: .secondary,
                        hotkey: "2",
                        requiresInput: true,
                        closesCard: true
                    ),
                    TickerCardAction(
                        id: "reject",
                        label: "Rejeitar",
                        symbol: "xmark.circle.fill",
                        style: .destructive,
                        hotkey: "3",
                        requiresInput: false,
                        closesCard: true
                    )
                ],
                input: TickerCardInputSpec(
                    placeholder: "Comentário geral ou clique no mock para marcar pins #1, #2…",
                    multiline: false,
                    submitLabel: nil
                ),
                createdAt: epoch
            ),
            TickerCardTemplate(
                id: "decision",
                name: "Multi-Option Decision",
                description: "Structured option picker for choosing between concrete paths or deferring.",
                category: "planning",
                isBuiltIn: true,
                defaultPriority: .urgent,
                blocks: [
                    .choiceGroup(
                        id: "decision-options",
                        title: "Choose an option",
                        options: [
                            TickerChoiceOption(id: "option_a", label: "Option A"),
                            TickerChoiceOption(id: "option_b", label: "Option B")
                        ],
                        multiSelect: false
                    )
                ],
                actions: [
                    TickerCardAction(
                        id: "confirm",
                        label: "Confirmar",
                        symbol: "checkmark.circle.fill",
                        style: .primary,
                        hotkey: "1",
                        requiresInput: false,
                        closesCard: true
                    ),
                    TickerCardAction(
                        id: "defer",
                        label: "Adiar",
                        symbol: "clock.fill",
                        style: .secondary,
                        hotkey: "2",
                        requiresInput: false,
                        closesCard: true
                    )
                ],
                input: nil,
                createdAt: epoch
            ),
            TickerCardTemplate(
                id: "read_ack",
                name: "Quick Read & Ack",
                description: "Concise briefing card with one-tap acknowledgement or follow-up flag.",
                category: "updates",
                isBuiltIn: true,
                defaultPriority: .normal,
                blocks: [
                    .callout(
                        id: "read-ack-callout",
                        tone: .info,
                        title: "Heads-up",
                        body: "Acknowledge this update or mark it for follow-up later."
                    )
                ],
                actions: [
                    TickerCardAction(
                        id: "ack",
                        label: "Li e entendi",
                        symbol: "checkmark.circle.fill",
                        style: .primary,
                        hotkey: "1",
                        requiresInput: false,
                        closesCard: true
                    ),
                    TickerCardAction(
                        id: "ask_later",
                        label: "Perguntar depois",
                        symbol: "questionmark.circle",
                        style: .secondary,
                        hotkey: "2",
                        requiresInput: false,
                        closesCard: true
                    )
                ],
                input: nil,
                createdAt: epoch
            ),
            TickerCardTemplate(
                id: "diff_review",
                name: "Code / Diff Review",
                description: "Inline diff inspection with Approve Diff, Request Changes, and Reject actions.",
                category: "engineering",
                isBuiltIn: true,
                defaultPriority: .urgent,
                blocks: [
                    .codeDiff(
                        id: "diff-snippet",
                        title: "Code Diff",
                        language: "diff",
                        snippet: "// Provide a diff snippet in blocks"
                    )
                ],
                actions: [
                    TickerCardAction(
                        id: "approve_diff",
                        label: "Aprovar Diff",
                        symbol: "checkmark.seal.fill",
                        style: .primary,
                        hotkey: "1",
                        requiresInput: false,
                        closesCard: true
                    ),
                    TickerCardAction(
                        id: "request_changes",
                        label: "Pedir ajustes",
                        symbol: "pencil.and.outline",
                        style: .secondary,
                        hotkey: "2",
                        requiresInput: true,
                        closesCard: true
                    ),
                    TickerCardAction(
                        id: "reject_diff",
                        label: "Rejeitar",
                        symbol: "xmark.octagon.fill",
                        style: .destructive,
                        hotkey: "3",
                        requiresInput: true,
                        closesCard: true
                    )
                ],
                input: TickerCardInputSpec(
                    placeholder: "Review feedback or requested changes…",
                    multiline: true,
                    submitLabel: nil
                ),
                createdAt: epoch
            ),
            TickerCardTemplate(
                id: "progress",
                name: "Live Progress Tracker",
                description: "Live progress meter for long-running agent tasks with Pause / Hold and OK controls.",
                category: "execution",
                isBuiltIn: true,
                defaultPriority: .normal,
                blocks: [
                    .progress(
                        id: "progress-bar",
                        label: "Task in progress",
                        value: 0.0,
                        detail: nil
                    )
                ],
                actions: [
                    TickerCardAction(
                        id: "pause",
                        label: "Pause / Hold",
                        symbol: "pause.circle.fill",
                        style: .secondary,
                        hotkey: "1",
                        requiresInput: false,
                        closesCard: false
                    ),
                    TickerCardAction(
                        id: "ok",
                        label: "OK",
                        symbol: "checkmark.circle.fill",
                        style: .primary,
                        hotkey: "2",
                        requiresInput: false,
                        closesCard: true
                    )
                ],
                input: nil,
                createdAt: epoch
            )
        ]
    }()
}

public struct TickerCompiledTemplate: Equatable, Sendable {
    public let templateID: String?
    public let defaultPriority: TickerPriority?
    public let blocks: [TickerWidgetBlock]
    public let actions: [TickerCardAction]
    public let input: TickerCardInputSpec?

    public init(
        templateID: String?,
        defaultPriority: TickerPriority?,
        blocks: [TickerWidgetBlock],
        actions: [TickerCardAction],
        input: TickerCardInputSpec?
    ) {
        self.templateID = templateID
        self.defaultPriority = defaultPriority
        self.blocks = blocks
        self.actions = actions
        self.input = input
    }
}

public enum TickerTemplateCompiler {
    /// Merges a named template's defaults with caller-supplied explicit blocks, actions, and input overrides.
    @MainActor
    public static func resolve(
        templateID: String?,
        explicitBlocks: [TickerWidgetBlock] = [],
        explicitActions: [TickerCardAction] = [],
        explicitInput: TickerCardInputSpec? = nil,
        store: TickerTemplateStore = .shared
    ) -> TickerCompiledTemplate {
        let cleanedID = templateID?.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let template = store.template(id: cleanedID) else {
            return TickerCompiledTemplate(
                templateID: (cleanedID?.isEmpty == false) ? cleanedID : nil,
                defaultPriority: nil,
                blocks: explicitBlocks,
                actions: explicitActions,
                input: explicitInput
            )
        }

        let resolvedBlocks = explicitBlocks.isEmpty ? template.blocks : explicitBlocks
        let resolvedActions = explicitActions.isEmpty ? template.actions : explicitActions
        let resolvedInput = explicitInput ?? template.input

        return TickerCompiledTemplate(
            templateID: template.id,
            defaultPriority: template.defaultPriority,
            blocks: resolvedBlocks,
            actions: resolvedActions,
            input: resolvedInput
        )
    }
}

@MainActor
@Observable
public final class TickerTemplateStore {
    public static let shared = TickerTemplateStore()

    public private(set) var customTemplates: [TickerCardTemplate] = []
    public let storageURL: URL

    public nonisolated static var defaultStorageURL: URL {
        if TickerInteractionRuntime.isRunningTests {
            return FileManager.default.temporaryDirectory
                .appendingPathComponent("minibox-ticker-templates-tests-\(ProcessInfo.processInfo.processIdentifier).json")
        }
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support", isDirectory: true)
        return appSupport
            .appendingPathComponent("MiniBox", isDirectory: true)
            .appendingPathComponent("ticker-templates.json", isDirectory: false)
    }

    public init(storageURL: URL = TickerTemplateStore.defaultStorageURL) {
        self.storageURL = storageURL
        load()
    }

    public var allTemplates: [TickerCardTemplate] {
        TickerCardTemplate.builtInTemplates + customTemplates
    }

    public func template(id: String?) -> TickerCardTemplate? {
        guard let raw = id?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else {
            return nil
        }
        let needle = raw.lowercased()
        return allTemplates.first(where: { $0.id.lowercased() == needle })
    }

    @discardableResult
    public func saveCustomTemplate(_ template: TickerCardTemplate) -> TickerCardTemplate {
        let builtInIDs = Set(TickerCardTemplate.builtInTemplates.map { $0.id.lowercased() })
        var candidateID = template.id.lowercased()
        if builtInIDs.contains(candidateID) {
            candidateID = "\(candidateID)_custom"
        }

        let sanitized = TickerCardTemplate(
            id: candidateID,
            name: template.name,
            description: template.description,
            category: template.category,
            isBuiltIn: false,
            defaultPriority: template.defaultPriority,
            blocks: template.blocks,
            actions: template.actions,
            input: template.input,
            createdAt: template.createdAt
        )

        if let idx = customTemplates.firstIndex(where: { $0.id.lowercased() == sanitized.id.lowercased() }) {
            customTemplates[idx] = sanitized
        } else {
            customTemplates.insert(sanitized, at: 0)
        }
        save()
        return sanitized
    }

    @discardableResult
    public func deleteCustomTemplate(id: String) -> Bool {
        let needle = id.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !needle.isEmpty else { return false }
        let before = customTemplates.count
        customTemplates.removeAll(where: { $0.id.lowercased() == needle })
        let removed = customTemplates.count != before
        if removed { save() }
        return removed
    }

    private func load() {
        guard let data = try? Data(contentsOf: storageURL) else {
            customTemplates = []
            return
        }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        if let decoded = try? decoder.decode([TickerCardTemplate].self, from: data) {
            customTemplates = decoded.map { tpl in
                var copy = tpl
                copy.isBuiltIn = false
                return copy
            }
        } else {
            customTemplates = []
        }
    }

    private func save() {
        let fm = FileManager.default
        let dir = storageURL.deletingLastPathComponent()
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true)

        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        if let data = try? encoder.encode(customTemplates) {
            try? data.write(to: storageURL, options: .atomic)
        }
    }
}

// MARK: - Async Response Broker & SSE Event Fan-Out

public struct TickerResponseStreamEvent: Equatable, Sendable {
    public let event: String
    public let interactionID: String
    public let itemID: UUID
    public let ownerPrincipalID: String
    public let status: TickerInteractionStatus
    public let response: TickerUserResponse?
    public let timestamp: Date

    public init(
        event: String,
        interactionID: String,
        itemID: UUID,
        ownerPrincipalID: String = "",
        status: TickerInteractionStatus,
        response: TickerUserResponse? = nil,
        timestamp: Date = Date()
    ) {
        self.event = event
        self.interactionID = interactionID
        self.itemID = itemID
        self.ownerPrincipalID = ownerPrincipalID.trimmingCharacters(in: .whitespacesAndNewlines)
        self.status = status
        self.response = response
        self.timestamp = timestamp
    }

    public func toDictionary() -> [String: Any] {
        var dict: [String: Any] = [
            "event": event,
            "interaction_id": interactionID,
            "item_id": itemID.uuidString,
            "status": status.rawValue,
            "timestamp": TickerInteractionRuntime.iso8601String(from: timestamp)
        ]
        if !ownerPrincipalID.isEmpty {
            dict["owner_principal_id"] = ownerPrincipalID
        }
        if let response {
            dict["response"] = response.toDictionary()
        }
        return dict
    }

    public func jsonData() -> Data {
        (try? JSONSerialization.data(withJSONObject: toDictionary(), options: [.sortedKeys])) ?? Data("{}".utf8)
    }
}

public struct TickerWaitOutcome: Equatable, Sendable {
    public let status: TickerInteractionStatus
    public let interactionID: String
    public let itemID: UUID?
    public let response: TickerUserResponse?
    public let timedOut: Bool
    public var superseded = false
    public let notFound: Bool
    public let forbidden: Bool

    public init(
        status: TickerInteractionStatus,
        interactionID: String,
        itemID: UUID?,
        response: TickerUserResponse? = nil,
        timedOut: Bool = false,
        notFound: Bool = false,
        forbidden: Bool = false
    ) {
        self.status = status
        self.interactionID = interactionID
        self.itemID = itemID
        self.response = response
        self.timedOut = timedOut
        self.notFound = notFound
        self.forbidden = forbidden
    }

    public func toDictionary() -> [String: Any] {
        var dict: [String: Any] = [
            "interaction_id": interactionID,
            "status": status.rawValue,
            "timed_out": timedOut,
            "not_found": notFound,
            "forbidden": forbidden
        ]
        if superseded { dict["superseded"] = true }
        if let itemID { dict["item_id"] = itemID.uuidString }
        if let response { dict["response"] = response.toDictionary() }
        return dict
    }
}

public enum TickerCommitResult: Equatable, Sendable {
    case committed(TickerUserResponse)
    case alreadyResponded(TickerUserResponse)
    case conflict(existing: TickerUserResponse)
    case closed(TickerInteractionStatus)
    case invalidAction
    case notFound
    case persistenceFailed(String)
}

public struct TickerBatchAckResult: Equatable, Sendable {
    public let confirmedCount: Int
    public let expiredOrSkippedCount: Int

    public init(confirmedCount: Int, expiredOrSkippedCount: Int) {
        self.confirmedCount = confirmedCount
        self.expiredOrSkippedCount = expiredOrSkippedCount
    }
}

@MainActor
public final class TickerResponseBroker {
    public static let shared = TickerResponseBroker()

    private struct WaiterEntry {
        let principalID: String?
        let continuation: CheckedContinuation<TickerWaitOutcome, Never>
        let timeoutTask: Task<Void, Never>
    }

    private struct SSESubscriberEntry {
        let principalID: String?
        let onForceClose: (@MainActor @Sendable () -> Void)?
        let handler: @Sendable (TickerResponseStreamEvent) -> Void
    }

    private var waiters: [String: [UUID: WaiterEntry]] = [:]
    private var sseSubscribers: [UUID: SSESubscriberEntry] = [:]
    private var inboxWaits: [String: Task<Void, Never>] = [:]
    var inboxClaims = Set<UUID>()
    private var principalHeartbeats: [String: Date] = [:]
    private var principalSessions: [String: String] = [:]

    /// Optional testable webhook callback dispatcher (when nil, performs a real 5s JSON POST outside unit tests).
    public var callbackDispatcher: (@Sendable (URL, Data, String) async -> Void)?

    public init() {}

    // Set by the handler so a Radar reset uses the same principal store as the transport.
    var onSessionKeyReset: ((String) -> Void)?

    public func resetSessionKey(principalID: String) {
        guard principalID.hasPrefix("local:") else { return }
        supersedeWaits(for: principalID)
        closeSSEStreams(forPrincipalID: principalID)
        onSessionKeyReset?(principalID)
    }

    func hasSessionWaiter(_ id: String) -> Bool {
        inboxWaits[id] != nil || waiters.values.contains { bucket in
            bucket.values.contains { $0.principalID == id }
        }
    }

    public var activeWaiterCount: Int {
        waiters.values.reduce(0) { $0 + $1.count } + inboxWaits.count
    }

    public var sseSubscriberCount: Int {
        sseSubscribers.count
    }

    public func noteHeartbeat(principalID: String, sessionID: String? = nil) {
        let cleanPrincipal = principalID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanPrincipal.isEmpty else { return }
        principalHeartbeats[cleanPrincipal] = Date()
        if let cleanSession = sessionID?.trimmingCharacters(in: .whitespacesAndNewlines),
           !cleanSession.isEmpty {
            principalSessions[cleanPrincipal] = cleanSession
        }
    }

    public func lastHeartbeatDate(forPrincipalID principalID: String) -> Date? {
        let cleanPrincipal = principalID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanPrincipal.isEmpty else { return nil }
        return principalHeartbeats[cleanPrincipal]
    }

    /// Generation 5.1 contract (spec 4.8): copy a stored answer to another live session's inbox.
    @discardableResult
    public func reroute(responseID: UUID, toPrincipalID: String, store: TickerStore = .shared) -> Bool {
        guard toPrincipalID.hasPrefix("local:"), liveSessions().contains(where: { $0.principalID == toPrincipalID }),
              let item = store.items.first(where: { $0.interaction?.response?.id == responseID }),
              item.streamID == nil, var state = item.interaction,
              state.ownerPrincipalID != toPrincipalID, !state.hasReceipt else { return false }
        let inbox = TickerResponseInboxStore(board: store)
        do {
            guard let original = try inbox.entries(owner: state.ownerPrincipalID).first(where: {
                $0.itemID == item.id && $0.responseID == responseID && $0.acknowledgedAt == nil
            }) else { return false }
            state.resetRecovery()
            state.ownerPrincipalID = toPrincipalID
            state.multiTurn = false
            var copy = TickerInboxResponseEntry(itemID: item.id, interaction: state, response: original.response(id: UUID()))
            copy.reroutedFrom = responseID
            try inbox.record(copy)
            notifyInbox(toPrincipalID)
            return true
        } catch { return false }
    }

    public func liveSessions() -> [(principalID: String, lastSeen: Date)] {
        let now = Date()
        var sessions = principalHeartbeats.filter { now.timeIntervalSince($0.value) <= 120 }
        for owner in inboxWaits.keys { sessions[owner] = now }
        for bucket in waiters.values {
            for entry in bucket.values {
                if let owner = entry.principalID { sessions[owner] = now }
            }
        }
        return sessions.filter { $0.key.hasPrefix("local:") }
            .map { (principalID: $0.key, lastSeen: $0.value) }
            .sorted { $0.lastSeen > $1.lastSeen }
    }

    private func supersedeWaits(for principalID: String) {
        inboxWaits.removeValue(forKey: principalID)?.cancel()
        guard principalID.hasPrefix("local:") else { return }
        for (interaction, bucket) in waiters {
            for (id, entry) in bucket where entry.principalID == principalID {
                guard let old = removeWaiter(interactionID: interaction, waiterID: id) else { continue }
                old.timeoutTask.cancel()
                var result = TickerWaitOutcome(status: .pending, interactionID: interaction, itemID: nil)
                result.superseded = true
                old.continuation.resume(returning: result)
            }
        }
    }

    /// Only the current timer may claim the next batch. A cancelled predecessor must return empty.
    func waitForInbox(principalID: String, until deadline: Date) async -> Bool {
        supersedeWaits(for: principalID)
        let delay = deadline.timeIntervalSinceNow
        guard delay > 0 else { return true }
        let timer = Task<Void, Never> { try? await Task.sleep(for: .seconds(delay)) }
        inboxWaits[principalID] = timer
        await withTaskCancellationHandler {
            await timer.value
        } onCancel: {
            timer.cancel()
        }
        guard inboxWaits[principalID] == timer else { return false }
        inboxWaits[principalID] = nil
        return !Task.isCancelled
    }

    func notifyInbox(_ principalID: String) {
        inboxWaits[principalID]?.cancel()
    }

    func routeQuestion(_ item: TickerItem, store: TickerStore, resuming: Bool = false) {
        guard let state = item.interaction, let recipient = state.toSessionID, state.status.isOpen else { return }
        let revision = state.questionRevision
        let id = state.interactionID
        if !resuming {
            notifyInbox("local:" + recipient)
            if let origin = state.toOrigin {
                store.wake.question(origin, recipient: recipient, id: id, revision: revision, store: store)
            }
        }
        Task { [weak self, weak store] in
            if state.escalatedToHumanAt == nil {
                let deadline = state.questionEscalatesAt ?? item.createdAt.addingTimeInterval(60)
                try? await Task.sleep(for: .seconds(max(0, deadline.timeIntervalSinceNow)))
                guard let store, let live = store.item(interactionID: id)?.interaction,
                      live.questionRevision == revision, live.status.isOpen else { return }
                if live.effectiveStatus.isOpen, live.escalatedToHumanAt == nil,
                   let escalated = store.updateItemAndInteraction(interactionID: id, mutate: { card, current in
                       current.escalatedToHumanAt = Date()
                       card.isRead = false
                       card.priority = .urgent
                   }) {
                    store.onItemPosted?(escalated, true)
                }
            }
            guard let expiry = state.expiresAt else { return }
            try? await Task.sleep(for: .seconds(max(0, expiry.timeIntervalSinceNow)))
            guard let self, let store, let live = store.item(interactionID: id)?.interaction,
                  live.questionRevision == revision, live.isExpiredNow else { return }
            self.expireInteraction(interactionID: id, itemID: item.id, ownerPrincipalID: state.ownerPrincipalID, store: store)
        }
    }

    public func hasSpecificWaiter(for interactionID: String) -> Bool {
        guard let activeWaiters = waiters[interactionID] else { return false }
        return !activeWaiters.isEmpty
    }

    public func hasLiveListener(for interaction: TickerInteractionState) -> Bool {
        hasSpecificWaiter(for: interaction.interactionID) || inboxWaits[interaction.ownerPrincipalID] != nil
    }

    /// Revalidates every candidate ID and safely commits `actionID: "ack"` only on open, clean `read_ack` cards.
    @discardableResult
    public func commitBatchAcknowledgements(
        interactionIDs: [String],
        responder: String = "Tiago",
        store: TickerStore = .shared
    ) -> TickerBatchAckResult {
        var confirmedCount = 0
        var expiredOrSkippedCount = 0

        for rawID in interactionIDs {
            let interactionID = rawID.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !interactionID.isEmpty,
                  let item = store.item(interactionID: interactionID),
                  let interaction = item.interaction else {
                expiredOrSkippedCount += 1
                continue
            }

            if interaction.isExpiredNow {
                expireInteraction(
                    interactionID: interactionID,
                    itemID: item.id,
                    ownerPrincipalID: interaction.ownerPrincipalID,
                    store: store
                )
                expiredOrSkippedCount += 1
                continue
            }

            guard interaction.isSafeBatchAckEligible else {
                expiredOrSkippedCount += 1
                continue
            }

            let result = commitResponse(
                interactionID: interactionID,
                actionID: "ack",
                responder: responder,
                store: store
            )
            if case .committed = result {
                confirmedCount += 1
            } else {
                expiredOrSkippedCount += 1
            }
        }

        return TickerBatchAckResult(
            confirmedCount: confirmedCount,
            expiredOrSkippedCount: expiredOrSkippedCount
        )
    }

    /// Returns true if an agent is actively long-polling this `interactionID` or subscribed to matching SSE events.
    public func hasActiveListeners(for interactionID: String, ownerPrincipalID: String) -> Bool {
        if let activeWaiters = waiters[interactionID], !activeWaiters.isEmpty {
            return true
        }
        let cleanOwner = ownerPrincipalID.trimmingCharacters(in: .whitespacesAndNewlines)
        if inboxWaits[cleanOwner] != nil { return true }
        for entry in sseSubscribers.values {
            guard let subscriberPrincipal = entry.principalID else {
                return true
            }
            if cleanOwner.isEmpty {
                if subscriberPrincipal == "local" { return true }
            } else if cleanOwner == subscriberPrincipal {
                return true
            }
        }
        return false
    }

    public func markViewed(interactionID: String, store: TickerStore = .shared) {
        guard let item = store.item(interactionID: interactionID),
              let interaction = item.interaction else {
            return
        }

        if interaction.isExpiredNow {
            expireInteraction(
                interactionID: interactionID,
                itemID: item.id,
                ownerPrincipalID: interaction.ownerPrincipalID,
                store: store
            )
            return
        }

        guard interaction.status == .pending else { return }

        let now = Date()
        store.updateInteraction(interactionID: interactionID) { state in
            if state.status == .pending {
                state.status = .viewed
                state.viewedAt = state.viewedAt ?? now
            }
        }
        broadcastSSE(
            TickerResponseStreamEvent(
                event: "interaction.viewed",
                interactionID: interactionID,
                itemID: item.id,
                ownerPrincipalID: interaction.ownerPrincipalID,
                status: .viewed,
                response: nil,
                timestamp: now
            )
        )
    }

    @discardableResult
    public func commitResponse(
        interactionID: String,
        actionID: String,
        inputText: String? = nil,
        formValues: [String: String] = [:],
        checkedIDs: [String: [String]] = [:],
        selectedChoices: [String: [String]] = [:],
        selectedVariantID: String? = nil,
        visualPins: [TickerParsedVisualPin] = [],
        decisionAnswers: [String: TickerDecisionItemAnswer] = [:],
        convertedDecisions: [TickerConvertedDecision] = [],
        responder: String = "Tiago",
        answeringSession: String? = nil,
        store: TickerStore = .shared
    ) -> TickerCommitResult {
        guard let item = store.item(interactionID: interactionID),
              let interaction = item.interaction,
              interaction.toSessionID == answeringSession || (answeringSession == nil && interaction.escalatedToHumanAt != nil) else {
            return .notFound
        }

        if interaction.isExpiredNow {
            expireInteraction(
                interactionID: interactionID,
                itemID: item.id,
                ownerPrincipalID: interaction.ownerPrincipalID,
                store: store
            )
            return .closed(.expired)
        }

        let trimmedActionID = actionID.trimmingCharacters(in: .whitespacesAndNewlines)

        if interaction.status == .responded, let existing = interaction.response {
            if existing.actionID == trimmedActionID {
                return .alreadyResponded(existing)
            }
            return .conflict(existing: existing)
        }

        if interaction.status.isTerminal {
            return .closed(interaction.status)
        }

        // The converted-decisions action exists only together with the answers it carries, and only from Tiago.
        let convertedAction = !convertedDecisions.isEmpty && answeringSession == nil
            && trimmedActionID == TickerCardAction.convertedDecisions.id ? TickerCardAction.convertedDecisions : nil
        guard let matchedAction = convertedAction ?? interaction.action(id: trimmedActionID) else {
            return .invalidAction
        }

        let now = Date()
        let response = TickerUserResponse(
            actionID: matchedAction.id,
            actionLabel: matchedAction.label,
            inputText: inputText,
            formValues: formValues,
            checkedIDs: checkedIDs,
            selectedChoices: selectedChoices,
            selectedVariantID: selectedVariantID,
            visualPins: visualPins,
            decisionAnswers: decisionAnswers,
            convertedDecisions: convertedAction == nil ? [] : convertedDecisions,
            respondedAt: now,
            responder: responder, responderKind: answeringSession == nil ? "human" : "agent"
        )

        let persisted = store.updateInteraction(interactionID: interactionID, indexHistory: item.streamID != nil) { state in
            state.status = .responded
            // The agent must be able to reopen the question with the facts the user asked for.
            if response.asksForContext { state.multiTurn = true }
            state.viewedAt = state.viewedAt ?? now
            state.resetRecovery()
            state.response = response
            // Keep the responder visible on both human and session-addressed turns.
            let note = response.inputText ?? ""
            let values = response.selectedChoices.sorted { $0.key < $1.key }.flatMap(\.value)
                + response.formValues.sorted { $0.key < $1.key }.map(\.value).filter { $0 != note && !$0.isEmpty }
            let decisions = response.decisionAnswers.sorted { $0.key < $1.key }.map {
                [$0.key, $0.value.choice.rawValue, $0.value.note].compactMap { $0 }.joined(separator: " · ")
            }
            let review = response.visualPins.map { "#\($0.number) \($0.comment)" }
            let extra = decisions + review + response.checkedIDs.values.flatMap { $0 } + [response.selectedVariantID].compactMap { $0 }
            let turnText = ([note] + values + extra).filter { !$0.isEmpty }.joined(separator: " · ")
            state.threadMessages.append(
                TickerThreadMessage(
                    id: response.id, role: answeringSession == nil ? .human : .agent,
                    author: responder,
                    text: turnText.isEmpty ? matchedAction.label : turnText,
                    actionLabel: matchedAction.label,
                    timestamp: now
                )
            )
            if state.threadMessages.count > 40 {
                state.threadMessages = Array(state.threadMessages.suffix(40))
            }
        }
        guard let savedInteraction = persisted?.interaction else {
            return .persistenceFailed(store.lastPersistenceError ?? "Falha ao salvar resposta no disco.")
        }
        if item.streamID == nil {
            do {
                try TickerResponseInboxStore(board: store).record(
                    .init(itemID: item.id, interaction: savedInteraction, response: response)
                )
            } catch {
                store.updateInteraction(interactionID: interactionID) { $0 = interaction }
                return .persistenceFailed("Falha ao salvar resposta na caixa de entrada.")
            }
        }
        store.markRead(id: item.id, isRead: answeringSession == nil)

        let outcome = TickerWaitOutcome(
            status: .responded,
            interactionID: interactionID,
            itemID: item.id,
            response: response,
            timedOut: false,
            notFound: false,
            forbidden: false
        )
        // Check listeners before removing synchronous waiters. The wake itself runs after this commit.
        if let persisted { store.wake.autoWake(persisted, store: store, broker: self) }
        notifyInbox(interaction.ownerPrincipalID)
        _ = resumeAllWaiters(for: interactionID, outcome: outcome)

        let streamEvent = TickerResponseStreamEvent(
            event: "interaction.responded",
            interactionID: interactionID,
            itemID: item.id,
            ownerPrincipalID: interaction.ownerPrincipalID,
            status: .responded,
            response: response,
            timestamp: now
        )
        _ = broadcastSSE(streamEvent)

        // Note: We NEVER speculatively mark `deliveredToAgentAt` here before actual transport confirmation!
        // Delivery is stamped strictly when:
        // - HTTP/SSE transport completes with `sendError == nil` (TickerMCPServer),
        // - or a webhook callback returns HTTP 2xx for this exact `response.id`.
        let committedResponseID = response.id

        if let safeCallbackURL = TickerInteractionState.validatedSafeCallbackURL(interaction.callbackURL) {
            let payloadData = streamEvent.jsonData()
            let customDispatcher = self.callbackDispatcher
            if let customDispatcher {
                Task { @MainActor [weak self, weak store] in
                    await customDispatcher(safeCallbackURL, payloadData, interactionID)
                    if let self, let store {
                        self.markDeliveredToAgent(
                            interactionID: interactionID,
                            expectedResponseID: committedResponseID,
                            via: "webhook",
                            store: store
                        )
                    }
                }
            } else if !TickerInteractionRuntime.isRunningTests {
                Task(priority: .utility) { @MainActor [weak self, weak store] in
                    let result = await Self.postCallbackWebhook(
                        url: safeCallbackURL,
                        body: payloadData,
                        interactionID: interactionID
                    )
                    guard let self, let store else { return }
                    switch result {
                    case .success:
                        self.markDeliveredToAgent(
                            interactionID: interactionID,
                            expectedResponseID: committedResponseID,
                            via: "webhook",
                            store: store
                        )
                    case .failure(let err):
                        store.updateInteraction(interactionID: interactionID) { state in
                            // Guard against cross-turn race: only apply failure to the exact response we tried to send.
                            guard state.status == .responded,
                                  state.response?.id == committedResponseID,
                                  state.deliveredToAgentAt == nil else {
                                return
                            }
                            state.deliveryError = err.localizedDescription
                        }
                    }
                }
            }
        }

        return .committed(response)
    }

    /// The user writes to the sender of any message, in any state. These words never approve anything.
    @discardableResult
    public func say(_ text: String, itemID: UUID, responder: String = "Tiago", store: TickerStore = .shared) -> TickerCommitResult {
        let words = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !words.isEmpty, let item = store.items.first(where: { $0.id == itemID }), item.canReachSender else { return .notFound }
        if let state = item.interaction, state.status == .responded, state.deliveredToAgentAt == nil, state.agentReceipt == nil,
           let earlier = state.response, earlier.asksForContext {
            return amend(earlier, with: words, in: item, state: state, store: store)
        }
        if item.interaction?.effectiveStatus.isOpen != true {
            guard store.openConversation(itemID: itemID) else { return .persistenceFailed(store.lastPersistenceError ?? "") }
        }
        guard let id = store.items.first(where: { $0.id == itemID })?.interaction?.interactionID else { return .notFound }
        let result = commitResponse(interactionID: id, actionID: TickerCardAction.needMoreContext.id, inputText: words,
                                    responder: responder, store: store)
        if case .committed = result { return result }
        store.restore(item)
        return result
    }

    /// Combine unread messages only. A separate decision must keep its own action and response ID.
    private func amend(_ earlier: TickerUserResponse, with words: String, in item: TickerItem,
                       state: TickerInteractionState, store: TickerStore) -> TickerCommitResult {
        let both = TickerUserResponse(
            actionID: earlier.actionID, actionLabel: earlier.actionLabel,
            inputText: [earlier.inputText, words].compactMap { $0 }.joined(separator: "\n"), formValues: earlier.formValues,
            checkedIDs: earlier.checkedIDs, selectedChoices: earlier.selectedChoices,
            selectedVariantID: earlier.selectedVariantID, visualPins: earlier.visualPins,
            decisionAnswers: earlier.decisionAnswers, convertedDecisions: earlier.convertedDecisions, responder: earlier.responder)
        let saved = store.updateInteraction(interactionID: state.interactionID, indexHistory: false) { next in
            next.resetRecovery()
            next.response = both
            next.threadMessages.append(.init(role: .human, author: both.responder, text: words))
        }
        guard let saved, let updated = saved.interaction else { return .persistenceFailed(store.lastPersistenceError ?? "") }
        do {
            try TickerResponseInboxStore(board: store).record(.init(itemID: item.id, interaction: updated, response: both),
                                                              replacing: earlier.id)
        } catch {
            store.restore(item)
            return .persistenceFailed("Falha ao salvar resposta na caixa de entrada.")
        }
        store.wake.autoWake(saved, store: store, broker: self)
        notifyInbox(state.ownerPrincipalID)
        return .committed(both)
    }

    /// Stamps honest delivery ACK strictly for the exact `expectedResponseID` (preventing cross-turn races).
    public func markDeliveredToAgent(
        interactionID: String,
        expectedResponseID: UUID,
        via: String,
        store: TickerStore = .shared
    ) {
        let now = Date()
        // The board may have been cleared while the transport was sending.
        try? TickerResponseInboxStore(board: store).markDelivered([expectedResponseID], via: via, at: now, interactionID: interactionID)
        markBoardDelivery(interactionID: interactionID, expectedResponseID: expectedResponseID, via: via, at: now, store: store)
    }

    func markBoardDelivery(interactionID: String, expectedResponseID: UUID, via: String, at now: Date, store: TickerStore) {
        guard let item = store.item(interactionID: interactionID), item.streamID == nil,
              let interaction = item.interaction, interaction.status == .responded,
              interaction.response?.id == expectedResponseID, interaction.deliveredToAgentAt == nil else { return }
        store.updateInteraction(interactionID: interactionID) { state in
            state.deliveredToAgentAt = now
            state.deliveredVia = via
            state.deliveryError = nil
        }
    }

    public struct AgentReplyOutcome: Sendable, Equatable {
        public let itemID: UUID?
        public let interactionID: String
        public let status: TickerInteractionStatus
        public let turnCount: Int
        public let resolved: Bool
        public let idempotentReplay: Bool
        public let notFound: Bool
        public let forbidden: Bool
        public let conflict: Bool
        public let errorMessage: String?
    }

    public enum ReplyMode: String, Codable, Sendable {
        case ask, inform, resolve
    }

    private struct ReplyFingerprintPayload: Encodable {
        let mode: ReplyMode?
        let author: String
        let message: String
        let expectedResponseID: String?
        let fullContent: String?
        let blocks: [TickerWidgetBlock]?
        let actions: [TickerCardAction]?
        let input: TickerCardInputSpec?
        let expiresInSeconds: Int?
        let resolve: Bool
    }

    private static func computeReplyPayloadHash(
        mode: ReplyMode?,
        author: String,
        message: String,
        expectedResponseID: String?,
        fullContent: String?,
        blocks: [TickerWidgetBlock]?,
        actions: [TickerCardAction]?,
        input: TickerCardInputSpec?,
        expiresInSeconds: Int?,
        resolve: Bool
    ) -> String {
        let payload = ReplyFingerprintPayload(
            mode: mode,
            author: author,
            message: message,
            expectedResponseID: expectedResponseID,
            fullContent: fullContent.flatMap(TickerItem.sanitizeFullContent),
            blocks: blocks,
            actions: actions,
            input: input,
            expiresInSeconds: expiresInSeconds,
            resolve: resolve
        )
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let data = (try? encoder.encode(payload)) ?? Data()
        let digest = SHA256.hash(data: data)
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    /// Atomic, retry-safe, strictly validated multi-turn 2-way reply from the owning agent.
    /// Rejects expired, cancelled, already-completed, and non-multi-turn responded cards.
    @discardableResult
    public func appendAgentReply(
        interactionID: String,
        principalID: String? = nil,
        expectedResponseID: String? = nil,
        author: String? = nil,
        message: String,
        fullContent: String? = nil,
        blocks: [TickerWidgetBlock]? = nil,
        actions: [TickerCardAction]? = nil,
        input: TickerCardInputSpec? = nil,
        expiresInSeconds: Int? = nil,
        idempotencyKey: String? = nil,
        resolve: Bool = false,
        mode: ReplyMode? = nil,
        store: TickerStore = .shared
    ) -> AgentReplyOutcome {
        guard let item = store.item(interactionID: interactionID),
              let interaction = item.interaction else {
            return AgentReplyOutcome(
                itemID: nil,
                interactionID: interactionID,
                status: .cancelled,
                turnCount: 0,
                resolved: false,
                idempotentReplay: false,
                notFound: true,
                forbidden: false,
                conflict: false,
                errorMessage: "Interaction '\(interactionID)' not found."
            )
        }

        if !Self.isAuthorized(principalID: principalID, ownerPrincipalID: interaction.ownerPrincipalID) {
            return AgentReplyOutcome(
                itemID: item.id,
                interactionID: interactionID,
                status: interaction.effectiveStatus,
                turnCount: interaction.threadMessages.count,
                resolved: false,
                idempotentReplay: false,
                notFound: false,
                forbidden: true,
                conflict: false,
                errorMessage: "Forbidden: principal does not own interaction '\(interactionID)'."
            )
        }

        let trimmedMessage = message.trimmingCharacters(in: .whitespacesAndNewlines)
        let speaker = (author?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false)
            ? author!.trimmingCharacters(in: .whitespacesAndNewlines)
            : interaction.provenance
        let normalizedExpectedResponseID = expectedResponseID?.trimmingCharacters(in: .whitespacesAndNewlines)
        let questionFields = actions != nil || input != nil || blocks?.contains(where: \.isInput) == true
        let asks = questionFields || interaction.response?.asksForContext == true
        let effectiveMode = mode ?? (resolve ? .resolve : asks ? .ask : .inform)
        let resolve = effectiveMode == .resolve
        let replyHash = Self.computeReplyPayloadHash(
            mode: mode,
            author: speaker,
            message: trimmedMessage,
            expectedResponseID: normalizedExpectedResponseID,
            fullContent: fullContent,
            blocks: blocks,
            actions: actions,
            input: input,
            expiresInSeconds: expiresInSeconds,
            resolve: resolve
        )

        // Check idempotency BEFORE turn-state validation so retrying an already-applied continuation
        // with the exact same (idempotency_key, response_id) returns an idempotent replay instead of 409.
        let cleanReplyKey = idempotencyKey?.trimmingCharacters(in: .whitespacesAndNewlines)
        if let key = cleanReplyKey, !key.isEmpty,
           let existingRecord = interaction.handledReplyRecords[key] {
            if existingRecord.payloadHash != replyHash {
                return AgentReplyOutcome(
                    itemID: item.id,
                    interactionID: interactionID,
                    status: interaction.effectiveStatus,
                    turnCount: interaction.threadMessages.count,
                    resolved: existingRecord.resolved,
                    idempotentReplay: false,
                    notFound: false,
                    forbidden: false,
                    conflict: true,
                    errorMessage: "Conflict: idempotency_key '\(key)' was already used with different reply arguments."
                )
            }
            return AgentReplyOutcome(
                itemID: item.id,
                interactionID: interactionID,
                status: existingRecord.status,
                turnCount: existingRecord.turnCount,
                resolved: existingRecord.resolved,
                idempotentReplay: true,
                notFound: false,
                forbidden: false,
                conflict: false,
                errorMessage: nil
            )
        }

        if effectiveMode != .inform || normalizedExpectedResponseID != nil {
            guard let current = interaction.response, interaction.status == .responded,
                  normalizedExpectedResponseID.flatMap(UUID.init(uuidString:)) == current.id else {
                return AgentReplyOutcome(
                    itemID: item.id, interactionID: interactionID, status: interaction.effectiveStatus,
                    turnCount: interaction.threadMessages.count, resolved: false, idempotentReplay: false,
                    notFound: false, forbidden: false, conflict: true,
                    errorMessage: "Conflict: supply the current response_id. Use ticker_cancel_interaction for an unanswered question."
                )
            }
        }
        if effectiveMode == .inform && (questionFields || (mode == nil &&
            !(interaction.hasReceipt && interaction.agentReceipt?.phase == .received && interaction.response != nil))) {
            return AgentReplyOutcome(
                itemID: item.id, interactionID: interactionID, status: interaction.effectiveStatus,
                turnCount: interaction.threadMessages.count, resolved: false, idempotentReplay: false,
                notFound: false, forbidden: false, conflict: false,
                errorMessage: "Use mode=inform for a progress note without question fields, or mode=ask with the current response_id."
            )
        }

        guard !trimmedMessage.isEmpty else {
            return AgentReplyOutcome(
                itemID: item.id,
                interactionID: interactionID,
                status: interaction.effectiveStatus,
                turnCount: interaction.threadMessages.count,
                resolved: false,
                idempotentReplay: false,
                notFound: false,
                forbidden: false,
                conflict: false,
                errorMessage: "Error: 'message' cannot be empty."
            )
        }

        // Strict state-machine validation: never reopen expired, cancelled, completed, or single-turn cards!
        if interaction.isExpiredNow {
            expireInteraction(
                interactionID: interactionID,
                itemID: item.id,
                ownerPrincipalID: interaction.ownerPrincipalID,
                store: store
            )
            return AgentReplyOutcome(
                itemID: item.id,
                interactionID: interactionID,
                status: .expired,
                turnCount: interaction.threadMessages.count,
                resolved: false,
                idempotentReplay: false,
                notFound: false,
                forbidden: false,
                conflict: true,
                errorMessage: "Conflict: interaction '\(interactionID)' has expired."
            )
        }

        if interaction.status == .cancelled || interaction.status == .expired {
            return AgentReplyOutcome(
                itemID: item.id,
                interactionID: interactionID,
                status: interaction.status,
                turnCount: interaction.threadMessages.count,
                resolved: false,
                idempotentReplay: false,
                notFound: false,
                forbidden: false,
                conflict: true,
                errorMessage: "Conflict: interaction '\(interactionID)' is already \(interaction.status.rawValue)."
            )
        }

        if effectiveMode != .inform, let phase = interaction.agentReceipt?.phase, phase != .received {
            return AgentReplyOutcome(
                itemID: item.id,
                interactionID: interactionID,
                status: interaction.status,
                turnCount: interaction.threadMessages.count,
                resolved: true,
                idempotentReplay: false,
                notFound: false,
                forbidden: false,
                conflict: true,
                errorMessage: "Conflict: interaction '\(interactionID)' is already \(phase.rawValue)."
            )
        }

        if effectiveMode == .ask && interaction.status == .responded && !interaction.multiTurn {
            return AgentReplyOutcome(
                itemID: item.id,
                interactionID: interactionID,
                status: interaction.status,
                turnCount: interaction.threadMessages.count,
                resolved: false,
                idempotentReplay: false,
                notFound: false,
                forbidden: false,
                conflict: true,
                errorMessage: "Conflict: single-turn interaction '\(interactionID)' cannot be reopened (set multi_turn: true when creating)."
            )
        }

        let now = Date()

        var finalStatus: TickerInteractionStatus = interaction.status
        var finalTurns = interaction.threadMessages.count

        // Single atomic write mutating item (`fullContent`, `isRead`) AND `interaction` together!
        let persistedItem = store.updateItemAndInteraction(interactionID: interactionID, indexHistory: effectiveMode == .inform) { itemState, state in
            state.threadMessages.append(
                TickerThreadMessage(
                    role: .agent,
                    author: speaker,
                    text: trimmedMessage,
                    timestamp: now
                )
            )
            if state.threadMessages.count > 40 {
                state.threadMessages = Array(state.threadMessages.suffix(40))
            }
            if let fullContent {
                itemState.fullContent = TickerItem.sanitizeFullContent(fullContent)
            }
            if let blocks {
                state.blocks = blocks
            }
            if let actions, !actions.isEmpty {
                state.actions = actions
            }
            if let input {
                state.input = input
            }

            itemState.isRead = false
            if resolve {
                state.agentReceipt = TickerAgentReceipt(phase: .completed, declaredByAgent: true,
                                                        detail: trimmedMessage, updatedAt: now)
                state.nextRecoveryAt = nil
            } else if effectiveMode == .ask {
                state.multiTurn = true
                state.status = .pending
                state.response = nil
                state.resetRecovery()
                if state.actions.isEmpty {
                    state.actions = [
                        TickerCardAction(id: "reply", label: "Responder", style: .primary, requiresInput: true, closesCard: false),
                        TickerCardAction(id: "done", label: "Encerrar", style: .secondary, requiresInput: false, closesCard: true)
                    ]
                }
                if state.input == nil {
                    state.input = TickerCardInputSpec(
                        placeholder: "Continuar conversa com \(speaker)…",
                        multiline: true
                    )
                }
                if let expiresInSeconds {
                    let clamped = min(max(expiresInSeconds, 30), 86_400)
                    state.expiresAt = now.addingTimeInterval(TimeInterval(clamped))
                } else {
                    // A follow-up gives the user more time, never less than the question already had.
                    state.expiresAt = state.expiresAt.map { max($0, now.addingTimeInterval(1_800)) }
                }
                state.beginQuestion(at: now)
            }
            finalStatus = state.status
            finalTurns = state.threadMessages.count
            if let key = cleanReplyKey, !key.isEmpty {
                state.handledReplyRecords[key] = TickerReplyIdempotencyRecord(
                    payloadHash: replyHash,
                    resolved: resolve,
                    status: finalStatus,
                    turnCount: finalTurns
                )
            }
        }

        guard persistedItem != nil else {
            return AgentReplyOutcome(
                itemID: item.id,
                interactionID: interactionID,
                status: interaction.effectiveStatus,
                turnCount: interaction.threadMessages.count,
                resolved: false,
                idempotentReplay: false,
                notFound: false,
                forbidden: false,
                conflict: false,
                errorMessage: "Persistence error: \(store.lastPersistenceError ?? "failed to save reply")"
            )
        }

        do {
            if effectiveMode != .inform {
                try TickerResponseInboxStore(board: store).acknowledge(
                    item: item, phase: resolve ? "completed" : "continued", detail: trimmedMessage, date: now
                )
            }
        } catch {
            store.updateItemAndInteraction(interactionID: interactionID) { $0 = item; $1 = interaction }
            return AgentReplyOutcome(
                itemID: item.id, interactionID: interactionID, status: interaction.effectiveStatus,
                turnCount: interaction.threadMessages.count, resolved: false, idempotentReplay: false,
                notFound: false, forbidden: false, conflict: false,
                errorMessage: "Persistence error saving inbox receipt."
            )
        }
        if let persistedItem { TickerReader.shared.read(persistedItem) }
        if effectiveMode == .ask, let persistedItem { routeQuestion(persistedItem, store: store) }
        return AgentReplyOutcome(
            itemID: item.id,
            interactionID: interactionID,
            status: finalStatus,
            turnCount: finalTurns,
            resolved: resolve,
            idempotentReplay: false,
            notFound: false,
            forbidden: false,
            conflict: false,
            errorMessage: nil
        )
    }

    /// Alias for `commitResponse(...)` for callers using submit terminology.
    @discardableResult
    public func submitResponse(
        interactionID: String,
        actionID: String,
        inputText: String? = nil,
        formValues: [String: String] = [:],
        checkedIDs: [String: [String]] = [:],
        selectedChoices: [String: [String]] = [:],
        responder: String = "Tiago",
        store: TickerStore = .shared
    ) -> TickerCommitResult {
        commitResponse(
            interactionID: interactionID,
            actionID: actionID,
            inputText: inputText,
            formValues: formValues,
            checkedIDs: checkedIDs,
            selectedChoices: selectedChoices,
            responder: responder,
            store: store
        )
    }

    private final class CallbackNoRedirectDelegate: NSObject, URLSessionTaskDelegate, Sendable {
        func urlSession(
            _ session: URLSession,
            task: URLSessionTask,
            willPerformHTTPRedirection response: HTTPURLResponse,
            newRequest request: URLRequest,
            completionHandler: @escaping (URLRequest?) -> Void
        ) {
            // Security: never follow redirects on webhook callbacks so a loopback/Tailscale endpoint
            // cannot redirect the user's response payload to an arbitrary disallowed host.
            completionHandler(nil)
        }
    }

    private nonisolated static func postCallbackWebhook(
        url: URL,
        body: Data,
        interactionID: String
    ) async -> Result<Void, Error> {
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = 5.0
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue(interactionID, forHTTPHeaderField: "X-MiniBox-Interaction-ID")
        request.httpBody = body

        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 5.0
        config.timeoutIntervalForResource = 5.0
        config.httpCookieStorage = nil
        config.urlCache = nil
        let delegate = CallbackNoRedirectDelegate()
        let session = URLSession(configuration: config, delegate: delegate, delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }
        do {
            let (_, response) = try await session.data(for: request)
            if let http = response as? HTTPURLResponse {
                if (200...299).contains(http.statusCode) {
                    return .success(())
                }
                return .failure(NSError(
                    domain: "TickerWebhook",
                    code: http.statusCode,
                    userInfo: [NSLocalizedDescriptionKey: "Webhook retornou HTTP \(http.statusCode)"]
                ))
            }
            return .success(())
        } catch {
            return .failure(NSError(
                domain: "TickerWebhook",
                code: -1,
                userInfo: [NSLocalizedDescriptionKey: "Falha ao entregar webhook: \(error.localizedDescription)"]
            ))
        }
    }

    @discardableResult
    public func cancelInteraction(
        interactionID: String,
        principalID: String? = nil,
        store: TickerStore = .shared
    ) -> TickerWaitOutcome {
        guard let item = store.item(interactionID: interactionID),
              let interaction = item.interaction else {
            return TickerWaitOutcome(
                status: .cancelled,
                interactionID: interactionID,
                itemID: nil,
                response: nil,
                timedOut: false,
                notFound: true,
                forbidden: false
            )
        }

        if !Self.isAuthorized(principalID: principalID, ownerPrincipalID: interaction.ownerPrincipalID) {
            return TickerWaitOutcome(
                status: interaction.effectiveStatus,
                interactionID: interactionID,
                itemID: item.id,
                response: nil,
                timedOut: false,
                notFound: false,
                forbidden: true
            )
        }

        if interaction.isExpiredNow {
            expireInteraction(
                interactionID: interactionID,
                itemID: item.id,
                ownerPrincipalID: interaction.ownerPrincipalID,
                store: store
            )
            return TickerWaitOutcome(
                status: .expired,
                interactionID: interactionID,
                itemID: item.id,
                response: nil,
                timedOut: false,
                notFound: false,
                forbidden: false
            )
        }

        if interaction.status.isTerminal {
            return TickerWaitOutcome(
                status: interaction.status,
                interactionID: interactionID,
                itemID: item.id,
                response: interaction.response,
                timedOut: false,
                notFound: false,
                forbidden: false
            )
        }

        let now = Date()
        guard store.updateInteraction(interactionID: interactionID, { state in
            state.status = .cancelled
        }) != nil else {
            return TickerWaitOutcome(
                status: interaction.effectiveStatus,
                interactionID: interactionID,
                itemID: item.id,
                response: interaction.response,
                timedOut: false,
                notFound: false,
                forbidden: false
            )
        }

        let outcome = TickerWaitOutcome(
            status: .cancelled,
            interactionID: interactionID,
            itemID: item.id,
            response: nil,
            timedOut: false,
            notFound: false,
            forbidden: false
        )
        resumeAllWaiters(for: interactionID, outcome: outcome)

        broadcastSSE(
            TickerResponseStreamEvent(
                event: "interaction.cancelled",
                interactionID: interactionID,
                itemID: item.id,
                ownerPrincipalID: interaction.ownerPrincipalID,
                status: .cancelled,
                response: nil,
                timestamp: now
            )
        )

        return outcome
    }

    public func notifyDismissed(item: TickerItem) {
        guard let interaction = item.interaction, interaction.status.isOpen else {
            return
        }
        let finalStatus: TickerInteractionStatus = interaction.isExpiredNow ? .expired : .cancelled
        let eventName = finalStatus == .expired ? "interaction.expired" : "interaction.dismissed"

        let outcome = TickerWaitOutcome(
            status: finalStatus,
            interactionID: interaction.interactionID,
            itemID: item.id,
            response: nil,
            timedOut: false,
            notFound: false,
            forbidden: false
        )
        resumeAllWaiters(for: interaction.interactionID, outcome: outcome)

        broadcastSSE(
            TickerResponseStreamEvent(
                event: eventName,
                interactionID: interaction.interactionID,
                itemID: item.id,
                ownerPrincipalID: interaction.ownerPrincipalID,
                status: finalStatus,
                response: nil,
                timestamp: Date()
            )
        )
    }

    public func waitForResponse(
        interactionID: String,
        principalID: String? = nil,
        waitMs: Int = 0,
        store: TickerStore = .shared
    ) async -> TickerWaitOutcome {
        guard let item = store.item(interactionID: interactionID),
              let interaction = item.interaction else {
            return TickerWaitOutcome(
                status: .cancelled,
                interactionID: interactionID,
                itemID: nil,
                response: nil,
                timedOut: false,
                notFound: true,
                forbidden: false
            )
        }

        if !Self.isAuthorized(principalID: principalID, ownerPrincipalID: interaction.ownerPrincipalID) {
            return TickerWaitOutcome(
                status: interaction.effectiveStatus,
                interactionID: interactionID,
                itemID: item.id,
                response: nil,
                timedOut: false,
                notFound: false,
                forbidden: true
            )
        }

        if interaction.isExpiredNow {
            expireInteraction(
                interactionID: interactionID,
                itemID: item.id,
                ownerPrincipalID: interaction.ownerPrincipalID,
                store: store
            )
            return TickerWaitOutcome(
                status: .expired,
                interactionID: interactionID,
                itemID: item.id,
                response: nil,
                timedOut: false,
                notFound: false,
                forbidden: false
            )
        }

        if interaction.status.isTerminal {
            return TickerWaitOutcome(
                status: interaction.status,
                interactionID: interactionID,
                itemID: item.id,
                response: interaction.response,
                timedOut: false,
                notFound: false,
                forbidden: false
            )
        }

        if waitMs <= 0 || Task.isCancelled {
            return TickerWaitOutcome(
                status: interaction.status,
                interactionID: interactionID,
                itemID: item.id,
                response: nil,
                timedOut: false,
                notFound: false,
                forbidden: false
            )
        }

        let clampedMs = min(max(waitMs, 1), 300_000)
        let sleepMs: Int
        if let expiresAt = interaction.expiresAt {
            let remainingMs = max(1, Int(ceil(expiresAt.timeIntervalSinceNow * 1000.0)))
            sleepMs = min(clampedMs, remainingMs)
        } else {
            sleepMs = clampedMs
        }

        let waiterID = UUID()
        return await withTaskCancellationHandler {
            await withCheckedContinuation { (continuation: CheckedContinuation<TickerWaitOutcome, Never>) in
                if Task.isCancelled {
                    let current = store.item(interactionID: interactionID)
                    continuation.resume(returning: TickerWaitOutcome(
                        status: current?.interaction?.effectiveStatus ?? interaction.status,
                        interactionID: interactionID,
                        itemID: current?.id ?? item.id,
                        response: current?.interaction?.response,
                        timedOut: false,
                        notFound: current == nil,
                        forbidden: false
                    ))
                    return
                }

                if let principalID { supersedeWaits(for: principalID) }
                let timeoutTask = Task { @MainActor [weak self] in
                    do {
                        try await Task.sleep(for: .milliseconds(sleepMs))
                    } catch {
                        return
                    }
                    self?.resolveWaiterTimeout(
                        interactionID: interactionID,
                        waiterID: waiterID,
                        store: store
                    )
                }

                self.waiters[interactionID, default: [:]][waiterID] = WaiterEntry(
                    principalID: principalID,
                    continuation: continuation,
                    timeoutTask: timeoutTask
                )
            }
        } onCancel: {
            Task { @MainActor [weak self] in
                self?.cancelWaiter(
                    interactionID: interactionID,
                    waiterID: waiterID,
                    store: store
                )
            }
        }
    }

    @discardableResult
    public func subscribeSSE(
        principalID: String? = nil,
        onForceClose: (@MainActor @Sendable () -> Void)? = nil,
        handler: @escaping @Sendable (TickerResponseStreamEvent) -> Void
    ) -> UUID {
        let id = UUID()
        let cleanedPrincipal = principalID?.trimmingCharacters(in: .whitespacesAndNewlines)
        sseSubscribers[id] = SSESubscriberEntry(
            principalID: (cleanedPrincipal?.isEmpty == false) ? cleanedPrincipal : nil,
            onForceClose: onForceClose,
            handler: handler
        )
        return id
    }

    public func unsubscribeSSE(_ id: UUID) {
        sseSubscribers.removeValue(forKey: id)
    }

    public func closeSSEStreams(forPrincipalID id: String) {
        let needle = id.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !needle.isEmpty else { return }
        notifyInbox(needle)
        principalHeartbeats[needle] = nil
        var toClose: [SSESubscriberEntry] = []
        for (subID, entry) in sseSubscribers {
            if entry.principalID == needle {
                toClose.append(entry)
                sseSubscribers.removeValue(forKey: subID)
            }
        }
        for entry in toClose {
            entry.onForceClose?()
        }

        // Also immediately terminate any open long-poll waiters belonging to the revoked principal
        // so a revoked token can never receive a subsequent human response.
        var revokedWaiters: [(String, WaiterEntry)] = []
        for (interactionID, bucket) in waiters {
            var remaining: [UUID: WaiterEntry] = [:]
            for (waiterID, entry) in bucket {
                if entry.principalID == needle {
                    revokedWaiters.append((interactionID, entry))
                } else {
                    remaining[waiterID] = entry
                }
            }
            if remaining.isEmpty {
                waiters.removeValue(forKey: interactionID)
            } else {
                waiters[interactionID] = remaining
            }
        }
        for (interactionID, entry) in revokedWaiters {
            entry.timeoutTask.cancel()
            entry.continuation.resume(returning: TickerWaitOutcome(
                status: .pending,
                interactionID: interactionID,
                itemID: nil,
                response: nil,
                timedOut: false,
                notFound: false,
                forbidden: true
            ))
        }
    }

    // MARK: - Private Broker Helpers

    private static func isAuthorized(principalID: String?, ownerPrincipalID: String) -> Bool {
        guard let principalID else { return true }
        let cleanOwner = ownerPrincipalID.trimmingCharacters(in: .whitespacesAndNewlines)
        if cleanOwner.isEmpty {
            // Fail closed: ownerless interactions are only accessible by the local principal.
            return principalID == "local"
        }
        return cleanOwner == principalID
    }

    private func expireInteraction(
        interactionID: String,
        itemID: UUID,
        ownerPrincipalID: String,
        store: TickerStore
    ) {
        let now = Date()
        if store.item(interactionID: interactionID)?.interaction?.toSessionID != nil { notifyInbox(ownerPrincipalID) }
        store.updateInteraction(interactionID: interactionID) { state in
            if state.status.isOpen {
                state.status = .expired
            }
        }
        let outcome = TickerWaitOutcome(
            status: .expired,
            interactionID: interactionID,
            itemID: itemID,
            response: nil,
            timedOut: false,
            notFound: false,
            forbidden: false
        )
        resumeAllWaiters(for: interactionID, outcome: outcome)
        broadcastSSE(
            TickerResponseStreamEvent(
                event: "interaction.expired",
                interactionID: interactionID,
                itemID: itemID,
                ownerPrincipalID: ownerPrincipalID,
                status: .expired,
                response: nil,
                timestamp: now
            )
        )
    }

    private func resolveWaiterTimeout(interactionID: String, waiterID: UUID, store: TickerStore) {
        guard let item = store.item(interactionID: interactionID),
              let interaction = item.interaction else {
            if let entry = removeWaiter(interactionID: interactionID, waiterID: waiterID) {
                entry.timeoutTask.cancel()
                entry.continuation.resume(returning: TickerWaitOutcome(
                    status: .cancelled,
                    interactionID: interactionID,
                    itemID: nil,
                    response: nil,
                    timedOut: false,
                    notFound: true,
                    forbidden: false
                ))
            }
            return
        }

        if interaction.isExpiredNow {
            expireInteraction(
                interactionID: interactionID,
                itemID: item.id,
                ownerPrincipalID: interaction.ownerPrincipalID,
                store: store
            )
            return
        }

        guard let entry = removeWaiter(interactionID: interactionID, waiterID: waiterID) else {
            return
        }
        entry.timeoutTask.cancel()
        entry.continuation.resume(returning: TickerWaitOutcome(
            status: interaction.status,
            interactionID: interactionID,
            itemID: item.id,
            response: interaction.response,
            timedOut: interaction.status.isOpen,
            notFound: false,
            forbidden: false
        ))
    }

    private func cancelWaiter(interactionID: String, waiterID: UUID, store: TickerStore) {
        guard let entry = removeWaiter(interactionID: interactionID, waiterID: waiterID) else {
            return
        }
        entry.timeoutTask.cancel()
        let item = store.item(interactionID: interactionID)
        let status = item?.interaction?.effectiveStatus ?? .cancelled
        entry.continuation.resume(returning: TickerWaitOutcome(
            status: status,
            interactionID: interactionID,
            itemID: item?.id,
            response: item?.interaction?.response,
            timedOut: false,
            notFound: item == nil,
            forbidden: false
        ))
    }

    private func removeWaiter(interactionID: String, waiterID: UUID) -> WaiterEntry? {
        guard var map = waiters[interactionID],
              let entry = map.removeValue(forKey: waiterID) else {
            return nil
        }
        if map.isEmpty {
            waiters.removeValue(forKey: interactionID)
        } else {
            waiters[interactionID] = map
        }
        return entry
    }

    @discardableResult
    private func resumeAllWaiters(for interactionID: String, outcome: TickerWaitOutcome) -> Int {
        guard let map = waiters.removeValue(forKey: interactionID) else { return 0 }
        for entry in map.values {
            entry.timeoutTask.cancel()
            entry.continuation.resume(returning: outcome)
        }
        return map.count
    }

    @discardableResult
    private func broadcastSSE(_ event: TickerResponseStreamEvent) -> Int {
        let eventOwner = event.ownerPrincipalID.trimmingCharacters(in: .whitespacesAndNewlines)
        let entries = Array(sseSubscribers.values)
        var deliveredCount = 0
        for entry in entries {
            if let subscriberPrincipal = entry.principalID {
                if eventOwner.isEmpty {
                    guard subscriberPrincipal == "local" else { continue }
                } else if eventOwner != subscriberPrincipal {
                    continue
                }
            }
            entry.handler(event)
            deliveredCount += 1
        }
        return deliveredCount
    }
}

// MARK: - Scoped Agent Principals & Tokens

public enum TickerPrincipalScope: String, Codable, CaseIterable, Identifiable, Sendable {
    case tickerOnly = "ticker_only"
    case fullSuite = "full_suite"

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .tickerOnly: return "Só o Radar"
        case .fullSuite: return "Veto completo"
        }
    }

    public var subtitle: String {
        switch self {
        case .tickerOnly: return "Fala com você pelo Radar. Não vê o Chat nem as capturas."
        case .fullSuite: return "Radar, Chat e capturas."
        }
    }

    public var allowsBridgedTools: Bool {
        self == .fullSuite
    }
}

public struct TickerPrincipalRecord: Identifiable, Codable, Equatable, Sendable {
    public let id: String
    public var name: String
    public var scope: TickerPrincipalScope
    public let tokenPrefix: String
    public let createdAt: Date
    public var lastUsedAt: Date?

    public init(
        id: String,
        name: String,
        scope: TickerPrincipalScope,
        tokenPrefix: String,
        createdAt: Date = Date(),
        lastUsedAt: Date? = nil
    ) {
        self.id = id
        self.name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        self.scope = scope
        self.tokenPrefix = tokenPrefix
        self.createdAt = createdAt
        self.lastUsedAt = lastUsedAt
    }

    public func toDictionary() -> [String: Any] {
        var dict: [String: Any] = [
            "id": id,
            "name": name,
            "scope": scope.rawValue,
            "token_prefix": tokenPrefix,
            "created_at": TickerInteractionRuntime.iso8601String(from: createdAt)
        ]
        if let lastUsedAt {
            dict["last_used_at"] = TickerInteractionRuntime.iso8601String(from: lastUsedAt)
        }
        return dict
    }
}

public struct TickerAuthenticatedPrincipal: Equatable, Sendable {
    public let id: String
    public let displayName: String
    public let scope: TickerPrincipalScope
    public let isLegacyToken: Bool

    public init(
        id: String,
        displayName: String,
        scope: TickerPrincipalScope,
        isLegacyToken: Bool
    ) {
        self.id = id
        self.displayName = displayName
        self.scope = scope
        self.isLegacyToken = isLegacyToken
    }

    public func canAccessInteraction(_ state: TickerInteractionState) -> Bool {
        let owner = state.ownerPrincipalID.trimmingCharacters(in: .whitespacesAndNewlines)
        if owner.isEmpty {
            // Fail closed: legacy/ownerless interactions are only accessible by the local full-suite principal.
            return id == "local" && scope == .fullSuite
        }
        return owner == id
    }
}

public protocol TickerPrincipalSecretStore: Sendable {
    func secret(forPrincipalID id: String) -> String?
    func setSecret(_ secret: String, forPrincipalID id: String)
    func removeSecret(forPrincipalID id: String)
}

struct TickerSecretStorage: Sendable {
    static let displayName = useKeychain ? "macOS Keychain" : "Armazenamento local protegido (0600)"
    let service: String
    private let testStore = TickerInteractionRuntime.isRunningTests ? TickerInMemoryPrincipalSecretStore() : nil
    private static let useKeychain = MiniBoxProtectedSecretStore.hasAppleTeamSignedRuntime()

    init(service: String) {
        self.service = service
    }

    func read(_ account: String) -> String? {
        if let testStore { return testStore.secret(forPrincipalID: account) }
        if Self.useKeychain || account.hasPrefix("mac_") { return try? readKeychain(account) }
        return MiniBoxProtectedSecretStore.shared.readMigratingLegacyKeychain(
            service: service, account: account,
            legacyRead: { try readKeychain(account) },
            legacyDelete: { SecItemDelete(query(account) as CFDictionary) }
        )
    }

    func set(_ token: String, account: String) {
        let trimmed = token.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return remove(account) }
        if let testStore { return testStore.setSecret(trimmed, forPrincipalID: account) }
        guard Self.useKeychain || account.hasPrefix("mac_") else {
            try? MiniBoxProtectedSecretStore.shared.save(token: trimmed, service: service, account: account)
            return
        }
        let value = [kSecValueData as String: Data(trimmed.utf8)]
        var attrs = query(account)
        if SecItemUpdate(attrs as CFDictionary, value as CFDictionary) == errSecItemNotFound {
            attrs[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
            attrs[kSecValueData as String] = Data(trimmed.utf8)
            SecItemAdd(attrs as CFDictionary, nil)
        }
    }

    func remove(_ account: String) {
        if let testStore { return testStore.removeSecret(forPrincipalID: account) }
        if Self.useKeychain || account.hasPrefix("mac_") {
            SecItemDelete(query(account) as CFDictionary)
        } else {
            MiniBoxProtectedSecretStore.shared.delete(service: service, account: account)
        }
    }

    private func query(_ account: String) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
    }

    private func readKeychain(_ account: String) throws -> String? {
        var attrs = query(account)
        attrs[kSecReturnData as String] = true
        attrs[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: AnyObject?
        let status = SecItemCopyMatching(attrs as CFDictionary, &result)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess else { throw NSError(domain: NSOSStatusErrorDomain, code: Int(status)) }
        guard let data = result as? Data, let token = String(data: data, encoding: .utf8), !token.isEmpty
        else { throw POSIXError(.EIO) }
        return token
    }
}

public final class TickerKeychainPrincipalSecretStore: TickerPrincipalSecretStore {
    public static let shared = TickerKeychainPrincipalSecretStore()
    private let storage = TickerSecretStorage(service: "com.tiago.minibox.ticker.principals")

    public init() {}

    public func secret(forPrincipalID id: String) -> String? {
        storage.read(id)
    }

    public func setSecret(_ secret: String, forPrincipalID id: String) {
        storage.set(secret, account: id)
    }

    public func removeSecret(forPrincipalID id: String) {
        storage.remove(id)
    }
}

public final class TickerInMemoryPrincipalSecretStore: TickerPrincipalSecretStore, @unchecked Sendable {
    private let lock = NSLock()
    private var storage: [String: String] = [:]

    public init() {}

    public func secret(forPrincipalID id: String) -> String? {
        lock.lock()
        defer { lock.unlock() }
        return storage[id]
    }

    public func setSecret(_ secret: String, forPrincipalID id: String) {
        lock.lock()
        defer { lock.unlock() }
        let trimmed = secret.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            storage.removeValue(forKey: id)
        } else {
            storage[id] = trimmed
        }
    }

    public func removeSecret(forPrincipalID id: String) {
        lock.lock()
        defer { lock.unlock() }
        storage.removeValue(forKey: id)
    }
}

@MainActor
@Observable
public final class TickerPrincipalStore {
    public static let shared = TickerPrincipalStore()

    public nonisolated static let defaultsKey = "minibox.ticker.principals"

    public nonisolated static var defaultSecretStore: any TickerPrincipalSecretStore {
        if TickerInteractionRuntime.isRunningTests {
            return TickerInMemoryPrincipalSecretStore()
        }
        return TickerKeychainPrincipalSecretStore.shared
    }

    public private(set) var principals: [TickerPrincipalRecord] = []
    public private(set) var pairing: TickerMacPairing?
    private static let tailnetKey = "minibox.ticker.pairedHost"
    var tailnetURL: String? {
        guard let raw = defaults.string(forKey: Self.tailnetKey),
              let host = MiniBoxAgentSkillInstaller.tailscaleHostname(raw) else { return nil }
        return "https://\(host):14789"
    }

    public func beginPairing(name: String, host: String, now: Date = Date()) {
        pairing = TickerMacPairing(name: name, host: host, now: now)
    }

    public func cancelPairing() { pairing = nil }

    func redeem(code: String, host: String, now: Date = Date()) -> String? {
        guard var challenge = pairing, challenge.expires > now else { pairing = nil; return nil }
        guard host == challenge.host else { return nil }
        guard code.utf8.count == 8, Self.constantTimeEquals(code, challenge.code) else {
            challenge.attempts += 1
            pairing = challenge.attempts < 5 ? challenge : nil
            return nil
        }
        pairing = nil
        let id = "mac_" + UUID().uuidString
        let token = Self.generatePrincipalToken()
        secretStore.setSecret(token, forPrincipalID: id)
        guard secretStore.secret(forPrincipalID: id) == token else {
            secretStore.removeSecret(forPrincipalID: id)
            return nil
        }
        principals.insert(.init(id: id, name: challenge.name, scope: .tickerOnly,
                                tokenPrefix: "", createdAt: now), at: 0)
        defaults.set(host, forKey: Self.tailnetKey)
        save()
        return token
    }

    private let defaults: UserDefaults

    func sessionDigest(_ id: String) -> String? {
        defaults.string(forKey: "minibox.ticker.session." + id)
    }

    func issueSessionKey(_ id: String) -> String? {
        guard id.hasPrefix("local:") else { return nil }
        let key = Self.generatePrincipalToken()
        defaults.set(MiniBoxContextVault.sha256Hex(key), forKey: "minibox.ticker.session." + id)
        return key
    }

    /// Local sessions that can lock themselves out: those with a session key or a bound T3 thread.
    /// Sorted, without the "local:" prefix, for the reset rows in Settings.
    public func resettableSessionIDs() -> [String] {
        var ids = Set<String>()
        for (key, value) in defaults.dictionaryRepresentation() {
            if key.hasPrefix("minibox.ticker.session.local:") {
                ids.insert(String(key.dropFirst("minibox.ticker.session.local:".count)))
            } else if key.hasPrefix("minibox.ticker.origin."), let owner = value as? String, owner.hasPrefix("local:") {
                ids.insert(String(owner.dropFirst(6)))
            }
        }
        return ids.sorted()
    }

    func clearSessionKeyAndOrigins(_ id: String) {
        defaults.removeObject(forKey: "minibox.ticker.session." + id)
        for key in defaults.dictionaryRepresentation().keys where key.hasPrefix("minibox.ticker.origin.") && defaults.string(forKey: key) == id {
            defaults.removeObject(forKey: key)
        }
    }

    func originOwner(_ origin: TickerReplyOrigin, bindTo owner: String? = nil) -> String? {
        let key = "minibox.ticker.origin." + MiniBoxContextVault.sha256Hex(origin.link.absoluteString)
        if let owner { defaults.set(owner, forKey: key) }
        return defaults.string(forKey: key)
    }
    private let secretStore: any TickerPrincipalSecretStore
    private let responseBroker: TickerResponseBroker

    public init(
        defaults: UserDefaults = .standard,
        secretStore: any TickerPrincipalSecretStore = TickerPrincipalStore.defaultSecretStore,
        responseBroker: TickerResponseBroker = .shared
    ) {
        self.defaults = defaults
        self.secretStore = secretStore
        self.responseBroker = responseBroker
        load()
    }

    public func createPrincipal(
        name: String,
        scope: TickerPrincipalScope = .tickerOnly
    ) -> (record: TickerPrincipalRecord, rawToken: String) {
        let cleanedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let finalName = cleanedName.isEmpty ? "Remote Agent" : cleanedName
        let id = "pr_\(UUID().uuidString.replacingOccurrences(of: "-", with: "").prefix(12).lowercased())"
        let rawToken = Self.generatePrincipalToken()
        let prefix = String(rawToken.prefix(12))

        secretStore.setSecret(rawToken, forPrincipalID: id)

        let record = TickerPrincipalRecord(
            id: id,
            name: finalName,
            scope: scope,
            tokenPrefix: prefix,
            createdAt: Date(),
            lastUsedAt: nil
        )
        principals.insert(record, at: 0)
        save()
        return (record: record, rawToken: rawToken)
    }

    public func isPrincipalActive(id: String) -> Bool {
        let cleaned = id.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else { return false }
        return principals.contains(where: { $0.id == cleaned })
    }

    @discardableResult
    public func revokePrincipal(id: String) -> Bool {
        let cleaned = id.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else { return false }
        secretStore.removeSecret(forPrincipalID: cleaned)
        let before = principals.count
        principals.removeAll(where: { $0.id == cleaned })
        let removed = principals.count != before
        if removed { save() }
        responseBroker.closeSSEStreams(forPrincipalID: cleaned)
        if responseBroker !== TickerResponseBroker.shared {
            TickerResponseBroker.shared.closeSSEStreams(forPrincipalID: cleaned)
        }
        return removed
    }

    public func authenticate(
        bearerToken: String?,
        legacyToken: String? = nil
    ) -> TickerAuthenticatedPrincipal? {
        guard let provided = bearerToken?.trimmingCharacters(in: .whitespacesAndNewlines),
              !provided.isEmpty else {
            return nil
        }

        // Check scoped principals first using constant-time comparison across all entries
        var matchedIndex: Int?
        for idx in principals.indices {
            if let stored = secretStore.secret(forPrincipalID: principals[idx].id),
               Self.constantTimeEquals(provided, stored) {
                matchedIndex = idx
            }
        }

        if let idx = matchedIndex {
            principals[idx].lastUsedAt = Date()
            save()
            let record = principals[idx]
            return TickerAuthenticatedPrincipal(
                id: record.id,
                displayName: record.name,
                scope: record.scope,
                isLegacyToken: false
            )
        }

        if let legacy = legacyToken?.trimmingCharacters(in: .whitespacesAndNewlines),
           !legacy.isEmpty,
           Self.constantTimeEquals(provided, legacy) {
            return TickerAuthenticatedPrincipal(
                id: "legacy",
                displayName: "Local Agent",
                scope: .fullSuite,
                isLegacyToken: true
            )
        }

        return nil
    }

    public nonisolated static func constantTimeEquals(_ lhs: String, _ rhs: String) -> Bool {
        let a = Array(lhs.utf8)
        let b = Array(rhs.utf8)
        let maxLen = max(a.count, b.count)
        guard maxLen > 0 else { return false }
        var diff: UInt8 = (a.count == b.count) ? 0 : 1
        for i in 0..<maxLen {
            let x: UInt8 = i < a.count ? a[i] : 0
            let y: UInt8 = i < b.count ? b[i] : 0
            diff |= (x ^ y)
        }
        return diff == 0
    }

    public nonisolated static func generatePrincipalToken() -> String {
        var bytes = [UInt8](repeating: 0, count: 24)
        let status = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
        if status == errSecSuccess {
            let hex = bytes.map { String(format: "%02x", $0) }.joined()
            return "mbtp_\(hex)"
        }
        let fallback = (UUID().uuidString + UUID().uuidString)
            .replacingOccurrences(of: "-", with: "")
            .lowercased()
        return "mbtp_\(fallback.prefix(48))"
    }

    private func load() {
        guard let data = defaults.data(forKey: Self.defaultsKey) else {
            principals = []
            return
        }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        if let decoded = try? decoder.decode([TickerPrincipalRecord].self, from: data) {
            principals = decoded
        } else {
            principals = []
        }
    }

    private func save() {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        if let data = try? encoder.encode(principals) {
            defaults.set(data, forKey: Self.defaultsKey)
        }
    }
}
