import AppKit
import Foundation
import ImageIO
import MiniBoxCore
import PrismTool
import Testing

@Suite("Prism Mini-App Tests")
struct PrismTests {

    @Test("PrismMiniApp satisfies MiniBox contract invariants")
    @MainActor
    func contractValidation() {
        let app = PrismMiniApp()
        let violations = MiniAppContractValidator.validate([app])
        #expect(violations.isEmpty, "Violations: \(violations)")
    }

    @Test("PrismOutputParser strips reasoning blocks and extracts Mermaid/HTML/SVG visuals")
    func outputParserExtractsVisuals() throws {
        let rawWithThink = """
        <think>internal reasoning steps here</think>
        Here is the flow:
        ```mermaid
        flowchart LR
            A["Selected Text"] --> B["Splash Qwen4"]
            B --> C["Visual Card"]
        ```
        """
        let cleaned = PrismOutputParser.stripThinkBlocks(rawWithThink)
        #expect(!cleaned.contains("<think>"))
        #expect(cleaned.contains("flowchart LR"))

        let artifact = try #require(PrismOutputParser.extractVisualArtifact(from: rawWithThink))
        guard case .mermaid(let code) = artifact else {
            Issue.record("Expected mermaid visual artifact")
            return
        }
        #expect(PrismOutputParser.isValidMermaid(code))

        let htmlOutput = """
        ```html
        <div class="card"><h1>Comparison</h1></div>
        ```
        """
        let htmlArtifact = try #require(PrismOutputParser.extractVisualArtifact(from: htmlOutput))
        guard case .html(let html) = htmlArtifact else {
            Issue.record("Expected HTML artifact")
            return
        }
        #expect(html.contains("Comparison"))
    }

    @Test("PrismConfigStore persists independent per-tier backend, model, and effort routing")
    @MainActor
    func routingTablePersistsPerTier() throws {
        let suiteName = "com.tiago.minibox.prism.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let store = PrismConfigStore(defaults: defaults)
        store.routing.summary = PrismProfile(backend: .splashLocal, model: "auto", effort: .off)
        store.routing.visual = PrismProfile(backend: .claudeCLI, model: "claude-haiku-5-5", effort: .low)
        store.routing.agent = PrismProfile(backend: .codexCLI, model: "gpt-6-luna", effort: .high)

        let reloaded = PrismConfigStore(defaults: defaults)
        #expect(reloaded.routing.summary.backend == .splashLocal)
        #expect(reloaded.routing.summary.effort == .off)
        #expect(reloaded.routing.visual.backend == .claudeCLI)
        #expect(reloaded.routing.visual.model == "claude-haiku-5-5")
        #expect(reloaded.routing.agent.backend == .codexCLI)
        #expect(reloaded.routing.agent.effort == .high)
    }

    @Test("PrismAttributedMarkdownBuilder formats TL;DR, bullets, bold, and code blocks into selectable attributed text")
    @MainActor
    func attributedMarkdownBuilderFormatsCleanly() {
        let md = """
        **TL;DR:** Deploy fixed latency.
        - Root cause was `max_idle` pool mismatch.
        - **Rollback** restored p99 in 15 min.
        ```swift
        let x = 42
        ```
        """
        let attr = PrismAttributedMarkdownBuilder.build(from: md)
        let plain = attr.string
        #expect(plain.contains("TL;DR"))
        #expect(plain.contains("Deploy fixed latency."))
        #expect(plain.contains("•  Root cause was"))
        #expect(plain.contains("let x = 42"))
        #expect(!plain.contains("**"))
    }

    @Test("PrismPromptBuilder preserves multi-turn conversation history")
    func multiTurnPromptIncludesHistory() {
        let prompt = PrismPromptBuilder.userPrompt(
            selectedText: "Original snippet",
            instruction: "Explain bullet 2",
            priorTurns: [(question: "Summarize", answer: "TL;DR summary")]
        )
        #expect(prompt.contains("PRIOR CONVERSATION:"))
        #expect(prompt.contains("TL;DR summary"))
        #expect(prompt.contains("Explain bullet 2"))
        #expect(prompt.contains("Original snippet"))
    }

    @MainActor
    @Test("PrismCardSession prefers full original source text over summary for Audio Brief & Digest handoff")
    func cardSessionPrefersFullSourceOverSummary() {
        let original = "Full architectural specification with concrete latency numbers, rollout phases, and rollback thresholds."
        let session = PrismCardSession(
            ingested: IngestedText(text: original, sourceAppName: "Cursor", method: "Selection")
        )
        session.turns = [
            PrismConversationTurn(
                prompt: nil,
                markdown: "Short TL;DR summary.",
                isRunning: false,
                tier: .quickSummary
            )
        ]

        #expect(session.hasOriginalSourceText)
        #expect(session.fullSourceHandoffText == original)

        // When there is no source text (e.g. screenshot Vision), gracefully fall back to latestMarkdown
        let imageOnlySession = PrismCardSession(
            ingested: IngestedText(
                text: "",
                sourceAppName: "SnapShot",
                method: "Vision",
                imagePNGData: Data([0x89, 0x50, 0x4E, 0x47])
            )
        )
        imageOnlySession.turns = [
            PrismConversationTurn(
                prompt: nil,
                markdown: "Vision analysis of the architecture diagram.",
                isRunning: false,
                tier: .quickSummary
            )
        ]
        #expect(!imageOnlySession.hasOriginalSourceText)
        #expect(imageOnlySession.fullSourceHandoffText == "Vision analysis of the architecture diagram.")
    }

    @Test("openAIMultiTurnMessages keeps system + Turn-0 source prefix byte-identical for KV-cache hits")
    func multiTurnMessagesPreserveKVCachePrefix() {
        let system = "You are Prism."
        let bigDoc = String(repeating: "Architecture latency report p99=12ms. ", count: 80)
            .trimmingCharacters(in: .whitespacesAndNewlines)

        let turn1 = PrismMultimodalPayloadBuilder.openAIMultiTurnMessages(
            system: system,
            selectedText: bigDoc,
            instruction: "Explain bullet 2",
            priorTurns: [
                (question: "Summarize the selected text.", answer: "TL;DR: p99 is 12ms.")
            ],
            imagePNGData: nil,
            itemMemoryBlock: nil
        )

        let turn2 = PrismMultimodalPayloadBuilder.openAIMultiTurnMessages(
            system: system,
            selectedText: bigDoc,
            instruction: "Draw a Mermaid diagram",
            priorTurns: [
                (question: "Summarize the selected text.", answer: "TL;DR: p99 is 12ms."),
                (question: "Explain bullet 2", answer: "Bullet 2 covers pool tuning.")
            ],
            imagePNGData: nil,
            itemMemoryBlock: "- Decision: keep max_idle=64"
        )

        // Prefix [0] (system), [1] (Turn 0 with bigDoc), and [2] (Turn 0 assistant summary) MUST match byte-for-byte
        #expect(turn1.count == 4)
        #expect(turn2.count == 6)
        #expect((turn1[0]["content"] as? String) == (turn2[0]["content"] as? String))
        #expect((turn1[1]["content"] as? String) == (turn2[1]["content"] as? String))
        #expect((turn1[2]["content"] as? String) == (turn2[2]["content"] as? String))
        #expect((turn1[1]["content"] as? String)?.contains(bigDoc) == true)
        // Newly added Item Memory is appended to the tail user turn, NOT ahead of Turn 0
        #expect((turn2[5]["content"] as? String)?.contains("keep max_idle=64") == true)
    }

    @Test("PrismMultimodalPayloadBuilder downscales oversized Retina PNGs to <= 1568px JPEG")
    func visionImageOptimizerDownscalesLargeRetinaCaptures() throws {
        // Synthesize a 2400x1600 Retina PNG
        let width = 2400
        let height = 1600
        let cs = CGColorSpaceCreateDeviceRGB()
        let ctx = try #require(CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: cs,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        ctx.setFillColor(CGColor(red: 0.14, green: 0.22, blue: 0.45, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
        let cg = try #require(ctx.makeImage())

        let rep = NSBitmapImageRep(cgImage: cg)
        let bigPNG = try #require(rep.representation(using: .png, properties: [:]))

        let optimized = PrismMultimodalPayloadBuilder.optimizeImageForVision(bigPNG)
        #expect(optimized.mimeType == "image/jpeg")

        let source = try #require(CGImageSourceCreateWithData(optimized.data as CFData, nil))
        let props = try #require(CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any])
        let outW = try #require(props[kCGImagePropertyPixelWidth] as? Int)
        let outH = try #require(props[kCGImagePropertyPixelHeight] as? Int)
        #expect(max(outW, outH) <= PrismMultimodalPayloadBuilder.maxVisionLongEdge)
        #expect(outW == 1568)
        #expect(outH > 1000 && outH < 1060)
    }

    @Test("PrismContextBudget passes normal text untouched and windows giant selections cleanly")
    func contextBudgetWindowing() {
        let short = "Concise release notes."
        let shortRes = PrismContextBudget.windowedText(short, maxCharacters: 48_000)
        #expect(!shortRes.wasTruncated)
        #expect(shortRes.text == short)

        let headMarker = "HEAD_ANCHOR_START "
        let tailMarker = " TAIL_ANCHOR_END"
        let giant = headMarker + String(repeating: "x", count: 70_000) + tailMarker
        let giantRes = PrismContextBudget.windowedText(giant, maxCharacters: 20_000)
        #expect(giantRes.wasTruncated)
        #expect(giantRes.text.hasPrefix(headMarker))
        #expect(giantRes.text.hasSuffix(tailMarker))
        #expect(giantRes.text.contains("middle characters omitted"))
        #expect(giantRes.text.count <= 20_200)
    }

    @Test("PrismRoutingTable decodes legacy 3-slot JSON cleanly and applies any provider across all 5 workflows")
    func routingTableSupportsAllProvidersAndLegacyDecode() throws {
        // Simulate legacy JSON saved before `audioBrief`, `digest`, and `apiKey` existed
        let legacyJSON = """
        {
          "summary": { "backend": "openai", "model": "gpt-4.1-mini", "effort": "low", "endpointURL": "https://api.openai.com/v1", "apiKeyEnvVar": "OPENAI_API_KEY", "customCommand": "", "timeoutSeconds": 90 },
          "visual": { "backend": "anthropic", "model": "claude-sonnet-4-5", "effort": "low", "endpointURL": "https://api.anthropic.com/v1", "apiKeyEnvVar": "ANTHROPIC_API_KEY", "customCommand": "", "timeoutSeconds": 90 },
          "agent": { "backend": "gemini", "model": "gemini-2.5-flash", "effort": "medium", "endpointURL": "https://generativelanguage.googleapis.com/v1beta/openai", "apiKeyEnvVar": "GEMINI_API_KEY", "customCommand": "", "timeoutSeconds": 90 }
        }
        """
        var table = try JSONDecoder().decode(PrismRoutingTable.self, from: Data(legacyJSON.utf8))
        #expect(table.summary.backend == .openAI)
        #expect(table.visual.backend == .anthropic)
        #expect(table.agent.backend == .gemini)
        // Legacy decode defaults audioBrief & digest to summary cleanly
        #expect(table.audioBrief.backend == .openAI)
        #expect(table.digest.backend == .openAI)

        let openRouterProfile = PrismProfile(backend: .openRouter, model: "anthropic/claude-sonnet-4.5", effort: .low)
        table.applyToAll(openRouterProfile)
        #expect(table.summary.backend == .openRouter)
        #expect(table.visual.backend == .openRouter)
        #expect(table.agent.backend == .openRouter)
        #expect(table.audioBrief.backend == .openRouter)
        #expect(table.digest.backend == .openRouter)
    }

    @Test("anthropicMultiTurnMessages converts multimodal PNG and keeps Turn-0 prefix immutable")
    func anthropicMultiTurnFormatting() {
        let tinyPNG = Data([0x89, 0x50, 0x4E, 0x47])
        let msgs = PrismMultimodalPayloadBuilder.anthropicMultiTurnMessages(
            selectedText: "Production incident report.",
            instruction: "List root causes",
            priorTurns: [
                (question: "Summarize the selected text.", answer: "DB pool exhausted.")
            ],
            imagePNGData: tinyPNG,
            itemMemoryBlock: "- Owner: SRE",
            optimizeForVision: false
        )
        // Turn 0 user (multimodal), Turn 0 assistant, Turn 1 user
        #expect(msgs.count == 3)
        #expect((msgs[0]["role"] as? String) == "user")
        let blocks = msgs[0]["content"] as? [[String: Any]]
        #expect(blocks?.count == 2)
        #expect((blocks?[1]["type"] as? String) == "image")
        let source = blocks?[1]["source"] as? [String: Any]
        #expect((source?["type"] as? String) == "base64")
        #expect((msgs[1]["role"] as? String) == "assistant")
        #expect((msgs[2]["content"] as? String)?.contains("List root causes") == true)
        #expect((msgs[2]["content"] as? String)?.contains("Owner: SRE") == true)
    }

    @MainActor
    @Test("PrismMiniApp registers prism_open, prism_latest, and audiobrief_speak in MiniBoxMCPRegistry")
    func prismRegistersUnifiedMCPTools() async {
        _ = PrismMiniApp()
        #expect(MiniBoxMCPRegistry.shared.tool(named: "prism_open") != nil)
        #expect(MiniBoxMCPRegistry.shared.tool(named: "prism_latest") != nil)
        #expect(MiniBoxMCPRegistry.shared.tool(named: "audiobrief_speak") != nil)

        let latest = await MiniBoxMCPRegistry.shared.invoke(name: "prism_latest", arguments: ["limit": 3])
        #expect(latest != nil)
        #expect(latest?.isError == false)
        #expect(latest?.text.contains("\"sessions\"") == true)
    }

    @Test("PrismCalmBriefParser parses fenced JSON with think blocks and PrismCalmBrief.fromMarkdown synthesizes fallback")
    func calmBriefParsingAndFallback() throws {
        let raw = """
        <think>Distilling key signal</think>
        ```json
        {
          "needsYou": true,
          "statusLabel": "Precisa de você · sexta 16h",
          "onlyThingThatMatters": "Aprovar max_idle=64 para conter o pico de RAM nos workers.",
          "whatYouCanIgnore": "A migração das 06h30 já deu certo e o canary de 48h já está ligado.",
          "ignoredPercent": 78,
          "suggestedReply": "Aprovado max_idle=64",
          "steps": [
            { "label": "Resolvido", "sentence": "Postgres 17 cortou p99 em 42%.", "detail": "Sem downtime." },
            { "label": "Aberto", "sentence": "RAM dos workers chegou a 84%.", "detail": "Conexões ociosas." },
            { "label": "Sua ação", "sentence": "Aprovar max_idle=64 até sexta 16h.", "detail": "Custo zero." }
          ],
          "detailsMarkdown": "- p99: 180ms -> 104ms\\n- RAM: +18%"
        }
        ```
        """
        let brief = try #require(PrismCalmBriefParser.parse(raw))
        #expect(brief.needsYou)
        #expect(brief.statusLabel == "Precisa de você · sexta 16h")
        #expect(brief.onlyThingThatMatters.contains("max_idle=64"))
        #expect(brief.ignoredPercent == 78)
        #expect(brief.suggestedReply == "Aprovado max_idle=64")
        #expect(brief.steps.count == 3)
        #expect(brief.formattedMarkdown.contains("canary de 48h"))

        // Plain markdown fallback ensures 1-click mode switching works on legacy turns too
        let fallback = try #require(PrismCalmBrief.fromMarkdown("**TL;DR:** Build green.\n- Latency dropped 40%\n- Ready to ship"))
        #expect(fallback.onlyThingThatMatters.contains("Build green"))
        #expect(fallback.steps.count == 3)

        // Reading mode persistence
        let suiteName = "minibox.tests.readingmode.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }
        #expect(PrismReadingMode.current(defaults: defaults) == .relief)
        PrismReadingMode.save(.stepByStep, defaults: defaults)
        #expect(PrismReadingMode.current(defaults: defaults) == .stepByStep)
    }

    @Test("Calm keeps every structured point alongside details and context")
    func calmPreservesPointsAndDetails() throws {
        let raw = """
        {
          "needsYou": true,
          "statusLabel": "Decisions requested",
          "overview": "Two decisions are open.",
          "context": "The existing process runs in parallel.",
          "steps": [
            { "label": "Decision", "sentence": "Approve all four changes or name the exceptions." },
            { "label": "Decision", "sentence": "Ask for the statement or hold off." },
            { "label": "Status", "sentence": "The comparison can run.", "detail": "The VPN is connected." },
            { "label": "Risk", "sentence": "Avoid posting the sales tax twice." },
            { "label": "Dependency", "sentence": "Disable the old job at cutover." }
          ],
          "detailsMarkdown": "- Two or three emails per day."
        }
        """
        let brief = try #require(PrismCalmBriefParser.parse(raw))
        #expect(brief.steps.count == 5)
        for fact in ["name the exceptions", "hold off", "VPN is connected", "sales tax twice", "old job at cutover",
                     "Two or three emails per day", "runs in parallel"] {
            #expect(brief.formattedMarkdown.contains(fact))
        }
    }

    @Test("Calm keeps later points in a plain Markdown answer")
    func calmPreservesLaterMarkdownPoints() throws {
        let markdown = "- First\n- Second\n- Third\n- Fourth\n- Fifth\n- Last dependency"
        let brief = try #require(PrismCalmBrief.fromMarkdown(markdown))
        #expect(brief.steps.count == 6)
        #expect(brief.steps.last?.sentence == "Last dependency")
        #expect(brief.detailsMarkdown == markdown)
    }
}
