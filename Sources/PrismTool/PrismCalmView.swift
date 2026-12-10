import AppKit
import MiniBoxCore
import SwiftUI

// MARK: - Reading Mode & Calm Brief Models

/// Controls how Prism presents summaries to minimize cognitive load.
/// Persisted under `minibox.prism.readingMode` (Rule R06) so switching modes is 1-click and sticky.
public enum PrismReadingMode: String, CaseIterable, Identifiable, Codable, Sendable {
    case relief = "relief"
    case stepByStep = "step_by_step"
    case classic = "classic"

    public static let defaultsKey = "minibox.prism.readingMode"

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .relief: return "Alívio"
        case .stepByStep: return "1 por Vez"
        case .classic: return "Completo"
        }
    }

    public var symbolName: String {
        switch self {
        case .relief: return "leaf"
        case .stepByStep: return "circle.grid.2x1"
        case .classic: return "doc.text"
        }
    }

    public var description: String {
        switch self {
        case .relief:
            return "Shows a concise overview followed by every extracted point and its context."
        case .stepByStep:
            return "One calm thought at a time with generous breathing room — zero wall of text."
        case .classic:
            return "Standard scannable Markdown TL;DR and bullet points."
        }
    }

    public var usesCalmStructuredPrompt: Bool {
        self == .relief || self == .stepByStep
    }

    public static func current(defaults: UserDefaults = .standard) -> PrismReadingMode {
        if let raw = defaults.string(forKey: defaultsKey),
           let mode = PrismReadingMode(rawValue: raw) {
            return mode
        }
        return .relief
    }

    public static func save(_ mode: PrismReadingMode, defaults: UserDefaults = .standard) {
        defaults.set(mode.rawValue, forKey: defaultsKey)
    }
}

public struct PrismCalmStep: Codable, Equatable, Hashable, Sendable, Identifiable {
    public var id: String { "\(label):\(sentence)" }
    public let label: String
    public let sentence: String
    public let detail: String

    public init(label: String, sentence: String, detail: String = "") {
        self.label = label
        self.sentence = sentence
        self.detail = detail
    }
}

/// Low-cognitive-load structured brief feeding BOTH "Alívio" (Relief Filter) and "1 por Vez" (Breathing Stepper)
/// from a single fast LLM call — switching between modes is instant (0ms, zero extra tokens).
public struct PrismCalmBrief: Codable, Equatable, Sendable {
    public let needsYou: Bool
    public let statusLabel: String
    public let onlyThingThatMatters: String
    public let whatYouCanIgnore: String
    public let ignoredPercent: Int?
    public let suggestedReply: String?
    public let steps: [PrismCalmStep]
    public let detailsMarkdown: String?

    public init(
        needsYou: Bool,
        statusLabel: String,
        onlyThingThatMatters: String,
        whatYouCanIgnore: String,
        ignoredPercent: Int? = nil,
        suggestedReply: String? = nil,
        steps: [PrismCalmStep],
        detailsMarkdown: String? = nil
    ) {
        self.needsYou = needsYou
        self.statusLabel = statusLabel
        self.onlyThingThatMatters = onlyThingThatMatters
        self.whatYouCanIgnore = whatYouCanIgnore
        self.ignoredPercent = ignoredPercent
        self.suggestedReply = suggestedReply
        self.steps = steps
        self.detailsMarkdown = detailsMarkdown
    }

    /// Markdown shared by the full reading mode, Copy, Audio Brief, and conversation history.
    public var formattedMarkdown: String {
        ["**\(statusLabel):** \(onlyThingThatMatters)", supportingMarkdown]
            .filter { !$0.isEmpty }
            .joined(separator: "\n\n")
    }

    var supportingMarkdown: String {
        var sections: [String] = []
        let points = steps.map { step in
            let detail = step.detail.isEmpty ? "" : " — \(step.detail)"
            return "- **\(step.label):** \(step.sentence)\(detail)"
        }
        if !points.isEmpty {
            sections.append(points.joined(separator: "\n"))
        }
        if let details = detailsMarkdown?.trimmingCharacters(in: .whitespacesAndNewlines),
           !details.isEmpty {
            sections.append(details)
        }
        let context = whatYouCanIgnore.trimmingCharacters(in: .whitespacesAndNewlines)
        if !context.isEmpty {
            sections.append(context)
        }
        return sections.joined(separator: "\n\n")
    }

    /// Synthesizes a calm brief on the fly from plain Markdown (for older sessions or classic turns)
    /// so switching to "Alívio" or "1 por Vez" ALWAYS works instantaneously.
    public static func fromMarkdown(_ markdown: String) -> PrismCalmBrief? {
        let cleaned = markdown.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else { return nil }

        let rawLines = cleaned
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty && !$0.hasPrefix("```") }

        guard !rawLines.isEmpty else { return nil }

        func stripMD(_ s: String) -> String {
            var out = s
            out = out.replacingOccurrences(of: #"^(?:[-*•]+|\d+[.)]|#+|>+)\s*"#, with: "", options: .regularExpression)
            out = out.replacingOccurrences(of: "**", with: "")
            out = out.replacingOccurrences(of: "__", with: "")
            out = out.replacingOccurrences(of: "`", with: "")
            return out.trimmingCharacters(in: .whitespacesAndNewlines)
        }

        let plainLines = rawLines.map(stripMD).filter { !$0.isEmpty }
        guard let first = plainLines.first else { return nil }

        let builtSteps = plainLines.enumerated().map { index, line in
            PrismCalmStep(label: "Ponto \(index + 1)", sentence: line)
        }

        return PrismCalmBrief(
            needsYou: false,
            statusLabel: "Resumo calmo",
            onlyThingThatMatters: first,
            whatYouCanIgnore: "",
            ignoredPercent: nil,
            suggestedReply: nil,
            steps: builtSteps,
            detailsMarkdown: cleaned
        )
    }
}

// MARK: - Resilient Parser for PrismCalmBrief JSON

public enum PrismCalmBriefParser {
    private struct WireStep: Decodable {
        let label: String?
        let sentence: String?
        let detail: String?
    }

    private struct WirePayload: Decodable {
        let needsYou: Bool?
        let needs_you: Bool?
        let statusLabel: String?
        let status_label: String?
        let overview: String?
        let context: String?
        let onlyThingThatMatters: String?
        let only_thing_that_matters: String?
        let whatYouCanIgnore: String?
        let what_you_can_ignore: String?
        let ignoredPercent: Int?
        let ignored_percent: Int?
        let suggestedReply: String?
        let suggested_reply: String?
        let steps: [WireStep]?
        let detailsMarkdown: String?
        let details_markdown: String?
    }

    public static func parse(_ raw: String) -> PrismCalmBrief? {
        let stripped = PrismOutputParser.stripThinkBlocks(raw)
        guard let jsonString = extractJSONObject(from: stripped),
              let data = jsonString.data(using: .utf8),
              let wire = try? JSONDecoder().decode(WirePayload.self, from: data) else {
            return nil
        }

        let matters = (wire.overview ?? wire.onlyThingThatMatters ?? wire.only_thing_that_matters ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !matters.isEmpty else { return nil }

        let needs = wire.needsYou ?? wire.needs_you ?? false
        let status = (wire.statusLabel ?? wire.status_label ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let resolvedStatus = status.isEmpty ? (needs ? "Precisa de você" : "Só ciência") : status

        let ignore = (wire.context ?? wire.whatYouCanIgnore ?? wire.what_you_can_ignore ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)

        let rawPct = wire.ignoredPercent ?? wire.ignored_percent
        let clampedPct = rawPct.map { min(98, max(5, $0)) }

        let replyRaw = (wire.suggestedReply ?? wire.suggested_reply ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let reply: String? = (replyRaw.isEmpty || replyRaw.lowercased() == "null") ? nil : replyRaw

        var steps: [PrismCalmStep] = (wire.steps ?? []).compactMap { ws in
            let s = (ws.sentence ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !s.isEmpty else { return nil }
            let l = (ws.label ?? "Ponto").trimmingCharacters(in: .whitespacesAndNewlines)
            let d = (ws.detail ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            return PrismCalmStep(label: l.isEmpty ? "Ponto" : l, sentence: s, detail: d)
        }
        if steps.isEmpty {
            steps = [PrismCalmStep(label: resolvedStatus, sentence: matters, detail: "")]
        }

        let detailsRaw = (wire.detailsMarkdown ?? wire.details_markdown ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)

        return PrismCalmBrief(
            needsYou: needs,
            statusLabel: resolvedStatus,
            onlyThingThatMatters: matters,
            whatYouCanIgnore: ignore,
            ignoredPercent: clampedPct,
            suggestedReply: reply,
            steps: steps,
            detailsMarkdown: detailsRaw.isEmpty ? nil : detailsRaw
        )
    }

    private static func extractJSONObject(from text: String) -> String? {
        if let fenceStart = text.range(of: "```json", options: .caseInsensitive) ?? text.range(of: "```") {
            let after = text[fenceStart.upperBound...]
            if let fenceEnd = after.range(of: "```") {
                let inside = String(after[..<fenceEnd.lowerBound]).trimmingCharacters(in: .whitespacesAndNewlines)
                if inside.hasPrefix("{") && inside.hasSuffix("}") {
                    return inside
                }
            }
        }
        guard let firstBrace = text.firstIndex(of: "{"),
              let lastBrace = text.lastIndex(of: "}"),
              firstBrace < lastBrace else {
            return nil
        }
        return String(text[firstBrace...lastBrace])
    }
}

// MARK: - Native Calm Views (Mode 2: 1 por Vez · Mode 3: Alívio)

@MainActor
struct PrismCalmBriefView: View {
    let brief: PrismCalmBrief
    let mode: PrismReadingMode
    let accent: Color

    @State private var currentStepIndex: Int = 0

    var body: some View {
        Group {
            switch mode {
            case .relief:
                reliefView
            case .stepByStep:
                stepByStepView
            case .classic:
                EmptyView()
            }
        }
        .onChange(of: brief) { _, _ in
            currentStepIndex = 0
        }
    }

    private var reliefView: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Circle()
                    .fill(brief.needsYou ? accent : Color.white.opacity(0.35))
                    .frame(width: 6.5, height: 6.5)
                Text(brief.statusLabel)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.82))
            }

            Text(brief.onlyThingThatMatters)
                .font(.system(size: 17, weight: .medium))
                .foregroundStyle(.white.opacity(0.96))
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)

            if !brief.supportingMarkdown.isEmpty {
                SelectableMarkdownView(markdown: brief.supportingMarkdown, accent: NSColor(accent))
            }
        }
        .padding(.vertical, 8)
    }

    // MARK: - Mode 2: Um Pensamento por Vez (Breathing Stepper)

    private var stepByStepView: some View {
        let safeSteps = brief.steps.isEmpty
            ? [PrismCalmStep(label: brief.statusLabel, sentence: brief.onlyThingThatMatters, detail: brief.whatYouCanIgnore)]
            : brief.steps
        let clamped = min(max(0, currentStepIndex), safeSteps.count - 1)
        let step = safeSteps[clamped]

        return VStack(alignment: .leading, spacing: 0) {
            // Subtle progress counter
            HStack {
                Text(step.label)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.white.opacity(0.52))
                Spacer()
                Text("\(clamped + 1) de \(safeSteps.count)")
                    .font(.system(size: 11, weight: .medium, design: .monospaced))
                    .foregroundStyle(.white.opacity(0.40))
            }
            .padding(.bottom, 14)

            // Generous centered breathing space for ONE thought at a time
            VStack(alignment: .leading, spacing: 10) {
                Text(step.sentence)
                    .font(.system(size: 19, weight: .medium))
                    .lineSpacing(5)
                    .foregroundStyle(.white.opacity(0.96))
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)

                if !step.detail.isEmpty {
                    Text(step.detail)
                        .font(.system(size: 13.5))
                        .lineSpacing(4.5)
                        .foregroundStyle(.white.opacity(0.58))
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .frame(maxWidth: .infinity, minHeight: 112, alignment: .leading)
            .id(clamped)
            .transition(.opacity)

            // Quiet stepper bar
            Rectangle()
                .fill(Color.white.opacity(0.08))
                .frame(height: 1)
                .padding(.top, 18)
                .padding(.bottom, 14)

            HStack {
                Spacer()

                HStack(spacing: 8) {
                    Button {
                        withAnimation(.easeInOut(duration: 0.16)) {
                            currentStepIndex = (clamped - 1 + safeSteps.count) % safeSteps.count
                        }
                    } label: {
                        Text("Voltar")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(.white.opacity(0.78))
                            .padding(.horizontal, 12)
                            .padding(.vertical, 6)
                            .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(Color.white.opacity(0.05)))
                            .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(Color.white.opacity(0.12), lineWidth: 0.7))
                    }
                    .buttonStyle(.plain)

                    Button {
                        withAnimation(.easeInOut(duration: 0.16)) {
                            currentStepIndex = (clamped + 1) % safeSteps.count
                        }
                    } label: {
                        Text(clamped == safeSteps.count - 1 ? "Recomeçar" : "Próximo →")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(.white.opacity(0.94))
                            .padding(.horizontal, 13)
                            .padding(.vertical, 6)
                            .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(Color.white.opacity(0.11)))
                            .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(Color.white.opacity(0.18), lineWidth: 0.7))
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .padding(.vertical, 8)
    }
}

/// Displays captured content verbatim rather than asking the model to reconstruct it.
struct PrismOriginalSourceView: View {
    let source: IngestedText

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label("Original source", systemImage: "doc.text")
                .font(.system(size: 12, weight: .semibold))
                .accessibilityAddTraits(.isHeader)

            if let data = source.imagePNGData, let image = NSImage(data: data) {
                Image(nsImage: image)
                    .resizable()
                    .scaledToFit()
                    .frame(maxHeight: 340)
                    .accessibilityLabel("Captured image")
            }

            if !source.text.isEmpty {
                Text(verbatim: source.text)
                    .font(.system(size: 12.5))
                    .foregroundStyle(.white.opacity(0.82))
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.white.opacity(0.055), in: RoundedRectangle(cornerRadius: 9))
    }
}
