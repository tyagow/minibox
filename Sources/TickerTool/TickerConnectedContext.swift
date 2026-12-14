import CryptoKit
import Foundation
import MiniBoxCore

private let credentialPattern = try? NSRegularExpression(pattern:
    #"(?is)-----BEGIN [A-Z0-9 ]*PRIVATE KEY-----.*?(?:-----END [A-Z0-9 ]*PRIVATE KEY-----|\z)|\b(?:Bearer|Basic)(?:\s|\\[nrt])+[^\s"',;\\]+|\b(?:https?|wss?|ftp|postgres(?:ql)?|mysql|redis|mongodb(?:\+srv)?|amqp)://[^\s:/@]+:[^\s/@]+@|\b(?:sk-|ghp_|gho_|ghu_|ghs_|github_pat_|glpat-|xox[baprs]-|AKIA|ASIA|AIza|mbtp?_)[A-Za-z0-9_+./=-]+|(?:\b|_)(?:api[_-]?key|client[_-]?secret|consumer[_-]?secret|signing[_-]?secret|webhook[_-]?secret|shared[_-]?secret|secret[_-]?key|private[_-]?key|access[_-]?token|refresh[_-]?token|id[_-]?token|auth[_-]?token|session[_-]?token|secret|password|passwd|pwd|token|authorization)(?:\\?["'])?(?:\s|\\[nrt])*[:=](?:\s|\\[nrt])*(?:(?:Bearer|Basic|Token|ApiKey)(?:\s|\\[nrt])+)?(?:\\"(?:\\.|[^"\\])*(?:\\"|\z)|"(?:\\.|[^"\\])*(?:"|\z)|'(?:\\.|[^'\\])*(?:'|\z)|[^\s,;&{}\[\]"\\]+)"#)

private let sensitiveContainerKeyPattern = try? NSRegularExpression(pattern:
    #"(?is)(?:\b|_)(?:api[_-]?key|client[_-]?secret|consumer[_-]?secret|signing[_-]?secret|webhook[_-]?secret|shared[_-]?secret|secret[_-]?key|private[_-]?key|access[_-]?token|refresh[_-]?token|id[_-]?token|auth[_-]?token|session[_-]?token|credentials?|secret|password|passwd|pwd|token|authorization)(?:\\?["'])?(?:\s|\\[nrt])*[:=](?:\s|\\[nrt])*(?=[{\[])"#)

private let sensitiveKeyNamePattern = try? NSRegularExpression(pattern:
    #"(?i)(?:\b|_)(?:api[_-]?key|client[_-]?secret|consumer[_-]?secret|signing[_-]?secret|webhook[_-]?secret|shared[_-]?secret|secret[_-]?key|private[_-]?key|access[_-]?token|refresh[_-]?token|id[_-]?token|auth[_-]?token|session[_-]?token|credentials?|secret|password|passwd|pwd|token|authorization)(?:\b|_)"#)

func isSensitiveKeyLabel(_ label: String) -> Bool {
    guard let sensitiveKeyNamePattern else { return true }
    return sensitiveKeyNamePattern.firstMatch(in: label, range: NSRange(label.startIndex..., in: label)) != nil
}

/// Redacts entire JSON object/array values assigned to sensitive keys (e.g. `"secret": {"value": "..."}`,
/// including escaped embedded JSON like `"{\"secret\":{\"value\":\"abc}def\"}}"`)
/// so nested credentials can never survive scalar regex redaction.
private func redactSensitiveJSONContainers(_ value: String) -> String {
    guard let sensitiveContainerKeyPattern else { return "[REDACTED]" }
    var current = value
    var searchLocation = 0
    while searchLocation < (current as NSString).length {
        let ns = current as NSString
        let range = NSRange(location: searchLocation, length: ns.length - searchLocation)
        guard let match = sensitiveContainerKeyPattern.firstMatch(in: current, range: range),
              let startIdx = Range(match.range, in: current)?.lowerBound,
              let openIdx = Range(match.range, in: current)?.upperBound,
              openIdx < current.endIndex else {
            break
        }
        let isEscapedJSON = current[startIdx..<openIdx].contains("\\\"")
        let openChar = current[openIdx]
        let closeChar: Character = (openChar == "{") ? "}" : "]"
        var depth = 0
        var inDoubleQuote = false
        var inSingleQuote = false
        var idx = openIdx
        var endIdx = current.endIndex
        while idx < current.endIndex {
            let ch = current[idx]
            if ch == "\\" {
                // Count consecutive backslashes so escaped JSON delimiters (`\"` vs `\\\"`) are parsed accurately.
                var runEnd = idx
                var bsCount = 0
                while runEnd < current.endIndex && current[runEnd] == "\\" {
                    bsCount += 1
                    runEnd = current.index(after: runEnd)
                }
                if runEnd < current.endIndex {
                    let nextCh = current[runEnd]
                    if isEscapedJSON && nextCh == "\"" && !inSingleQuote {
                        // In JSON embedded as an escaped string, every literal backslash doubles twice (`\\\\`),
                        // so a real string delimiter has `4k + 1` backslashes (`\"`, `\\\\\"`, ...) whereas
                        // an escaped inner quote has `4k + 3` (`\\\"`, `\\\\\\\"`, ...).
                        if bsCount % 4 == 1 {
                            inDoubleQuote.toggle()
                        }
                        idx = current.index(after: runEnd)
                        continue
                    }
                    if bsCount % 2 == 1 {
                        // Odd backslash run escapes the following character (e.g. `\"`, `\'`, `\n`).
                        idx = current.index(after: runEnd)
                        continue
                    }
                }
                idx = runEnd
                continue
            }
            if inDoubleQuote {
                if !isEscapedJSON && ch == "\"" { inDoubleQuote = false }
            } else if inSingleQuote {
                if ch == "'" { inSingleQuote = false }
            } else if !isEscapedJSON && ch == "\"" {
                inDoubleQuote = true
            } else if ch == "'" {
                inSingleQuote = true
            } else if ch == openChar {
                depth += 1
            } else if ch == closeChar {
                depth -= 1
                if depth == 0 {
                    endIdx = current.index(after: idx)
                    break
                }
            }
            idx = current.index(after: idx)
        }
        current.replaceSubrange(startIdx..<endIdx, with: "[REDACTED]")
        let prefixNS = String(current[..<startIdx]) as NSString
        searchLocation = prefixNS.length + ("[REDACTED]" as NSString).length
    }
    return current
}

public func redactLikelySecrets(_ value: String) -> String {
    guard let credentialPattern else { return "[REDACTED]" }
    let containerRedacted = redactSensitiveJSONContainers(value)
    return credentialPattern.stringByReplacingMatches(in: containerRedacted, range: NSRange(containerRedacted.startIndex..., in: containerRedacted),
                                                        withTemplate: "[REDACTED]")
}

func sanitizeThreadMessagesForLocalInference(_ messages: [TickerThreadMessage]) -> [TickerThreadMessage] {
    messages.map { msg in
        TickerThreadMessage(
            id: msg.id,
            role: msg.role,
            author: redactLikelySecrets(msg.author),
            text: redactLikelySecrets(msg.text),
            actionLabel: msg.actionLabel.map(redactLikelySecrets),
            timestamp: msg.timestamp
        )
    }
}

func sanitizeBlocksForLocalInference(_ blocks: [TickerWidgetBlock]) -> [TickerWidgetBlock] {
    blocks.map { block in
        switch block {
        case let .callout(id, tone, title, body):
            return .callout(id: id, tone: tone, title: title.map(redactLikelySecrets), body: redactLikelySecrets(body))
        case let .keyValue(id, title, rows):
            let safeRows = rows.map { row in
                TickerKeyValueRow(
                    label: redactLikelySecrets(row.label),
                    value: isSensitiveKeyLabel(row.label) ? "[REDACTED]" : redactLikelySecrets(row.value),
                    badge: row.badge.map(redactLikelySecrets)
                )
            }
            return .keyValue(id: id, title: title.map(redactLikelySecrets), rows: safeRows)
        case let .codeDiff(id, title, language, snippet):
            return .codeDiff(id: id, title: title.map(redactLikelySecrets), language: language, snippet: redactLikelySecrets(snippet))
        case let .progress(id, label, value, detail):
            return .progress(id: id, label: redactLikelySecrets(label), value: value, detail: detail.map(redactLikelySecrets))
        case let .checklist(id, title, items):
            let safeItems = items.map { item in
                TickerChecklistItem(id: item.id, label: redactLikelySecrets(item.label), checked: item.checked)
            }
            return .checklist(id: id, title: title.map(redactLikelySecrets), items: safeItems)
        case let .choiceGroup(id, title, options, multiSelect):
            let safeOptions = options.map { opt in
                TickerChoiceOption(id: opt.id, label: redactLikelySecrets(opt.label), detail: opt.detail.map(redactLikelySecrets))
            }
            return .choiceGroup(id: id, title: title.map(redactLikelySecrets), options: safeOptions, multiSelect: multiSelect)
        case let .textInput(id, label, placeholder, multiline, defaultValue):
            return .textInput(id: id, label: label.map(redactLikelySecrets), placeholder: redactLikelySecrets(placeholder), multiline: multiline, defaultValue: defaultValue.map(redactLikelySecrets))
        }
    }
}

struct TickerContextSource: Identifiable {
    let id: MiniBoxContextReference
    let label: String
    let evidence: String

    init(card: TickerItem) {
        label = "Parecer de \(card.authenticatedSource ?? card.interaction?.provenance ?? card.authenticatedPrincipalID ?? card.source)"
        evidence = card.contextEvidence
        id = .init(source: "ticker", itemID: card.id, contentHash: MiniBoxContextVault.sha256Hex(label + "\n" + evidence))
    }

    init?(skill: MiniBoxContextVault.Entry) {
        guard skill.kind == .skill, skill.enabled else { return nil }
        // File-backed vault IDs are paths. Keep even the path out of the snapshot.
        let uuid = SHA256.hash(data: Data(skill.id.utf8)).withUnsafeBytes { UUID(uuid: $0.loadUnaligned(as: uuid_t.self)) }
        id = .init(source: "skill", itemID: uuid, contentHash: skill.contentHash)
        label = "\(skill.title)/SKILL.md"
        evidence = skill.body
    }

    init(snippet: MiniBoxPrismSnippet) {
        label = "Chat · \(snippet.title)"
        evidence = snippet.preview
        id = .init(source: "prism", itemID: snippet.id, contentHash: MiniBoxContextVault.sha256Hex(label + "\n" + evidence))
    }
}

extension TickerItem {
    var contextEvidence: String {
        let message = interaction?.threadMessages.last(where: { $0.role == .agent })
        let blocks = interaction?.blocks.compactMap { block -> String? in
            switch block {
            case let .callout(_, _, title, body): return [title, body].compactMap { $0 }.joined(separator: " · ")
            case let .keyValue(_, _, rows):
                return rows.map { row in
                    "\(row.label) · \(isSensitiveKeyLabel(row.label) ? "[REDACTED]" : row.value)"
                }.joined(separator: "\n")
            case let .codeDiff(_, _, _, snippet): return snippet
            case let .progress(_, label, _, detail): return [label, detail].compactMap { $0 }.joined(separator: " · ")
            case .checklist, .choiceGroup, .textInput: return nil
            }
        }.joined(separator: "\n")
        return [text, details, message?.text, interaction?.agentReceipt?.detail, blocks, fullContent]
            .compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: "\n")
    }
}

struct TickerConnectedContext {
    let snapshot: MiniBoxContextSnapshot
    let sources: [TickerContextSource]
    let text: String

    @MainActor init(references: [MiniBoxContextReference], store: TickerStore,
                    vault: MiniBoxContextVault = .shared, bus: MiniBoxUnifiedSurfaceBus = .shared) {
        // Only cards follow live updates. Replacing a skill or snippet requires re-selection.
        let resolved = references.prefix(12).compactMap { ref -> TickerContextSource? in
            switch ref.source {
            case "ticker":
                return store.items.first { $0.id == ref.itemID && !$0.isExpired() }.map(TickerContextSource.init(card:))
            case "skill":
                return vault.entries.lazy.compactMap(TickerContextSource.init(skill:)).first { $0.id == ref }
            case "prism":
                return bus.prismSnippets().lazy.map(TickerContextSource.init(snippet:)).first { $0.id == ref }
            default: return nil
            }
        }
        sources = resolved
        snapshot = .init(references: resolved.map(\.id))
        let limit = MiniBoxContextVault.injectionByteLimit
        let share = limit / max(1, snapshot.references.count)
        var context = ""
        for (index, source) in resolved.enumerated() {
            let label = MiniBoxContextVault.truncateUTF8(redactLikelySecrets(source.label), maxBytes: 128).value
            let header = "[\(index + 1) · \(label)]\n"
            context += header + MiniBoxContextVault.truncateUTF8(redactLikelySecrets(source.evidence), maxBytes: share - header.utf8.count - 2).value + "\n\n"
        }
        let base = vault.injection(includingSkills: false).text
        text = context + MiniBoxContextVault.truncateUTF8(redactLikelySecrets(base), maxBytes: limit - context.utf8.count).value
    }
}

/// Capture consent at enqueue time, then resolve the same references again under the inference permit.
@MainActor
struct TickerInferenceConsent {
    private let validate: () -> Bool
    let history: TickerConversationStore?

    init(vault: MiniBoxContextVault = .shared, draft: TickerDecisionSession.Draft? = nil,
         store: TickerStore? = nil, bus: MiniBoxUnifiedSurfaceBus = .shared,
         expectedContext: String? = nil) {
        history = store?.history
        let injection = vault.injection.text
        let references = draft?.references ?? []
        func resolved() -> TickerConnectedContext? {
            guard let store else { return nil }
            return TickerConnectedContext(references: references, store: store, vault: vault, bus: bus)
        }
        let snapshot = resolved()?.snapshot.references
        validate = {
            guard vault.injection.text == injection, (draft?.references ?? []) == references,
                  draft?.isSuperseded != true else { return false }
            let current = resolved()
            return current?.snapshot.references == snapshot &&
                (expectedContext == nil || expectedContext == current?.text)
        }
    }

    var isCurrent: Bool { !Task.isCancelled && validate() }
}
