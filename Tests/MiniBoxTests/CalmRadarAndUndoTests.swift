import DigestTool
import Foundation
import MiniBoxCore
import PrismTool
import SwiftUI
import Testing
import TickerTool

@Suite("Calm Radar & Undo Restore Tests")
struct CalmRadarAndUndoTests {
    @MainActor
    @Test("MiniBoxCalmRadar orders signals by urgency, filters allowed apps, and increments revision")
    func calmRadarOrderingAndFiltering() {
        let radar = MiniBoxCalmRadar.shared
        let idA = "test.radar.urgent.\(UUID().uuidString)"
        let idB = "test.radar.calm.\(UUID().uuidString)"
        defer {
            radar.unregisterProvider(id: idA)
            radar.unregisterProvider(id: idB)
        }

        let beforeRev = radar.revision
        radar.registerProvider(id: idB) {
            [
                MiniBoxRadarSignal(
                    id: "sig-calm",
                    appID: "prism",
                    label: "Último Prism · 2m",
                    symbolName: "diamond.fill",
                    accent: .blue,
                    urgency: .calm
                ) {}
            ]
        }
        radar.registerProvider(id: idA) {
            [
                MiniBoxRadarSignal(
                    id: "sig-urgent",
                    appID: "digest",
                    label: "2 Act Today · Digest",
                    symbolName: "flame.fill",
                    accent: .orange,
                    urgency: .urgent
                ) {}
            ]
        }
        #expect(radar.revision > beforeRev)

        let filtered = radar.collectSignals(allowedAppIDs: ["digest", "prism"])
            .filter { $0.id == "sig-urgent" || $0.id == "sig-calm" }
        #expect(filtered.map(\.id) == ["sig-urgent", "sig-calm"])

        let prismOnly = radar.collectSignals(allowedAppIDs: ["prism"])
            .filter { $0.id == "sig-urgent" || $0.id == "sig-calm" }
        #expect(prismOnly.map(\.id) == ["sig-calm"])
    }

    @MainActor
    @Test("DigestStore.restoreItem and TickerStore.restoreItems cleanly undo deletions and clears")
    func digestAndTickerUndoRestore() throws {
        // Digest restore round-trip
        let tmpDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("minibox-undo-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }

        let digestFile = tmpDir.appendingPathComponent("digest.json")
        let digestStore = DigestStore(storageURL: digestFile)
        let enqueued = digestStore.enqueue(rawText: "Approve Q3 rollout plan by 5pm", sourceName: "Slack")
        #expect(digestStore.items.count == 1)

        digestStore.delete(id: enqueued.id)
        #expect(digestStore.items.isEmpty)

        digestStore.restoreItem(enqueued)
        #expect(digestStore.items.count == 1)
        #expect(digestStore.items.first?.id == enqueued.id)

        // Ticker restoreItems round-trip
        let tickerFile = tmpDir.appendingPathComponent("ticker.json")
        let tickerStore = TickerStore(storageURL: tickerFile)
        let a = try #require(tickerStore.post(text: "Deploy v2.3.0 green", source: "CI", channel: "deploys", priority: .urgent))
        let b = try #require(tickerStore.post(text: "PR #1 merged", source: "GitHub", channel: "deploys", priority: .normal))
        let snapshot = [a, b]
        tickerStore.clear(keepPinned: false)
        #expect(tickerStore.items.isEmpty)

        tickerStore.restoreItems(snapshot)
        #expect(tickerStore.items.count == 2)
        #expect(Set(tickerStore.items.map(\.id)) == Set([a.id, b.id]))
    }

    @MainActor
    @Test("PrismSessionStore.restoreSession restores deleted session record and PNG payload cleanly")
    func prismSessionUndoRestore() throws {
        let tmpRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("minibox-prism-undo-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tmpRoot) }

        let store = PrismSessionStore(rootDirectory: tmpRoot)
        let png = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A])
        let record = PrismSessionRecord(
            title: "Architecture Spec",
            sourceAppName: "Arc",
            captureMethod: "Accessibility",
            sourceText: "Key architecture decisions for MiniBox v2.3.0",
            imagePixelWidth: 100,
            imagePixelHeight: 80
        )
        store.saveSession(record, imagePNGData: png)
        #expect(store.index.contains(where: { $0.id == record.id }))

        store.deleteSession(id: record.id)
        #expect(!store.index.contains(where: { $0.id == record.id }))

        store.restoreSession(record, imagePNGData: png)
        #expect(store.index.contains(where: { $0.id == record.id }))
        let reloaded = try #require(store.loadSession(id: record.id))
        #expect(reloaded.record.title == "Architecture Spec")
        #expect(reloaded.imagePNGData == png)
    }

    @Test("PrismContentFingerprint normalizes whitespace deterministically and differentiates inputs")
    func prismContentFingerprintDeterminism() {
        let empty = PrismContentFingerprint.make(sourceText: "   \n\t  ")
        #expect(empty.isEmpty)

        let a = PrismContentFingerprint.make(sourceText: "  Deploy   v2.4\n\tnow  ")
        let b = PrismContentFingerprint.make(sourceText: "Deploy v2.4 now")
        #expect(a == b)
        #expect(a.count == 64)

        let differentText = PrismContentFingerprint.make(sourceText: "Deploy v2.5 now")
        #expect(a != differentText)

        let withLangPT = PrismContentFingerprint.make(sourceText: "Deploy v2.4 now", extraKey: "pt-BR")
        let withLangEN = PrismContentFingerprint.make(sourceText: "Deploy v2.4 now", extraKey: "en-US")
        #expect(withLangPT != withLangEN)
        #expect(withLangPT != a)

        let withSys = PrismContentFingerprint.make(sourceText: "Deploy v2.4 now", systemContextID: "preset.staff-engineer")
        #expect(withSys != a)

        let img1 = Data([0x89, 0x50, 0x4E, 0x47, 0x01])
        let img2 = Data([0x89, 0x50, 0x4E, 0x47, 0x02])
        let fpImg1 = PrismContentFingerprint.make(sourceText: "", imagePNGData: img1)
        let fpImg2 = PrismContentFingerprint.make(sourceText: "", imagePNGData: img2)
        #expect(fpImg1.count == 64)
        #expect(fpImg1 != fpImg2)
    }

    @MainActor
    @Test("PrismSessionStore.findCachedSession matches completed sessions by content hash and ignores empty or error sessions")
    func prismSessionStoreFindCachedSession() throws {
        let tmpRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("minibox-prism-cache-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tmpRoot) }

        let store = PrismSessionStore(rootDirectory: tmpRoot)

        // Empty session (no turns) must NOT be returned by cache lookup
        let emptyRecord = PrismSessionRecord(
            title: "Unfinished",
            sourceAppName: "Arc",
            captureMethod: "Accessibility",
            sourceText: "Release checklist for Q4 launch"
        )
        store.saveSession(emptyRecord)
        #expect(store.findCachedSession(sourceText: "Release checklist for Q4 launch") == nil)

        // Error-only session must NOT be returned by cache lookup
        let errorTurn = PrismStoredTurn(
            prompt: nil,
            markdown: "",
            error: "Network timeout",
            tier: .quickSummary
        )
        let errorRecord = PrismSessionRecord(
            title: "Failed",
            sourceAppName: "Arc",
            captureMethod: "Accessibility",
            sourceText: "Release checklist for Q4 launch",
            turns: [errorTurn]
        )
        store.saveSession(errorRecord)
        #expect(store.findCachedSession(sourceText: "Release checklist for Q4 launch") == nil)

        // Completed valid session MUST match even with varied whitespace
        let validTurn = PrismStoredTurn(
            prompt: nil,
            markdown: "**TL;DR:** Ready to ship after DB migration.",
            metrics: "Fast · 120ms",
            tier: .quickSummary
        )
        let validRecord = PrismSessionRecord(
            title: "Q4 Launch Checklist",
            sourceAppName: "Arc",
            captureMethod: "Accessibility",
            sourceText: "  Release   checklist\nfor Q4 launch  ",
            turns: [validTurn]
        )
        store.saveSession(validRecord)

        let hit = try #require(store.findCachedSession(sourceText: "Release checklist for Q4 launch"))
        #expect(hit.id == validRecord.id)
        #expect(hit.contentFingerprint != nil)

        // Different system context must not collide
        #expect(store.findCachedSession(sourceText: "Release checklist for Q4 launch", systemContextID: "preset.staff-engineer") == nil)

        // Reloading store from disk preserves contentFingerprint in index.json
        let reloadedStore = PrismSessionStore(rootDirectory: tmpRoot)
        let reloadedHit = try #require(reloadedStore.findCachedSession(sourceText: "Release checklist for Q4 launch"))
        #expect(reloadedHit.id == validRecord.id)
    }

    @MainActor
    @Test("PrismStagePlanCache persists and reloads PrismStagePlan cleanly from disk")
    func prismStagePlanCachePersistence() throws {
        let tmpDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("minibox-stage-cache-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }

        let cacheFile = tmpDir.appendingPathComponent("stage-plan-cache.json")
        let key = PrismContentFingerprint.make(sourceText: "Architecture RFC for cache layer", extraKey: "auto")
        let plan = PrismStagePlan(
            needsYou: true,
            statusLabel: "Needs you · 1 decision",
            headline: "Approve deterministic cache layer",
            coreTakeaway: "Content-hashed cache gives 0ms repeat loads across Prism Card and Spatial Stage.",
            whatYouCanIgnore: "Boilerplate migration notes.",
            ignoredPercent: 60,
            suggestedReply: "Approved — ship with 64-entry cap.",
            spokenBrief: "Approve the deterministic cache layer for instant repeat loads.",
            cards: [
                PrismStageInsightCard(
                    id: "c1",
                    kind: .decision,
                    title: "Cache key format",
                    body: "SHA-256 of normalized text + image + language.",
                    badge: "0ms",
                    followUpPrompt: "Explain cache invalidation."
                )
            ],
            quickOptions: [
                PrismStageQuickOption(
                    id: "q1",
                    label: "Diagram flow",
                    symbolName: "wand.and.stars",
                    prompt: "Draw the cache lookup flow.",
                    tier: .visualCanvas
                )
            ],
            isPortuguese: false
        )

        let cache = PrismStagePlanCache(fileURL: cacheFile)
        #expect(cache.plan(forKey: key) == nil)
        cache.store(plan, forKey: key)
        #expect(cache.plan(forKey: key) == plan)

        let reloaded = PrismStagePlanCache(fileURL: cacheFile)
        let diskPlan = try #require(reloaded.plan(forKey: key))
        #expect(diskPlan == plan)

        reloaded.remove(forKey: key)
        #expect(reloaded.plan(forKey: key) == nil)
        let afterRemove = PrismStagePlanCache(fileURL: cacheFile)
        #expect(afterRemove.plan(forKey: key) == nil)
    }

    @Test("PrismYouTubeTranscriptCache persists and reloads transcripts cleanly from disk")
    func prismYouTubeTranscriptCachePersistence() async throws {
        let tmpDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("minibox-yt-cache-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }

        let cacheFile = tmpDir.appendingPathComponent("youtube-transcript-cache.json")
        let transcript = PrismYouTubeTranscript(
            videoID: "dQw4w9WgXcQ",
            title: "Deterministic Caching Deep Dive",
            author: "MiniBox Lab",
            durationSeconds: 325,
            languageCode: "en",
            transcriptText: "[00:00] Welcome to deterministic caching."
        )

        let cache = PrismYouTubeTranscriptCache(fileURL: cacheFile)
        #expect(await cache.transcript(for: transcript.videoID) == nil)
        await cache.store(transcript)
        #expect(await cache.transcript(for: transcript.videoID) == transcript)

        let reloaded = PrismYouTubeTranscriptCache(fileURL: cacheFile)
        let diskHit = try #require(await reloaded.transcript(for: transcript.videoID))
        #expect(diskHit == transcript)
    }

    @MainActor
    @Test("HotkeyDescriptor maps Space to single-space keyEquivalent and displayString")
    func spaceHotkeyDescriptorFormatting() {
        let hk = PrismMiniApp.quickChatHotkey
        #expect(hk.displayString == "⌥⇧Space")
        #expect(hk.keyEquivalent == " ")
    }

    @Test("PrismParsedCommand parses /fast, /web, /visual, /deep, /clip, and plain prompts cleanly")
    func prismCommandPrefixParsing() {
        let web = PrismParsedCommand.parse("/web melhor pneu 26 dirt jump")
        #expect(web.prefix == .webResearch)
        #expect(web.overrideChatMode == .web)
        #expect(web.overrideTier == .quickSummary)
        #expect(web.prompt == "melhor pneu 26 dirt jump")
        #expect(web.displayPrompt?.contains("Web") == true)
        #expect(!web.attachClipboard)

        let pesquisa = PrismParsedCommand.parse("/pesquisa swift 6.2 release notes")
        #expect(pesquisa.prefix == .webResearch)
        #expect(pesquisa.overrideChatMode == .web)
        #expect(pesquisa.overrideTier == .quickSummary)
        #expect(pesquisa.prompt == "swift 6.2 release notes")

        let visual = PrismParsedCommand.parse("/diagram fluxo de cache")
        #expect(visual.prefix == .visual)
        #expect(visual.overrideChatMode == .visual)
        #expect(visual.overrideTier == .visualCanvas)
        #expect(visual.prompt == "fluxo de cache")

        let deep = PrismParsedCommand.parse("/deep arquitetar sistema distribuido")
        #expect(deep.prefix == .deepAgent)
        #expect(deep.overrideChatMode == .deep)
        #expect(deep.overrideTier == .agentAction)
        #expect(deep.prompt == "arquitetar sistema distribuido")

        let fast = PrismParsedCommand.parse("/fast resumo curto")
        #expect(fast.prefix == .fast)
        #expect(fast.overrideChatMode == .fast)
        #expect(fast.overrideTier == .quickSummary)
        #expect(fast.prompt == "resumo curto")

        let clip = PrismParsedCommand.parse("/clip traduzir para ingles")
        #expect(clip.prefix == .clipboard)
        #expect(clip.attachClipboard)
        #expect(clip.overrideTier == nil)
        #expect(clip.prompt == "traduzir para ingles")

        let bareWeb = PrismParsedCommand.parse("/web")
        #expect(bareWeb.prefix == .webResearch)
        #expect(bareWeb.prompt.isEmpty)
        #expect(bareWeb.overrideChatMode == .web)

        let plain = PrismParsedCommand.parse("diferença entre actor e class em Swift")
        #expect(plain.prefix == .none)
        #expect(plain.overrideTier == nil)
        #expect(plain.overrideChatMode == nil)
        #expect(plain.prompt == "diferença entre actor e class em Swift")
        #expect(plain.displayPrompt == nil)
    }

    @Test("PrismWebSearchService parses DuckDuckGo HTML, unwraps uddg URLs, extracts readable prose, and formats prompt blocks")
    func prismWebSearchParsingAndPromptBlock() {
        let sampleDDG = """
        <div class="result">
          <a class="result__a" href="//duckduckgo.com/l/?uddg=https%3A%2F%2Fwww.swift.org%2Fblog%2Fswift-6.2-released%2F&amp;rut=abc">Swift 6.2 Released | Swift.org</a>
          <a class="result__snippet">Swift 6.2 introduces approachable concurrency and improved diagnostics.</a>
        </div>
        <div class="result">
          <a class="result__a" href="https://duckduckgo.com/y.js?ad_provider=bing">Sponsored Ad Result</a>
          <a class="result__snippet">Buy stuff</a>
        </div>
        <div class="result">
          <a class="result__a" href="//duckduckgo.com/l/?uddg=https%3A%2F%2Fdeveloper.apple.com%2Fdocumentation%2Fswift%2Fconcurrency&amp;rut=xyz">Concurrency &amp; Actors</a>
          <div class="result__snippet">Official Apple Developer guide to structured concurrency.</div>
        </div>
        """

        let sources = PrismWebSearchService.parseDuckDuckGoHTML(sampleDDG, limit: 5)
        #expect(sources.count == 2)
        #expect(sources[0].url == "https://www.swift.org/blog/swift-6.2-released/")
        #expect(sources[0].domain == "swift.org")
        #expect(sources[0].title == "Swift 6.2 Released | Swift.org")
        #expect(sources[0].snippet.contains("approachable concurrency"))
        #expect(sources[1].domain == "developer.apple.com")
        #expect(sources[1].title == "Concurrency & Actors")

        let samplePage = """
        <html><head><style>.x{color:red}</style><script>alert(1)</script></head>
        <body>
          <nav>Home | Docs | Login</nav>
          <article>
            <h1>Swift 6.2 Concurrency Overview</h1>
            <p>Swift 6.2 simplifies MainActor isolation defaults and makes async code much easier to adopt across macOS apps.</p>
            <p>Inline arrays and span types also deliver predictable zero-overhead performance in hot loops.</p>
          </article>
          <footer>Copyright 2026</footer>
        </body></html>
        """
        let prose = PrismWebSearchService.extractReadableText(fromHTML: samplePage, maxCharacters: 1200)
        #expect(prose.contains("MainActor isolation defaults"))
        #expect(!prose.contains("alert(1)"))
        #expect(!prose.contains("Copyright 2026"))

        let bundle = PrismWebSearchBundle(query: "swift 6.2", provider: "DuckDuckGo", sources: sources, elapsedMs: 320)
        let block = bundle.formattedPromptBlock()
        #expect(block.contains("LIVE WEB SEARCH RESULTS"))
        #expect(block.contains("[1] Swift 6.2 Released | Swift.org (swift.org)"))
        #expect(block.contains("https://www.swift.org/blog/swift-6.2-released/"))
    }

    @Test("PrismChatMode routes .web through fast local tier with live web search and .deep through L3 agent")
    func prismChatModeMapping() {
        #expect(PrismChatMode.fast.routingTier == .quickSummary)
        #expect(!PrismChatMode.fast.usesLiveWebSearch)
        #expect(PrismChatMode.web.routingTier == .quickSummary)
        #expect(PrismChatMode.web.usesLiveWebSearch)
        #expect(PrismChatMode.visual.routingTier == .visualCanvas)
        #expect(!PrismChatMode.visual.usesLiveWebSearch)
        #expect(PrismChatMode.deep.routingTier == .agentAction)
        #expect(PrismChatMode.allCases.map(\.shortcutHint) == ["⌘1", "⌘2", "⌘3", "⌘4"])
    }

    @Test("PrismPromptBuilder uses direct Quick Chat / Research prompts and omits empty SELECTED TEXT wrapper")
    func prismQuickChatPrompts() {
        let fastSystem = PrismPromptBuilder.systemPrompt(
            for: .quickSummary,
            hasUserInstruction: true,
            hasImage: false,
            hasSourceText: false
        )
        #expect(fastSystem.contains("Lead with the direct answer first"))
        #expect(!fastSystem.contains("Given selected text"))

        let researchSystem = PrismPromptBuilder.systemPrompt(
            for: .agentAction,
            hasUserInstruction: true,
            hasImage: false,
            hasSourceText: false
        )
        #expect(researchSystem.contains("Prism Research"))
        #expect(researchSystem.contains("web search"))

        let turn0 = PrismPromptBuilder.initialSourceUserTurn(
            selectedText: "",
            instruction: "Qual a diferença entre struct e class?",
            hasImage: false
        )
        #expect(turn0 == "Qual a diferença entre struct e class?")
        #expect(!turn0.contains("SELECTED TEXT"))

        let userPrompt = PrismPromptBuilder.userPrompt(
            selectedText: "",
            instruction: "Me dê um exemplo curto.",
            priorTurns: [(question: "O que é actor?", answer: "Um tipo de referência isolado.")],
            hasImage: false
        )
        #expect(userPrompt.contains("PRIOR CONVERSATION"))
        #expect(userPrompt.contains("Me dê um exemplo curto."))
        #expect(!userPrompt.contains("SELECTED TEXT"))
    }

    @MainActor
    @Test("PrismMiniApp registers ⌥⇧Space Quick Chat shortcut and menu action cleanly")
    func prismQuickChatShortcutRegistration() throws {
        let app = PrismMiniApp()
        let quickShortcut = try #require(
            app.additionalShortcuts.first(where: { $0.id == PrismMiniApp.quickChatActionID })
        )
        #expect(quickShortcut.defaultHotkey == PrismMiniApp.quickChatHotkey)

        let quickMenu = try #require(
            app.menuActions.first(where: { $0.id == PrismMiniApp.quickChatActionID })
        )
        #expect(quickMenu.shortcutHint == "⌥⇧Space")
    }

    @Test("HotkeyDescriptor formats ANSI punctuation and arrow keys cleanly without Key(N) fallback")
    func punctuationHotkeyFormatting() {
        let slash = HotkeyDescriptor(keyCode: 44, carbonModifiers: 2560)
        #expect(slash.displayString == "⌥⇧/")
        #expect(slash.keyEquivalent == "/")

        let period = HotkeyDescriptor(keyCode: 47, carbonModifiers: 768)
        #expect(period.displayString == "⇧⌘.")
        #expect(period.keyEquivalent == ".")

        let grave = HotkeyDescriptor(keyCode: 50, carbonModifiers: 2304)
        #expect(grave.displayString == "⌥⌘`")
        #expect(grave.keyEquivalent == "`")
    }

    @MainActor
    @Test("MiniAppRegistry.conflictingActionTitle detects collisions across system and secondary shortcuts")
    func registryConflictDetection() {
        let suiteName = "minibox.conflict.test.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName) ?? .standard
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let registry = MiniAppRegistry(defaults: defaults, registerSystemHotkeys: false)
        registry.registerSystemShortcut(
            MiniAppShortcutAction(
                id: MiniBoxCommandSearch.openPaletteActionID,
                title: "Command Palette",
                symbolName: "magnifyingglass",
                defaultHotkey: .cmdShiftK
            ) {}
        )
        registry.register(PrismMiniApp())

        #expect(registry.conflictingActionTitle(for: .cmdShiftK, excluding: PrismMiniApp.quickChatActionID) == "Command Palette")
        #expect(registry.conflictingActionTitle(for: PrismMiniApp.quickChatHotkey, excluding: PrismMiniApp.quickChatActionID) == nil)
        #expect(registry.conflictingActionTitle(for: PrismMiniApp.spatialStageHotkey, excluding: PrismMiniApp.quickChatActionID) == "Spatial Stage (3D) — Selected Text")
    }
}
