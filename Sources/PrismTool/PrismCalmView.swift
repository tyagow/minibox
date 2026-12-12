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
        case .stepByStep: return "1 por vez"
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
        case .relief: return "Só o que importa e o que você pode ignorar."
        case .stepByStep: return "Um pensamento por vez."
        case .classic: return "O resumo inteiro, em tópicos."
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
    public let suggestedReply: String?
    public let steps: [PrismCalmStep]
    public let detailsMarkdown: String?

    public init(
        needsYou: Bool,
        statusLabel: String,
        onlyThingThatMatters: String,
        whatYouCanIgnore: String,
        suggestedReply: String? = nil,
        steps: [PrismCalmStep],
        detailsMarkdown: String? = nil
    ) {
        self.needsYou = needsYou
        self.statusLabel = statusLabel
        self.onlyThingThatMatters = onlyThingThatMatters
        self.whatYouCanIgnore = whatYouCanIgnore
        self.suggestedReply = suggestedReply
        self.steps = steps
        self.detailsMarkdown = detailsMarkdown
    }

    /// Clean Markdown equivalent so "Completo" mode, Copy, Audio Brief, and multi-turn history work seamlessly.
    public var formattedMarkdown: String {
        if let details = detailsMarkdown?.trimmingCharacters(in: .whitespacesAndNewlines),
           !details.isEmpty {
            return """
            **\(statusLabel):** \(onlyThingThatMatters)

            \(details)\(whatYouCanIgnore.isEmpty ? "" : "\n\n> *Pode ignorar:* \(whatYouCanIgnore)")
            """
        }

        var lines: [String] = ["**\(statusLabel):** \(onlyThingThatMatters)"]
        if !steps.isEmpty {
            lines.append("")
            for step in steps {
                let extra = step.detail.isEmpty ? "" : " — \(step.detail)"
                lines.append("- **\(step.label):** \(step.sentence)\(extra)")
            }
        }
        if !whatYouCanIgnore.isEmpty {
            lines.append("")
            lines.append("> *Pode ignorar:* \(whatYouCanIgnore)")
        }
        return lines.joined(separator: "\n")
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
        let onlyThingThatMatters: String?
        let only_thing_that_matters: String?
        let whatYouCanIgnore: String?
        let what_you_can_ignore: String?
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

        let matters = (wire.onlyThingThatMatters ?? wire.only_thing_that_matters ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !matters.isEmpty else { return nil }

        // The model did not say. The screen must not claim that there is nothing to do.
        let answered = wire.needsYou ?? wire.needs_you
        let needs = answered ?? false
        let status = (wire.statusLabel ?? wire.status_label ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let resolvedStatus = status.isEmpty ? (answered.map { $0 ? "Precisa de você" : "Só para saber" } ?? "Resumo") : status

        let ignore = (wire.whatYouCanIgnore ?? wire.what_you_can_ignore ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)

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
            steps = [PrismCalmStep(label: resolvedStatus, sentence: matters, detail: ignore)]
        }

        let detailsRaw = (wire.detailsMarkdown ?? wire.details_markdown ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)

        return PrismCalmBrief(
            needsYou: needs,
            statusLabel: resolvedStatus,
            onlyThingThatMatters: matters,
            whatYouCanIgnore: ignore,
            suggestedReply: reply,
            steps: Array(steps.prefix(4)),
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

// MARK: - The two calm views: "Alívio" and "1 por vez"

struct PrismCalmBriefView: View {
    @Environment(\.miniboxScale) private var metrics
    let brief: PrismCalmBrief
    let mode: PrismReadingMode
    let accent: Color
    @State private var step = 0
    @State private var showDetails = false

    var body: some View {
        VStack(alignment: .leading, spacing: metrics.space(16)) {
            if mode == .stepByStep && brief.steps.count > 1 { steps } else { relief }
        }
        .buttonStyle(.plain)
        .onChange(of: brief) { step = 0; showDetails = false }
    }

    @ViewBuilder private var relief: some View {
        VStack(alignment: .leading, spacing: metrics.space(6)) {
            Text(brief.statusLabel).font(metrics.font(.caption).weight(.semibold))
                .foregroundStyle(brief.needsYou ? MiniBoxTheme.signalAmber : .white.opacity(0.6))
            Text(brief.onlyThingThatMatters).font(metrics.font(17, weight: .semibold)).lineSpacing(metrics.space(3))
                .foregroundStyle(.white.opacity(0.96)).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
        }
        if !brief.whatYouCanIgnore.isEmpty {
            Text("Pode ignorar: " + brief.whatYouCanIgnore).font(metrics.font(.callout)).foregroundStyle(.white.opacity(0.6))
                .textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
        }
        if let reply = brief.suggestedReply {
            HStack(alignment: .firstTextBaseline, spacing: metrics.space(10)) {
                Text("“\(reply)”").textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                Button("Copiar resposta") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(reply, forType: .string)
                    ToastHUD.shared.show(title: "Resposta copiada", symbolName: "doc.on.clipboard.fill", accent: MiniBoxTheme.signalGreen)
                }.foregroundStyle(.mint)
            }.font(metrics.font(.callout)).foregroundStyle(.white.opacity(0.85))
        }
        Button { showDetails.toggle() } label: {
            Label(showDetails ? "Fechar detalhes" : "Ver detalhes", systemImage: showDetails ? "chevron.down" : "chevron.right")
        }.font(metrics.font(.callout)).foregroundStyle(.white.opacity(0.65))
        if showDetails {
            SelectableMarkdownView(
                markdown: brief.detailsMarkdown
                    ?? brief.steps.map { "- **\($0.label):** \($0.sentence) \($0.detail)" }.joined(separator: "\n"),
                accent: NSColor(accent))
        }
    }

    @ViewBuilder private var steps: some View {
        let index = min(step, brief.steps.count - 1), current = brief.steps[index]
        Text("\(index + 1) de \(brief.steps.count) · \(current.label)").font(metrics.font(.caption)).foregroundStyle(.white.opacity(0.6))
        Text(current.sentence).font(metrics.font(19, weight: .medium)).lineSpacing(metrics.space(4))
            .foregroundStyle(.white.opacity(0.96)).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
        if !current.detail.isEmpty {
            Text(current.detail).font(metrics.font(.body)).foregroundStyle(.white.opacity(0.65))
                .textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
        }
        HStack(spacing: metrics.space(16)) {
            if index > 0 { Button("Voltar") { step = index - 1 }.foregroundStyle(.white.opacity(0.65)) }
            Button(index == brief.steps.count - 1 ? "Recomeçar" : "Próximo") { step = (index + 1) % brief.steps.count }
                .fontWeight(.semibold).foregroundStyle(.white.opacity(0.95))
        }.font(metrics.font(.callout))
    }
}
