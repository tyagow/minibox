import CoreGraphics
import Darwin
import Foundation
import ImageIO
import MiniBoxCore
import UniformTypeIdentifiers

public typealias PrismRunnerError = MiniBoxAIRunnerError
public typealias PrismContextBudget = MiniBoxContextBudget

public enum PrismMultimodalPayloadBuilder {
    /// Maximum long-edge pixels sent to Vision models (higher resolutions add latency without improving OCR/comprehension).
    public static let maxVisionLongEdge: Int = 1568
    /// Threshold above which PNG screenshots are transcoded to high-quality JPEG for faster API payloads.
    public static let pngDirectMaxBytes: Int = 250_000

    /// Encodes raw PNG bytes into a standard OpenAI-compatible base64 data URI.
    public static func pngDataURI(from pngData: Data) -> String {
        "data:image/png;base64,\(pngData.base64EncodedString())"
    }

    /// Downscales oversized Retina screenshots (preserving aspect ratio up to `maxLongEdge`) and
    /// compresses large captures to high-quality JPEG for 3-5x faster Vision prefill.
    /// Small PNGs already within bounds pass through untouched.
    public static func optimizeImageForVision(
        _ pngData: Data,
        maxLongEdge: Int = maxVisionLongEdge,
        jpegQuality: CGFloat = 0.88
    ) -> (data: Data, mimeType: String) {
        guard !pngData.isEmpty,
              let source = CGImageSourceCreateWithData(pngData as CFData, nil),
              let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let pixelWidth = props[kCGImagePropertyPixelWidth] as? Int,
              let pixelHeight = props[kCGImagePropertyPixelHeight] as? Int,
              pixelWidth > 0, pixelHeight > 0 else {
            return (pngData, "image/png")
        }

        let longEdge = max(pixelWidth, pixelHeight)
        if longEdge <= maxLongEdge && pngData.count <= pngDirectMaxBytes {
            return (pngData, "image/png")
        }

        let thumbOptions: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: min(longEdge, maxLongEdge)
        ]
        guard let cgImage = CGImageSourceCreateThumbnailAtIndex(source, 0, thumbOptions as CFDictionary) else {
            return (pngData, "image/png")
        }

        let mutableData = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(
            mutableData,
            UTType.jpeg.identifier as CFString,
            1,
            nil
        ) else {
            return (pngData, "image/png")
        }
        let destOptions: [CFString: Any] = [
            kCGImageDestinationLossyCompressionQuality: jpegQuality
        ]
        CGImageDestinationAddImage(dest, cgImage, destOptions as CFDictionary)
        guard CGImageDestinationFinalize(dest), mutableData.length > 0 else {
            return (pngData, "image/png")
        }

        let optimized = mutableData as Data
        if optimized.count < pngData.count || longEdge > maxLongEdge {
            return (optimized, "image/jpeg")
        }
        return (pngData, "image/png")
    }

    /// Encodes an image into a data URI, optionally downscaling/compressing for Vision models.
    public static func optimizedImageDataURI(from pngData: Data) -> String {
        let (data, mime) = optimizeImageForVision(pngData)
        return "data:\(mime);base64,\(data.base64EncodedString())"
    }

    /// Builds an OpenAI chat `user` message dictionary.
    /// When `imagePNGData` is non-empty, emits multimodal content parts (`text` + `image_url`).
    public static func openAIUserMessage(
        text: String,
        imagePNGData: Data?,
        optimizeForVision: Bool = false
    ) -> [String: Any] {
        if let imagePNGData, !imagePNGData.isEmpty {
            let uri = optimizeForVision ? optimizedImageDataURI(from: imagePNGData) : pngDataURI(from: imagePNGData)
            let parts: [[String: Any]] = [
                ["type": "text", "text": text],
                [
                    "type": "image_url",
                    "image_url": ["url": uri]
                ]
            ]
            return ["role": "user", "content": parts]
        }
        return ["role": "user", "content": text]
    }

    /// Builds the full `[system, user]` message list for OpenAI-compatible chat completions.
    public static func openAIChatMessages(
        system: String,
        user: String,
        imagePNGData: Data?
    ) -> [[String: Any]] {
        [
            ["role": "system", "content": system],
            openAIUserMessage(text: user, imagePNGData: imagePNGData)
        ]
    }

    /// Builds a KV-cache / prompt-cache optimal multi-turn OpenAI message sequence.
    /// Places the large `selectedText` (and/or Vision image) in Turn 0 so its token prefix stays
    /// byte-identical across every follow-up turn, giving Splash/MLX & cloud APIs ~95% prefix cache hits.
    public static func openAIMultiTurnMessages(
        system: String,
        selectedText: String,
        instruction: String?,
        priorTurns: [(question: String, answer: String)],
        imagePNGData: Data?,
        itemMemoryBlock: String? = nil,
        webSearchContext: String? = nil,
        optimizeForVision: Bool = true
    ) -> [[String: Any]] {
        var messages: [[String: Any]] = [
            ["role": "system", "content": system]
        ]

        let trimmedSource = selectedText.trimmingCharacters(in: .whitespacesAndNewlines)
        let hasImage = !(imagePNGData?.isEmpty ?? true)
        let trimmedMemory = itemMemoryBlock?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let trimmedWeb = webSearchContext?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let trimmedInstruction = instruction?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""

        // Turn 0 (no prior turns yet)
        if priorTurns.isEmpty {
            var userText = PrismPromptBuilder.initialSourceUserTurn(
                selectedText: selectedText,
                instruction: trimmedInstruction.isEmpty ? nil : trimmedInstruction,
                hasImage: hasImage
            )
            if !trimmedWeb.isEmpty {
                userText += "\n\n\(trimmedWeb)"
            }
            if !trimmedMemory.isEmpty {
                userText += "\n\nPERSISTENT MEMORY FOR THIS ITEM:\n\(trimmedMemory)"
            }
            messages.append(
                openAIUserMessage(
                    text: userText,
                    imagePNGData: imagePNGData,
                    optimizeForVision: optimizeForVision
                )
            )
            return messages
        }

        // Multi-turn: Turn 0 holds the immutable source document / screenshot prefix
        let firstTurn = priorTurns[0]
        let initialInstruction: String? = (firstTurn.question == "Summarize the selected text." || firstTurn.question == "Analyze the screenshot.")
            ? nil
            : firstTurn.question
        let turn0UserText = PrismPromptBuilder.initialSourceUserTurn(
            selectedText: trimmedSource,
            instruction: initialInstruction,
            hasImage: hasImage
        )
        messages.append(
            openAIUserMessage(
                text: turn0UserText,
                imagePNGData: imagePNGData,
                optimizeForVision: optimizeForVision
            )
        )
        messages.append(["role": "assistant", "content": firstTurn.answer])

        // Keep up to the most recent 8 intermediate follow-up turns in chronological order
        let remainingPrior = priorTurns.dropFirst().suffix(8)
        for turn in remainingPrior {
            messages.append(["role": "user", "content": turn.question])
            messages.append(["role": "assistant", "content": turn.answer])
        }

        // Latest user message at the tail (with live web context & Item Memory appended here so prefix cache stays hot)
        var latestUser = trimmedInstruction.isEmpty
            ? (hasImage ? "Analyze the attached screenshot." : "Summarize the selected text.")
            : trimmedInstruction
        if !trimmedWeb.isEmpty {
            latestUser += "\n\n\(trimmedWeb)"
        }
        if !trimmedMemory.isEmpty {
            latestUser += "\n\nPERSISTENT MEMORY FOR THIS ITEM:\n\(trimmedMemory)"
        }
        messages.append(["role": "user", "content": latestUser])
        return messages
    }

    /// Builds a KV-cache optimal Anthropic Messages API `messages` array (excluding `system`,
    /// which Anthropic passes as a top-level string field). Supports multimodal base64 image blocks.
    public static func anthropicMultiTurnMessages(
        selectedText: String,
        instruction: String?,
        priorTurns: [(question: String, answer: String)],
        imagePNGData: Data?,
        itemMemoryBlock: String? = nil,
        webSearchContext: String? = nil,
        optimizeForVision: Bool = true
    ) -> [[String: Any]] {
        let openAI = openAIMultiTurnMessages(
            system: "",
            selectedText: selectedText,
            instruction: instruction,
            priorTurns: priorTurns,
            imagePNGData: imagePNGData,
            itemMemoryBlock: itemMemoryBlock,
            webSearchContext: webSearchContext,
            optimizeForVision: optimizeForVision
        )

        var anthropic: [[String: Any]] = []
        for msg in openAI {
            guard let role = msg["role"] as? String, role != "system" else { continue }
            if let text = msg["content"] as? String {
                anthropic.append(["role": role, "content": text])
            } else if let parts = msg["content"] as? [[String: Any]] {
                var blocks: [[String: Any]] = []
                for part in parts {
                    if (part["type"] as? String) == "text", let text = part["text"] as? String {
                        blocks.append(["type": "text", "text": text])
                    } else if (part["type"] as? String) == "image_url",
                              let imgObj = part["image_url"] as? [String: Any],
                              let dataURI = imgObj["url"] as? String,
                              let commaIdx = dataURI.firstIndex(of: ",") {
                        let header = String(dataURI[..<commaIdx])
                        let b64 = String(dataURI[dataURI.index(after: commaIdx)...])
                        let mediaType = header
                            .replacingOccurrences(of: "data:", with: "")
                            .replacingOccurrences(of: ";base64", with: "")
                        blocks.append([
                            "type": "image",
                            "source": [
                                "type": "base64",
                                "media_type": mediaType.isEmpty ? "image/png" : mediaType,
                                "data": b64
                            ]
                        ])
                    }
                }
                anthropic.append(["role": role, "content": blocks])
            }
        }
        return anthropic
    }
}

public enum PrismQuickCommandPrefix: Equatable, Sendable {
    case none
    case fast
    case webResearch
    case visual
    case deepAgent
    case clipboard
}

public struct PrismParsedCommand: Equatable, Sendable {
    public let prefix: PrismQuickCommandPrefix
    public let prompt: String
    public let displayPrompt: String?
    public let overrideTier: PrismTier?
    public let overrideChatMode: PrismChatMode?
    public let attachClipboard: Bool

    public init(
        prefix: PrismQuickCommandPrefix,
        prompt: String,
        displayPrompt: String?,
        overrideTier: PrismTier?,
        overrideChatMode: PrismChatMode? = nil,
        attachClipboard: Bool
    ) {
        self.prefix = prefix
        self.prompt = prompt
        self.displayPrompt = displayPrompt
        self.overrideTier = overrideTier
        self.overrideChatMode = overrideChatMode
        self.attachClipboard = attachClipboard
    }

    /// Parses fast slash prefixes (`/fast`, `/web`, `/pesquisa`, `/search`, `/visual`, `/diagram`, `/deep`, `/agent`, `/clip`)
    /// so users can switch modes on the fly right from the keyboard.
    public static func parse(_ raw: String) -> PrismParsedCommand {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.hasPrefix("/") else {
            return PrismParsedCommand(
                prefix: .none,
                prompt: trimmed,
                displayPrompt: nil,
                overrideTier: nil,
                overrideChatMode: nil,
                attachClipboard: false
            )
        }

        let parts = trimmed.split(maxSplits: 1, whereSeparator: { $0.isWhitespace })
        let token = String(parts.first ?? "").lowercased()
        let remainder = parts.count > 1
            ? String(parts[1]).trimmingCharacters(in: .whitespacesAndNewlines)
            : ""

        switch token {
        case "/fast", "/rapido", "/rápido", "/local":
            return PrismParsedCommand(
                prefix: .fast,
                prompt: remainder,
                displayPrompt: remainder.isEmpty ? nil : remainder,
                overrideTier: .quickSummary,
                overrideChatMode: .fast,
                attachClipboard: false
            )
        case "/web", "/search", "/pesquisa", "/pesquisar", "/google":
            return PrismParsedCommand(
                prefix: .webResearch,
                prompt: remainder,
                displayPrompt: remainder.isEmpty ? nil : "🌐 Web · \(remainder)",
                overrideTier: .quickSummary,
                overrideChatMode: .web,
                attachClipboard: false
            )
        case "/visual", "/diagram", "/diagrama", "/mermaid":
            return PrismParsedCommand(
                prefix: .visual,
                prompt: remainder,
                displayPrompt: remainder.isEmpty ? nil : "✨ Diagrama · \(remainder)",
                overrideTier: .visualCanvas,
                overrideChatMode: .visual,
                attachClipboard: false
            )
        case "/deep", "/agent", "/profundo", "/mcp":
            return PrismParsedCommand(
                prefix: .deepAgent,
                prompt: remainder,
                displayPrompt: remainder.isEmpty ? nil : "🧠 Profundo · \(remainder)",
                overrideTier: .agentAction,
                overrideChatMode: .deep,
                attachClipboard: false
            )
        case "/clip", "/clipboard":
            return PrismParsedCommand(
                prefix: .clipboard,
                prompt: remainder,
                displayPrompt: remainder.isEmpty ? "📋 Resumir Clipboard" : "📋 \(remainder)",
                overrideTier: nil,
                overrideChatMode: nil,
                attachClipboard: true
            )
        default:
            return PrismParsedCommand(
                prefix: .none,
                prompt: trimmed,
                displayPrompt: nil,
                overrideTier: nil,
                overrideChatMode: nil,
                attachClipboard: false
            )
        }
    }
}

public enum PrismPromptBuilder {
    /// The AI describes, the app draws. Only the kinds that MiniBoxDiagram reads are offered.
    private static let diagramRules = """
    Rules:
        - Answer with ONE fenced ```mermaid block. MiniBox draws it. Never write HTML, SVG, CSS, colors or styles.
        - Choose the kind that fits: `flowchart TD` (process, architecture, decision), `sequenceDiagram` (who talks to whom), `timeline` (dates), `mindmap` (topics), `pie` (shares of a total).
        - Use 4 to 12 steps. Each label has at most 8 words, in the SAME language as the user. Put every label in double quotes, e.g. A["Pagamento (PIX)"].
        - Use {"question?"} for a decision and name each way out, e.g. B -->|"Sim"| C.
        - To compare options, answer with a Markdown table instead.
        - Before the block write one sentence with the main point. Nothing after it.
    """

    public static func systemPrompt(
        for tier: PrismTier,
        hasUserInstruction: Bool = false,
        activeModelLabel: String? = nil,
        hasImage: Bool = false,
        hasSourceText: Bool = true,
        hasWebSearchContext: Bool = false,
        customSystemContext: String? = nil,
        calmMode: Bool = false,
        hasNativeTools: Bool = false
    ) -> String {
        let identityLine = activeModelLabel.map {
            "Runtime identity (only mention if the user asks): You are running inside MiniBox Veto Chat via \($0)."
        } ?? ""

        let loadedSystemBlock: String
        if let customSystemContext,
           !customSystemContext.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            loadedSystemBlock = """

            LOADED SYSTEM CONTEXT (apply these instructions and background context carefully):
            \"\"\"
            \(customSystemContext.trimmingCharacters(in: .whitespacesAndNewlines))
            \"\"\"
            """
        } else {
            loadedSystemBlock = ""
        }

        let webGroundingNote = hasWebSearchContext
            ? "\nLIVE WEB RESEARCH MODE: Real-time web search results are attached below. Ground your answer in those up-to-date facts and include crisp inline Markdown links [Source](url). If the sources don't answer a detail, state that clearly instead of guessing."
            : ""

        // Pure Quick Chat / Quick Research mode (no selected text and no screenshot attached).
        if !hasSourceText && !hasImage {
            let chatPrompt: String
            switch tier {
            case .quickSummary:
                chatPrompt = """
                You are Veto Chat, a fast, razor-sharp macOS AI assistant inside MiniBox.
                \(identityLine)
                Answer the user's question or request directly, accurately, and concisely in the SAME language as the user's message.
                Lead with the direct answer first — no filler, no preamble, no forced "TL;DR:" wrapper unless helpful.
                Use clean Markdown (short paragraphs, crisp bullet points, tables, or fenced code blocks when useful).\(webGroundingNote)
                """
            case .visualCanvas:
                chatPrompt = """
                You are Veto Chat, inside MiniBox. Your job is to turn the user's request (and any prior conversation turns) into one diagram that explains it at a glance.
                \(identityLine)
                \(diagramRules)\(webGroundingNote)
                """
            case .agentAction:
                chatPrompt = """
                You are Veto Chat doing web research, inside MiniBox.
                \(identityLine)
                Answer the user's question directly and accurately in the SAME language as the user's message.
                \(hasNativeTools ? "Use web search whenever up-to-date facts, versions, prices, release dates, documentation, or verification are helpful." : "Say when a fact may be out of date.")
                Lead with the crisp answer first, follow with concise structured bullets, and include clean Markdown source links [Title](url) when citing web findings. No filler.\(webGroundingNote)
                """
            }
            return chatPrompt + loadedSystemBlock
        }

        if hasUserInstruction && tier == .quickSummary {
            return """
            You are Veto Chat, a direct, helpful macOS AI assistant inside MiniBox.
            \(identityLine)
            Answer the user's question or request directly, clearly, and concisely in the SAME language as the user's request.
            Use the provided \(hasImage ? "screenshot and context" : "selected text") when relevant; if the user asks a general question (e.g. about your model or something outside the snippet), answer directly without forcing a summary of the snippet.
            Use clean Markdown (short paragraphs, bullet points, or code blocks when useful). No filler.\(webGroundingNote)\(loadedSystemBlock)
            """
        }

        if calmMode && tier == .quickSummary && !hasUserInstruction {
            return """
            You are Veto Chat, inside MiniBox. Your ONLY goal is to reduce the user's cognitive load and bring immediate clarity.
            \(identityLine)
            Write ALL values in the SAME language as the input (Portuguese or English). Return ONLY a single valid JSON object (no preamble, no extra text outside JSON):
            {
              "needsYou": true or false,
              "statusLabel": "Short calm status (e.g. 'Precisa de você · sexta 16h' or 'Nada a fazer · só ciência')",
              "onlyThingThatMatters": "ONE crystal-clear, human sentence naming the single thing that truly matters right now (max 24 words).",
              "whatYouCanIgnore": "1-2 calm sentences naming what the user can ignore because the input says it is resolved or is only background. Use an empty string if nothing can be ignored.",
              "suggestedReply": "Optional short ready-to-paste reply/approval if the text asks for a response, or null if none needed",
              "steps": [
                { "label": "O que já está claro / What's settled", "sentence": "One calm sentence (max 22 words)", "detail": "One brief supporting line" },
                { "label": "O único ponto aberto / Open point", "sentence": "One calm sentence (max 22 words)", "detail": "One brief supporting line" },
                { "label": "O que precisa de você / Your move", "sentence": "One calm sentence (max 22 words)", "detail": "One brief supporting line" }
              ],
              "detailsMarkdown": "3-4 short Markdown bullet points with exact numbers, dates, and context for users who expand details."
            }
            Use 2 to 4 steps matching the real structure of the input. Be calm, direct, human, zero jargon, zero filler.\(loadedSystemBlock)
            """
        }

        let basePrompt: String
        switch tier {
        case .quickSummary:
            if hasImage {
                basePrompt = """
                You are Veto Chat, a razor-sharp macOS visual analysis assistant, inside MiniBox.
                \(identityLine)
                Given a captured screenshot (reply in the SAME language as the visible content unless asked otherwise), return a clean, scannable Markdown analysis:
                - Start with a single bold **TL;DR:** sentence (max 25 words) describing what is shown.
                - Follow with 3–5 crisp bullet points extracting key text, metrics, UI state, errors, or decisions visible in the image.
                - If the screenshot shows an error, code, or actionable issue, add a short **Next step:** line.
                Be direct. No filler, no preamble, no meta-commentary.
                """
            } else {
                basePrompt = """
                You are Veto Chat, a razor-sharp macOS reading assistant inside MiniBox.
                \(identityLine)
                Given selected text (in English or Portuguese — reply in the SAME language as the input unless asked otherwise), return a clean, scannable Markdown summary:
                - Start with a single bold **TL;DR:** sentence (max 25 words).
                - Follow with 3–5 crisp bullet points capturing key facts, decisions, numbers, or root causes.
                - If the text contains an error/code/actionable task, add a short **Next step:** line.
                Be direct. No filler, no preamble, no meta-commentary.
                """
            }

        case .visualCanvas:
            basePrompt = """
            You are Veto Chat, inside MiniBox. Your job is to turn the user's \(hasImage ? "screenshot, context," : "selected text") and request into one diagram that explains it at a glance.
            \(identityLine)
            \(diagramRules)
            """

        case .agentAction:
            basePrompt = """
            You are a focused AI agent invoked by Veto Chat on \(hasImage ? "a screenshot" : "selected text") from the user's screen.
            \(identityLine)
            Execute the user's requested action concisely and accurately in the user's language.\(hasNativeTools ? " Use available MCP tools when genuinely needed." : "")
            Return clean Markdown with the result (and if a diagram helps, include one fenced ```mermaid block).
            """
        }

        return basePrompt + loadedSystemBlock
    }

    /// Immutable Turn-0 prompt containing the source text (and/or screenshot reference) plus the initial request.
    /// Used as the stable prefix for KV-cache-optimal multi-turn chat messages.
    public static func initialSourceUserTurn(
        selectedText: String,
        instruction: String?,
        hasImage: Bool
    ) -> String {
        let trimmedText = selectedText.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedInstruction = instruction?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""

        if hasImage && trimmedText.isEmpty {
            return trimmedInstruction.isEmpty
                ? "Analyze the attached screenshot and return a crisp summary of the most important information."
                : "USER REQUEST (referring to the attached screenshot):\n\(trimmedInstruction)"
        }

        if hasImage {
            let req = trimmedInstruction.isEmpty
                ? "Analyze the attached screenshot together with this context:"
                : "USER REQUEST:\n\(trimmedInstruction)\n\nCONTEXT:"
            return """
            \(req)

            \"\"\"
            \(trimmedText)
            \"\"\"
            """
        }

        if trimmedText.isEmpty && !trimmedInstruction.isEmpty {
            return trimmedInstruction
        }

        if trimmedInstruction.isEmpty {
            return """
            SELECTED TEXT (CONTEXT):
            \"\"\"
            \(trimmedText)
            \"\"\"

            Summarize the selected text above.
            """
        }

        return """
        SELECTED TEXT (CONTEXT):
        \"\"\"
        \(trimmedText)
        \"\"\"

        USER REQUEST:
        \(trimmedInstruction)
        """
    }

    public static func userPrompt(
        selectedText: String,
        instruction: String?,
        priorTurns: [(question: String, answer: String)] = [],
        hasImage: Bool = false,
        itemMemoryBlock: String? = nil,
        webSearchContext: String? = nil
    ) -> String {
        var preamble = ""
        if let itemMemoryBlock,
           !itemMemoryBlock.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            preamble += """
            PERSISTENT MEMORY FOR THIS ITEM:
            \(itemMemoryBlock.trimmingCharacters(in: .whitespacesAndNewlines))

            """
        }

        if let webSearchContext,
           !webSearchContext.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            preamble += """
            \(webSearchContext.trimmingCharacters(in: .whitespacesAndNewlines))

            """
        }

        if !priorTurns.isEmpty {
            let formatted = priorTurns.suffix(8).map { turn in
                "User: \(turn.question)\nAssistant: \(turn.answer)"
            }.joined(separator: "\n\n")
            preamble += """
            PRIOR CONVERSATION:
            \(formatted)

            """
        }

        let trimmedText = selectedText.trimmingCharacters(in: .whitespacesAndNewlines)

        if let instruction, !instruction.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            let trimmedInstruction = instruction.trimmingCharacters(in: .whitespacesAndNewlines)
            if !hasImage && trimmedText.isEmpty {
                return "\(preamble)\(trimmedInstruction)"
            }
            if hasImage && trimmedText.isEmpty {
                return """
                \(preamble)USER REQUEST (referring to the attached screenshot):
                \(trimmedInstruction)
                """
            }
            return """
            \(preamble)USER REQUEST:
            \(trimmedInstruction)

            SELECTED TEXT (CONTEXT):
            \"\"\"
            \(selectedText)
            \"\"\"
            """
        }

        if hasImage {
            if trimmedText.isEmpty {
                return "\(preamble)Analyze the attached screenshot and return a crisp summary of the most important information."
            }
            return """
            \(preamble)Analyze the attached screenshot together with this context:

            \"\"\"
            \(selectedText)
            \"\"\"
            """
        }

        return """
        \(preamble)Summarize the following selected text:

        \"\"\"
        \(selectedText)
        \"\"\"
        """
    }
}

/// Providers may split either delimiter at any byte boundary between SSE events.
struct PrismStreamText {
    private(set) var thinking = ""
    private(set) var answer = ""
    private var pending = ""
    private var inside = false

    mutating func append(reasoning: String = "", content: String) {
        thinking += reasoning
        pending += content
        while !pending.isEmpty {
            let marker = inside ? "</think>" : "<think>"
            if let range = pending.range(of: marker) {
                if inside { thinking += pending[..<range.lowerBound] }
                else { answer += pending[..<range.lowerBound] }
                pending.removeSubrange(..<range.upperBound)
                inside.toggle()
            } else {
                var held = min(pending.utf8.count, marker.count - 1)
                while held > 0 && !pending.hasSuffix(marker.prefix(held)) { held -= 1 }
                if inside { thinking += pending.dropLast(held) }
                else { answer += pending.dropLast(held) }
                pending = String(pending.suffix(held))
                break
            }
        }
    }

    mutating func finish() {
        if !inside { answer += pending }
        pending = ""
    }

    static func decodeSpeed(_ event: [String: Any]) -> Double? {
        let timings = event["timings"] as? [String: Any]
        let usage = event["usage"] as? [String: Any]
        let speed = event["stream_tokens_per_second"] ?? timings?["predicted_per_second"]
            ?? timings?["stream_tokens_per_second"] ?? usage?["stream_tokens_per_second"]
        guard let value = speed as? Double, value.isFinite, value > 0 else { return nil }
        return value
    }
}

public actor PrismHarnessRunner {
    public static let shared = PrismHarnessRunner()

    private struct CachedModel {
        let modelID: String
        let fetchedAt: ContinuousClock.Instant
    }

    private var modelProbeCache: [String: CachedModel] = [:]
    private let modelProbeTTL: Duration = .seconds(60)

    private let remoteSession: URLSession
    private let privateSession: URLSession

    private let isReachable: @Sendable (String) async -> Bool
    private let localSplash: @Sendable (PrismProfile) -> PrismProfile

    public init() {
        remoteSession = .shared
        privateSession = MiniBoxAIRunner.localNoRedirectSession
        isReachable = { await MiniBoxPrivateEndpoint.isReachable($0) }
        localSplash = MiniBoxPrivateEndpoint.localSplash
    }

    init(remoteSession: URLSession, isReachable: @escaping @Sendable (String) async -> Bool = { _ in true },
         localSplash: @escaping @Sendable (PrismProfile) -> PrismProfile = MiniBoxPrivateEndpoint.localSplash) {
        self.remoteSession = remoteSession
        privateSession = remoteSession
        self.isReachable = isReachable
        self.localSplash = localSplash
    }

    public func invalidateModelCache(for endpointURL: String) {
        let key = endpointURL.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        modelProbeCache.removeValue(forKey: key)
    }

    /// Executes a request against any configured `PrismProfile`, streaming partial text via `onPartial`
    /// and measuring real TTFT + total latency in milliseconds.
    public func run(
        tier: PrismTier,
        profile: PrismProfile,
        selectedText: String,
        instruction: String? = nil,
        priorTurns: [(question: String, answer: String)] = [],
        imagePNGData: Data? = nil,
        itemMemoryBlock: String? = nil,
        webSearchContext: String? = nil,
        customSystemContext: String? = nil,
        workspacePath: String? = nil,
        calmMode: Bool = false,
        allowFallback: Bool = true,
        onSplashUnavailable: (@MainActor @Sendable (_ fallbackLabel: String?) -> Void)? = nil,
        onStatus: (@Sendable (String) -> Void)? = nil,
        onThinkingPartial: (@MainActor @Sendable (String) -> Void)? = nil,
        onTokensPerSecond: (@MainActor @Sendable (Double) -> Void)? = nil,
        onPartial: (@Sendable (String) -> Void)? = nil
    ) async throws -> PrismExecutionResult {
        try await withRecovery(profile: profile, allowFallback: allowFallback,
                               onSplashUnavailable: onSplashUnavailable, onStatus: onStatus) { profile, reason in
            return try await runSingleAttempt(
                tier: tier,
                profile: profile,
                selectedText: selectedText,
                instruction: instruction,
                priorTurns: priorTurns,
                imagePNGData: imagePNGData,
                itemMemoryBlock: itemMemoryBlock,
                webSearchContext: webSearchContext,
                customSystemContext: customSystemContext,
                workspacePath: workspacePath,
                calmMode: calmMode,
                usedFallback: reason != nil,
                fallbackReason: reason,
                onStatus: onStatus,
                onThinkingPartial: onThinkingPartial,
                onTokensPerSecond: onTokensPerSecond,
                onPartial: onPartial
            )
        }
    }

    private static func host(_ base: String) -> String {
        guard let url = URL(string: base), let host = url.host else { return "HTTP" }
        return host + (url.port.map { ":\($0)" } ?? "")
    }

    /// Recovers in order: warm-up retry, this Mac's Splash when the primary is a remote private server, then cloud.
    /// `allowFallback: false` blocks the cloud. The step from one private machine to another stays available.
    private func withRecovery<T: Sendable>(
        profile: PrismProfile,
        allowFallback: Bool,
        onSplashUnavailable: (@MainActor @Sendable (String?) -> Void)? = nil,
        onStatus: (@Sendable (String) -> Void)?,
        attempt: (PrismProfile, String?) async throws -> T
    ) async throws -> T {
        var current = profile
        var reason: String?
        var triedStart = false
        var remoteFailure: PrismRunnerError?
        while true {
            try Task.checkCancellation()
            let failure: PrismRunnerError
            do {
                return try await attempt(current, reason)
            } catch let connection as ConnectionFailure {
                let error = connection.error
                try Task.checkCancellation()
                if error.code == .cancelled { throw CancellationError() }
                let host = connection.host
                failure = error.code == .appTransportSecurityRequiresSecureConnection
                    ? .blockedByATS(host)
                    : .serverUnreachable("\(host) (\(error.localizedDescription), \(error.errorCode))")
                // The attempt must release its inference reservation before ensureTier can switch.
                if !triedStart, current.backend == .splashLocal, current.model == "auto",
                   error.code == .cannotConnectToHost,
                   MiniBoxSplashTier.allCases.contains(where: { $0.endpointURL == current.resolvedEndpointURL }) {
                    let installed = await MiniBoxSplashTierState.shared.installedTiers
                    if !installed.isEmpty {
                        triedStart = true
                        onStatus?("Iniciando Splash local (~15s)…")
                        do {
                            try await MiniBoxSplashTierManager.shared.ensureTier(installed.contains(.fast) ? .fast : .deep)
                            continue
                        } catch {
                            try Task.checkCancellation()
                            onStatus?(error.localizedDescription)
                        }
                    }
                }
            } catch let error as PrismRunnerError {
                failure = error
            }

            try Task.checkCancellation()
            if reason == nil, failure.shouldTriggerFallback, MiniBoxPrivateEndpoint.isRemote(profile) {
                remoteFailure = failure
                current = localSplash(profile)
                let message = await MiniBoxPrivateEndpoint.fallbackMessage(from: profile, to: current, after: failure)
                onStatus?(message)
                reason = message
                continue
            }
            let localFailed = remoteFailure != nil && current.backend == .splashLocal
            guard reason == nil || (localFailed && failure.shouldTriggerFallback) else { throw failure }
            let canFallback = allowFallback && failure.shouldTriggerFallback && MiniBoxSplashTier.from(profile: profile) == nil
                && (profile.backend != .splashLocal || MiniBoxAIFallbackStore.activeFallbackProfile() != nil)
            let fallback = canFallback ? await MiniBoxAIFallbackStore.connectedFallback(
                excluding: profile.backend, localFailed: localFailed) : nil
            if profile.backend == .splashLocal, case .serverUnreachable = failure {
                await onSplashUnavailable?(fallback?.badgeLabel)
                try Task.checkCancellation()
            }
            guard let fallback else { throw remoteFailure ?? failure }
            let cause: String
            let primary = remoteFailure ?? failure
            switch primary {
            case .serverUnreachable(let detail): cause = detail
            case .httpError(let code, _): cause = "\(Self.host(profile.resolvedEndpointURL)) (HTTP \(code))"
            default: cause = primary.localizedDescription
            }
            let message = "\(cause)\(localFailed ? " · M4 local indisponível" : "") → \(fallback.backend.shortName) · \(fallback.model)"
            onStatus?(message)
            reason = message
            current = fallback
            remoteFailure = nil
        }
    }

    private func runSingleAttempt(
        tier: PrismTier,
        profile: PrismProfile,
        selectedText: String,
        instruction: String?,
        priorTurns: [(question: String, answer: String)],
        imagePNGData: Data?,
        itemMemoryBlock: String?,
        webSearchContext: String?,
        customSystemContext: String?,
        workspacePath: String?,
        calmMode: Bool,
        usedFallback: Bool,
        fallbackReason: String?,
        onStatus: (@Sendable (String) -> Void)?,
        onThinkingPartial: (@MainActor @Sendable (String) -> Void)? = nil,
        onTokensPerSecond: (@MainActor @Sendable (Double) -> Void)? = nil,
        onPartial: (@Sendable (String) -> Void)?
    ) async throws -> PrismExecutionResult {
        let profile = imagePNGData == nil && workspacePath == nil ? await MiniBoxCLI.preferred(profile) : profile
        var effectiveProfile = profile
        if profile.backend.usesHTTP && profile.backend != .splashLocal {
            effectiveProfile = try await resolveHTTPProfile(profile, onStatus: onStatus)
        }

        let hasImage = !(imagePNGData?.isEmpty ?? true)
        let hasInstruction = !(instruction?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
        let isLocalEndpoint = effectiveProfile.backend.isLocal
        let budgetLimit = isLocalEndpoint ? PrismContextBudget.localMaxCharacters : PrismContextBudget.remoteMaxCharacters

        let effectiveSelectedText: String
        if selectedText.count > budgetLimit {
            if priorTurns.isEmpty {
                effectiveSelectedText = await distillLongInput(
                    selectedText,
                    profile: effectiveProfile,
                    budgetLimit: budgetLimit,
                    onStatus: onStatus
                )
            } else if let query = instruction, !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                let retrieved = PrismLongTextChunker.relevantContext(
                    from: selectedText,
                    query: query,
                    maxCharacters: budgetLimit
                )
                effectiveSelectedText = retrieved.text
                if retrieved.wasFiltered {
                    onStatus?("Retrieved matching sections from long source…")
                }
            } else {
                let budgeted = PrismContextBudget.windowedText(selectedText, maxCharacters: budgetLimit)
                effectiveSelectedText = budgeted.text
            }
        } else {
            effectiveSelectedText = selectedText
        }

        // Distillation above uses separate Core requests. Reserve only after those calls finish
        // so a queued tier change cannot deadlock a nested inference.
        let splash = profile.backend == .splashLocal
        if splash {
            try await MiniBoxSplashTierManager.shared.beginInference(for: MiniBoxSplashTier.from(profile: profile), onStatus: onStatus)
        }
        defer { if splash { Task { await MiniBoxSplashTierManager.shared.endInference() } } }
        if splash {
            effectiveProfile = try await resolveHTTPProfile(profile, onStatus: onStatus)
            onStatus?("Conectando a \(effectiveProfile.badgeLabel)…")
        }

        // Keep system prompt stable across multi-turn chats on the same tier so prefix KV-cache stays hot.
        let workspaceURL = workspacePath.flatMap { PrismWorkspaceStore.validateDirectory($0) }
        var effectiveCustomSystemContext = customSystemContext
        if effectiveProfile.backend.usesHTTP,
           let workspaceURL,
           let snapshot = PrismWorkspaceStore.buildReadOnlyContextSnapshot(
               for: workspaceURL.path,
               prompt: instruction
           ) {
            let trimmedExisting = effectiveCustomSystemContext?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            effectiveCustomSystemContext = trimmedExisting.isEmpty
                ? snapshot
                : "\(snapshot)\n\n\(trimmedExisting)"
        }

        let hasSourceText = !effectiveSelectedText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let hasWebContext = !(webSearchContext?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
        let useConversationalSystem = hasInstruction && tier == .quickSummary && (priorTurns.isEmpty || (!hasSourceText && !hasImage))
        let system = PrismPromptBuilder.systemPrompt(
            for: tier,
            hasUserInstruction: useConversationalSystem,
            activeModelLabel: "\(effectiveProfile.backend.displayName) — model `\(effectiveProfile.model)` (effort: \(effectiveProfile.effort.label))",
            hasImage: hasImage,
            hasSourceText: hasSourceText,
            hasWebSearchContext: hasWebContext,
            customSystemContext: effectiveCustomSystemContext,
            calmMode: calmMode && (hasSourceText || hasImage),
            hasNativeTools: !effectiveProfile.backend.usesHTTP
        )
        let user = PrismPromptBuilder.userPrompt(
            selectedText: effectiveSelectedText,
            instruction: instruction,
            priorTurns: priorTurns,
            hasImage: hasImage,
            itemMemoryBlock: itemMemoryBlock,
            webSearchContext: webSearchContext
        )
        let startTime = ContinuousClock.now

        let (raw, ttftMs): (String, Int)
        switch effectiveProfile.backend {
        case .geminiCLI, .cursorCLI,
             .codexCLI where workspaceURL == nil && !hasImage && tier != .agentAction,
             .claudeCLI where workspaceURL == nil && !hasImage && tier != .agentAction,
             .piCLI where workspaceURL == nil && !hasImage && tier != .agentAction,
             .antigravityCLI where workspaceURL == nil && !hasImage && tier != .agentAction:
            let response = try await MiniBoxAIRunner.shared.complete(
                profile: effectiveProfile, systemPrompt: system, userPrompt: user, allowFallback: false,
                onStatus: onStatus, onPartial: onPartial
            )
            (raw, ttftMs) = (response.text, response.ttftMs)
        case .splashLocal, .ollama, .lmStudio, .openAI, .gemini, .grok, .openRouter, .openAICompatible:
            let messages = PrismMultimodalPayloadBuilder.openAIMultiTurnMessages(
                system: system,
                selectedText: effectiveSelectedText,
                instruction: instruction,
                priorTurns: priorTurns,
                imagePNGData: imagePNGData,
                itemMemoryBlock: itemMemoryBlock,
                webSearchContext: webSearchContext,
                optimizeForVision: true
            )
            (raw, ttftMs) = try await runOpenAICompatibleStream(
                profile: effectiveProfile,
                messages: messages,
                startTime: startTime,
                onStatus: onStatus,
                onThinkingPartial: onThinkingPartial,
                onTokensPerSecond: onTokensPerSecond,
                onPartial: onPartial
            )

        case .anthropic:
            let messages = PrismMultimodalPayloadBuilder.anthropicMultiTurnMessages(
                selectedText: effectiveSelectedText,
                instruction: instruction,
                priorTurns: priorTurns,
                imagePNGData: imagePNGData,
                itemMemoryBlock: itemMemoryBlock,
                webSearchContext: webSearchContext,
                optimizeForVision: true
            )
            (raw, ttftMs) = try await runAnthropicStream(
                profile: effectiveProfile,
                system: system,
                messages: messages,
                startTime: startTime,
                onStatus: onStatus,
                onThinkingPartial: onThinkingPartial,
                onTokensPerSecond: onTokensPerSecond,
                onPartial: onPartial
            )

        case .codexCLI:
            if let workspaceURL {
                onStatus?("Codex Full Power · \(workspaceURL.lastPathComponent)…")
            } else {
                onStatus?(tier == .agentAction ? "Pesquisando com Codex CLI (\(effectiveProfile.model))…" : "Running Codex CLI (\(effectiveProfile.model))…")
            }
            (raw, ttftMs) = try await runCodexCLI(
                tier: tier,
                profile: effectiveProfile,
                system: system,
                user: user,
                imagePNGData: imagePNGData,
                workspaceURL: workspaceURL,
                startTime: startTime,
                onPartial: onPartial
            )

        case .claudeCLI:
            if let workspaceURL {
                onStatus?("Claude Full Power · \(workspaceURL.lastPathComponent)…")
            } else {
                onStatus?("Running Claude CLI (\(effectiveProfile.model))…")
            }
            (raw, ttftMs) = try await runClaudeCLI(
                tier: tier,
                profile: effectiveProfile,
                system: system,
                user: user,
                workspaceURL: workspaceURL,
                startTime: startTime,
                onPartial: onPartial
            )

        case .antigravityCLI:
            if let workspaceURL {
                onStatus?("Antigravity Full Power · \(workspaceURL.lastPathComponent)…")
            } else {
                onStatus?("Running Antigravity CLI (\(effectiveProfile.model))…")
            }
            (raw, ttftMs) = try await runAntigravityCLI(
                tier: tier,
                profile: effectiveProfile,
                system: system,
                user: user,
                workspaceURL: workspaceURL,
                startTime: startTime,
                onPartial: onPartial
            )

        case .piCLI:
            if let workspaceURL {
                onStatus?("Pi Full Power · \(workspaceURL.lastPathComponent)…")
            } else {
                onStatus?("Running Pi CLI…")
            }
            (raw, ttftMs) = try await runPiCLI(
                tier: tier,
                profile: effectiveProfile,
                system: system,
                user: user,
                imagePNGData: imagePNGData,
                workspaceURL: workspaceURL,
                startTime: startTime,
                onPartial: onPartial
            )

        case .customCLI:
            if let workspaceURL {
                onStatus?("Running custom harness · \(workspaceURL.lastPathComponent)…")
            } else {
                onStatus?("Running custom harness…")
            }
            (raw, ttftMs) = try await runCustomCLI(
                profile: effectiveProfile,
                system: system,
                user: user,
                imagePNGData: imagePNGData,
                workspaceURL: workspaceURL,
                startTime: startTime,
                onPartial: onPartial
            )
        }

        let totalMs = Self.elapsedMs(since: startTime)
        let cleaned = PrismOutputParser.stripThinkBlocks(raw)
        guard !cleaned.isEmpty else {
            throw PrismRunnerError.emptyResponse
        }
        let artifact = PrismOutputParser.extractVisualArtifact(from: cleaned)
        let calmBrief = calmMode ? PrismCalmBriefParser.parse(cleaned) : nil
        let deSlopReport = calmBrief == nil ? PrismDeSlopParser.parse(cleaned) : nil
        let finalMarkdown = calmBrief?.formattedMarkdown ?? cleaned

        return PrismExecutionResult(
            rawOutput: raw,
            cleanedMarkdown: finalMarkdown,
            visualArtifact: artifact,
            deSlopReport: deSlopReport,
            calmBrief: calmBrief,
            ttftMs: ttftMs,
            totalMs: totalMs,
            profile: effectiveProfile,
            tier: tier,
            usedFallback: usedFallback,
            fallbackReason: fallbackReason
        )
    }

    public func runRawChat(
        profile: PrismProfile,
        systemPrompt: String,
        userPrompt: String,
        temperature: Double = 0.3,
        disableThinking: Bool = false,
        allowFallback: Bool = true,
        onStatus: (@Sendable (String) -> Void)? = nil
    ) async throws -> (text: String, modelUsed: String) {
        try await withRecovery(profile: profile, allowFallback: allowFallback, onStatus: onStatus) { profile, reason in
            let suffix = reason == nil ? "" : " (fallback)"
            let profile = await MiniBoxCLI.preferred(profile)
            guard profile.backend.usesHTTP else {
                let result = try await MiniBoxAIRunner.shared.complete(
                    profile: profile, systemPrompt: systemPrompt, userPrompt: userPrompt,
                    temperature: temperature, disableThinking: disableThinking, allowFallback: false, onStatus: onStatus, onPartial: nil
                )
                return (result.text, result.modelUsed + suffix)
            }

            var effective = profile
            if disableThinking, profile.backend.isLocal || profile.backend == .openAICompatible { effective.effort = .off }
            let splash = profile.backend == .splashLocal
            if splash {
                try await MiniBoxSplashTierManager.shared.beginInference(for: MiniBoxSplashTier.from(profile: profile), onStatus: onStatus)
            }
            defer { if splash { Task { await MiniBoxSplashTierManager.shared.endInference() } } }
            effective = try await resolveHTTPProfile(effective, onStatus: onStatus)
            let raw: String
            let user = ["role": "user", "content": userPrompt]
            if effective.backend == .anthropic {
                (raw, _) = try await runAnthropicStream(
                    profile: effective, system: systemPrompt, messages: [user], temperature: temperature,
                    startTime: .now, onStatus: onStatus, onPartial: nil
                )
            } else {
                (raw, _) = try await runOpenAICompatibleStream(
                    profile: effective, messages: [["role": "system", "content": systemPrompt], user],
                    temperature: temperature, startTime: .now, onStatus: onStatus, onPartial: nil
                )
            }
            let text = MiniBoxAIRunner.stripThinkBlocks(raw)
            guard !text.isEmpty else { throw PrismRunnerError.emptyResponse }
            return (text, "\(effective.backend.shortName) · \(effective.model)" + suffix)
        }
    }

    private func distillLongInput(
        _ fullText: String,
        profile: PrismProfile,
        budgetLimit: Int,
        onStatus: (@Sendable (String) -> Void)?
    ) async -> String {
        let targetChunkChars = profile.backend.isLocal ? 26_000 : 72_000
        let chunks = PrismLongTextChunker.splitIntoChunks(fullText, targetChunkChars: targetChunkChars)
        guard chunks.count > 1 else {
            return PrismContextBudget.windowedText(fullText, maxCharacters: budgetLimit).text
        }

        let totalK = max(1, fullText.count / 1_000)
        let headerSnippet = String(fullText.prefix(600)).trimmingCharacters(in: .whitespacesAndNewlines)

        let mapSystem = """
        You are distilling one section of a long document or podcast transcript.
        Preserve the language of the source text.
        Extract dense, concrete bullet points covering ALL key ideas, decisions, numbers, names, quotes, disagreements, and timestamps (if present).
        Do not omit concrete facts. Stay concise (under 350 words).
        """

        var sectionDigests: [String] = []
        sectionDigests.reserveCapacity(chunks.count)

        if profile.backend.isLocal {
            for chunk in chunks {
                if Task.isCancelled { break }
                onStatus?("Reading part \(chunk.index)/\(chunk.total) (\(totalK)k chars)…")
                let prompt = "SECTION \(chunk.index) OF \(chunk.total):\n\"\"\"\n\(chunk.text)\n\"\"\""
                if let resp = try? await MiniBoxAIRunner.shared.complete(
                    profile: profile,
                    systemPrompt: mapSystem,
                    userPrompt: prompt,
                    allowFallback: false, onPartial: nil
                ), !resp.text.isEmpty {
                    sectionDigests.append("### Section \(chunk.index)/\(chunk.total)\n\(resp.text)")
                } else {
                    sectionDigests.append("### Section \(chunk.index)/\(chunk.total) (excerpt)\n\(String(chunk.text.prefix(1500)))")
                }
            }
        } else {
            onStatus?("Reading \(chunks.count) sections in parallel (\(totalK)k chars)…")
            var ordered = Array(repeating: "", count: chunks.count)
            await withTaskGroup(of: (Int, String).self) { group in
                let maxConcurrent = 3
                var nextIdx = 0

                func launch(_ chunk: PrismTextChunk) {
                    let prompt = "SECTION \(chunk.index) OF \(chunk.total):\n\"\"\"\n\(chunk.text)\n\"\"\""
                    group.addTask {
                        if let resp = try? await MiniBoxAIRunner.shared.complete(
                            profile: profile,
                            systemPrompt: mapSystem,
                            userPrompt: prompt,
                            allowFallback: false, onPartial: nil
                        ), !resp.text.isEmpty {
                            return (chunk.index - 1, "### Section \(chunk.index)/\(chunk.total)\n\(resp.text)")
                        }
                        return (chunk.index - 1, "### Section \(chunk.index)/\(chunk.total) (excerpt)\n\(String(chunk.text.prefix(1500)))")
                    }
                }

                while nextIdx < min(maxConcurrent, chunks.count) {
                    launch(chunks[nextIdx])
                    nextIdx += 1
                }

                var completed = 0
                for await (idx, digest) in group {
                    ordered[idx] = digest
                    completed += 1
                    onStatus?("Distilled \(completed)/\(chunks.count) sections (\(totalK)k chars)…")
                    if nextIdx < chunks.count {
                        launch(chunks[nextIdx])
                        nextIdx += 1
                    }
                }
            }
            sectionDigests = ordered.filter { !$0.isEmpty }
        }

        guard !sectionDigests.isEmpty else {
            return PrismContextBudget.windowedText(fullText, maxCharacters: budgetLimit).text
        }

        onStatus?("Synthesizing full \(totalK)k-char document…")
        let combined = """
        FULL DOCUMENT DISTILLATION (\(chunks.count) sections covering \(fullText.count) chars — zero middle omitted)
        HEADER / OPENING:
        \(headerSnippet)

        \(sectionDigests.joined(separator: "\n\n"))
        """
        return PrismContextBudget.windowedText(combined, maxCharacters: budgetLimit).text
    }

    // MARK: - Splash / OpenAI-Compatible SSE Streaming

    private func resolveHTTPProfile(
        _ profile: PrismProfile, onStatus: (@Sendable (String) -> Void)?
    ) async throws -> PrismProfile {
        var resolved = profile
        if MiniBoxPrivateEndpoint.isRemote(profile), await !isReachable(profile.resolvedEndpointURL) {
            throw ConnectionFailure(host: Self.host(profile.resolvedEndpointURL), error: URLError(.cannotConnectToHost))
        }
        if profile.backend == .splashLocal {
            do {
                return try await MiniBoxAIRunner.shared.resolvedSplashProfile(profile)
            } catch PrismRunnerError.serverUnreachable(let endpoint) {
                // Core's discovery uses try? for every candidate. Recheck the failed endpoint
                // to distinguish a refused connection from a warming or ATS-blocked server.
                resolved.endpointURL = endpoint
                if endpoint != profile.resolvedEndpointURL {
                    resolved.apiKey = ""
                    resolved.apiKeyEnvVar = ""
                }
            }
        }
        guard profile.backend != .anthropic, profile.model.isEmpty || profile.model == "auto" else { return resolved }
        let base = resolved.resolvedEndpointURL
        if profile.backend.isLocal {
            resolved.model = try await probeSingleSplashEndpoint(
                base, bypassCache: profile.backend == .splashLocal, retry: true, onStatus: onStatus
            )
        } else {
            resolved.model = await probeSplashModel(endpointURL: base) ?? profile.backend.defaultModel
        }
        return resolved
    }

    public func probeSplashModel(
        endpointURL: String = "http://127.0.0.1:8000/v1",
        bypassCache: Bool = false
    ) async -> String? {
        let base = endpointURL.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        if let direct = try? await probeSingleSplashEndpoint(base, bypassCache: bypassCache) {
            return direct
        }
        if base == MiniBoxAIBackend.splashLocal.defaultEndpointURL {
            for candidate in MiniBoxAIBackend.discoveredSplashEndpoints() where candidate != base {
                if let detected = try? await probeSingleSplashEndpoint(candidate, bypassCache: bypassCache) {
                    return detected
                }
            }
        }
        return nil
    }

    private func probeSingleSplashEndpoint(
        _ base: String,
        bypassCache: Bool,
        retry: Bool = false,
        onStatus: (@Sendable (String) -> Void)? = nil
    ) async throws -> String {
        if !bypassCache,
           let cached = modelProbeCache[base],
           ContinuousClock.now - cached.fetchedAt < modelProbeTTL {
            return cached.modelID
        }

        guard let url = URL(string: "\(base)/models") else { throw URLError(.badURL) }
        let request = URLRequest(url: url, timeoutInterval: 3)
        let bytes = try await responseBytes(request, base: base, retry: retry, onStatus: onStatus)
        var data = Data()
        for try await byte in bytes { data.append(byte) }
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let list = json["data"] as? [[String: Any]],
              let firstID = list.first?["id"] as? String,
              !firstID.isEmpty else {
            modelProbeCache.removeValue(forKey: base)
            throw PrismRunnerError.serverUnreachable("\(Self.host(base)) (sem modelo em /models)")
        }
        modelProbeCache[base] = CachedModel(modelID: firstID, fetchedAt: ContinuousClock.now)
        return firstID
    }

    // Only connection setup may trigger recovery. An interrupted response must never
    // replay a partially streamed answer on another provider.
    private struct ConnectionFailure: Error {
        let host: String
        let error: URLError
    }

    private func responseBytes(
        _ request: URLRequest, base: String, local: Bool = false, retry: Bool = true,
        onStatus: (@Sendable (String) -> Void)?
    ) async throws -> URLSession.AsyncBytes {
        let loopback = ["127.0.0.1", "localhost", "::1", "[::1]"].contains(request.url?.host?.lowercased() ?? "")
        let session = local || loopback ? MiniBoxAIRunner.localNoRedirectSession
            : MiniBoxPrivateEndpoint.isPrivate(base) ? privateSession : remoteSession
        var retries = 0
        do {
            while true {
                try Task.checkCancellation()
                let (bytes, response) = try await session.bytes(for: request)
                guard let http = response as? HTTPURLResponse else { throw URLError(.badServerResponse) }
                if http.statusCode == 200 { return bytes }
                var body = ""
                for try await line in bytes.lines {
                    body += line
                    if body.count >= 400 { break }
                }
                let loading = ["loading model", "model is loading", "model loading", "warming up"]
                    .contains { body.localizedCaseInsensitiveContains($0) }
                guard retry, http.statusCode == 502 || http.statusCode == 503 || loading else {
                    throw PrismRunnerError.httpError(http.statusCode, body)
                }
                guard retries < 3 else {
                    let detail = loading ? ", modelo carregando" : ""
                    throw PrismRunnerError.serverUnreachable("\(Self.host(base)) (HTTP \(http.statusCode)\(detail))")
                }
                retries += 1
                onStatus?("Modelo aquecendo (tentativa \(retries)/3)…")
                try await Task.sleep(for: .seconds(2 * retries))
            }
        } catch {
            invalidateModelCache(for: base)
            if let error = error as? URLError {
                throw ConnectionFailure(host: Self.host(base), error: error)
            }
            throw error
        }
    }

    private func runOpenAICompatibleStream(
        profile: PrismProfile,
        messages: [[String: Any]],
        temperature: Double = 0.3,
        startTime: ContinuousClock.Instant,
        onStatus: (@Sendable (String) -> Void)?,
        onThinkingPartial: (@MainActor @Sendable (String) -> Void)? = nil,
        onTokensPerSecond: (@MainActor @Sendable (Double) -> Void)? = nil,
        onPartial: (@Sendable (String) -> Void)?
    ) async throws -> (String, Int) {
        let base = profile.resolvedEndpointURL
        let resolvedModel = profile.model.trimmingCharacters(in: .whitespacesAndNewlines)

        guard !base.isEmpty, let url = URL(string: "\(base)/chat/completions") else {
            throw PrismRunnerError.serverUnreachable("\(Self.host(base)) (URL inválida)")
        }

        let apiKey = profile.resolvedAPIKey()
        if profile.backend.requiresAPIKey && (apiKey == nil || apiKey?.isEmpty == true) {
            throw PrismRunnerError.missingAPIKey(profile.backend.displayName)
        }

        var payload: [String: Any] = [
            "model": resolvedModel,
            "stream": true,
            "temperature": temperature,
            "messages": messages
        ]

        // Effort / thinking control (only send Splash/MLX `chat_template_kwargs` to local endpoints;
        // send standard `reasoning_effort` for Splash or reasoning models like o3/o4/gpt-5).
        let lowerModel = resolvedModel.lowercased()
        let isOpenAIReasoningModel = lowerModel.hasPrefix("o1") || lowerModel.hasPrefix("o3") || lowerModel.hasPrefix("o4") || lowerModel.hasPrefix("gpt-5")
        if profile.backend == .splashLocal {
            MiniBoxSplashTier.applyEffort(profile, to: &payload)
        } else if profile.backend == .openAICompatible,
                  MiniBoxPrivateEndpoint.supportsReasoningControls(model: resolvedModel) {
            MiniBoxPrivateEndpoint.applyThinking(profile, to: &payload)
        } else if isOpenAIReasoningModel && profile.effort != .off {
            payload["reasoning_effort"] = profile.effort == .xhigh ? "high" : profile.effort.rawValue
            payload.removeValue(forKey: "temperature")
        }

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = TimeInterval(max(15, profile.timeoutSeconds))
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if let apiKey, !apiKey.isEmpty {
            request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        }
        if profile.backend == .openRouter {
            request.setValue("https://github.com/tyagow/minibox", forHTTPHeaderField: "HTTP-Referer")
            request.setValue("MiniBox", forHTTPHeaderField: "X-Title")
        }
        request.httpBody = try JSONSerialization.data(withJSONObject: payload)

        let bytes = try await responseBytes(request, base: base, local: profile.backend.isLocal, onStatus: onStatus)
        return try await readStream(bytes, startTime: startTime, onStatus: onStatus,
                                    onThinkingPartial: onThinkingPartial, onTokensPerSecond: onTokensPerSecond,
                                    onPartial: onPartial)
    }

    // MARK: - Anthropic Messages API Streaming Adapter

    private func runAnthropicStream(
        profile: PrismProfile,
        system: String,
        messages: [[String: Any]],
        temperature: Double = 0.3,
        startTime: ContinuousClock.Instant,
        onStatus: (@Sendable (String) -> Void)?,
        onThinkingPartial: (@MainActor @Sendable (String) -> Void)? = nil,
        onTokensPerSecond: (@MainActor @Sendable (Double) -> Void)? = nil,
        onPartial: (@Sendable (String) -> Void)?
    ) async throws -> (String, Int) {
        let base = profile.resolvedEndpointURL
        let endpoint = base.hasSuffix("/messages") ? base : "\(base)/messages"
        guard let url = URL(string: endpoint) else {
            throw PrismRunnerError.serverUnreachable("\(Self.host(base)) (URL inválida)")
        }

        guard let apiKey = profile.resolvedAPIKey(), !apiKey.isEmpty else {
            throw PrismRunnerError.missingAPIKey(profile.backend.displayName)
        }

        let resolvedModel = profile.model.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || profile.model == "auto"
            ? PrismBackend.anthropic.defaultModel
            : profile.model.trimmingCharacters(in: .whitespacesAndNewlines)

        let payload: [String: Any] = [
            "model": resolvedModel,
            "max_tokens": 4096,
            "stream": true,
            "temperature": temperature,
            "system": system,
            "messages": messages
        ]

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = TimeInterval(max(20, profile.timeoutSeconds))
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue(apiKey, forHTTPHeaderField: "x-api-key")
        request.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version")
        request.httpBody = try JSONSerialization.data(withJSONObject: payload)

        let bytes = try await responseBytes(request, base: base, local: profile.backend.isLocal, onStatus: onStatus)
        return try await readStream(bytes, startTime: startTime, onStatus: onStatus,
                                    onThinkingPartial: onThinkingPartial, onTokensPerSecond: onTokensPerSecond,
                                    onPartial: onPartial)
    }

    private func readStream(
        _ bytes: URLSession.AsyncBytes, startTime: ContinuousClock.Instant,
        onStatus: (@Sendable (String) -> Void)?,
        onThinkingPartial: (@MainActor @Sendable (String) -> Void)?,
        onTokensPerSecond: (@MainActor @Sendable (Double) -> Void)?,
        onPartial: (@Sendable (String) -> Void)?
    ) async throws -> (String, Int) {
        var stream = PrismStreamText()
        var ttft: Int?
        var lastFlush: ContinuousClock.Instant?
        var lastSpeed: Double?
        var sentThinking = 0
        var sentAnswer = 0
        var toolCalls: [Int: (name: String, arguments: String)] = [:]
        for try await line in bytes.lines {
            try Task.checkCancellation()
            let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
            guard trimmed.hasPrefix("data:") else { continue }
            let json = trimmed.dropFirst(5).trimmingCharacters(in: .whitespaces)
            if json == "[DONE]" { break }
            guard let event = try? JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any] else { continue }
            if event["type"] as? String == "message_stop" { break }
            // The final timings event often has no choices.
            if let speed = PrismStreamText.decodeSpeed(event) { lastSpeed = speed }
            let choices = event["choices"] as? [[String: Any]]
            let delta = (choices?.first?["delta"] ?? event["delta"]) as? [String: Any]
            let reasoning = (delta?["reasoning_content"] ?? delta?["thinking"]) as? String ?? ""
            let content = (delta?["content"] ?? delta?["text"]) as? String ?? ""
            // Some servers take the tool request out of the text. Keep it, so Prism can answer it.
            for call in delta?["tool_calls"] as? [[String: Any]] ?? [] {
                let function = call["function"] as? [String: Any]
                let index = call["index"] as? Int ?? 0
                toolCalls[index, default: ("", "")].name += function?["name"] as? String ?? ""
                toolCalls[index, default: ("", "")].arguments += function?["arguments"] as? String ?? ""
            }
            guard !content.isEmpty || !reasoning.isEmpty else { continue }
            stream.append(reasoning: reasoning, content: content)
            let first = ttft == nil && stream.answer.contains(where: { !$0.isWhitespace })
            if first {
                ttft = Self.elapsedMs(since: startTime)
                onStatus?("")
            }
            // Coalesce snapshots at 20 Hz, except for the first visible token.
            let now = ContinuousClock.now
            if !first, let lastFlush, now - lastFlush < .milliseconds(50) { continue }
            if stream.thinking.utf8.count != sentThinking {
                await onThinkingPartial?(stream.thinking)
                sentThinking = stream.thinking.utf8.count
            }
            if ttft != nil, stream.answer.utf8.count != sentAnswer {
                onPartial?(stream.answer)
                sentAnswer = stream.answer.utf8.count
            }
            if let speed = lastSpeed { await onTokensPerSecond?(speed); lastSpeed = nil }
            lastFlush = now
        }
        stream.finish()
        for (_, call) in toolCalls.sorted(by: { $0.key < $1.key }) {
            stream.append(content: "<tool_call>{\"name\": \"\(call.name)\", \"arguments\": \(call.arguments.isEmpty ? "{}" : call.arguments)}</tool_call>")
            stream.finish()
        }
        if stream.thinking.utf8.count != sentThinking { await onThinkingPartial?(stream.thinking) }
        if let speed = lastSpeed { await onTokensPerSecond?(speed) }
        if stream.answer.utf8.count != sentAnswer { onPartial?(stream.answer) }
        return (stream.answer, ttft ?? Self.elapsedMs(since: startTime))
    }

    // MARK: - Codex CLI Adapter

    private func runCodexCLI(
        tier: PrismTier,
        profile: PrismProfile,
        system: String,
        user: String,
        imagePNGData: Data?,
        workspaceURL: URL?,
        startTime: ContinuousClock.Instant,
        onPartial: (@Sendable (String) -> Void)?
    ) async throws -> (String, Int) {
        let bin = try resolveExecutable("codex")
        let workspace = try MiniBoxCodexWorkspace()
        defer { workspace.remove() }
        let outFile = workspace.directory.appendingPathComponent("answer.txt")

        var tempImageFile: URL?
        if let imagePNGData, !imagePNGData.isEmpty {
            let imgURL = workspace.directory.appendingPathComponent("image.png")
            try imagePNGData.write(to: imgURL, options: .atomic)
            tempImageFile = imgURL
        }
        let effortValue: String
        switch profile.effort {
        case .off, .low: effortValue = "low"
        case .medium: effortValue = "medium"
        case .high: effortValue = "high"
        case .xhigh: effortValue = "xhigh"
        }

        var args: [String] = []
        // Enable native live web search on L3 Agent/Research turns (read-only L1/L2 keep web off).
        if tier == .agentAction {
            args.append("--search")
        }
        args.append(contentsOf: [
            "exec",
            "--skip-git-repo-check",
            "--ephemeral",
            "-o", outFile.path,
            "-c", "model_reasoning_effort=\"\(effortValue)\""
        ])
        if let tempImageFile {
            args.append(contentsOf: ["-i", tempImageFile.path])
        }
        if !profile.model.isEmpty && profile.model != "default" && profile.model != "auto" {
            args.append(contentsOf: ["-m", profile.model])
        }
        args.append("-")

        let fullPrompt = "\(system)\n\n---\n\n\(user)"
        let (stdout, stderr, status, firstByteMs) = try await runProcess(
            executablePath: bin,
            arguments: args,
            stdinText: fullPrompt,
            workingDirectory: workspaceURL ?? workspace.directory,
            timeoutSeconds: profile.timeoutSeconds,
            startTime: startTime,
            onStdoutChunk: nil
        )

        if let fileOut = try? String(contentsOf: outFile, encoding: .utf8),
           !fileOut.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            onPartial?(fileOut)
            return (fileOut, firstByteMs ?? Self.elapsedMs(since: startTime))
        }

        guard status == 0 else {
            throw PrismRunnerError.processFailed(status, stderr.isEmpty ? stdout : stderr)
        }
        onPartial?(stdout)
        return (stdout, firstByteMs ?? Self.elapsedMs(since: startTime))
    }

    // MARK: - Claude Code CLI Adapter

    private func runClaudeCLI(
        tier: PrismTier,
        profile: PrismProfile,
        system: String,
        user: String,
        workspaceURL: URL?,
        startTime: ContinuousClock.Instant,
        onPartial: (@Sendable (String) -> Void)?
    ) async throws -> (String, Int) {
        let bin = try resolveExecutable("claude")
        // Prism keeps its own history. Codex and Pi already run without saving a session.
        var args = ["-p", "--no-session-persistence", "--append-system-prompt", system]
        if !profile.model.isEmpty && profile.model != "default" && profile.model != "auto" {
            args.append(contentsOf: ["--model", profile.model])
        }
        if profile.effort != .off {
            let effortVal = profile.effort == .xhigh ? "high" : profile.effort.rawValue
            args.append(contentsOf: ["--effort", effortVal])
        }
        // Prompt-injection safety: disable tools on L1/L2 read-only tiers unless a workspace folder is explicitly attached
        if tier != .agentAction && workspaceURL == nil {
            args.append(contentsOf: ["--tools", ""])
        }

        let (stdout, stderr, status, firstByteMs) = try await runProcess(
            executablePath: bin,
            arguments: args,
            stdinText: user,
            workingDirectory: workspaceURL,
            timeoutSeconds: profile.timeoutSeconds,
            startTime: startTime,
            onStdoutChunk: onPartial
        )
        guard status == 0 else {
            throw PrismRunnerError.processFailed(status, stderr.isEmpty ? stdout : stderr)
        }
        return (stdout, firstByteMs ?? Self.elapsedMs(since: startTime))
    }

    private func runAntigravityCLI(
        tier: PrismTier,
        profile: PrismProfile,
        system: String,
        user: String,
        workspaceURL: URL?,
        startTime: ContinuousClock.Instant,
        onPartial: (@Sendable (String) -> Void)?
    ) async throws -> (String, Int) {
        let bin = try resolveExecutable("agy")
        var args = ["--output-format", "text", "--disable-slash-commands"]
        if !profile.model.isEmpty && profile.model != "default" && profile.model != "auto" {
            args.append(contentsOf: ["--model", profile.model])
        }
        if let workspaceURL {
            args.append(contentsOf: ["--add-dir", workspaceURL.path])
        } else if tier != .agentAction {
            args.append("--sandbox")
        }
        let combinedPrompt = "\(system)\n\n---\n\n\(user)"
        args.append("-p=\(combinedPrompt)")

        let (stdout, stderr, status, firstByteMs) = try await runProcess(
            executablePath: bin,
            arguments: args,
            stdinText: "",
            workingDirectory: workspaceURL,
            timeoutSeconds: profile.timeoutSeconds,
            startTime: startTime,
            onStdoutChunk: onPartial
        )
        guard status == 0 else {
            throw PrismRunnerError.processFailed(status, stderr.isEmpty ? stdout : stderr)
        }
        return (stdout, firstByteMs ?? Self.elapsedMs(since: startTime))
    }

    // MARK: - Pi CLI Adapter

    /// Builds exact `pi` CLI arguments for Full Power workspace runs, L3 agent runs, and read-only L1/L2 safety runs.
    public nonisolated static func buildPiCLIArguments(
        tier: PrismTier,
        profile: PrismProfile,
        system: String,
        user: String,
        workspaceURL: URL? = nil,
        imageFilePath: String? = nil
    ) -> [String] {
        var args = ["-p", "--no-session", "--thinking", profile.effort.rawValue]
        let trimmedSystem = system.trimmingCharacters(in: .whitespacesAndNewlines)

        if let workspaceURL {
            // Full Power workspace mode: preserve pi's native coding agent prompt and keep all tools enabled.
            let workspaceLine = "ACTIVE WORKSPACE DIRECTORY: \(workspaceURL.path) (\(PrismWorkspaceStore.shortDisplayPath(workspaceURL.path))). Full local tools (read, bash, edit, write) are enabled in this workspace."
            let appendedPrompt = trimmedSystem.isEmpty ? workspaceLine : "\(workspaceLine)\n\n\(trimmedSystem)"
            args.append(contentsOf: ["--append-system-prompt", appendedPrompt])
        } else if tier == .agentAction {
            args.append(contentsOf: ["--append-system-prompt", system])
        } else {
            // Prompt-injection safety on unattached text captures: custom system prompt + no tools.
            args.append(contentsOf: ["--system-prompt", system])
            args.append("--no-tools")
        }

        let trimmedModel = profile.model.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedModel.isEmpty && trimmedModel != "default" && trimmedModel != "auto" {
            args.append(contentsOf: ["--model", trimmedModel])
        }

        // Always terminate options with `--` so prompts beginning with `-` never break option parsing.
        args.append("--")
        if let imageFilePath, !imageFilePath.isEmpty {
            args.append("@\(imageFilePath)")
        }
        args.append(user)
        return args
    }

    private func runPiCLI(
        tier: PrismTier,
        profile: PrismProfile,
        system: String,
        user: String,
        imagePNGData: Data?,
        workspaceURL: URL?,
        startTime: ContinuousClock.Instant,
        onPartial: (@Sendable (String) -> Void)?
    ) async throws -> (String, Int) {
        let bin = try resolveExecutable("pi")
        var tempImageFile: URL?
        if let imagePNGData, !imagePNGData.isEmpty {
            let imgURL = FileManager.default.temporaryDirectory
                .appendingPathComponent("prism-pi-img-\(UUID().uuidString).png")
            try imagePNGData.write(to: imgURL, options: .atomic)
            tempImageFile = imgURL
        }
        defer {
            if let tempImageFile {
                try? FileManager.default.removeItem(at: tempImageFile)
            }
        }

        let args = Self.buildPiCLIArguments(
            tier: tier,
            profile: profile,
            system: system,
            user: user,
            workspaceURL: workspaceURL,
            imageFilePath: tempImageFile?.path
        )

        let (stdout, stderr, status, firstByteMs) = try await runProcess(
            executablePath: bin,
            arguments: args,
            stdinText: nil,
            workingDirectory: workspaceURL,
            timeoutSeconds: profile.timeoutSeconds,
            startTime: startTime,
            onStdoutChunk: onPartial
        )
        guard status == 0 else {
            throw PrismRunnerError.processFailed(status, stderr.isEmpty ? stdout : stderr)
        }
        return (stdout, firstByteMs ?? Self.elapsedMs(since: startTime))
    }

    // MARK: - Custom CLI Adapter

    private func runCustomCLI(
        profile: PrismProfile,
        system: String,
        user: String,
        imagePNGData: Data?,
        workspaceURL: URL?,
        startTime: ContinuousClock.Instant,
        onPartial: (@Sendable (String) -> Void)?
    ) async throws -> (String, Int) {
        let command = profile.customCommand.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !command.isEmpty else {
            throw PrismRunnerError.executableNotFound("customCommand not configured")
        }
        let promptFile = FileManager.default.temporaryDirectory
            .appendingPathComponent("prism-prompt-\(UUID().uuidString).txt")
        let fullPrompt = "\(system)\n\n---\n\n\(user)"
        try fullPrompt.write(to: promptFile, atomically: true, encoding: .utf8)
        defer { try? FileManager.default.removeItem(at: promptFile) }

        var tempImageFile: URL?
        if let imagePNGData, !imagePNGData.isEmpty {
            let imgURL = FileManager.default.temporaryDirectory
                .appendingPathComponent("prism-custom-img-\(UUID().uuidString).png")
            try imagePNGData.write(to: imgURL, options: .atomic)
            tempImageFile = imgURL
        }
        defer {
            if let tempImageFile {
                try? FileManager.default.removeItem(at: tempImageFile)
            }
        }

        var envExtra: [String: String] = [
            "PRISM_PROMPT_FILE": promptFile.path,
            "PRISM_MODEL": profile.model,
            "PRISM_EFFORT": profile.effort.rawValue
        ]
        if let tempImageFile {
            envExtra["PRISM_IMAGE_FILE"] = tempImageFile.path
        }
        if let workspaceURL {
            envExtra["PRISM_WORKSPACE_DIR"] = workspaceURL.path
        }

        let (stdout, stderr, status, firstByteMs) = try await runProcess(
            executablePath: "/bin/zsh",
            arguments: ["-lc", command],
            stdinText: fullPrompt,
            extraEnv: envExtra,
            workingDirectory: workspaceURL,
            timeoutSeconds: profile.timeoutSeconds,
            startTime: startTime,
            onStdoutChunk: onPartial
        )
        guard status == 0 else {
            throw PrismRunnerError.processFailed(status, stderr.isEmpty ? stdout : stderr)
        }
        return (stdout, firstByteMs ?? Self.elapsedMs(since: startTime))
    }

    // MARK: - Process Runner Helpers

    private func resolveExecutable(_ name: String) throws -> String {
        if let path = MiniBoxCLI.resolve(name) { return path }
        throw PrismRunnerError.executableNotFound(name)
    }

    private func runProcess(
        executablePath: String,
        arguments: [String],
        stdinText: String?,
        extraEnv: [String: String] = [:],
        workingDirectory: URL? = nil,
        timeoutSeconds: Int,
        startTime: ContinuousClock.Instant,
        onStdoutChunk: (@Sendable (String) -> Void)?
    ) async throws -> (stdout: String, stderr: String, exitCode: Int32, firstByteMs: Int?) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executablePath)
        process.arguments = arguments
        if let workingDirectory {
            process.currentDirectoryURL = workingDirectory
        }

        let home = FileManager.default.homeDirectoryForCurrentUser.path
        var env = ProcessInfo.processInfo.environment
        let existingPath = env["PATH"] ?? "/usr/bin:/bin"
        env["PATH"] = "\(home)/.local/bin:/opt/homebrew/bin:/usr/local/bin:\(existingPath)"
        for (k, v) in extraEnv { env[k] = v }
        process.environment = env

        let outPipe = Pipe()
        let errPipe = Pipe()
        process.standardOutput = outPipe
        process.standardError = errPipe

        let inPipe: Pipe? = stdinText != nil ? Pipe() : nil
        if let inPipe {
            process.standardInput = inPipe
        }

        final class CancellationBox: @unchecked Sendable {
            let lock = NSLock()
            var cancelled = false
            var processRef: Process?
            var stdinWriteHandle: FileHandle?

            func cancel() {
                lock.lock()
                cancelled = true
                let proc = processRef
                let handle = stdinWriteHandle
                lock.unlock()
                if let handle { try? handle.close() }
                if let proc, proc.isRunning { proc.terminate() }
            }
        }
        let cancelBox = CancellationBox()
        cancelBox.processRef = process
        cancelBox.stdinWriteHandle = inPipe?.fileHandleForWriting

        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                final class BufferBox: @unchecked Sendable {
                    let lock = NSLock()
                    var outData = Data()
                    var errData = Data()
                    var firstByteMs: Int?
                    var finished = false
                }
                let box = BufferBox()

                outPipe.fileHandleForReading.readabilityHandler = { handle in
                    let chunk = handle.availableData
                    guard !chunk.isEmpty else { return }
                    box.lock.lock()
                    if box.firstByteMs == nil {
                        box.firstByteMs = PrismHarnessRunner.elapsedMs(since: startTime)
                    }
                    box.outData.append(chunk)
                    let snapshot = String(data: box.outData, encoding: .utf8)
                    box.lock.unlock()
                    if let snapshot {
                        onStdoutChunk?(PrismOutputParser.stripThinkBlocks(snapshot))
                    }
                }

                errPipe.fileHandleForReading.readabilityHandler = { handle in
                    let chunk = handle.availableData
                    guard !chunk.isEmpty else { return }
                    box.lock.lock()
                    box.errData.append(chunk)
                    box.lock.unlock()
                }

                let timeoutTask = Task.detached {
                    try? await Task.sleep(for: .seconds(max(10, timeoutSeconds)))
                    if !Task.isCancelled, process.isRunning {
                        process.terminate()
                    }
                }

                process.terminationHandler = { proc in
                    timeoutTask.cancel()
                    outPipe.fileHandleForReading.readabilityHandler = nil
                    errPipe.fileHandleForReading.readabilityHandler = nil
                    if let inPipe {
                        try? inPipe.fileHandleForWriting.close()
                    }

                    let tailOut = outPipe.fileHandleForReading.readDataToEndOfFile()
                    let tailErr = errPipe.fileHandleForReading.readDataToEndOfFile()

                    box.lock.lock()
                    if !tailOut.isEmpty { box.outData.append(tailOut) }
                    if !tailErr.isEmpty { box.errData.append(tailErr) }
                    let outStr = String(data: box.outData, encoding: .utf8) ?? ""
                    let errStr = String(data: box.errData, encoding: .utf8) ?? ""
                    let ttft = box.firstByteMs
                    let alreadyFinished = box.finished
                    box.finished = true
                    box.lock.unlock()

                    if !alreadyFinished {
                        continuation.resume(returning: (outStr, errStr, proc.terminationStatus, ttft))
                    }
                }

                // Atomically check cancellation and launch under `cancelBox.lock` so a concurrent
                // cancellation can never slip between the check and `process.run()`.
                cancelBox.lock.lock()
                if cancelBox.cancelled || Task.isCancelled {
                    cancelBox.lock.unlock()
                    timeoutTask.cancel()
                    if let inPipe { try? inPipe.fileHandleForWriting.close() }
                    continuation.resume(throwing: CancellationError())
                    return
                }
                let runError: Error?
                do {
                    try process.run()
                    runError = nil
                } catch {
                    runError = error
                }
                let cancelledDuringLaunch = cancelBox.cancelled
                cancelBox.lock.unlock()

                if let runError {
                    timeoutTask.cancel()
                    if let inPipe { try? inPipe.fileHandleForWriting.close() }
                    continuation.resume(throwing: runError)
                    return
                }
                if cancelledDuringLaunch {
                    if let inPipe { try? inPipe.fileHandleForWriting.close() }
                    if process.isRunning { process.terminate() }
                    return
                }

                // Feed stdin asynchronously AFTER `process.run()` with `F_SETNOSIGPIPE` set on the write fd
                // so a child exiting early produces a clean `EPIPE` error instead of terminating MiniBox with `SIGPIPE`.
                if let inPipe, let stdinText {
                    let data = Data(stdinText.utf8)
                    let writeHandle = inPipe.fileHandleForWriting
                    _ = Darwin.fcntl(writeHandle.fileDescriptor, F_SETNOSIGPIPE, 1)
                    DispatchQueue.global(qos: .userInitiated).async {
                        if !data.isEmpty {
                            try? writeHandle.write(contentsOf: data)
                        }
                        try? writeHandle.close()
                    }
                }
            }
        } onCancel: {
            cancelBox.cancel()
        }
    }

    public static func elapsedMs(since start: ContinuousClock.Instant) -> Int {
        let elapsed = start.duration(to: .now)
        let seconds = Double(elapsed.components.seconds)
        let atto = Double(elapsed.components.attoseconds) / 1e18
        return max(1, Int(((seconds + atto) * 1000.0).rounded()))
    }
}
