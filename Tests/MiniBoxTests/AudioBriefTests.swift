import Carbon.HIToolbox
import Foundation
import MiniBoxCore
import PrismTool
import Testing

@Suite("Unified Prism & AudioBrief Tests")
struct AudioBriefTests {

    @Test("Unified PrismMiniApp satisfies MiniBox contract invariants and exposes AudioBrief shortcuts")
    @MainActor
    func contractValidation() throws {
        let suiteName = "com.tiago.minibox.prism.audiobrief.contract.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let app = PrismMiniApp(audioConfig: AudioBriefConfigStore(defaults: defaults))
        let violations = MiniAppContractValidator.validate([app])
        #expect(violations.isEmpty, "Violations: \(violations)")

        #expect(app.id == "prism")
        #expect(app.name == "Prism")
        #expect(app.symbolName == "diamond.fill")
        #expect(app.category == .text)
        #expect(app.tagline.count <= 160)
        #expect(app.defaultHotkey == HotkeyDescriptor(
            keyCode: UInt32(kVK_ANSI_E),
            carbonModifiers: UInt32(cmdKey | shiftKey)
        ))

        let audioBriefShortcut = try #require(
            app.additionalShortcuts.first(where: { $0.id == PrismMiniApp.audioBriefActionID })
        )
        #expect(audioBriefShortcut.id == "prism.audiobrief")
        #expect(audioBriefShortcut.defaultHotkey == HotkeyDescriptor(
            keyCode: UInt32(kVK_ANSI_L),
            carbonModifiers: UInt32(cmdKey | shiftKey)
        ))

        let toggleShortcut = try #require(
            app.additionalShortcuts.first(where: { $0.id == PrismMiniApp.audioToggleActionID })
        )
        #expect(toggleShortcut.id == "prism.audiobrief.toggle")
        #expect(toggleShortcut.symbolName == "playpause.fill")
        #expect(toggleShortcut.defaultHotkey == nil)

        let clipboardShortcut = try #require(
            app.additionalShortcuts.first(where: { $0.id == PrismMiniApp.clipboardActionID })
        )
        #expect(clipboardShortcut.defaultHotkey == HotkeyDescriptor(
            keyCode: UInt32(kVK_ANSI_E),
            carbonModifiers: UInt32(controlKey | shiftKey)
        ))

        let historyShortcut = try #require(
            app.additionalShortcuts.first(where: { $0.id == PrismMiniApp.reopenHistoryActionID })
        )
        #expect(historyShortcut.defaultHotkey == nil)

        #expect(app.makeMainView() != nil)
        #expect(app.makeSettingsView() != nil)
    }

    @Test("AudioBriefSanitizer strips think blocks, markdown formatting, code, headers, and URLs cleanly")
    func sanitizerCleansSpeechText() {
        let messy = """
        <think>
        Let me summarize this carefully for audio output.
        </think>
        ## Deployment Incident
        **TL;DR:** The `checkout-worker` service spiked to *2.1 seconds* latency.
        - Root cause was `max_idle` set to 4 instead of 32 (see [incident doc](https://internal.example.com/inc/42)).
        - Full metrics are at https://grafana.example.com/d/abc123?from=now-6h and www.status.example.com.
        ```swift
        let maxIdle = 32
        ```
        - **Next step:** Ship the canary gate before Friday.
        """

        let cleaned = AudioBriefSanitizer.cleanForSpeech(messy)

        #expect(!cleaned.contains("<think>"))
        #expect(!cleaned.contains("</think>"))
        #expect(!cleaned.contains("Let me summarize"))
        #expect(!cleaned.contains("**"))
        #expect(!cleaned.contains("`"))
        #expect(!cleaned.contains("##"))
        #expect(!cleaned.contains("https://"))
        #expect(!cleaned.contains("www.status.example.com"))
        #expect(!cleaned.contains("```"))
        #expect(cleaned.contains("Deployment Incident"))
        #expect(cleaned.contains("checkout-worker"))
        #expect(cleaned.contains("incident doc"))
        #expect(cleaned.contains("Next step:"))
    }

    @Test("AudioBriefSanitizer strips leading robot prefixes and unclosed think tags")
    func sanitizerStripsRobotPrefixesAndUnclosedThink() {
        let prefixed = "TL;DR: We rolled back the migration and latency is normal again."
        let cleanedPrefix = AudioBriefSanitizer.cleanForSpeech(prefixed)
        #expect(cleanedPrefix == "We rolled back the migration and latency is normal again.")

        let unclosed = "Latency recovered quickly.<think>still reasoning without closing tag"
        let cleanedUnclosed = AudioBriefSanitizer.cleanForSpeech(unclosed)
        #expect(cleanedUnclosed == "Latency recovered quickly.")
    }

    @Test("AudioBriefLanguageDetector accurately detects Portuguese (pt-BR) vs English (en-US)")
    func languageDetectionWorksForPortugueseAndEnglish() {
        let portugueseText = """
        A atualização do servidor foi concluída nesta manhã com redução de quarenta por cento no tempo de resposta. Não houve impacto para os clientes durante a migração.
        """
        let englishText = """
        The server upgrade completed this morning with a forty percent reduction in response latency. There was zero customer impact during the migration window.
        """

        let ptCode = AudioBriefLanguageDetector.detectLanguageCode(for: portugueseText)
        let enCode = AudioBriefLanguageDetector.detectLanguageCode(for: englishText)

        #expect(ptCode == "pt-BR")
        #expect(enCode == "en-US")
        #expect(AudioBriefLanguageDetector.displayBadge(for: ptCode) == "PT-BR")
        #expect(AudioBriefLanguageDetector.displayBadge(for: enCode) == "EN")
    }

    @Test("AudioBriefConfigStore persists scoped preferences and caps history at 10 records")
    @MainActor
    func configStorePersistenceAndHistoryCap() throws {
        let suiteName = "com.tiago.minibox.audiobrief.store.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let store = AudioBriefConfigStore(defaults: defaults)
        store.endpointURL = "http://127.0.0.1:9001/v1"
        store.voiceIdentifier = "com.apple.voice.enhanced.pt-BR.Luciana"
        store.rate = 0.58
        store.targetSeconds = 45

        for idx in 1...12 {
            store.recordBriefing(AudioBriefRecord(
                sourceAppName: "App \(idx)",
                originalText: "Original text \(idx)",
                script: "Spoken script number \(idx).",
                languageCode: "en-US",
                estimatedSeconds: 25
            ))
        }

        // Verify UserDefaults keys follow Rule R06 (`minibox.audiobrief.*`)
        #expect(defaults.string(forKey: "minibox.audiobrief.endpointURL") == "http://127.0.0.1:9001/v1")
        #expect(defaults.string(forKey: "minibox.audiobrief.voiceIdentifier") == "com.apple.voice.enhanced.pt-BR.Luciana")
        #expect(defaults.integer(forKey: "minibox.audiobrief.targetSeconds") == 45)

        let reloaded = AudioBriefConfigStore(defaults: defaults)
        #expect(reloaded.endpointURL == "http://127.0.0.1:9001/v1")
        #expect(reloaded.voiceIdentifier == "com.apple.voice.enhanced.pt-BR.Luciana")
        #expect(abs(reloaded.rate - 0.58) < 0.001)
        #expect(reloaded.targetSeconds == 45)
        #expect(reloaded.history.count == 10)
        #expect(reloaded.history.first?.sourceAppName == "App 12")
    }

    @Test("AudioBriefGenerator fallback produces clean trimmed spoken excerpt")
    func fallbackBriefingProducesCleanExcerpt() {
        let longText = (1...140).map { "word\($0)" }.joined(separator: " ") + " https://example.com/drop"
        let result = AudioBriefGenerator.shared.makeFallbackBriefing(from: longText, targetSeconds: 30)

        #expect(result.usedFallback)
        #expect(!result.script.contains("https://"))
        let wordCount = result.script.split(whereSeparator: { $0.isWhitespace }).count
        #expect(wordCount <= 96)
        #expect(result.estimatedSeconds > 0)
    }

    @Test("AudioBriefLanguageMode resolves Auto, forced PT-BR, and forced EN-US and guides prompt translation")
    func languageModeAndPromptBuilder() {
        let englishText = "The server upgrade completed this morning with forty percent lower latency."
        let portugueseText = "A atualização do servidor foi concluída nesta manhã com quarenta por cento menos latência."

        #expect(AudioBriefLanguageMode.auto.resolveLanguageCode(for: englishText) == "en-US")
        #expect(AudioBriefLanguageMode.auto.resolveLanguageCode(for: portugueseText) == "pt-BR")
        #expect(AudioBriefLanguageMode.portugueseBR.resolveLanguageCode(for: englishText) == "pt-BR")
        #expect(AudioBriefLanguageMode.englishUS.resolveLanguageCode(for: portugueseText) == "en-US")

        let ptPrompt = AudioBriefPromptBuilder.systemPrompt(
            targetSeconds: 30,
            languageCode: "pt-BR",
            languageMode: .portugueseBR
        )
        #expect(ptPrompt.contains("português do Brasil (PT-BR)"))
        #expect(ptPrompt.contains("mesmo que o texto original esteja em inglês"))
        #expect(!ptPrompt.contains("You are AudioBrief"))

        let ptUser = AudioBriefPromptBuilder.userPrompt(
            for: englishText,
            languageCode: "pt-BR",
            languageMode: .portugueseBR
        )
        #expect(ptUser.contains("100% em português do Brasil (PT-BR)"))

        #expect(AudioBriefPromptBuilder.hasEnglishDrift(
            in: "A versão quatro ponto um finally lets the agent finish conversations properly. It adds a numbered inbox to prevent lost replies."
        ))
        #expect(!AudioBriefPromptBuilder.hasEnglishDrift(
            in: "A versão quatro ponto um finalmente permite que o agente conclua conversas de forma confiável com caixa de respostas numerada."
        ))

        let enPrompt = AudioBriefPromptBuilder.systemPrompt(
            targetSeconds: 30,
            languageCode: "en-US",
            languageMode: .englishUS
        )
        #expect(enPrompt.contains("American English (en-US)"))
        #expect(enPrompt.contains("even if the source text is in Portuguese"))
    }

    @Test("AudioBriefConfigStore persists voice provider, language mode, and independent PT-BR / EN-US voices")
    @MainActor
    func perLanguageNeuralVoiceConfigPersistence() throws {
        let suiteName = "com.tiago.minibox.audiobrief.voices.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let store = AudioBriefConfigStore(defaults: defaults)
        // Defaults should use Edge Neural house voices from animated-tour
        #expect(store.voiceProvider == .edgeNeural)
        #expect(store.languageMode == .auto)
        #expect(store.resolvedVoiceID(for: "pt-BR") == "pt-BR-ThalitaMultilingualNeural")
        #expect(store.resolvedVoiceID(for: "en-US") == "en-US-AndrewMultilingualNeural")

        // Customize independent PT-BR & EN-US voices across providers
        store.voiceProvider = .edgeNeural
        store.languageMode = .portugueseBR
        store.edgeVoicePTBR = "pt-BR-AntonioNeural"
        store.edgeVoiceENUS = "en-US-AvaMultilingualNeural"
        store.openAIVoicePTBR = "marin"
        store.openAIVoiceENUS = "cedar"
        store.openAIModel = "tts-1"

        #expect(defaults.string(forKey: AudioBriefDefaultsKey.voiceProvider) == "edge_neural")
        #expect(defaults.string(forKey: AudioBriefDefaultsKey.languageMode) == "pt-BR")
        #expect(defaults.string(forKey: AudioBriefDefaultsKey.edgeVoicePTBR) == "pt-BR-AntonioNeural")
        #expect(defaults.string(forKey: AudioBriefDefaultsKey.edgeVoiceENUS) == "en-US-AvaMultilingualNeural")

        let reloaded = AudioBriefConfigStore(defaults: defaults)
        #expect(reloaded.voiceProvider == .edgeNeural)
        #expect(reloaded.languageMode == .portugueseBR)
        #expect(reloaded.resolvedVoiceID(for: "pt-BR", provider: .edgeNeural) == "pt-BR-AntonioNeural")
        #expect(reloaded.resolvedVoiceID(for: "en-US", provider: .edgeNeural) == "en-US-AvaMultilingualNeural")
        #expect(reloaded.resolvedVoiceID(for: "pt-BR", provider: .openAI) == "marin")
        #expect(reloaded.resolvedVoiceID(for: "en-US", provider: .openAI) == "cedar")
        #expect(reloaded.openAIModel == "tts-1")
    }

    @Test("HUD speed replays the existing script and leaves another narration alone")
    @MainActor
    func hudReplayRespectsPlaybackOwner() throws {
        let suite = "com.tiago.minibox.hud.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let config = AudioBriefConfigStore(defaults: defaults)
        config.voiceProvider = .macOSNative
        let engine = SpeechEngine()
        defer { engine.stop() }
        let controller = AudioBriefPlayerHUDController(speechEngine: engine, config: config)
        controller.hudState.record = AudioBriefRecord(sourceAppName: "Tests", originalText: "Original",
                                                      script: "Resumo", languageCode: "pt-BR", estimatedSeconds: 1)
        controller.cycleSpeed()
        #expect(engine.activeOwnerID == "audiobrief" && engine.currentText == "Resumo")
        #expect(engine.currentLanguage == "pt-BR" && engine.rate == config.rate)
        #expect(config.history.isEmpty)
        engine.speak(text: "Outra", language: "en-US", config: config, ownerID: "prism.card.test")
        let rate = engine.rate
        controller.cycleSpeed()
        controller.stopPlayback()
        #expect(engine.activeOwnerID == "prism.card.test" && engine.currentText == "Outra" && engine.rate == rate)
    }

    @Test("AudioBriefStorage saves MP3 audio data cleanly and attaches path to history record")
    @MainActor
    func audioFileStorageAndRecordAttachment() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("minibox-audiobrief-mp3-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let fakeMP3 = Data([0x49, 0x44, 0x33, 0x03, 0x00, 0x00, 0x00, 0x01, 0xFF, 0xFB])
        let savedURL = try #require(
            AudioBriefStorage.saveAudioData(fakeMP3, languageCode: "pt-BR", ext: "mp3", directory: tempDir)
        )
        #expect(savedURL.pathExtension == "mp3")
        #expect(savedURL.lastPathComponent.contains("ptbr"))
        #expect(try Data(contentsOf: savedURL) == fakeMP3)

        let suiteName = "com.tiago.minibox.audiobrief.attach.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let store = AudioBriefConfigStore(defaults: defaults)
        let record = AudioBriefRecord(
            sourceAppName: "Slack",
            originalText: "Texto longo de teste",
            script: "Resumo curto em áudio.",
            languageCode: "pt-BR",
            estimatedSeconds: 12
        )
        store.recordBriefing(record)
        store.attachAudioFile(savedURL, toRecordID: record.id)

        let reloaded = AudioBriefConfigStore(defaults: defaults)
        #expect(reloaded.history.first?.audioFilePath == savedURL.path)
        #expect(reloaded.history.first?.audioFileURL == savedURL)
    }

    // MARK: - Scalable Prism Session Store, Per-Item Memory & System Context Tests

    @Test("PrismSessionStore persists 2-tier index + lazy session JSON + external PNG, searches, pins, deletes, and records AudioBriefs")
    @MainActor
    func sessionStoreTwoTierPersistenceAndOperations() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("minibox-prism-store-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let suiteName = "com.tiago.minibox.prism.store.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let store = PrismSessionStore(rootDirectory: tempDir, defaults: defaults)

        let systemPreset = PrismSystemContext.builtInPresets[0]
        let memoryA = PrismItemMemory(
            summary: "Checkout latency caused by pool cap",
            notes: ["Raise max_idle from 4 to 32", "Ship canary before Friday"]
        )
        let sessionA = PrismSessionRecord(
            title: "Checkout Latency Postmortem",
            sourceAppName: "Slack",
            captureMethod: "Accessibility",
            sourceText: "Incident log for checkout-worker spike.",
            turns: [
                PrismStoredTurn(
                    prompt: nil,
                    markdown: "**TL;DR:** Pool cap caused p99 spike.",
                    metrics: "240ms",
                    tier: .quickSummary
                )
            ],
            memory: memoryA,
            systemContext: systemPreset,
            createdAt: Date().addingTimeInterval(-120),
            updatedAt: Date().addingTimeInterval(-60)
        )

        let fakePNG = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0x01, 0x02])
        let sessionB = PrismSessionRecord(
            title: "Architecture Screenshot",
            sourceAppName: "SnapShot",
            captureMethod: "SnapShot Vision",
            sourceText: "",
            imagePixelWidth: 1280,
            imagePixelHeight: 720,
            turns: [
                PrismStoredTurn(
                    prompt: "Explain diagram",
                    markdown: "**TL;DR:** Edge gateway fans out to 3 workers.",
                    tier: .quickSummary
                )
            ],
            createdAt: Date().addingTimeInterval(-30),
            updatedAt: Date()
        )

        store.saveSession(sessionA)
        store.saveSession(sessionB, imagePNGData: fakePNG)

        // Verify 2-tier disk layout: index.json + sessions/<id>.json + images/<id>.png
        let fm = FileManager.default
        #expect(fm.fileExists(atPath: tempDir.appendingPathComponent("index.json").path))
        #expect(fm.fileExists(atPath: tempDir.appendingPathComponent("sessions/\(sessionA.id.uuidString).json").path))
        #expect(fm.fileExists(atPath: tempDir.appendingPathComponent("sessions/\(sessionB.id.uuidString).json").path))
        #expect(fm.fileExists(atPath: tempDir.appendingPathComponent("images/\(sessionB.id.uuidString).png").path))

        // Reload fresh store from disk to verify index + lazy loading
        let reloaded = PrismSessionStore(rootDirectory: tempDir, defaults: defaults)
        #expect(reloaded.index.count == 2)

        let loadedB = try #require(reloaded.loadSession(id: sessionB.id))
        #expect(loadedB.record.title == "Architecture Screenshot")
        #expect(loadedB.record.imageFileName == "\(sessionB.id.uuidString).png")
        #expect(loadedB.imagePNGData == fakePNG)

        let loadedA = try #require(reloaded.loadSession(id: sessionA.id))
        #expect(loadedA.record.memory.summary == "Checkout latency caused by pool cap")
        #expect(loadedA.record.memory.notes.count == 2)
        #expect(loadedA.record.systemContext?.id == systemPreset.id)

        // Search via filteredIndex(query:) across title, app, memory summary, and system context
        #expect(reloaded.filteredIndex(query: "pool cap").map(\.id) == [sessionA.id])
        #expect(reloaded.filteredIndex(query: "Staff Engineer").map(\.id) == [sessionA.id])
        #expect(reloaded.filteredIndex(query: "SnapShot").map(\.id) == [sessionB.id])
        #expect(reloaded.filteredIndex(query: "").count == 2)

        // Pin sessionA so it sorts above newer sessionB
        reloaded.togglePin(id: sessionA.id)
        #expect(reloaded.sortedIndex.first?.id == sessionA.id)
        #expect(reloaded.sortedIndex.first?.isPinned == true)

        // Standalone AudioBrief recording + MP3 attachment
        let audioFileURL = tempDir.appendingPathComponent("brief.mp3")
        try Data([0x49, 0x44, 0x33]).write(to: audioFileURL)

        let audioSession = reloaded.recordAudioBriefSession(
            originalText: "Long engineering update about Q4 roadmap.",
            sourceAppName: "Chrome",
            spokenScript: "Q4 roadmap focuses on latency and reliability.",
            audioFilePath: nil,
            languageBadge: "EN"
        )
        reloaded.attachAudioFile(audioFileURL, toSessionID: audioSession.id)

        let audioSummary = try #require(reloaded.index.first(where: { $0.id == audioSession.id }))
        #expect(audioSummary.audioFilePath == audioFileURL.path)
        #expect(audioSummary.audioFileURL == audioFileURL)
        #expect(audioSummary.memorySummary == "Q4 roadmap focuses on latency and reliability.")

        // Delete sessionB cleans up both index and files on disk
        reloaded.deleteSession(id: sessionB.id)
        #expect(reloaded.index.contains(where: { $0.id == sessionB.id }) == false)
        #expect(!fm.fileExists(atPath: tempDir.appendingPathComponent("sessions/\(sessionB.id.uuidString).json").path))
        #expect(!fm.fileExists(atPath: tempDir.appendingPathComponent("images/\(sessionB.id.uuidString).png").path))

        // Clear unpinned preserves pinned sessionA and removes unpinned audioSession
        reloaded.clearUnpinned()
        #expect(reloaded.index.map(\.id) == [sessionA.id])
        #expect(!fm.fileExists(atPath: tempDir.appendingPathComponent("sessions/\(audioSession.id.uuidString).json").path))
    }

    @Test("PrismItemMemory promptBlock formats cleanly and PrismPromptBuilder injects both itemMemoryBlock and customSystemContext")
    func itemMemoryAndSystemContextPromptInjection() throws {
        let emptyMemory = PrismItemMemory(summary: "   ", notes: ["", "  "])
        #expect(emptyMemory.isEmpty)
        #expect(emptyMemory.noteCount == 0)
        #expect(emptyMemory.promptBlock() == nil)

        let memory = PrismItemMemory(
            summary: "Evaluating local Qwen4 vs Codex for Prism L1",
            notes: [
                "  Splash local achieves <350ms TTFT  ",
                "",
                "Keep L1 read-only for prompt-injection safety"
            ]
        )
        #expect(!memory.isEmpty)
        #expect(memory.noteCount == 3)

        let memoryBlock = try #require(memory.promptBlock())
        #expect(memoryBlock.contains("Summary: Evaluating local Qwen4 vs Codex for Prism L1"))
        #expect(memoryBlock.contains("Remembered facts & decisions:"))
        #expect(memoryBlock.contains("- Splash local achieves <350ms TTFT"))
        #expect(memoryBlock.contains("- Keep L1 read-only for prompt-injection safety"))

        let customSystem = "Act as a skeptical distributed systems reviewer. Highlight failure modes."
        let defaultSysPrompt = PrismPromptBuilder.systemPrompt(
            for: .quickSummary,
            hasUserInstruction: false,
            customSystemContext: customSystem
        )
        #expect(defaultSysPrompt.contains("LOADED SYSTEM CONTEXT"))
        #expect(defaultSysPrompt.contains(customSystem))

        let followUpSysPrompt = PrismPromptBuilder.systemPrompt(
            for: .quickSummary,
            hasUserInstruction: true,
            customSystemContext: customSystem
        )
        #expect(followUpSysPrompt.contains("LOADED SYSTEM CONTEXT"))
        #expect(followUpSysPrompt.contains(customSystem))

        let userPrompt = PrismPromptBuilder.userPrompt(
            selectedText: "Service A calls Service B over gRPC.",
            instruction: "What breaks first under packet loss?",
            priorTurns: [(question: "Summarize", answer: "gRPC sync call between A and B.")],
            itemMemoryBlock: memoryBlock
        )
        #expect(userPrompt.contains("PERSISTENT MEMORY FOR THIS ITEM:"))
        #expect(userPrompt.contains("Evaluating local Qwen4 vs Codex for Prism L1"))
        #expect(userPrompt.contains("Splash local achieves <350ms TTFT"))
        #expect(userPrompt.contains("PRIOR CONVERSATION:"))
        #expect(userPrompt.contains("USER REQUEST:"))
    }

    @Test("PrismSystemContext.loadFromFile loads markdown files cleanly and enforces truncation cap")
    func systemContextFileLoaderAndTruncationCap() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("minibox-prism-sysctx-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        // 1. Standard markdown context file
        let smallURL = tempDir.appendingPathComponent("CLAUDE.md")
        let smallBody = "\n# Project Rules\n- Always prefer Swift 6 strict concurrency.\n"
        try smallBody.write(to: smallURL, atomically: true, encoding: .utf8)

        let smallContext = try PrismSystemContext.loadFromFile(url: smallURL)
        #expect(smallContext.id == "file:\(smallURL.path)")
        #expect(smallContext.name == "CLAUDE.md")
        #expect(smallContext.shortLabel == "CLAUDE.md")
        #expect(smallContext.sourceFilePath == smallURL.path)
        #expect(smallContext.isFileBacked)
        #expect(smallContext.instructions == "# Project Rules\n- Always prefer Swift 6 strict concurrency.")
        #expect(!smallContext.instructions.contains("[truncated for lightweight context]"))

        // 2. Oversized markdown file exceeding maxLoadedFileCharacters (16,000)
        let largeURL = tempDir.appendingPathComponent("SPEC.md")
        let oversizedContent = String(repeating: "A", count: PrismSystemContext.maxLoadedFileCharacters + 2_500)
        try oversizedContent.write(to: largeURL, atomically: true, encoding: .utf8)

        let largeContext = try PrismSystemContext.loadFromFile(url: largeURL)
        #expect(largeContext.name == "SPEC.md")
        #expect(largeContext.isFileBacked)
        #expect(largeContext.instructions.hasSuffix("[truncated for lightweight context]"))
        #expect(largeContext.instructions.count < oversizedContent.count)
        #expect(largeContext.instructions.hasPrefix(String(repeating: "A", count: 100)))
    }
}
