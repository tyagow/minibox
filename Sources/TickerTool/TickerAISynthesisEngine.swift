import CryptoKit
import Foundation
import MiniBoxCore
import Observation

// MARK: - Live "Pulso IA" Human Synthesis & Noise Collapse

public struct TickerPulseGroup: Identifiable, Codable, Equatable, Sendable {
    public let id: String
    public let title: String
    public let itemIDs: [UUID]

    public init(id: String, title: String, itemIDs: [UUID]) {
        let cleanedID = id.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanedTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        self.id = cleanedID.isEmpty ? TickerInteractionRuntime.slugify(cleanedTitle, fallback: "group") : cleanedID
        self.title = cleanedTitle.isEmpty ? self.id : cleanedTitle
        self.itemIDs = itemIDs
    }
}

public struct TickerPulseBrief: Codable, Equatable, Sendable {
    public var headline: String
    public var humanSummary: String
    public var recommendedAction: String?
    public var focusItemIDs: [UUID]
    public var groupedNoiseSummary: String?
    public var decisionGroups: [TickerPulseGroup]
    public var pendingDecisionCount: Int
    public var contentHash: String
    public var isAIGenerated: Bool
    public var generatedAt: Date

    public init(
        headline: String,
        humanSummary: String,
        recommendedAction: String? = nil,
        focusItemIDs: [UUID] = [],
        groupedNoiseSummary: String? = nil,
        decisionGroups: [TickerPulseGroup] = [],
        pendingDecisionCount: Int = 0,
        contentHash: String = "",
        isAIGenerated: Bool = false,
        generatedAt: Date = Date()
    ) {
        self.headline = headline.trimmingCharacters(in: .whitespacesAndNewlines)
        self.humanSummary = humanSummary.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanedAction = recommendedAction?.trimmingCharacters(in: .whitespacesAndNewlines)
        self.recommendedAction = (cleanedAction?.isEmpty == false) ? cleanedAction : nil
        self.focusItemIDs = focusItemIDs
        let cleanedNoise = groupedNoiseSummary?.trimmingCharacters(in: .whitespacesAndNewlines)
        self.groupedNoiseSummary = (cleanedNoise?.isEmpty == false) ? cleanedNoise : nil
        self.decisionGroups = decisionGroups
        self.pendingDecisionCount = max(0, pendingDecisionCount)
        self.contentHash = contentHash
        self.isAIGenerated = isAIGenerated
        self.generatedAt = generatedAt
    }

    private enum CodingKeys: String, CodingKey {
        case headline
        case humanSummary
        case recommendedAction
        case focusItemIDs
        case groupedNoiseSummary
        case decisionGroups
        case pendingDecisionCount
        case contentHash
        case isAIGenerated
        case generatedAt
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.headline = try c.decodeIfPresent(String.self, forKey: .headline) ?? ""
        self.humanSummary = try c.decodeIfPresent(String.self, forKey: .humanSummary) ?? ""
        self.recommendedAction = try c.decodeIfPresent(String.self, forKey: .recommendedAction)
        self.focusItemIDs = try c.decodeIfPresent([UUID].self, forKey: .focusItemIDs) ?? []
        self.groupedNoiseSummary = try c.decodeIfPresent(String.self, forKey: .groupedNoiseSummary)
        self.decisionGroups = try c.decodeIfPresent([TickerPulseGroup].self, forKey: .decisionGroups) ?? []
        self.pendingDecisionCount = try c.decodeIfPresent(Int.self, forKey: .pendingDecisionCount) ?? 0
        self.contentHash = try c.decodeIfPresent(String.self, forKey: .contentHash) ?? ""
        self.isAIGenerated = try c.decodeIfPresent(Bool.self, forKey: .isAIGenerated) ?? false
        self.generatedAt = try c.decodeIfPresent(Date.self, forKey: .generatedAt) ?? Date()
    }
}

@MainActor
@Observable
public final class TickerAISynthesisStore {
    public static let shared = TickerAISynthesisStore()

    public nonisolated static let enabledKey = TickerDefaultsKey.aiSynthesisEnabled

    public var isEnabled: Bool {
        didSet {
            defaults.set(isEnabled, forKey: Self.enabledKey)
        }
    }

    public private(set) var currentBrief: TickerPulseBrief?
    public private(set) var isSynthesizing: Bool = false
    public private(set) var lastModelBadge: String = "Instant"

    private let defaults: UserDefaults
    @ObservationIgnored
    private var synthesisTask: Task<Void, Never>?

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        if defaults.object(forKey: Self.enabledKey) != nil {
            self.isEnabled = defaults.bool(forKey: Self.enabledKey)
        } else {
            self.isEnabled = true
        }
    }

    // MARK: - Deterministic SHA-256 Fingerprint

    public nonisolated static func computeContentHash(for items: [TickerItem]) -> String {
        let fingerprint = items.map { item in
            let status = item.incidentStatus?.rawValue ?? ""
            let ixID = item.interaction?.interactionID ?? ""
            let ixStatus = item.interaction?.effectiveStatus.rawValue ?? ""
            let pending = item.hasPendingInteraction ? "1" : "0"
            return "\(item.id.uuidString)|\(item.priority.rawValue)|\(status)|\(item.isRead ? "1" : "0")|\(pending)|\(ixID)|\(ixStatus)|\(item.text)|\(item.details ?? "")"
        }.joined(separator: "\n")

        let digest = SHA256.hash(data: Data(fingerprint.utf8))
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    // MARK: - Instant 0ms Deterministic Human Synthesis & Noise Collapse

    public func deterministicBrief(for items: [TickerItem]) -> TickerPulseBrief {
        let hash = Self.computeContentHash(for: items)

        guard !items.isEmpty else {
            return TickerPulseBrief(
                headline: "Tudo tranquilo no radar.",
                humanSummary: "Nenhuma decisão pendente ou alerta ativo no momento.",
                recommendedAction: nil,
                focusItemIDs: [],
                groupedNoiseSummary: nil,
                decisionGroups: [],
                pendingDecisionCount: 0,
                contentHash: hash,
                isAIGenerated: false,
                generatedAt: Date()
            )
        }

        // Separate ALL open pending interactive decisions FIRST — never drop a 4th or 5th decision into noise!
        let pendingItems = items
            .filter { $0.hasPendingInteraction }
            .sorted(by: Self.focusSort)

        let nonPendingFocusCandidates = items
            .filter { !$0.hasPendingInteraction && Self.isFocusSignal($0) }
            .sorted(by: Self.focusSort)

        let extraAlertSlots = max(0, 3 - pendingItems.count)
        let extraFocusAlerts = Array(nonPendingFocusCandidates.prefix(extraAlertSlots))

        let focusItems = pendingItems + extraFocusAlerts
        let focusIDs = focusItems.map(\.id)
        let focusIDSet = Set(focusIDs)
        let noiseItems = items.filter { !focusIDSet.contains($0.id) }

        let pendingCount = pendingItems.count
        let decisionGroups = Self.buildDecisionGroups(from: pendingItems)
        let containedCount = noiseItems.filter { Self.isContainedOrResolved($0) }.count
        let infoCount = noiseItems.count - containedCount

        let headline: String = {
            if pendingCount > 0 {
                let decisionPart = pendingCount == 1
                    ? "1 decisão pendente aguarda sua resposta"
                    : "\(pendingCount) decisões pendentes aguardam sua resposta"
                if noiseItems.isEmpty {
                    return "\(decisionPart)."
                }
                if containedCount > 0 && infoCount == 0 {
                    let word = containedCount == 1 ? "evento já contido" : "eventos já contidos"
                    return "\(decisionPart); \(containedCount) \(word)."
                }
                let otherWord = noiseItems.count == 1 ? "outro item agrupado" : "outros itens agrupados"
                return "\(decisionPart); \(noiseItems.count) \(otherWord)."
            }

            if !focusItems.isEmpty {
                let alertPart = focusItems.count == 1
                    ? "1 alerta prioritário pede sua atenção"
                    : "\(focusItems.count) alertas prioritários pedem sua atenção"
                if noiseItems.isEmpty {
                    return "\(alertPart)."
                }
                if containedCount > 0 {
                    let word = containedCount == 1 ? "evento já contido" : "eventos já contidos"
                    return "\(alertPart); \(containedCount) \(word)."
                }
                return "\(alertPart); \(noiseItems.count) informativos agrupados."
            }

            if containedCount > 0 {
                let word = containedCount == 1 ? "evento já contido" : "eventos já contidos"
                return "Tudo sob controle — \(containedCount) \(word) sem ação necessária."
            }
            let word = items.count == 1 ? "atualização informativa" : "atualizações informativas"
            return "Tudo tranquilo — \(items.count) \(word) no feed."
        }()

        let humanSummary: String = {
            if let top = focusItems.first {
                let topClean = Self.humanizeText(top.text)
                let firstLine = "Foco principal (#\(top.channel)): \(topClean)."
                if focusItems.count > 1 {
                    let secondClean = Self.humanizeText(focusItems[1].text)
                    return "\(firstLine)\nTambém em destaque: \(secondClean)."
                }
                if !noiseItems.isEmpty {
                    let channels = Self.topChannelSummary(for: noiseItems)
                    return "\(firstLine)\nOs demais \(noiseItems.count) registros (\(channels)) já estão contidos ou são apenas informativos."
                }
                return firstLine
            }

            let channels = Self.topChannelSummary(for: noiseItems)
            return "Nenhuma ação exige sua intervenção agora.\nOs \(noiseItems.count) registros ativos (\(channels)) já foram contidos ou são informativos."
        }()

        let recommendedAction: String? = {
            if let topPending = focusItems.first(where: \.hasPendingInteraction) {
                let primaryLabel = topPending.interaction?.actions.first(where: { $0.style == .primary })?.label
                    ?? topPending.interaction?.actions.first?.label
                if let primaryLabel {
                    return "Revise #\(topPending.channel) e responda \"\(primaryLabel)\" ou investigue com ⚡ Pi."
                }
                return "Revise a decisão pendente em #\(topPending.channel) ou abra no ⚡ Pi."
            }
            if let topFocus = focusItems.first {
                return "Confira o alerta de #\(topFocus.channel) ou peça diagnóstico rápido no ⚡ Pi."
            }
            return nil
        }()

        let groupedNoiseSummary: String? = {
            guard !noiseItems.isEmpty else { return nil }
            if containedCount > 0 && infoCount > 0 {
                return "\(noiseItems.count) alertas contidos ou informativos agrupados"
            }
            if containedCount > 0 {
                return containedCount == 1
                    ? "1 alerta já contido ou resolvido agrupado"
                    : "\(containedCount) alertas já contidos ou resolvidos agrupados"
            }
            return noiseItems.count == 1
                ? "1 atualização informativa agrupada"
                : "\(noiseItems.count) atualizações informativas agrupadas"
        }()

        return TickerPulseBrief(
            headline: headline,
            humanSummary: humanSummary,
            recommendedAction: recommendedAction,
            focusItemIDs: focusIDs,
            groupedNoiseSummary: groupedNoiseSummary,
            decisionGroups: decisionGroups,
            pendingDecisionCount: pendingCount,
            contentHash: hash,
            isAIGenerated: false,
            generatedAt: Date()
        )
    }

    // MARK: - Live AI Pulse Refresh (Debounced, Zero-Waste Hash Guard)

    public func refreshIfNeeded(for items: [TickerItem], force: Bool = false) {
        let hash = Self.computeContentHash(for: items)
        if !force, currentBrief?.contentHash == hash {
            return
        }

        synthesisTask?.cancel()
        synthesisTask = nil

        let fallback = deterministicBrief(for: items)
        currentBrief = fallback
        lastModelBadge = "Instant"

        guard isEnabled, !items.isEmpty, !TickerInteractionRuntime.isRunningTests else {
            isSynthesizing = false
            return
        }

        let promptPayload = Self.buildUserPrompt(items: items, fallback: fallback)

        synthesisTask = Task { @MainActor [weak self] in
            do {
                try await Task.sleep(for: .milliseconds(1200))
            } catch {
                return
            }
            guard let self, !Task.isCancelled else { return }
            guard self.currentBrief?.contentHash == hash else { return }

            self.isSynthesizing = true
            defer { self.isSynthesizing = false }

            let profile = MiniBoxAIProfile(
                backend: .splashLocal,
                model: "auto",
                effort: .low,
                timeoutSeconds: 18
            )

            do {
                let result = try await MiniBoxAIRunner.shared.complete(
                    profile: profile,
                    systemPrompt: Self.synthesisSystemPrompt,
                    userPrompt: promptPayload,
                    temperature: 0.2,
                    disableThinking: true,
                    allowFallback: false
                )
                guard !Task.isCancelled, self.currentBrief?.contentHash == hash else { return }
                if let parsed = Self.parseAISynthesisJSON(result.text, fallback: fallback) {
                    self.currentBrief = parsed
                    self.lastModelBadge = Self.shortModelBadge(from: result)
                }
            } catch {
                // Keep instant deterministic brief gracefully when local/cloud AI is offline.
            }
        }
    }

    // MARK: - Pure Nonisolated JSON Parser (Testable & Think-Block Safe)

    public nonisolated static func parseAISynthesisJSON(
        _ raw: String,
        fallback: TickerPulseBrief
    ) -> TickerPulseBrief? {
        var cleaned = MiniBoxAIRunner.stripThinkBlocks(raw)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else { return nil }

        // Strip markdown code fences (```json ... ``` or ``` ... ```)
        if cleaned.contains("```") {
            let lines = cleaned.components(separatedBy: .newlines)
            let filtered = lines.filter { line in
                !line.trimmingCharacters(in: .whitespaces).hasPrefix("```")
            }
            cleaned = filtered.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        }

        guard let jsonString = extractJSONObjectString(from: cleaned),
              let data = jsonString.data(using: .utf8),
              let dict = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return nil
        }

        let parsedHeadline = nonEmpty(dict["headline"]) ?? nonEmpty(dict["manchete"])
        let parsedSummary = nonEmpty(dict["human_summary"])
            ?? nonEmpty(dict["humanSummary"])
            ?? nonEmpty(dict["summary"])
            ?? nonEmpty(dict["resumo"])
        let parsedAction = nonEmpty(dict["recommended_action"])
            ?? nonEmpty(dict["recommendedAction"])
            ?? nonEmpty(dict["acao_recomendada"])
        let parsedNoise = nonEmpty(dict["grouped_noise_summary"])
            ?? nonEmpty(dict["groupedNoiseSummary"])
            ?? nonEmpty(dict["noise_summary"])

        guard parsedHeadline != nil || parsedSummary != nil else {
            return nil
        }

        let resolvedGroups = parseValidatedDecisionGroups(
            from: dict["groups"] ?? dict["decision_groups"] ?? dict["decisionGroups"],
            fallback: fallback
        )

        return TickerPulseBrief(
            headline: parsedHeadline ?? fallback.headline,
            humanSummary: parsedSummary ?? fallback.humanSummary,
            recommendedAction: parsedAction ?? fallback.recommendedAction,
            focusItemIDs: fallback.focusItemIDs,
            groupedNoiseSummary: parsedNoise ?? fallback.groupedNoiseSummary,
            decisionGroups: resolvedGroups,
            pendingDecisionCount: fallback.pendingDecisionCount,
            contentHash: fallback.contentHash,
            isAIGenerated: true,
            generatedAt: Date()
        )
    }

    // MARK: - Private Classification & Prompt Helpers

    private nonisolated static func focusSort(_ lhs: TickerItem, _ rhs: TickerItem) -> Bool {
        if lhs.hasPendingInteraction != rhs.hasPendingInteraction {
            return lhs.hasPendingInteraction
        }
        if lhs.isPinned != rhs.isPinned {
            return lhs.isPinned
        }
        if lhs.priority.sortRank != rhs.priority.sortRank {
            return lhs.priority.sortRank < rhs.priority.sortRank
        }
        return lhs.updatedAt > rhs.updatedAt
    }

    private nonisolated static func buildDecisionGroups(from pendingItems: [TickerItem]) -> [TickerPulseGroup] {
        guard !pendingItems.isEmpty else { return [] }
        var orderedKeys: [String] = []
        var grouped: [String: [UUID]] = [:]

        for item in pendingItems {
            let slug = TickerItem.normalizeChannel(item.channel)
            if grouped[slug] == nil {
                orderedKeys.append(slug)
            }
            grouped[slug, default: []].append(item.id)
        }

        return orderedKeys.compactMap { slug in
            guard let ids = grouped[slug], !ids.isEmpty else { return nil }
            return TickerPulseGroup(
                id: "topic-\(slug)",
                title: "#\(slug)",
                itemIDs: ids
            )
        }
    }

    private nonisolated static func parseValidatedDecisionGroups(
        from raw: Any?,
        fallback: TickerPulseBrief
    ) -> [TickerPulseGroup] {
        let authoritativeOrder: [UUID] = {
            let fromFallbackGroups = fallback.decisionGroups.flatMap(\.itemIDs)
            if !fromFallbackGroups.isEmpty {
                return fromFallbackGroups
            }
            if fallback.pendingDecisionCount > 0 {
                return Array(fallback.focusItemIDs.prefix(fallback.pendingDecisionCount))
            }
            return []
        }()

        guard !authoritativeOrder.isEmpty,
              let rawArray = raw as? [[String: Any]],
              !rawArray.isEmpty else {
            return fallback.decisionGroups
        }

        let validIDs = Set(authoritativeOrder)
        var claimed = Set<UUID>()
        var parsedGroups: [TickerPulseGroup] = []

        for (index, entry) in rawArray.enumerated() {
            let title = nonEmpty(entry["title"])
                ?? nonEmpty(entry["name"])
                ?? nonEmpty(entry["topic"])
            let rawIDList = (entry["item_ids"] as? [Any])
                ?? (entry["itemIDs"] as? [Any])
                ?? (entry["items"] as? [Any])
                ?? []

            var groupUUIDs: [UUID] = []
            for rawItemID in rawIDList {
                guard let idStr = rawItemID as? String,
                      let uuid = UUID(uuidString: idStr.trimmingCharacters(in: .whitespacesAndNewlines)),
                      validIDs.contains(uuid),
                      claimed.insert(uuid).inserted else {
                    continue
                }
                groupUUIDs.append(uuid)
            }

            guard !groupUUIDs.isEmpty else { continue }
            let resolvedTitle = title ?? "Decisões \(index + 1)"
            let explicitID = nonEmpty(entry["id"])
                ?? TickerInteractionRuntime.slugify(resolvedTitle, fallback: "group_\(index + 1)")
            parsedGroups.append(TickerPulseGroup(id: explicitID, title: resolvedTitle, itemIDs: groupUUIDs))
        }

        guard !parsedGroups.isEmpty else {
            return fallback.decisionGroups
        }

        let ungrouped = authoritativeOrder.filter { !claimed.contains($0) }
        if !ungrouped.isEmpty {
            parsedGroups.append(
                TickerPulseGroup(
                    id: "other-decisions",
                    title: "Outras decisões",
                    itemIDs: ungrouped
                )
            )
        }

        return parsedGroups
    }

    private nonisolated static func isContainedOrResolved(_ item: TickerItem) -> Bool {
        if item.hasPendingInteraction {
            return false
        }
        if let status = item.incidentStatus, (status == .blocked || status == .resolved) {
            return true
        }
        if let ixStatus = item.interaction?.effectiveStatus, ixStatus.isTerminal {
            return true
        }
        let lower = item.text.lowercased()
        let containedMarkers = [
            "[contained]",
            "[resolved]",
            "[mitigated]",
            "[blocked]",
            "auto-blocked",
            "auto blocked",
            "já contido",
            "contido",
            "resolvido",
            "mitigated"
        ]
        return containedMarkers.contains(where: { lower.contains($0) })
    }

    private nonisolated static func isFocusSignal(_ item: TickerItem) -> Bool {
        if item.hasPendingInteraction {
            return true
        }
        if isContainedOrResolved(item) {
            return false
        }
        let upper = item.text.uppercased()
        if upper.contains("[NEEDS DECISION]") || upper.contains("NEEDS DECISION") || upper.contains("ACTION REQUIRED") {
            return true
        }
        if item.priority == .breaking {
            return true
        }
        if item.priority == .urgent && !item.isRead {
            return true
        }
        if let status = item.incidentStatus, (status == .detected || status == .investigating) && !item.isRead {
            return true
        }
        return false
    }

    private nonisolated static func humanizeText(_ raw: String) -> String {
        var text = raw.trimmingCharacters(in: .whitespacesAndNewlines)

        let prefixes = [
            "[NEEDS DECISION]",
            "[CONTAINED]",
            "[ALERT]",
            "[BREAKING]",
            "[RESOLVED]",
            "[INFO]",
            "[WARN]",
            "[WARNING]"
        ]
        for prefix in prefixes {
            if text.uppercased().hasPrefix(prefix) {
                text = String(text.dropFirst(prefix.count)).trimmingCharacters(in: .whitespacesAndNewlines)
            }
        }

        // Remove raw entity hashes like `on entity:ec7a05ff7a...`
        if let regex = try? NSRegularExpression(pattern: #"\bon\s+entity:[A-Za-z0-9_-]+"#, options: .caseInsensitive) {
            let range = NSRange(text.startIndex..., in: text)
            text = regex.stringByReplacingMatches(in: text, options: [], range: range, withTemplate: "")
        }
        if let regex = try? NSRegularExpression(pattern: #"entity:[A-Za-z0-9_-]+"#, options: .caseInsensitive) {
            let range = NSRange(text.startIndex..., in: text)
            text = regex.stringByReplacingMatches(in: text, options: [], range: range, withTemplate: "entidade monitorada")
        }

        // Make snake_case identifiers readable
        let words = text.split(separator: " ").map { token -> String in
            let s = String(token)
            if s.contains("_") && !s.contains("://") {
                return s.replacingOccurrences(of: "_", with: " ")
            }
            return s
        }
        let joined = words.joined(separator: " ")
            .replacingOccurrences(of: "  ", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return joined.isEmpty ? raw : String(joined.prefix(110))
    }

    private nonisolated static func topChannelSummary(for items: [TickerItem]) -> String {
        var counts: [String: Int] = [:]
        for item in items {
            counts[item.channel, default: 0] += 1
        }
        let top = counts.sorted { lhs, rhs in
            if lhs.value != rhs.value { return lhs.value > rhs.value }
            return lhs.key < rhs.key
        }.prefix(2).map { "#\($0.key)" }
        return top.isEmpty ? "geral" : top.joined(separator: ", ")
    }

    private nonisolated static let synthesisSystemPrompt: String = """
    Você é o motor "Pulso IA" do MiniBox Ticker para Tiago.
    Sua missão é transformar alertas técnicos e logs brutos em clareza humana calma e executiva em português (PT-BR).
    REGRAS OBRIGATÓRIAS:
    - NUNCA repita IDs brutos (ex: entity:ec7a05ff7a), hashes, nomes snake_case crus ou jargão robótico no texto humano.
    - NUNCA descarte uma decisão pendente (2-WAY PENDENTE) para o resumo de ruído.
    - Responda APENAS com um único objeto JSON válido, sem markdown e sem texto fora do JSON:
    {
      "headline": "1 frase calma e direta em PT-BR resumindo o estado atual (máx 95 caracteres)",
      "human_summary": "2 linhas curtas em linguagem natural explicando o que realmente importa agora",
      "recommended_action": "1 linha objetiva de recomendação para a decisão principal ou null se nada exigir ação",
      "grouped_noise_summary": "1 frase curta resumindo os demais alertas contidos/informativos ou null se não houver",
      "groups": [{"title": "Tópico curto", "item_ids": ["UUID-exato-da-decisao"]}]
    }
    """

    private nonisolated static func buildUserPrompt(
        items: [TickerItem],
        fallback: TickerPulseBrief
    ) -> String {
        let focusSet = Set(fallback.focusItemIDs)
        let summaryLines = items.prefix(16).enumerated().map { idx, item -> String in
            let role = focusSet.contains(item.id) ? "FOCO" : "AGRUPADO"
            let pending = item.hasPendingInteraction ? " [2-WAY PENDENTE id=\(item.id.uuidString)]" : ""
            let status = item.incidentStatus.map { " status=\($0.rawValue)" } ?? ""
            let detail = item.details.map { " | detalhe: \(String($0.prefix(140)))" } ?? ""
            return "\(idx + 1). [\(role)]\(pending) #\(item.channel) (\(item.priority.rawValue)\(status)): \(item.text)\(detail)"
        }.joined(separator: "\n")

        return """
        Total de itens ativos: \(items.count)
        Decisões 2-way pendentes: \(fallback.pendingDecisionCount)
        Itens em foco imediato: \(fallback.focusItemIDs.count)
        Itens agrupados (contidos/informativos): \(max(0, items.count - fallback.focusItemIDs.count))

        Feed atual:
        \(summaryLines)
        """
    }

    private nonisolated static func shortModelBadge(from result: MiniBoxAIChatResult) -> String {
        let modelLower = result.modelUsed.lowercased()
        if modelLower.contains("qwen") {
            return "Qwen/IA"
        }
        if result.profileUsed.backend == .splashLocal {
            return "Local/IA"
        }
        return "\(result.profileUsed.backend.shortName)/IA"
    }

    private nonisolated static func nonEmpty(_ value: Any?) -> String? {
        guard let str = value as? String else { return nil }
        let trimmed = str.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    private nonisolated static func extractJSONObjectString(from text: String) -> String? {
        guard let start = text.firstIndex(of: "{") else { return nil }
        var depth = 0
        var inString = false
        var escaped = false

        var idx = start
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
                        return String(text[start...idx])
                    }
                }
            }
            idx = text.index(after: idx)
        }
        return nil
    }
}
