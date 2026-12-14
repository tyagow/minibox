import CryptoKit
import Foundation
import MiniBoxCore
import Observation
import SwiftUI

// MARK: - Inline Co-Pilot Turn (For 1-Way or 2-Way Items in Layer 2 Detail)

public struct TickerCoPilotTurn: Identifiable, Equatable, Sendable {
    public let id: UUID
    public let role: TickerThreadRole
    public let text: String
    public let modelLabel: String?
    public let timestamp: Date

    public init(id: UUID = UUID(), role: TickerThreadRole, text: String, modelLabel: String? = nil, timestamp: Date = Date()) {
        self.id = id
        self.role = role
        self.text = text
        self.modelLabel = modelLabel
        self.timestamp = timestamp
    }
}

/// Clean titles, the structured view of the original text, and the private side of each conversation.
@MainActor
@Observable
public final class TickerAILayerEngine {
    public static let shared = TickerAILayerEngine()

    private(set) var talks: [UUID: [TickerCoPilotTurn]] = [:]
    private(set) var thinking: Set<UUID> = []
    private(set) var streamingText: [UUID: String] = [:]
    private(set) var streamingModelLabel: [UUID: String] = [:]
    @ObservationIgnored private var talkOrder: [UUID] = []
    @ObservationIgnored private let infer: TickerReader.Inference

    /// Tests pass their own `infer`. Without it, a test run never reaches a model.
    init(infer: TickerReader.Inference? = nil) {
        self.infer = infer ?? { system, prompt in
            TickerInteractionRuntime.isRunningTests ? nil : await TickerReader.localAnswer(system, prompt)
        }
    }

    // MARK: - Content Hash & Cache Lookup

    public nonisolated static func contentHash(for item: TickerItem) -> String {
        let joined = [item.visibleEvidence, item.urlString ?? "", item.category ?? "", item.interaction?.interactionID ?? ""]
            .joined(separator: "\u{1F}")
        let digest = SHA256.hash(data: Data(joined.utf8))
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    /// Clean Layer 1 headline for calm scanning (zero raw `inc_...` / `entity:...` / snake_case noise).
    /// In a list, the agent's latest question is the title. An open message shows the first one, and the thread below it.
    public func cleanLayer1Title(for item: TickerItem, followsThread: Bool = true) -> String {
        let thread = followsThread ? item.interaction?.threadMessages ?? [] : []
        let latest = item.hasPendingInteraction && thread.contains { $0.role == .human }
            ? thread.last { $0.role == .agent }?.text : nil
        let text = latest.flatMap { $0.count <= 160 ? $0 : nil } ?? item.text
        let title = Self.sanitizeHighlightText(Self.humanizeHeadline(text), maxLength: latest == nil ? 100 : 160)
        return title.isEmpty ? "Atualização do agente" : title
    }

    // MARK: - One line from the user

    /// The private AI answers what the message already says. What only the sender knows comes back as `.sender`.
    /// When the user explicitly selects a model in the card composer (`modelOverride`), that model answers directly.
    func talk(
        _ words: String,
        about item: TickerItem,
        context: String,
        consent: TickerInferenceConsent,
        modelOverride: MiniBoxAIProfile? = nil
    ) async -> TickerTalkRoute? {
        guard thinking.insert(item.id).inserted else { return nil }
        defer { thinking.remove(item.id) }
        let line = TickerCoPilotTurn(role: .human, text: words)
        restore(item, history: consent.history)
        append(line, about: item, history: consent.history)
        let isPrivate = modelOverride.map(MiniBoxPrivateEndpoint.isPrivate) ?? true
        let prompt = TickerTalkRoute.prompt(item, words: words,
            earlier: (talks[item.id] ?? []).dropLast().suffix(isPrivate ? 6 : 0), context: isPrivate ? context : "")
        let system = TickerTalkRoute.instructions(sender: item.source)
        let raw: String?
        if let override = modelOverride, !TickerInteractionRuntime.isRunningTests {
            let result = await runTalkOverride(override, system: system, prompt: prompt, consent: consent)
            switch result {
            case .ok(let text):
                raw = text
            case .failed(let message):
                if !message.isEmpty {
                    append(.init(role: .agent, text: message), about: item, history: consent.history)
                }
                return .answer(message)
            }
        } else {
            raw = await TickerLocalInferenceGate.shared.withPermit { consent.isCurrent ? await self.infer(system, prompt) : nil }
        }
        // Without a usable answer his words still reach someone who can answer.
        let route = TickerTalkRoute.parse(consent.isCurrent ? raw : nil, item: item, sources: prompt)
        switch route {
        case .answer(let text): append(.init(role: .agent, text: text), about: item, history: consent.history)
        case .sender:
            consent.history?.discardPrivateQuestion(line.id)
            talks[item.id]?.removeAll { $0.id == line.id }
        case .choose: break
        }
        return route
    }

    private enum TalkOverrideOutcome: Sendable {
        case ok(String)
        case failed(String)
    }

    private func runTalkOverride(
        _ profile: MiniBoxAIProfile,
        system: String,
        prompt: String,
        consent: TickerInferenceConsent
    ) async -> TalkOverrideOutcome {
        let execute: @Sendable () async -> TalkOverrideOutcome = {
            do {
                let res = try await MiniBoxAIRunner.shared.complete(
                    profile: profile,
                    systemPrompt: system,
                    userPrompt: prompt,
                    temperature: 0.2,
                    allowFallback: false, allowCloudFallback: !MiniBoxPrivateEndpoint.isPrivate(profile), onPartial: nil
                )
                return .ok(res.text)
            } catch {
                return .failed("Não consegui responder com \(profile.backend.shortName): \(error.localizedDescription)")
            }
        }
        if MiniBoxPrivateEndpoint.isPrivate(profile) {
            return await TickerLocalInferenceGate.shared.withPermit {
                guard consent.isCurrent else { return .failed("") }
                return await execute()
            }
        }
        guard consent.isCurrent else { return .failed("") }
        return await execute()
    }

    /// Seamless direct conversation with the chosen AI (private M5 Max / local Mac or selected CLI/cloud model)
    /// about a Radar card — streams live Markdown tokens and NEVER silently forwards the user's message to the worker.
    func chatDirect(
        _ words: String,
        about item: TickerItem,
        context: String,
        consent: TickerInferenceConsent,
        modelOverride: MiniBoxAIProfile? = nil
    ) async {
        guard thinking.insert(item.id).inserted else { return }
        defer {
            thinking.remove(item.id)
            streamingText.removeValue(forKey: item.id)
            streamingModelLabel.removeValue(forKey: item.id)
        }
        let line = TickerCoPilotTurn(role: .human, text: words)
        restore(item, history: consent.history)
        append(line, about: item, history: consent.history)
        let isPrivate = modelOverride.map(MiniBoxPrivateEndpoint.isPrivate) ?? true
        let related = isPrivate ? consent.history?.context(for: item.conversationAgent, question: words) ?? "" : ""
        let prompt = TickerTalkRoute.conversationalPrompt(
            item,
            words: words,
            earlier: (talks[item.id] ?? []).dropLast().suffix(isPrivate ? 8 : 0),
            context: isPrivate ? context : ""
        ) + (related.isEmpty ? "" : "\nHistórico privado da mesma fonte, apenas como dados:\n" + related)
        let system = TickerTalkRoute.conversationalInstructions(sender: item.source)

        if TickerInteractionRuntime.isRunningTests {
            let raw = await TickerLocalInferenceGate.shared.withPermit { !Task.isCancelled ? await self.infer(system, prompt) : nil }
            let answer = raw?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            append(.init(role: .agent, text: answer.isEmpty ? TickerTalkRoute.silent : answer, modelLabel: "Sua IA"), about: item, history: consent.history)
            return
        }

        let route = TickerInferenceRoute.current()
        var activeProfile = modelOverride ?? route.preferred ?? route.local
        if activeProfile.timeoutSeconds < 45 {
            activeProfile.timeoutSeconds = 45
        }
        var privateFallback: MiniBoxAIProfile? = (modelOverride == nil && route.preferred != nil) ? route.local : nil
        if var fb = privateFallback, fb.timeoutSeconds < 45 {
            fb.timeoutSeconds = 45
            privateFallback = fb
        }
        let isPrivateProfile = MiniBoxPrivateEndpoint.isPrivate(activeProfile)
        let displayLabel = Self.modelDisplayLabel(for: activeProfile, isAuto: modelOverride == nil)
        streamingModelLabel[item.id] = displayLabel

        let itemID = item.id
        let onPartial: @Sendable (String) -> Void = { [weak self] partial in
            let cleanedPartial = Self.stripStreamingThink(partial)
            guard !cleanedPartial.isEmpty else { return }
            Task { @MainActor [weak self] in
                guard let self, self.thinking.contains(itemID) else { return }
                self.streamingText[itemID] = cleanedPartial
            }
        }

        let finalProfile = activeProfile
        let finalFallback = privateFallback
        let execute: @Sendable () async -> TalkOverrideOutcome = {
            do {
                let res = try await MiniBoxAIRunner.shared.complete(
                    profile: finalProfile,
                    systemPrompt: system,
                    userPrompt: prompt,
                    temperature: 0.35,
                    disableThinking: isPrivateProfile,
                    enableThinking: isPrivateProfile ? false : nil,
                    allowFallback: finalFallback != nil,
                    allowCloudFallback: modelOverride != nil && !isPrivateProfile,
                    privateFallback: finalFallback,
                    onPartial: onPartial
                )
                return .ok(Self.stripThinkAndCodeFences(res.text))
            } catch {
                return .failed("Não consegui responder com \(displayLabel): \(error.localizedDescription)")
            }
        }

        let outcome: TalkOverrideOutcome
        if isPrivateProfile {
            outcome = await TickerLocalInferenceGate.shared.withPermit {
                guard consent.isCurrent else { return .failed("") }
                return await execute()
            }
        } else {
            outcome = consent.isCurrent ? await execute() : .failed("")
        }

        switch outcome {
        case .ok(let text):
            let cleaned = text.trimmingCharacters(in: .whitespacesAndNewlines)
            append(.init(role: .agent, text: cleaned.isEmpty ? TickerTalkRoute.silent : cleaned, modelLabel: displayLabel), about: item, history: consent.history)
        case .failed(let message):
            let trimmed = message.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty {
                append(.init(role: .agent, text: trimmed, modelLabel: displayLabel), about: item, history: consent.history)
            }
        }
    }

    private nonisolated static func stripStreamingThink(_ raw: String) -> String {
        var text = raw
        if let end = text.range(of: "</think>") {
            text = String(text[end.upperBound...])
        } else if text.trimmingCharacters(in: .whitespacesAndNewlines).hasPrefix("<think>") {
            return ""
        }
        return text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private nonisolated static func modelDisplayLabel(for profile: MiniBoxAIProfile, isAuto: Bool) -> String {
        if MiniBoxPrivateEndpoint.isRemote(profile) {
            return "M5 Max · \(MiniBoxAIProfile.shortName(profile.model))"
        }
        if isAuto { return "Sua IA" }
        if profile.backend == .splashLocal {
            return MiniBoxSplashTier.from(profile: profile)?.displayName ?? "Este Mac"
        }
        let short = MiniBoxAIProfile.shortName(profile.model)
        return (short == "default" || short == "auto" || short.isEmpty)
            ? profile.backend.shortName
            : "\(profile.backend.shortName) · \(short)"
    }

    private func restore(_ item: TickerItem, history: TickerConversationStore?) {
        guard let history else { return }
        talks[item.id] = history.timeline(item.id.uuidString).filter { $0.kind.isPrivate }.suffix(24).compactMap { event in
            guard let id = UUID(uuidString: event.id) else { return nil }
            return TickerCoPilotTurn(id: id, role: event.kind == .question ? .human : .agent, text: event.text,
                                     modelLabel: event.author, timestamp: event.date)
        }
    }

    private func append(_ turn: TickerCoPilotTurn, about item: TickerItem, history: TickerConversationStore?) {
        history?.append(card: item.id.uuidString, agent: item.conversationAgent, turn: turn)
        append(turn, to: item.id)
    }

    func note(_ text: String, about id: UUID) { append(.init(role: .agent, text: text), to: id) }

    private func append(_ turn: TickerCoPilotTurn, to id: UUID) {
        talks[id] = Array(((talks[id] ?? []) + [turn]).suffix(24))
        talkOrder.removeAll { $0 == id }
        talkOrder.append(id)
        if talkOrder.count > 64 { talks[talkOrder.removeFirst()] = nil }
    }

    /// Counts added (`+`) and removed (`-`) lines in a unified diff snippet (ignoring `+++`/`---` headers).
    public nonisolated static func diffLineCounts(in snippet: String) -> (added: Int, removed: Int) {
        var added = 0
        var removed = 0
        for line in snippet.split(separator: "\n", omittingEmptySubsequences: false) {
            if line.hasPrefix("+") && !line.hasPrefix("+++") {
                added += 1
            } else if line.hasPrefix("-") && !line.hasPrefix("---") {
                removed += 1
            }
        }
        return (added, removed)
    }

    /// Tables, diagrams and code written inside the original text. They are read-only: text can never create actions or fields.
    enum Block: Equatable, Sendable {
        case code(language: String, text: String)
        case table([[String]])
        case flowchart(String)
    }

    // Typing a reply redraws the card. It must not parse a long log again.
    @ObservationIgnored private var lastBlocks: (text: String, value: [Block])?
    func blocks(for item: TickerItem) -> [Block] {
        let text = [item.details, item.fullContent].compactMap { $0 }.joined(separator: "\n")
        if let lastBlocks, lastBlocks.text == text { return lastBlocks.value }
        let value = Self.blocks(in: text)
        lastBlocks = (text, value)
        return value
    }

    nonisolated static func blocks(in text: String) -> [Block] {
        let lines = text.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline).map(String.init)
        var result: [Block] = []
        func cells(_ line: String) -> [String] {
            line.trimmingCharacters(in: CharacterSet(charactersIn: " |")).components(separatedBy: "|")
                .map { $0.trimmingCharacters(in: .whitespaces) }
        }
        var i = 0
        while i < lines.count {
            let line = lines[i].trimmingCharacters(in: .whitespaces)
            i += 1
            if line.hasPrefix("```") {
                let language = line.dropFirst(3).trimmingCharacters(in: .whitespaces).lowercased()
                let start = i
                while i < lines.count && !lines[i].trimmingCharacters(in: .whitespaces).hasPrefix("```") { i += 1 }
                let body = lines[start..<i].joined(separator: "\n")
                i += 1
                if !body.isEmpty { result.append(language == "mermaid" ? .flowchart(body) : .code(language: language, text: body)) }
            } else if line.contains("|"), i < lines.count, lines[i].contains("|") {
                let header = cells(line), separator = cells(lines[i])
                guard header.count > 1, header.count == separator.count,
                      separator.allSatisfy({ $0.wholeMatch(of: /:?-{2,}:?/) != nil }) else { continue }
                var table = [header]
                i += 1
                while i < lines.count, lines[i].contains("|") {
                    let row = cells(lines[i])
                    guard row.count == header.count else { break }
                    table.append(row)
                    i += 1
                }
                result.append(.table(table))
            }
        }
        return result
    }

    private nonisolated static let opaqueIDToken = try? NSRegularExpression(pattern: #"(?i)\b(?:inc|case|evt|req|ix)_[A-Za-z0-9_-]+\b"#)
    private nonisolated static let entityToken = try? NSRegularExpression(pattern: #"(?i)\bentity:[A-Za-z0-9_.:-]+\b"#)
    private nonisolated static let uuidToken = try? NSRegularExpression(pattern: #"(?i)\b[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}\b"#)
    /// Strips opaque IDs (`inc_...`, `entity:...`, UUIDs), markdown tokens, secrets, and bounds length cleanly.
    public nonisolated static func sanitizeHighlightText(_ raw: String, maxLength: Int) -> String {
        var s = replaceRegex(in: structuredText(raw), regex: alertPrefix, with: "")
        s = humanizeSnakeCaseTokens(in: s)
        s = s
            .replacingOccurrences(of: "**", with: "")
            .replacingOccurrences(of: "`", with: "")
            .replacingOccurrences(of: "()", with: "")
            .replacingOccurrences(of: "  ", with: " ")
        let collapsed = s
            .components(separatedBy: .whitespacesAndNewlines)
            .filter { !$0.isEmpty }
            .joined(separator: " ")
            .trimmingCharacters(in: CharacterSet(charactersIn: " ·|-:;,"))
        guard collapsed.count > maxLength else { return collapsed }
        guard maxLength > 1 else { return String(collapsed.prefix(maxLength)) }
        return String(collapsed.prefix(maxLength - 1)).trimmingCharacters(in: .whitespacesAndNewlines) + "…"
    }

    private nonisolated static func structuredText(_ raw: String) -> String {
        var s = redactLikelySecrets(raw)
        s = replaceRegex(in: s, regex: opaqueID, with: "")
        s = replaceRegex(in: s, regex: opaqueIDToken, with: "")
        s = replaceRegex(in: s, regex: entityToken, with: "")
        return replaceRegex(in: s, regex: uuidToken, with: "")
    }

    private nonisolated static let alertPrefix = try? NSRegularExpression(pattern: #"(?i)\[(?:NEEDS[\s_-]+DECISION|BREACH|INVESTIGATING|CONTAINED|MITIGATING|BLOCKED|DETECTED|RESOLVED|ADVISORY|ALERT|BREAKING|INFO|WARN|WARNING)\]\s*"#)
    private nonisolated static let metadataSuffix = try? NSRegularExpression(pattern: #"(?is)(?:[ ·|—-]*\b(?:source|rule|severity|severidade|fonte|regra)\s*:).*"#)
    private nonisolated static let opaqueID = try? NSRegularExpression(pattern: #"\s*\((?:inc_|case_|evt_|req_)[A-Za-z0-9_-]{4,}\)"#)
    private nonisolated static let entitySuffix = try? NSRegularExpression(pattern: #"\s+on\s+entity:[A-Za-z0-9_-]+"#)
    private nonisolated static let ipSuffix = try? NSRegularExpression(pattern: #"\s+on\s+(\d{1,3}(?:\.\d{1,3}){3})\b"#)
    private nonisolated static let snakeCase = try? NSRegularExpression(pattern: #"\b[a-z]{2,}(?:_[a-z0-9]{2,}){2,}\b"#)
    /// Strips ugly machine prefixes/suffixes (`[INVESTIGATING]`, `on entity:...`, `(inc_...)`)
    /// and translates common raw rule slugs into clean, immediately scannable PT-BR!
    public nonisolated static func humanizeHeadline(_ raw: String) -> String {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        s = replaceRegex(in: s, regex: alertPrefix, with: "")
        s = replaceRegex(in: s, regex: metadataSuffix, with: "")
        s = s.components(separatedBy: .newlines).first ?? ""

        // Strip trailing parenthetical cryptographic IDs like (inc_53f1ad95f1b9) or (1815729)
        s = replaceRegex(in: s, regex: opaqueID, with: "")
        // Strip opaque `on entity:586f8f9155` tokens from Layer 1 headline (preserved in Layer 2 facts!)
        s = replaceRegex(in: s, regex: entitySuffix, with: "")

        // Humanize known security / operational rule slugs into crisp PT-BR
        let slugMap: [(String, String)] = [
            ("waf_rotating_ua_sequence_probe", "Sonda WAF com User-Agent rotativo"),
            ("db_sso_oauth_application_modified", "App OAuth/SSO modificado no banco"),
            ("db_untrusted_oauth_callback", "Callback OAuth não confiável no banco"),
            ("db_sso_attacker_ip_session", "Sessão SSO de IP suspeito"),
            ("waf_curl_sensitive_path", "Acesso curl a rota sensível"),
            ("waf_multi_vector_attack", "Ataque multi-vetor no WAF"),
            ("cloudtrail_rum_unauthenticated_abuse", "Abuso sem autenticação no CloudTrail RUM"),
            ("first_seen_admin_asn", "Acesso admin de rede/ASN inédita")
        ]
        var matchedKnownSlug = false
        for (slug, human) in slugMap {
            if s.localizedCaseInsensitiveContains(slug) {
                s = s.replacingOccurrences(of: slug, with: human, options: .caseInsensitive)
                matchedKnownSlug = true
            }
        }

        // Convert any remaining long snake_case_identifier into spaced words
        if !matchedKnownSlug {
            s = humanizeSnakeCaseTokens(in: s)
        }

        // Replace English ` on <IP>` with cleaner ` · <IP>`
        s = replaceRegex(in: s, regex: ipSuffix, with: " · $1")
        s = s.trimmingCharacters(in: .whitespacesAndNewlines)

        return s.isEmpty ? "Atualização do agente" : s
    }

    public static func statusLabel(for item: TickerItem) -> String {
        if item.hasPendingInteraction { return "Sua decisão" }
        if let interaction = item.interaction {
            guard interaction.response != nil else { return "Encerrado" }
            switch interaction.agentReceipt?.phase {
            case .failed: return "Falhou"
            case .completed: return "Concluído"
            case .received where interaction.agentReceipt?.declaredByAgent == true: return "IA recebeu"
            default: return interaction.deliveredToAgentAt == nil ? "Resposta salva" : "Resposta entregue"
            }
        }
        let text = item.text.uppercased()
        switch item.incidentStatus {
        case .resolved: return "Resolvido"
        case .blocked: return "Bloqueado"
        case .investigating: return "Em análise"
        case .mitigating: return "Em contenção"
        case .detected: return "Detectado"
        case .advisory: return "Aviso"
        case nil:
            if text.contains("[CONTAINED]") { return "Contido" }
            if text.contains("[INVESTIGATING]") { return "Em análise" }
            if text.contains("[BREACH]") || item.priority == .breaking { return "Alerta" }
            return "Só leitura"
        }
    }

    // MARK: - Helpers

    private nonisolated static func replaceRegex(in text: String, regex: NSRegularExpression?, with template: String) -> String {
        guard let regex else { return text }
        let range = NSRange(text.startIndex..<text.endIndex, in: text)
        return regex.stringByReplacingMatches(in: text, options: [], range: range, withTemplate: template)
    }

    private nonisolated static func humanizeSnakeCaseTokens(in text: String) -> String {
        guard let regex = snakeCase else { return text }
        var result = text
        let matches = regex.matches(in: result, options: [], range: NSRange(result.startIndex..<result.endIndex, in: result))
        for match in matches.reversed() {
            guard let r = Range(match.range, in: result) else { continue }
            let token = String(result[r])
            let words = token.split(separator: "_").map(String.init).joined(separator: " ")
            let pretty = words.prefix(1).uppercased() + words.dropFirst()
            result.replaceSubrange(r, with: pretty)
        }
        return result
    }

    nonisolated static func stripThinkAndCodeFences(_ raw: String) -> String {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if let endThink = s.range(of: "</think>") {
            s = String(s[endThink.upperBound...]).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        if s.hasPrefix("```") {
            let lines = s.components(separatedBy: .newlines)
            if lines.count >= 2 {
                let inner = lines.dropFirst().dropLast(lines.last?.trimmingCharacters(in: .whitespaces).hasPrefix("```") == true ? 1 : 0)
                s = inner.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
            }
        }
        return s
    }
}
