import Foundation
import MiniBoxCore
import Observation

public enum PrismTier: String, CaseIterable, Identifiable, Codable, Sendable {
    case quickSummary = "summary"
    case visualCanvas = "visual"
    case agentAction = "agent"

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .quickSummary: return "L1 · Quick Summary"
        case .visualCanvas: return "L2 · Visual & Diagram"
        case .agentAction: return "L3 · Agent & MCP"
        }
    }

    public var shortLabel: String {
        switch self {
        case .quickSummary: return "L1 Fast"
        case .visualCanvas: return "L2 Visual"
        case .agentAction: return "L3 Agent"
        }
    }

    public var description: String {
        switch self {
        case .quickSummary:
            return "Runs automatically when you capture selected text. Read-only (no tools) for speed and prompt-injection safety."
        case .visualCanvas:
            return "Generates interactive Mermaid diagrams, SVG visuals, or HTML comparison cards rendered live inside the card."
        case .agentAction:
            return "Executes real actions using your local CLI harness and configured MCP servers."
        }
    }
}

/// Interactive on-the-fly chat mode selectable in 1 click or ⌘1–⌘4 inside Prism Card.
/// `.web` pairs Prism's native Swift live web search (`PrismWebSearchService`) with the fast local/API model (Splash/Qwen),
/// while `.deep` escalates to the heavy `L3 Agent` harness (`codex --search` / Claude CLI / MCP) with full conversation history.
public enum PrismChatMode: String, CaseIterable, Identifiable, Codable, Sendable {
    case fast
    case web
    case visual
    case deep

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .fast: return "Rápido"
        case .web: return "Web"
        case .visual: return "Diagrama"
        case .deep: return "Profundo"
        }
    }

    public var symbolName: String {
        switch self {
        case .fast: return "bolt.fill"
        case .web: return "globe.americas.fill"
        case .visual: return "wand.and.stars"
        case .deep: return "brain"
        }
    }

    public var shortcutHint: String {
        switch self {
        case .fast: return "⌘1"
        case .web: return "⌘2"
        case .visual: return "⌘3"
        case .deep: return "⌘4"
        }
    }

    public var routingTier: PrismTier {
        switch self {
        case .fast, .web: return .quickSummary
        case .visual: return .visualCanvas
        case .deep: return .agentAction
        }
    }

    public var usesLiveWebSearch: Bool {
        self == .web
    }

    public init(tier: PrismTier) {
        switch tier {
        case .quickSummary: self = .fast
        case .visualCanvas: self = .visual
        case .agentAction: self = .deep
        }
    }
}

// Typealiases unifying PrismTool with MiniBoxCore's shared multi-provider AI layer (Rule R01/R02).
public typealias PrismBackend = MiniBoxAIBackend
public typealias PrismEffort = MiniBoxAIEffort
public typealias PrismProfile = MiniBoxAIProfile

public struct PrismRoutingTable: Codable, Equatable, Sendable {
    public var summary: PrismProfile
    public var visual: PrismProfile
    public var agent: PrismProfile
    public var audioBrief: PrismProfile
    public var digest: PrismProfile

    public init(
        summary: PrismProfile = PrismProfile(backend: .splashLocal, model: "auto", effort: .low),
        visual: PrismProfile = PrismProfile(backend: .splashLocal, model: "auto", effort: .low),
        agent: PrismProfile = PrismProfile(backend: .codexCLI, model: "gpt-6-luna", effort: .medium),
        audioBrief: PrismProfile? = nil,
        digest: PrismProfile? = nil
    ) {
        self.summary = summary
        self.visual = visual
        self.agent = agent
        self.audioBrief = audioBrief ?? summary
        self.digest = digest ?? summary
    }

    private enum CodingKeys: String, CodingKey {
        case summary, visual, agent, audioBrief, digest
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let summary = try c.decodeIfPresent(PrismProfile.self, forKey: .summary)
            ?? PrismProfile(backend: .splashLocal, model: "auto", effort: .low)
        self.summary = summary
        self.visual = try c.decodeIfPresent(PrismProfile.self, forKey: .visual) ?? summary
        self.agent = try c.decodeIfPresent(PrismProfile.self, forKey: .agent)
            ?? PrismProfile(backend: .codexCLI, model: "gpt-6-luna", effort: .medium)
        self.audioBrief = try c.decodeIfPresent(PrismProfile.self, forKey: .audioBrief) ?? summary
        self.digest = try c.decodeIfPresent(PrismProfile.self, forKey: .digest) ?? summary
    }

    public mutating func applyToAll(_ profile: PrismProfile) {
        summary = profile
        visual = profile
        agent = profile
        audioBrief = profile
        digest = profile
    }

    public subscript(tier: PrismTier) -> PrismProfile {
        get {
            switch tier {
            case .quickSummary: return summary
            case .visualCanvas: return visual
            case .agentAction: return agent
            }
        }
        set {
            switch tier {
            case .quickSummary: summary = newValue
            case .visualCanvas: visual = newValue
            case .agentAction: agent = newValue
            }
        }
    }
}

@MainActor
@Observable
public final class PrismConfigStore {
    public static let shared = PrismConfigStore()

    public static let routingStorageKey = "minibox.prism.routingTable"

    public var routing: PrismRoutingTable {
        didSet { save() }
    }

    private let defaults: UserDefaults

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        if let data = defaults.data(forKey: Self.routingStorageKey),
           let decoded = try? JSONDecoder().decode(PrismRoutingTable.self, from: data) {
            self.routing = decoded
        } else {
            self.routing = PrismRoutingTable()
        }
    }

    public func resetDefaults() {
        routing = PrismRoutingTable()
    }

    /// Routes everyday work to a private Flash server at low effort and the agent tier at xhigh.
    /// `PrismHarnessRunner` falls back to this Mac's Splash when that server is offline.
    /// Returns `false` and keeps the current routes when the endpoint is not a private address.
    @discardableResult
    public func applyM5FlashAutoRouting(endpointURL: String, modelID: String) -> Bool {
        let endpoint = endpointURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard MiniBoxPrivateEndpoint.isPrivate(endpoint) else { return false }
        let model = modelID.trimmingCharacters(in: .whitespacesAndNewlines)
        var fast = PrismProfile(backend: .openAICompatible, model: model.isEmpty ? "auto" : model, effort: .low, endpointURL: endpoint)
        // Keep credentials already saved for this exact server. Never copy them from another one.
        if let saved = [routing.summary, routing.visual, routing.agent, routing.audioBrief, routing.digest].first(where: {
            $0.backend == .openAICompatible && $0.resolvedEndpointURL == fast.resolvedEndpointURL
        }) {
            fast.apiKey = saved.apiKey
            fast.apiKeyEnvVar = saved.apiKeyEnvVar
        }
        var deep = fast
        deep.effort = .xhigh
        deep.timeoutSeconds = 180
        routing = PrismRoutingTable(summary: fast, visual: fast, agent: deep, audioBrief: fast, digest: fast)
        return true
    }

    private func save() {
        if let encoded = try? JSONEncoder().encode(routing) {
            defaults.set(encoded, forKey: Self.routingStorageKey)
        }
    }
}

public enum PrismVisualKind: String, Codable, Equatable, Sendable {
    case mermaid
    case html
    case svg
}

public enum PrismVisualArtifact: Equatable, Sendable {
    case mermaid(String)
    case html(String)
    case svg(String)

    public var kind: PrismVisualKind {
        switch self {
        case .mermaid: return .mermaid
        case .html: return .html
        case .svg: return .svg
        }
    }

    public var kindLabel: String {
        switch self {
        case .mermaid: return "Mermaid Diagram"
        case .html: return "Interactive Visual"
        case .svg: return "SVG Graphic"
        }
    }

    public var rawSource: String {
        switch self {
        case .mermaid(let s), .html(let s), .svg(let s): return s
        }
    }

    public static func make(kind: PrismVisualKind, source: String) -> PrismVisualArtifact {
        switch kind {
        case .mermaid: return .mermaid(source)
        case .html: return .html(source)
        case .svg: return .svg(source)
        }
    }
}

public struct DeSlopReport: Codable, Equatable, Sendable {
    public let tldr: String
    public let decisions: [String]
    public let facts: [String]
    public let risks: [String]

    public init(
        tldr: String,
        decisions: [String],
        facts: [String],
        risks: [String]
    ) {
        self.tldr = tldr
        self.decisions = decisions
        self.facts = facts
        self.risks = risks
    }

    public var isEmpty: Bool {
        tldr.isEmpty && decisions.isEmpty && facts.isEmpty && risks.isEmpty
    }

    public var formattedMarkdown: String {
        var sections: [String] = []
        if !tldr.isEmpty {
            sections.append("**TL;DR:** \(tldr)")
        }
        if !decisions.isEmpty {
            sections.append("## Decisions Needed\n" + decisions.map { "- \($0)" }.joined(separator: "\n"))
        }
        if !facts.isEmpty {
            sections.append("## Hard Facts & Numbers\n" + facts.map { "- \($0)" }.joined(separator: "\n"))
        }
        if !risks.isEmpty {
            sections.append("## Hidden Risks & Blind Spots\n" + risks.map { "- \($0)" }.joined(separator: "\n"))
        }
        return sections.joined(separator: "\n\n")
    }
}

public enum PrismDeSlopParser {
    /// Parses a De-Slop report from either JSON (fenced ` ```json ` or raw `{...}`)
    /// or structured Markdown headings (`## Decisions`, `## Facts`, `## Risks`).
    public static func parse(_ markdown: String) -> DeSlopReport? {
        let cleaned = PrismOutputParser.stripThinkBlocks(markdown)
        guard !cleaned.isEmpty else { return nil }

        if let fromJSON = parseJSON(cleaned) {
            return fromJSON
        }
        return parseMarkdownHeadings(cleaned)
    }

    // MARK: - JSON Strategy

    private static func parseJSON(_ text: String) -> DeSlopReport? {
        var candidates: [String] = []

        if let fencedJSON = extractFencedJSON(in: text) {
            candidates.append(fencedJSON)
        }
        if let rawObject = extractOutermostJSONObject(in: text) {
            if !candidates.contains(rawObject) {
                candidates.append(rawObject)
            }
        }

        for candidate in candidates {
            guard let data = candidate.data(using: .utf8),
                  let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                continue
            }

            // Normalize keys to lowercase alphanumeric + underscore for resilient matching
            var normalized: [String: Any] = [:]
            for (key, value) in obj {
                let normKey = key
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                    .lowercased()
                    .replacingOccurrences(of: "-", with: "_")
                    .replacingOccurrences(of: " ", with: "_")
                normalized[normKey] = value
            }

            let tldrKeys = ["tldr", "tl_dr", "summary"]
            let decisionKeys = ["decisions", "decisions_needed", "decisionsneeded", "decision"]
            let factKeys = ["facts", "hard_facts", "hardfacts", "facts_and_numbers", "hard_facts_and_numbers", "hardfactsandnumbers"]
            let riskKeys = ["risks", "hidden_risks", "hiddenrisks", "blind_spots", "blindspots", "risks_and_blind_spots", "hidden_risks_and_blind_spots"]

            let hasDecisionKey = decisionKeys.contains(where: { normalized[$0] != nil })
            let hasFactKey = factKeys.contains(where: { normalized[$0] != nil })
            let hasRiskKey = riskKeys.contains(where: { normalized[$0] != nil })

            // Avoid falsely matching arbitrary non-De-Slop JSON snippets
            guard hasDecisionKey || hasFactKey || hasRiskKey else {
                continue
            }

            let tldr = firstString(for: tldrKeys, in: normalized) ?? ""
            let decisions = firstStringArray(for: decisionKeys, in: normalized)
            let facts = firstStringArray(for: factKeys, in: normalized)
            let risks = firstStringArray(for: riskKeys, in: normalized)

            let report = DeSlopReport(
                tldr: tldr,
                decisions: decisions,
                facts: facts,
                risks: risks
            )
            if !report.decisions.isEmpty || !report.facts.isEmpty || !report.risks.isEmpty {
                return report
            }
        }
        return nil
    }

    private static func extractFencedJSON(in text: String) -> String? {
        let markers = ["```json", "```JSON", "```"]
        for marker in markers {
            guard let start = text.range(of: marker) else { continue }
            let afterMarker = text[start.upperBound...]
            guard let newline = afterMarker.firstIndex(of: "\n") else { continue }
            let contentStart = afterMarker.index(after: newline)
            if let endFence = text.range(of: "```", range: contentStart..<text.endIndex) {
                let block = text[contentStart..<endFence.lowerBound]
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                if block.hasPrefix("{") && block.hasSuffix("}") {
                    return block
                }
            }
        }
        return nil
    }

    private static func extractOutermostJSONObject(in text: String) -> String? {
        guard let firstBrace = text.firstIndex(of: "{"),
              let lastBrace = text.lastIndex(of: "}"),
              firstBrace < lastBrace else {
            return nil
        }
        return String(text[firstBrace...lastBrace])
    }

    private static func firstString(for keys: [String], in dict: [String: Any]) -> String? {
        for key in keys {
            if let str = dict[key] as? String {
                let trimmed = str.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmed.isEmpty { return trimmed }
            }
        }
        return nil
    }

    private static func firstStringArray(for keys: [String], in dict: [String: Any]) -> [String] {
        for key in keys {
            if let arr = dict[key] as? [Any] {
                return arr.compactMap { item -> String? in
                    if let s = item as? String {
                        return cleanListItem(s)
                    }
                    return nil
                }
            } else if let str = dict[key] as? String, let cleaned = cleanListItem(str) {
                return [cleaned]
            }
        }
        return []
    }

    // MARK: - Markdown Heading Strategy

    private enum SectionKind {
        case tldr
        case decisions
        case facts
        case risks
    }

    private static func parseMarkdownHeadings(_ text: String) -> DeSlopReport? {
        let lines = text.components(separatedBy: .newlines)
        var tldrLines: [String] = []
        var decisions: [String] = []
        var facts: [String] = []
        var risks: [String] = []
        var currentSection: SectionKind?
        var matchedCoreHeading = false

        for rawLine in lines {
            let trimmed = rawLine.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty { continue }

            // Inline **TL;DR:** ... line before or outside headings
            if currentSection == nil,
               let range = trimmed.range(of: "^(?:[-*•]\\s*)?\\*{0,2}TL;?DR:?\\*{0,2}:?\\s*", options: [.regularExpression, .caseInsensitive]) {
                let body = String(trimmed[range.upperBound...]).trimmingCharacters(in: .whitespaces)
                if !body.isEmpty {
                    tldrLines.append(body)
                }
                continue
            }

            if let detected = classifyHeading(trimmed) {
                currentSection = detected
                if detected != .tldr {
                    matchedCoreHeading = true
                }
                continue
            }

            // If we hit an unrecognized markdown heading (`# ...`), stop capturing into the previous section
            if trimmed.hasPrefix("#") {
                currentSection = nil
                continue
            }

            guard let section = currentSection else { continue }

            switch section {
            case .tldr:
                if let item = cleanListItem(trimmed) {
                    tldrLines.append(item)
                }
            case .decisions:
                if let item = cleanListItem(trimmed) {
                    decisions.append(item)
                }
            case .facts:
                if let item = cleanListItem(trimmed) {
                    facts.append(item)
                }
            case .risks:
                if let item = cleanListItem(trimmed) {
                    risks.append(item)
                }
            }
        }

        guard matchedCoreHeading else { return nil }
        guard !decisions.isEmpty || !facts.isEmpty || !risks.isEmpty else { return nil }

        return DeSlopReport(
            tldr: tldrLines.joined(separator: " ").trimmingCharacters(in: .whitespacesAndNewlines),
            decisions: decisions,
            facts: facts,
            risks: risks
        )
    }

    private static func classifyHeading(_ line: String) -> SectionKind? {
        let isMarkdownHeading = line.hasPrefix("#")
        let isBoldHeader = line.hasPrefix("**") && (line.hasSuffix("**") || line.hasSuffix("**:") || line.hasSuffix(":**"))
        guard isMarkdownHeading || isBoldHeader else { return nil }

        let stripped = line
            .replacingOccurrences(of: "^#{1,6}\\s*", with: "", options: .regularExpression)
            .replacingOccurrences(of: "\\*", with: "", options: .regularExpression)
            .trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: ":")))
            .lowercased()

        // Guard against long body sentences that happen to start with bold text
        guard stripped.count <= 60 else { return nil }

        if stripped.contains("tl;dr") || stripped == "tldr" || stripped == "summary" {
            return .tldr
        }
        if stripped.contains("decision") || stripped.contains("decis") {
            return .decisions
        }
        if stripped.contains("fact") || stripped.contains("hard number") || stripped.contains("fato") {
            return .facts
        }
        if stripped.contains("risk") || stripped.contains("blind spot") || stripped.contains("caveat") || stripped.contains("risco") {
            return .risks
        }
        return nil
    }

    private static func cleanListItem(_ raw: String) -> String? {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if let range = s.range(of: "^(?:[-*•]\\s+|\\d+[.)]\\s+)", options: .regularExpression) {
            s = String(s[range.upperBound...]).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return s.isEmpty ? nil : s
    }
}

public struct PrismExecutionResult: Equatable, Sendable {
    public let rawOutput: String
    public let cleanedMarkdown: String
    public let visualArtifact: PrismVisualArtifact?
    public let deSlopReport: DeSlopReport?
    public let calmBrief: PrismCalmBrief?
    public let ttftMs: Int
    public let totalMs: Int
    public let profile: PrismProfile
    public let tier: PrismTier
    public let usedFallback: Bool
    public let fallbackReason: String?

    public init(
        rawOutput: String,
        cleanedMarkdown: String,
        visualArtifact: PrismVisualArtifact?,
        deSlopReport: DeSlopReport? = nil,
        calmBrief: PrismCalmBrief? = nil,
        ttftMs: Int,
        totalMs: Int,
        profile: PrismProfile,
        tier: PrismTier,
        usedFallback: Bool = false,
        fallbackReason: String? = nil
    ) {
        self.rawOutput = rawOutput
        self.cleanedMarkdown = cleanedMarkdown
        self.visualArtifact = visualArtifact
        self.deSlopReport = deSlopReport
        self.calmBrief = calmBrief
        self.ttftMs = ttftMs
        self.totalMs = totalMs
        self.profile = profile
        self.tier = tier
        self.usedFallback = usedFallback
        self.fallbackReason = fallbackReason
    }
}

public enum PrismOutputParser {
    /// Removes inline `<think>...</think>` reasoning blocks emitted by local reasoning models.
    public static func stripThinkBlocks(_ input: String) -> String {
        var result = input
        while let start = result.range(of: "<think>"),
              let end = result.range(of: "</think>", range: start.upperBound..<result.endIndex) {
            result.removeSubrange(start.lowerBound..<end.upperBound)
        }
        // Handle unclosed streaming `<think>` block cleanly
        if let open = result.range(of: "<think>"), result.range(of: "</think>") == nil {
            result = String(result[..<open.lowerBound])
        }
        return result.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Extracts the first renderable visual artifact (Mermaid, HTML, or SVG) from model output.
    public static func extractVisualArtifact(from markdown: String) -> PrismVisualArtifact? {
        let cleaned = stripThinkBlocks(markdown)

        if let mermaid = extractFencedBlock(named: "mermaid", in: cleaned) {
            return .mermaid(mermaid)
        }
        if let html = extractFencedBlock(named: "html", in: cleaned) {
            return .html(html)
        }
        if let svg = extractFencedBlock(named: "svg", in: cleaned) {
            return .svg(svg)
        }
        // Raw HTML document without code fence
        if cleaned.localizedCaseInsensitiveContains("<html") || cleaned.localizedCaseInsensitiveContains("<!doctype html") {
            return .html(cleaned)
        }
        // Raw SVG without code fence
        if let svgStart = cleaned.range(of: "<svg"), let svgEnd = cleaned.range(of: "</svg>") {
            return .svg(String(cleaned[svgStart.lowerBound..<svgEnd.upperBound]))
        }
        return nil
    }

    /// Validates Mermaid syntax sanity (starts with a known Mermaid diagram header and has edges/nodes).
    public static func isValidMermaid(_ code: String) -> Bool {
        let trimmed = code.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count >= 12 else { return false }
        let validHeaders = [
            "flowchart", "graph", "sequenceDiagram", "stateDiagram",
            "classDiagram", "erDiagram", "gantt", "pie", "mindmap", "timeline"
        ]
        guard let firstLine = trimmed.split(separator: "\n").first else { return false }
        let header = firstLine.trimmingCharacters(in: .whitespaces)
        return validHeaders.contains(where: { header.hasPrefix($0) })
    }

    private static func extractFencedBlock(named language: String, in text: String) -> String? {
        let markers = ["```\(language)", "```\(language.uppercased())"]
        for marker in markers {
            guard let start = text.range(of: marker) else { continue }
            let afterMarker = text[start.upperBound...]
            guard let newline = afterMarker.firstIndex(of: "\n") else { continue }
            let contentStart = afterMarker.index(after: newline)
            if let endFence = text.range(of: "```", range: contentStart..<text.endIndex) {
                let block = text[contentStart..<endFence.lowerBound]
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                if !block.isEmpty {
                    return block
                }
            }
        }
        return nil
    }
}
