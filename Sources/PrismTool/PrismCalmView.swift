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
            return "Shows only what matters now and explicitly tells you what you can ignore guilt-free."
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

    /// Clean Markdown equivalent so "Completo" mode, Copy, Audio Brief, and multi-turn history work seamlessly.
    public var formattedMarkdown: String {
        if let details = detailsMarkdown?.trimmingCharacters(in: .whitespacesAndNewlines),
           !details.isEmpty {
            return """
            **\(statusLabel):** \(onlyThingThatMatters)

            \(details)

            > *Pode ignorar:* \(whatYouCanIgnore)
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

        let rest = Array(plainLines.dropFirst())
        let stepLabels = ["Essencial", "Contexto", "Ponto de atenção", "Próximo passo"]
        var builtSteps: [PrismCalmStep] = []
        let sourceForSteps = ([first] + rest).prefix(4)
        for (idx, line) in sourceForSteps.enumerated() {
            let label = stepLabels[min(idx, stepLabels.count - 1)]
            builtSteps.append(PrismCalmStep(label: label, sentence: line, detail: ""))
        }

        let ignoreNote = rest.isEmpty
            ? "Não há itens extras pendentes além deste ponto."
            : "O restante são detalhes de apoio que você só precisa abrir se quiser aprofundar."

        return PrismCalmBrief(
            needsYou: false,
            statusLabel: "Resumo calmo",
            onlyThingThatMatters: first,
            whatYouCanIgnore: ignoreNote,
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

        let matters = (wire.onlyThingThatMatters ?? wire.only_thing_that_matters ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !matters.isEmpty else { return nil }

        let needs = wire.needsYou ?? wire.needs_you ?? false
        let status = (wire.statusLabel ?? wire.status_label ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let resolvedStatus = status.isEmpty ? (needs ? "Precisa de você" : "Só ciência") : status

        let ignore = (wire.whatYouCanIgnore ?? wire.what_you_can_ignore ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let resolvedIgnore = ignore.isEmpty
            ? "O restante do texto é contexto secundário — nada mais exige atenção agora."
            : ignore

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
            steps = [PrismCalmStep(label: resolvedStatus, sentence: matters, detail: resolvedIgnore)]
        }

        let detailsRaw = (wire.detailsMarkdown ?? wire.details_markdown ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)

        return PrismCalmBrief(
            needsYou: needs,
            statusLabel: resolvedStatus,
            onlyThingThatMatters: matters,
            whatYouCanIgnore: resolvedIgnore,
            ignoredPercent: clampedPct,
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

// MARK: - Native Calm Views (Mode 2: 1 por Vez · Mode 3: Alívio)

@MainActor
struct PrismCalmBriefView: View {
    let brief: PrismCalmBrief
    let mode: PrismReadingMode
    let accent: Color

    @State private var currentStepIndex: Int = 0
    @State private var showFullContext: Bool = false
    @State private var copiedReply: Bool = false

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
            showFullContext = false
        }
    }

    // MARK: - Mode 3: Filtro de Alívio (What Matters · What You Can Ignore)

    private var reliefView: some View {
        VStack(alignment: .leading, spacing: 20) {
            // Quiet status line + discarded %
            HStack(spacing: 8) {
                Circle()
                    .fill(brief.needsYou ? accent : Color.white.opacity(0.35))
                    .frame(width: 6.5, height: 6.5)

                Text(brief.statusLabel)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.white.opacity(brief.needsYou ? 0.92 : 0.72))

                Spacer()

                if let pct = brief.ignoredPercent {
                    Text("\(pct)% descartado")
                        .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                        .foregroundStyle(.white.opacity(0.42))
                }
            }

            // The ONLY thing that matters now
            HStack(alignment: .top, spacing: 16) {
                RoundedRectangle(cornerRadius: 2, style: .continuous)
                    .fill(Color.white.opacity(0.88))
                    .frame(width: 2)

                VStack(alignment: .leading, spacing: 6) {
                    Text("A ÚNICA COISA QUE IMPORTA AGORA")
                        .font(.system(size: 10, weight: .semibold))
                        .tracking(0.8)
                        .foregroundStyle(.white.opacity(0.45))

                    Text(brief.onlyThingThatMatters)
                        .font(.system(size: 17, weight: .medium))
                        .lineSpacing(5)
                        .foregroundStyle(.white.opacity(0.96))
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            // Explicit permission to let go of the rest
            VStack(alignment: .leading, spacing: 4) {
                Text("Você pode ignorar o resto sem culpa.")
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.84))
                Text(brief.whatYouCanIgnore)
                    .font(.system(size: 13))
                    .lineSpacing(4)
                    .foregroundStyle(.white.opacity(0.58))
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 13)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(Color.white.opacity(0.045))
            )

            // Quiet action row: optional 1-click reply copy + progressive disclosure for details
            if brief.suggestedReply != nil || brief.detailsMarkdown != nil || brief.steps.count > 1 {
                HStack(spacing: 14) {
                    if let reply = brief.suggestedReply {
                        Button {
                            NSPasteboard.general.clearContents()
                            NSPasteboard.general.setString(reply, forType: .string)
                            withAnimation(.easeOut(duration: 0.15)) {
                                copiedReply = true
                            }
                            ToastHUD.shared.show(
                                title: "Copied Suggested Reply",
                                subtitle: String(reply.prefix(56)),
                                symbolName: "doc.on.clipboard.fill",
                                accent: MiniBoxTheme.signalGreen
                            )
                            Task { @MainActor in
                                try? await Task.sleep(for: .milliseconds(1600))
                                copiedReply = false
                            }
                        } label: {
                            HStack(spacing: 6) {
                                Image(systemName: copiedReply ? "checkmark" : "doc.on.doc")
                                    .font(.system(size: 10.5, weight: .semibold))
                                Text(copiedReply ? "Resposta copiada" : "Copiar: “\(String(reply.prefix(38)))\(reply.count > 38 ? "…" : "")”")
                                    .font(.system(size: 12, weight: .semibold))
                                    .lineLimit(1)
                            }
                            .foregroundStyle(Color(red: 0.08, green: 0.09, blue: 0.11))
                            .padding(.horizontal, 13)
                            .padding(.vertical, 7)
                            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.white.opacity(0.92)))
                        }
                        .buttonStyle(.plain)
                    }

                    Button {
                        withAnimation(.easeInOut(duration: 0.16)) {
                            showFullContext.toggle()
                        }
                    } label: {
                        Text(showFullContext ? "Recolher contexto ‹" : "Ver contexto completo ›")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(.white.opacity(0.56))
                    }
                    .buttonStyle(.plain)
                }
            }

            if showFullContext {
                VStack(alignment: .leading, spacing: 8) {
                    Rectangle().fill(Color.white.opacity(0.08)).frame(height: 1)
                    if let details = brief.detailsMarkdown, !details.isEmpty {
                        SelectableMarkdownView(markdown: details, accent: NSColor(accent))
                    } else {
                        ForEach(brief.steps) { step in
                            VStack(alignment: .leading, spacing: 2) {
                                Text(step.label)
                                    .font(.system(size: 11, weight: .semibold))
                                    .foregroundStyle(.white.opacity(0.65))
                                Text(step.detail.isEmpty ? step.sentence : "\(step.sentence) — \(step.detail)")
                                    .font(.system(size: 12.5))
                                    .foregroundStyle(.white.opacity(0.76))
                                    .textSelection(.enabled)
                            }
                        }
                    }
                }
                .padding(.top, 2)
                .transition(.opacity)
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
                HStack(spacing: 7) {
                    ForEach(0..<safeSteps.count, id: \.self) { idx in
                        Button {
                            withAnimation(.easeInOut(duration: 0.16)) {
                                currentStepIndex = idx
                            }
                        } label: {
                            Capsule()
                                .fill(idx == clamped ? Color.white.opacity(0.92) : Color.white.opacity(0.20))
                                .frame(width: idx == clamped ? 22 : 6, height: 6)
                        }
                        .buttonStyle(.plain)
                    }
                }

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
