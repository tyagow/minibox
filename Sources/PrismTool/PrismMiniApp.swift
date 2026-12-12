import AppKit
import Carbon.HIToolbox
import MiniBoxCore
import SwiftUI

/// Where smart-ingested content (selection / clipboard / YouTube) is presented.
enum PrismPresentationTarget: Equatable {
    case card
    case stage(PrismStageLayoutMode?)
}

@MainActor
public final class PrismMiniApp: MiniApp {
    public static let clipboardActionID = "prism.clipboard"
    public static let sendToTickerActionID = "prism.send-to-ticker"
    public static let audioBriefActionID = "prism.audiobrief"
    public static let audioToggleActionID = "prism.audiobrief.toggle"
    public static let reopenHistoryActionID = "prism.history"
    public static let spatialStageActionID = "prism.spatial-stage"
    public static let toggleVisibilityActionID = "prism.toggle-visibility"
    public static let quickChatActionID = "prism.quick-chat"
    public static let voiceChatActionID = "prism.voice-chat"
    /// ⌥⇧Space — Prism Quick Chat (opens an empty, immediately focused AI chat & web research card from anywhere).
    public static let quickChatHotkey = HotkeyDescriptor(
        keyCode: UInt32(kVK_Space),
        carbonModifiers: UInt32(optionKey | shiftKey)
    )
    /// ⌥⇧V — Direct Voice Chat with Prism (opens Quick Chat already listening to your microphone).
    public static let voiceChatHotkey = HotkeyDescriptor(
        keyCode: UInt32(kVK_ANSI_V),
        carbonModifiers: UInt32(optionKey | shiftKey)
    )
    /// ⌥⇧E — Prism Spatial Stage (never collides with ⌘⇧E card, ⌃⇧E clipboard, ⌃⇧T ticker, ⌘⇧L audio, ⌥⌘E toggle, ⌥⇧Space chat).
    public static let spatialStageHotkey = HotkeyDescriptor(
        keyCode: UInt32(kVK_ANSI_E),
        carbonModifiers: UInt32(optionKey | shiftKey)
    )
    /// ⌥⌘E — Toggle Prism window visibility (hide / show active Prism Card or Spatial Stage without losing the session).
    public static let toggleVisibilityHotkey = HotkeyDescriptor(
        keyCode: UInt32(kVK_ANSI_E),
        carbonModifiers: UInt32(optionKey | cmdKey)
    )
    public static let tickerTTLDefaultsKey = "minibox.prism.tickerStreamTTLMinutes"
    public static let defaultTickerTTLMinutes = 45

    public let id = "prism"
    public let name = "Prism"
    public let tagline = "Interactive AI studio: instant summary card, Vision, De-Slop, 30s neural Audio Briefs & per-item memory."
    public let symbolName = "diamond.fill"
    /// Prism's own signature accent (Electric Indigo) — expresses its own identity while converging on MiniBoxContainer.
    public let accentColor = Color(red: 0.36, green: 0.44, blue: 0.96)
    public let category: MiniAppCategory = .text
    public let defaultHotkey: HotkeyDescriptor? = HotkeyDescriptor(
        keyCode: UInt32(kVK_ANSI_E),
        carbonModifiers: UInt32(cmdKey | shiftKey)
    )
    /// Global shortcut ⌘⇧E opens the floating Prism Card directly instead of popping a duplicate standalone window.
    public let supportsStandaloneWindow = false

    public let audioConfig: AudioBriefConfigStore
    public let speechEngine: SpeechEngine
    public let audioHUDController: AudioBriefPlayerHUDController
    /// Prism Spatial Stage — multi-window 3D glass briefing over the live desktop (⌥⇧E).
    public let stageController: PrismStageController

    private let cardController = PrismFloatingCardController()
    private var pendingAudioSessionID: UUID?
    private var audioRecordSessionMap: [UUID: UUID] = [:]
    private var launchToken: UInt64 = 0

    public private(set) var lastHandledImage: IngestedText?
    public private(set) var lastHandledImageInstruction: String?

    public init(
        audioConfig: AudioBriefConfigStore = .shared
    ) {
        self.audioConfig = audioConfig
        let engine = SpeechEngine()
        self.speechEngine = engine
        self.audioHUDController = AudioBriefPlayerHUDController(
            speechEngine: engine,
            config: audioConfig
        )
        self.stageController = PrismStageController(
            speechEngine: engine,
            audioConfig: audioConfig
        )

        _ = PrismConfigStore.shared
        _ = PrismSessionStore.shared
        _ = PrismWorkspaceStore.shared

        cardController.onTriggerAudioBrief = { [weak self] text, source, sessionID in
            self?.briefText(text, source: source, sessionID: sessionID)
        }

        // Bidirectional zero-loss handoff: Prism Card ⇄ Spatial Stage share the same live session.
        cardController.onRequestSpatialStage = { [weak self] session in
            self?.stageController.present(session: session)
        }
        cardController.onResolveLiveSession = { [weak self] id in
            guard let self, self.stageController.activeSessionID == id else { return nil }
            return self.stageController.surrenderActiveSession()
        }
        stageController.onExpandToFullCard = { [weak self] session, showVisual, _ in
            self?.cardController.presentAdopted(session: session, showVisual: showVisual)
        }
        stageController.onDismissed = { [weak self] in
            self?.launchToken &+= 1
        }

        audioHUDController.onBriefRecorded = { [weak self] record in
            guard let self else { return }
            if let existingSessionID = self.pendingAudioSessionID {
                self.audioRecordSessionMap[record.id] = existingSessionID
            } else {
                let saved = PrismSessionStore.shared.recordAudioBriefSession(
                    originalText: record.originalText,
                    sourceAppName: record.sourceAppName,
                    spokenScript: record.script,
                    audioFilePath: record.audioFilePath,
                    languageBadge: record.languageBadge
                )
                self.audioRecordSessionMap[record.id] = saved.id
            }
        }

        audioHUDController.onBriefAudioSaved = { [weak self] record, url in
            guard let self else { return }
            if let sessionID = self.audioRecordSessionMap[record.id] ?? self.pendingAudioSessionID {
                PrismSessionStore.shared.attachAudioFile(url, toSessionID: sessionID)
            }
        }

        MiniBoxHandoff.shared.onImageForAnalysis = { [weak self] payload in
            self?.analyzeImage(payload)
        }

        MiniBoxHandoff.shared.onTextForPrism = { [weak self] entity in
            let text = entity.combinedText
            guard !text.isEmpty else { return }
            self?.presentCard(for: text, source: entity.sourceName)
        }

        MiniBoxHandoff.shared.onTextForAudioBrief = { [weak self] entity in
            let text = entity.combinedText
            guard !text.isEmpty else { return }
            self?.briefText(text, source: entity.sourceName)
        }

        MiniBoxHandoff.shared.onOpenQuickChatWithContext = { [weak self] prompt, title, workspacePath in
            guard let self else { return }
            let cleanedTitle: String? = {
                guard let raw = title?
                    .replacingOccurrences(of: "\n", with: " ")
                    .trimmingCharacters(in: .whitespacesAndNewlines),
                      !raw.isEmpty else { return nil }
                if raw.count > 76 {
                    return String(raw.prefix(74)).trimmingCharacters(in: .whitespaces) + "…"
                }
                return raw
            }()
            // Security (P1): Only use an explicit trusted workspacePath, the user's configured active app folder,
            // or the user's own pinned project — never let untrusted Ticker card text auto-execute shell tools.
            let targetWorkspace: String? = {
                if let explicit = workspacePath, PrismWorkspaceStore.validateDirectory(explicit) != nil {
                    return explicit
                }
                if let appWorkspace = MiniBoxAppContextStore.shared.activeDefaultWorkspacePath,
                   PrismWorkspaceStore.validateDirectory(appWorkspace) != nil {
                    return appWorkspace
                }
                return PrismWorkspaceStore.shared.savedProjects.first?.path
            }()
            self.openQuickChat(
                initialPrompt: prompt,
                mode: .fast,
                displayPrompt: cleanedTitle.map { "⚡ \($0)" },
                workspacePath: targetWorkspace,
                sessionTitle: cleanedTitle,
                preferPiFullPower: true,
                autoRun: false
            )
        }

        MiniBoxHandoff.shared.onOpenQuickChatVoice = { [weak self] in
            self?.openQuickChatWithVoice()
        }

        MiniBoxHandoff.shared.registerEntityAction(
            MiniBoxEntityAction(
                id: "prism.open",
                targetAppID: "prism",
                title: "Ask Prism",
                symbolName: "diamond.fill",
                acceptedKinds: [.text, .link]
            ) { [weak self] entity in
                let text = entity.combinedText
                guard !text.isEmpty else { return }
                self?.presentCard(for: text, source: entity.sourceName)
            }
        )

        MiniBoxHandoff.shared.registerEntityAction(
            MiniBoxEntityAction(
                id: "prism.vision",
                targetAppID: "prism",
                title: "Ask Prism Vision",
                symbolName: "sparkles",
                acceptedKinds: [.image]
            ) { [weak self] entity in
                guard let png = entity.pngData, !png.isEmpty else { return }
                self?.analyzeImage(
                    ImageHandoffPayload(
                        pngData: png,
                        pixelWidth: entity.pixelWidth ?? 0,
                        pixelHeight: entity.pixelHeight ?? 0,
                        sourceName: entity.sourceName
                    )
                )
            }
        )

        MiniBoxHandoff.shared.registerEntityAction(
            MiniBoxEntityAction(
                id: "prism.audiobrief",
                targetAppID: "prism",
                title: "Listen (Audio Brief)",
                symbolName: "waveform",
                acceptedKinds: [.text, .link]
            ) { [weak self] entity in
                let text = entity.combinedText
                guard !text.isEmpty else { return }
                self?.briefText(text, source: entity.sourceName)
            }
        )

        MiniBoxHandoff.shared.registerEntityAction(
            MiniBoxEntityAction(
                id: "prism.stage",
                targetAppID: "prism",
                title: "Spatial Stage (3D)",
                symbolName: "cube.transparent",
                acceptedKinds: [.text, .link, .image]
            ) { [weak self] entity in
                guard let self else { return }
                if let png = entity.pngData, !png.isEmpty {
                    self.presentSpatialStage(
                        image: ImageHandoffPayload(
                            pngData: png,
                            pixelWidth: entity.pixelWidth ?? 0,
                            pixelHeight: entity.pixelHeight ?? 0,
                            sourceName: entity.sourceName
                        )
                    )
                    return
                }
                let text = entity.combinedText
                guard !text.isEmpty else { return }
                self.presentSpatialStage(text: text, source: entity.sourceName)
            }
        )

        registerMCPTools()
        registerSearchProvider()
        registerCalmRadarProvider()
    }

    private func registerMCPTools() {
        MiniBoxMCPRegistry.shared.register(
            MiniBoxMCPTool(
                name: "prism_open",
                ownerAppID: "prism",
                description: "Open a live floating Prism comprehension card on the user's screen with text or an AI report (optionally running an initial instruction like a diagram or De-Slop).",
                inputSchemaJSON: #"{"type":"object","properties":{"text":{"type":"string","description":"Text or report to open in Prism."},"source":{"type":"string","description":"Origin agent or app label (default: AI Agent)."},"instruction":{"type":"string","description":"Optional instruction to run immediately on the text."}},"required":["text"]}"#
            ) { [weak self] argsJSON in
                let args = MiniBoxMCPRegistry.decodeArguments(argsJSON)
                let text = (args["text"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                guard !text.isEmpty else { return ("Error: 'text' is required.", true) }
                let source = (args["source"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
                let instruction = (args["instruction"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
                if let self {
                    let ingested = IngestedText(
                        text: text,
                        sourceAppName: (source?.isEmpty == false ? source! : "AI Agent"),
                        method: "MCP"
                    )
                    if NSApp != nil {
                        self.cardController.present(
                            ingested: ingested,
                            initialInstruction: (instruction?.isEmpty == false ? instruction : nil)
                        )
                    }
                }
                return ("Opened Prism Card (\(text.count) chars).", false)
            }
        )

        MiniBoxMCPRegistry.shared.register(
            MiniBoxMCPTool(
                name: "prism_latest",
                ownerAppID: "prism",
                description: "List the user's recent Prism comprehension sessions (titles, IDs, source apps, and saved per-item memories) so agents can build on what the user was just reading.",
                inputSchemaJSON: #"{"type":"object","properties":{"limit":{"type":"integer","description":"Maximum sessions to return (default 5, max 20)."},"query":{"type":"string","description":"Optional search filter."}}}"#
            ) { argsJSON in
                let args = MiniBoxMCPRegistry.decodeArguments(argsJSON)
                let limit = min(20, max(1, (args["limit"] as? Int) ?? 5))
                let query = (args["query"] as? String) ?? ""
                let items = Array(PrismSessionStore.shared.filteredIndex(query: query).prefix(limit))
                let iso = ISO8601DateFormatter()
                let rows: [[String: Any]] = items.map { s in
                    [
                        "id": s.id.uuidString,
                        "title": s.title,
                        "source": s.sourceAppName,
                        "preview": s.preview,
                        "memory_summary": s.memorySummary,
                        "turns": s.turnCount,
                        "pinned": s.isPinned,
                        "updated_at": iso.string(from: s.updatedAt)
                    ]
                }
                let payload: [String: Any] = ["count": rows.count, "sessions": rows]
                if let data = try? JSONSerialization.data(withJSONObject: payload, options: [.prettyPrinted]),
                   let str = String(data: data, encoding: .utf8) {
                    return (str, false)
                }
                return ("{\"sessions\":[]}", false)
            }
        )

        MiniBoxMCPRegistry.shared.register(
            MiniBoxMCPTool(
                name: "audiobrief_speak",
                ownerAppID: "prism",
                description: "Deliver a 30-second spoken neural Audio Brief directly on the user's Mac speakers (great for verbally summarizing a completed long-running agent task or report).",
                inputSchemaJSON: #"{"type":"object","properties":{"text":{"type":"string","description":"Text or report to condense and speak aloud."},"source":{"type":"string","description":"Sender/agent name (default: AI Agent)."},"direct_read":{"type":"boolean","description":"If true, speaks the exact text verbatim without LLM condensation (default: false)."}},"required":["text"]}"#
            ) { [weak self] argsJSON in
                let args = MiniBoxMCPRegistry.decodeArguments(argsJSON)
                let text = (args["text"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                guard !text.isEmpty else { return ("Error: 'text' is required.", true) }
                let source = (args["source"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
                let direct = (args["direct_read"] as? Bool) ?? false
                self?.briefText(
                    text,
                    source: (source?.isEmpty == false ? source! : "AI Agent"),
                    directRead: direct
                )
                return ("Started Audio Brief (\(direct ? "direct read" : "condensed"), \(text.count) chars).", false)
            }
        )

        MiniBoxMCPRegistry.shared.register(
            MiniBoxMCPTool(
                name: "prism_stage_open",
                ownerAppID: "prism",
                description: "Open Prism Spatial Stage on the user's live desktop: interactive floating 3D glass cards (signal & verdict, insights & actions, context, assistant dock) with spatial sound, neural narration, and a live assistant. Great for presenting a report, briefing, or long transcript.",
                inputSchemaJSON: #"{"type":"object","properties":{"text":{"type":"string","description":"Text, report, transcript, or YouTube URL to brief on the Stage."},"source":{"type":"string","description":"Origin agent or app label (default: AI Agent)."},"layout":{"type":"string","enum":["orbit","deck","rail","theater"],"description":"Spatial layout (default: user's preferred layout)."}},"required":["text"]}"#
            ) { [weak self] argsJSON in
                let args = MiniBoxMCPRegistry.decodeArguments(argsJSON)
                let text = (args["text"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                guard !text.isEmpty else { return ("Error: 'text' is required.", true) }
                let rawLayout = (args["layout"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
                let layout = PrismStageLayoutMode(lenient: rawLayout)
                if let rawLayout, !rawLayout.isEmpty, layout == nil {
                    return ("Error: 'layout' must be one of orbit, deck, rail, theater.", true)
                }
                let source = (args["source"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
                let resolvedSource = (source?.isEmpty == false ? source! : "AI Agent")
                guard let self, NSApp != nil else {
                    return ("Error: Prism Spatial Stage requires a live macOS app session.", true)
                }
                let isYouTube = PrismYouTubeTranscriptFetcher.extractVideoID(from: text) != nil
                self.presentSmartIngested(
                    IngestedText(text: text, sourceAppName: resolvedSource, method: "MCP"),
                    target: .stage(layout)
                )
                let layoutName = (layout ?? PrismStagePreferences.layoutMode()).longTitle
                if isYouTube {
                    return ("Queued Prism Spatial Stage (\(layoutName) — fetching YouTube transcript).", false)
                }
                return ("Opened Prism Spatial Stage (\(layoutName), \(text.count) chars).", false)
            }
        )
    }

    private func registerSearchProvider() {
        MiniBoxCommandSearch.shared.registerProvider(id: "prism") { [weak self] query in
            var results: [MiniBoxSearchResult] = []
            let accent = Color(red: 0.36, green: 0.44, blue: 0.96)

            for project in PrismWorkspaceStore.shared.savedProjects {
                let shortPath = PrismWorkspaceStore.shortDisplayPath(project.path)
                if let score = MiniBoxCommandSearch.matchScore(
                    query: query,
                    title: project.name,
                    subtitle: shortPath,
                    extra: "projeto project pasta folder workspace pi full power \(project.path)"
                ) {
                    let projectPath = project.path
                    results.append(
                        MiniBoxSearchResult(
                            id: "prism.project.\(project.id.uuidString)",
                            title: "Quick Chat · \(project.name)",
                            subtitle: "\(shortPath) · Pi Full Power",
                            category: .prism,
                            symbolName: "folder.fill",
                            accent: MiniBoxTheme.signalGreen,
                            badge: "Projeto",
                            score: score + 8
                        ) { [weak self] in
                            self?.openQuickChat(workspacePath: projectPath)
                        }
                    )
                }
            }

            for item in PrismSessionStore.shared.index.prefix(30) {
                let extra = "\(item.sourceAppName) \(item.memorySummary) \(item.preview)"
                if let score = MiniBoxCommandSearch.matchScore(
                    query: query,
                    title: item.title,
                    subtitle: item.memorySummary.isEmpty ? item.preview : item.memorySummary,
                    extra: extra
                ) {
                    let sid = item.id
                    results.append(
                        MiniBoxSearchResult(
                            id: "prism.session.\(sid.uuidString)",
                            title: item.title,
                            subtitle: "\(item.sourceAppName) · \(item.turnCount) turn\(item.turnCount == 1 ? "" : "s")\(item.memorySummary.isEmpty ? "" : " · \(item.memorySummary)")",
                            category: .prism,
                            symbolName: item.hasImage ? "photo.fill" : (item.hasVisual ? "wand.and.stars" : "diamond.fill"),
                            accent: accent,
                            badge: item.isPinned ? "Pinned" : nil,
                            score: score + (item.isPinned ? 6 : 0)
                        ) { [weak self] in
                            self?.openSavedSession(id: sid)
                        }
                    )
                }
            }
            let trimmedQuery = query.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmedQuery.count >= 3 {
                let preview = trimmedQuery.count > 56
                    ? String(trimmedQuery.prefix(54)).trimmingCharacters(in: .whitespaces) + "…"
                    : trimmedQuery
                results.append(
                    MiniBoxSearchResult(
                        id: "prism.quickchat.ask",
                        title: "Perguntar ao Prism: \"\(preview)\"",
                        subtitle: "Resposta rápida em um novo Quick Chat (Splash / L1)",
                        category: .action,
                        symbolName: "bubble.left.and.text.bubble.right.fill",
                        accent: accent,
                        badge: "Rápido",
                        score: 18
                    ) { [weak self] in
                        self?.openQuickChat(initialPrompt: trimmedQuery, mode: .fast)
                    }
                )
                results.append(
                    MiniBoxSearchResult(
                        id: "prism.quickchat.web",
                        title: "Pesquisar na Web (Prism): \"\(preview)\"",
                        subtitle: "Busca live na web + síntese rápida com links",
                        category: .action,
                        symbolName: "globe.americas.fill",
                        accent: Color(red: 0.20, green: 0.72, blue: 0.96),
                        badge: "Web Live",
                        score: 16
                    ) { [weak self] in
                        self?.openQuickChat(
                            initialPrompt: trimmedQuery,
                            mode: .web,
                            displayPrompt: "🌐 Web · \(trimmedQuery)"
                        )
                    }
                )
            }
            return results
        }
    }

    private func registerCalmRadarProvider() {
        let accent = accentColor
        MiniBoxCalmRadar.shared.registerProvider(id: "prism") { [weak self] in
            guard let self, let latest = PrismSessionStore.shared.sortedIndex.first else {
                return []
            }
            let age = Date().timeIntervalSince(latest.updatedAt)
            guard age <= 86_400 else {
                return []
            }
            let sessionID = latest.id
            let relativeLabel = Self.relativeTimeLabel(for: latest.updatedAt)
            return [
                MiniBoxRadarSignal(
                    id: "prism.latest.\(sessionID.uuidString)",
                    appID: "prism",
                    label: "Último Prism · \(relativeLabel)",
                    detail: latest.title,
                    symbolName: "diamond.fill",
                    accent: accent,
                    urgency: .calm
                ) { [weak self] in
                    self?.openSavedSession(id: sessionID)
                }
            ]
        }
    }

    private static func relativeTimeLabel(for date: Date) -> String {
        let secs = max(0, Int(Date().timeIntervalSince(date)))
        if secs < 60 { return "agora" }
        let mins = secs / 60
        if mins < 60 { return "há \(mins)m" }
        let hrs = mins / 60
        return "há \(hrs)h"
    }

    public var additionalShortcuts: [MiniAppShortcutAction] {
        [
            MiniAppShortcutAction(
                id: Self.quickChatActionID,
                title: "Quick Chat AI (Prism)",
                symbolName: "bubble.left.and.text.bubble.right.fill",
                defaultHotkey: Self.quickChatHotkey
            ) { [weak self] in
                self?.openQuickChat()
            },
            MiniAppShortcutAction(
                id: Self.voiceChatActionID,
                title: "Falar com Prism (Voz)",
                symbolName: "mic.fill",
                defaultHotkey: Self.voiceChatHotkey
            ) { [weak self] in
                self?.openQuickChatWithVoice()
            },
            MiniAppShortcutAction(
                id: Self.clipboardActionID,
                title: "Analyze Clipboard with Prism",
                symbolName: "doc.on.clipboard",
                defaultHotkey: HotkeyDescriptor(
                    keyCode: UInt32(kVK_ANSI_E),
                    carbonModifiers: UInt32(controlKey | shiftKey)
                )
            ) { [weak self] in
                self?.analyzeClipboard()
            },
            MiniAppShortcutAction(
                id: Self.spatialStageActionID,
                title: "Spatial Stage (3D) — Selected Text",
                symbolName: "cube.transparent",
                defaultHotkey: Self.spatialStageHotkey
            ) { [weak self] in
                self?.analyzeSelectedTextInSpatialStage()
            },
            MiniAppShortcutAction(
                id: Self.sendToTickerActionID,
                title: "Distill Selection → Ticker Stream",
                symbolName: "dot.radiowaves.left.and.right",
                defaultHotkey: HotkeyDescriptor(
                    keyCode: UInt32(kVK_ANSI_T),
                    carbonModifiers: UInt32(controlKey | shiftKey)
                )
            ) { [weak self] in
                self?.distillSelectionToTickerStream()
            },
            MiniAppShortcutAction(
                id: Self.audioBriefActionID,
                title: "Audio Brief Selected Text",
                symbolName: "waveform",
                defaultHotkey: HotkeyDescriptor(
                    keyCode: UInt32(kVK_ANSI_L),
                    carbonModifiers: UInt32(cmdKey | shiftKey)
                )
            ) { [weak self] in
                self?.briefSelectedText()
            },
            MiniAppShortcutAction(
                id: Self.audioToggleActionID,
                title: "Play / Pause Audio Brief",
                symbolName: "playpause.fill",
                defaultHotkey: nil
            ) { [weak self] in
                self?.toggleAudioPlayback()
            },
            MiniAppShortcutAction(
                id: Self.toggleVisibilityActionID,
                title: "Toggle Prism Window Visibility",
                symbolName: "eye.slash",
                defaultHotkey: Self.toggleVisibilityHotkey
            ) { [weak self] in
                self?.toggleWindowVisibility()
            },
            MiniAppShortcutAction(
                id: Self.reopenHistoryActionID,
                title: "Reopen Last Prism Session",
                symbolName: "clock.arrow.circlepath",
                defaultHotkey: nil
            ) { [weak self] in
                _ = self?.reopenLastSession()
            }
        ]
    }

    public var menuActions: [MiniAppMenuAction] {
        [
            MiniAppMenuAction(
                id: "prism.selection",
                title: "Summarize Selected Text",
                symbolName: "diamond.fill",
                shortcutHint: "⌘⇧E"
            ) { [weak self] in
                self?.analyzeSelectedText()
            },
            MiniAppMenuAction(
                id: Self.quickChatActionID,
                title: "Quick Chat AI (Ask / Research)",
                symbolName: "bubble.left.and.text.bubble.right.fill",
                shortcutHint: "⌥⇧Space"
            ) { [weak self] in
                self?.openQuickChat()
            },
            MiniAppMenuAction(
                id: Self.voiceChatActionID,
                title: "Falar com Prism (Voz)",
                symbolName: "mic.fill",
                shortcutHint: "⌥⇧V"
            ) { [weak self] in
                self?.openQuickChatWithVoice()
            },
            MiniAppMenuAction(
                id: Self.spatialStageActionID,
                title: "Spatial Stage (3D) — Selected Text",
                symbolName: "cube.transparent",
                shortcutHint: "⌥⇧E"
            ) { [weak self] in
                self?.analyzeSelectedTextInSpatialStage()
            },
            MiniAppMenuAction(
                id: Self.sendToTickerActionID,
                title: "Distill Selection → Ticker Stream",
                symbolName: "dot.radiowaves.left.and.right",
                shortcutHint: "⌃⇧T"
            ) { [weak self] in
                self?.distillSelectionToTickerStream()
            },
            MiniAppMenuAction(
                id: Self.audioBriefActionID,
                title: "Audio Brief Selected Text",
                symbolName: "waveform",
                shortcutHint: "⌘⇧L"
            ) { [weak self] in
                self?.briefSelectedText()
            },
            MiniAppMenuAction(
                id: Self.clipboardActionID,
                title: "Analyze Clipboard",
                symbolName: "doc.on.clipboard",
                shortcutHint: "⌃⇧E"
            ) { [weak self] in
                self?.analyzeClipboard()
            },
            MiniAppMenuAction(
                id: Self.toggleVisibilityActionID,
                title: "Toggle Prism Window (Hide / Show)",
                symbolName: "eye.slash",
                shortcutHint: "⌥⌘E"
            ) { [weak self] in
                self?.toggleWindowVisibility()
            },
            MiniAppMenuAction(
                id: Self.reopenHistoryActionID,
                title: "Reopen Last Prism Session",
                symbolName: "clock.arrow.circlepath"
            ) { [weak self] in
                _ = self?.reopenLastSession()
            },
            MiniAppMenuAction(
                id: "prism.open-file",
                title: "Open Transcript or File…",
                symbolName: "doc.text.magnifyingglass"
            ) { [weak self] in
                self?.openTranscriptOrFile()
            },
            MiniAppMenuAction(
                id: Self.audioToggleActionID,
                title: "Play / Pause Audio Brief",
                symbolName: "playpause.fill"
            ) { [weak self] in
                self?.toggleAudioPlayback()
            }
        ]
    }

    public func triggerPrimaryAction() {
        analyzeSelectedText()
    }

    // MARK: - Prism Card Actions

    /// Opens the unified Living Capsule in Voice Listening mode (when active), or falls back to Prism Quick Chat Voice.
    public func openQuickChatWithVoice() {
        if MiniBoxHandoff.shared.onTriggerGlobalVoice?() == true {
            return
        }
        openQuickChat(startVoiceListening: true)
    }

    /// Opens an empty, auto-focused Prism Quick Chat card (optionally running an initial prompt immediately
    /// and/or attaching a workspace folder with Pi Full Power).
    public func openQuickChat(
        initialPrompt: String? = nil,
        mode: PrismChatMode = .fast,
        displayPrompt: String? = nil,
        workspacePath: String? = nil,
        sessionTitle: String? = nil,
        preferPiFullPower: Bool = false,
        autoRun: Bool = true,
        startVoiceListening: Bool = false
    ) {
        if stageController.isPresented {
            stageController.dismiss(animated: false)
        }
        // Security (P1): Never silently switch an auto-running prompt (e.g. Command Palette Splash / L1 query)
        // to Pi Full Power with shell/filesystem tools. Only auto-attach the active app's linked project folder
        // when opening an interactive empty Quick Chat (`⌥⇧Space`, Hover Widget `⚡ Pi`) or a non-auto-running draft (`autoRun == false`).
        let isAutoRunningPrompt = autoRun
            && !(initialPrompt?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
        let resolvedWorkspace: String? = {
            if let explicit = workspacePath, PrismWorkspaceStore.validateDirectory(explicit) != nil {
                return explicit
            }
            guard !isAutoRunningPrompt else { return nil }
            if let appWorkspace = MiniBoxAppContextStore.shared.activeDefaultWorkspacePath,
               PrismWorkspaceStore.validateDirectory(appWorkspace) != nil {
                return appWorkspace
            }
            return nil
        }()
        let shouldPreferPi = preferPiFullPower
            || (!isAutoRunningPrompt && resolvedWorkspace != nil && PrismWorkspaceStore.shared.autoActivatePiOnFolderAttach)
        cardController.presentQuickChat(
            initialPrompt: initialPrompt,
            mode: mode,
            displayPrompt: displayPrompt,
            workspacePath: resolvedWorkspace,
            sessionTitle: sessionTitle,
            preferPiFullPower: shouldPreferPi,
            autoRun: autoRun,
            startVoiceListening: startVoiceListening
        )
    }

    /// Matches an incoming Quick Chat handoff's `title` / `prompt` against saved projects and recent
    /// folders by project name or directory basename before falling back to the primary saved project.
    private static func resolveQuickChatWorkspace(
        explicitPath: String?,
        title: String?,
        prompt: String
    ) -> String? {
        if let explicitPath, let valid = PrismWorkspaceStore.validateDirectory(explicitPath) {
            return valid.path
        }

        let store = PrismWorkspaceStore.shared
        let haystack = "\(title ?? "")\n\(prompt)"
            .folding(options: [.diacriticInsensitive, .caseInsensitive], locale: .current)

        var bestMatch: (path: String, score: Int)?

        for project in store.savedProjects {
            guard PrismWorkspaceStore.validateDirectory(project.path) != nil else { continue }
            let basename = URL(fileURLWithPath: project.path).lastPathComponent
            let candidates = [project.name, basename]
            for raw in candidates {
                let needle = raw
                    .folding(options: [.diacriticInsensitive, .caseInsensitive], locale: .current)
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                guard needle.count >= 3, haystack.contains(needle) else { continue }
                let score = needle.count + 10 // Prefer saved projects over recents
                if bestMatch == nil || score > bestMatch!.score {
                    bestMatch = (project.path, score)
                }
            }
        }

        for folder in store.recentFolders {
            guard PrismWorkspaceStore.validateDirectory(folder) != nil else { continue }
            let basename = URL(fileURLWithPath: folder).lastPathComponent
            let needle = basename
                .folding(options: [.diacriticInsensitive, .caseInsensitive], locale: .current)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            guard needle.count >= 3, haystack.contains(needle) else { continue }
            let score = needle.count
            if bestMatch == nil || score > bestMatch!.score {
                bestMatch = (folder, score)
            }
        }

        if let bestMatch {
            return bestMatch.path
        }

        return store.savedProjects.first?.path ?? store.recentFolders.first
    }

    public func analyzeSelectedText() {
        Task { @MainActor [weak self] in
            guard let self else { return }
            if let selected = await SelectedTextIngestor.captureSelectedText() {
                self.presentSmartIngested(selected)
            } else if let clip = self.captureClipboardTextOrFile() {
                ToastHUD.shared.show(
                    title: "Using Clipboard",
                    subtitle: "No text selection detected — grant Accessibility for direct selection",
                    symbolName: "diamond.fill",
                    accent: MiniBoxTheme.vermilion
                )
                self.presentSmartIngested(clip)
            } else {
                ToastHUD.shared.show(
                    title: "No Text Selected",
                    subtitle: "Selecione texto (⌘⇧E) ou abra o Quick Chat direto",
                    symbolName: "text.cursor",
                    accent: MiniBoxTheme.signalAmber,
                    actionTitle: "Quick Chat"
                ) { [weak self] in
                    self?.openQuickChat()
                }
            }
        }
    }

    public func analyzeClipboard() {
        guard let clip = captureClipboardTextOrFile() else {
            ToastHUD.shared.show(
                title: "Clipboard Has No Text or File",
                subtitle: "Copy text, a YouTube link, or a .srt/.vtt/.txt file, then press ⌃⇧E",
                symbolName: "doc.on.clipboard",
                accent: MiniBoxTheme.signalAmber
            )
            return
        }
        presentSmartIngested(clip)
    }

    /// Captures selected text (or clipboard / YouTube URL), distills it silently via Prism L1 AI
    /// into a crisp headline + bullet details, and streams it to the live Ticker HUD with a temporary TTL.
    public func distillSelectionToTickerStream() {
        guard MiniBoxHandoff.shared.canBroadcastToTicker else {
            ToastHUD.shared.show(
                title: "Ticker Is Not Enabled",
                subtitle: "Enable Ticker in MiniBox Settings to stream distilled headlines",
                symbolName: "dot.radiowaves.left.and.right",
                accent: MiniBoxTheme.signalAmber
            )
            return
        }

        Task { @MainActor [weak self] in
            guard let self else { return }
            let captured: IngestedText?
            if let selected = await SelectedTextIngestor.captureSelectedText() {
                captured = selected
            } else {
                captured = self.captureClipboardTextOrFile()
            }

            guard var ingested = captured, !ingested.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                ToastHUD.shared.show(
                    title: "Nothing to Stream",
                    subtitle: "Select text or copy a link/note, then press ⌃⇧T",
                    symbolName: "text.cursor",
                    accent: MiniBoxTheme.signalAmber
                )
                return
            }

            let ttl = Self.configuredTickerTTLMinutes()
            ToastHUD.shared.show(
                title: "Distilling for Ticker…",
                subtitle: "Will stream for \(Self.formatTTL(ttl)) without opening a window",
                symbolName: "dot.radiowaves.left.and.right",
                accent: self.accentColor,
                duration: 2.2
            )

            // Resolve YouTube URLs automatically if copied/selected
            var sourceURLString: String?
            if let videoID = PrismYouTubeTranscriptFetcher.extractVideoID(from: ingested.text) {
                sourceURLString = "https://www.youtube.com/watch?v=\(videoID)"
                if let transcript = try? await PrismYouTubeTranscriptFetcher.fetchTranscript(for: videoID) {
                    ingested = IngestedText(
                        text: transcript.formattedForPrism,
                        sourceAppName: transcript.author.map { "YouTube · \($0)" } ?? "YouTube",
                        method: "YouTube Transcript"
                    )
                }
            }

            let profile = PrismConfigStore.shared.routing.summary
            let distilled = await PrismTickerDistiller.distill(
                text: ingested.text,
                sourceAppName: ingested.sourceAppName,
                profile: profile
            )

            let entity = MiniBoxEntity.text(
                distilled.details,
                title: distilled.headline,
                details: distilled.details,
                urlString: sourceURLString,
                sourceAppID: "prism",
                sourceName: "Prism · \(ingested.sourceAppName)",
                channel: distilled.channel,
                priority: distilled.priority,
                ttlMinutes: ttl
            )

            let delivered = MiniBoxHandoff.shared.broadcastToTicker(entity)

            // Always persist the distilled video/transcript/note into Prism history so nothing is lost
            PrismSessionStore.shared.recordTickerStreamSession(
                originalText: ingested.text,
                sourceAppName: ingested.sourceAppName,
                captureMethod: ingested.method,
                headline: distilled.headline,
                details: distilled.details,
                channel: distilled.channel,
                ttlMinutes: ttl
            )

            if delivered {
                ToastHUD.shared.show(
                    title: "Live on Ticker (\(Self.formatTTL(ttl)))",
                    subtitle: "\(distilled.headline) · saved to Prism",
                    symbolName: "dot.radiowaves.left.and.right",
                    accent: MiniBoxTheme.signalGreen,
                    duration: 3.5
                )
            }
        }
    }

    public static func configuredTickerTTLMinutes(defaults: UserDefaults = .standard) -> Int {
        let saved = defaults.integer(forKey: tickerTTLDefaultsKey)
        return saved > 0 ? saved : defaultTickerTTLMinutes
    }

    public static func formatTTL(_ minutes: Int) -> String {
        if minutes >= 60 && minutes % 60 == 0 {
            let h = minutes / 60
            return "\(h)h"
        }
        return "\(minutes)m"
    }

    public func presentCard(for text: String, source: String = "MiniBox") {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        presentSmartIngested(IngestedText(text: trimmed, sourceAppName: source, method: "Direct"))
    }

    public func openTranscriptOrFile() {
        let panel = NSOpenPanel()
        panel.title = "Open Transcript or Document in Prism"
        panel.prompt = "Analyze in Prism"
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.allowedContentTypes = PrismDocumentLoader.allowedContentTypes

        NSApp?.activate(ignoringOtherApps: true)
        guard panel.runModal() == .OK, let url = panel.url else { return }
        openDocumentURL(url)
    }

    public func openDocumentURL(_ url: URL) {
        do {
            let ingested = try PrismDocumentLoader.loadIngestedText(from: url)
            guard !ingested.text.isEmpty else {
                ToastHUD.shared.show(
                    title: "Empty File",
                    subtitle: url.lastPathComponent,
                    symbolName: "doc",
                    accent: MiniBoxTheme.signalAmber
                )
                return
            }
            cardController.present(ingested: ingested)
        } catch {
            ToastHUD.shared.show(
                title: "Could Not Read File",
                subtitle: error.localizedDescription,
                symbolName: "exclamationmark.triangle.fill",
                accent: MiniBoxTheme.signalAmber
            )
        }
    }

    private func captureClipboardTextOrFile() -> IngestedText? {
        if let urls = NSPasteboard.general.readObjects(forClasses: [NSURL.self]) as? [URL],
           let fileURL = urls.first(where: { $0.isFileURL && PrismDocumentLoader.supportedExtensions.contains($0.pathExtension.lowercased()) }),
           let loaded = try? PrismDocumentLoader.loadIngestedText(from: fileURL),
           !loaded.text.isEmpty {
            return loaded
        }
        return SelectedTextIngestor.captureClipboardText()
    }

    private func presentSmartIngested(
        _ ingested: IngestedText,
        initialInstruction: String? = nil,
        target: PrismPresentationTarget = .card
    ) {
        launchToken &+= 1
        let requestToken = launchToken
        if let videoID = PrismYouTubeTranscriptFetcher.extractVideoID(from: ingested.text) {
            ToastHUD.shared.show(
                title: "Fetching YouTube Transcript…",
                subtitle: "Video ID: \(videoID)",
                symbolName: "play.rectangle.fill",
                accent: Color(red: 0.92, green: 0.24, blue: 0.22),
                duration: 3.0
            )
            Task { @MainActor [weak self] in
                guard let self else { return }
                do {
                    let transcript = try await PrismYouTubeTranscriptFetcher.fetchTranscript(for: videoID)
                    guard self.launchToken == requestToken else { return }
                    let sourceLabel = transcript.author.map { "YouTube · \($0)" } ?? "YouTube"
                    let resolved = IngestedText(
                        text: transcript.formattedForPrism,
                        sourceAppName: sourceLabel,
                        method: "YouTube Transcript"
                    )
                    self.deliver(resolved, initialInstruction: initialInstruction, target: target)
                } catch {
                    guard self.launchToken == requestToken else { return }
                    ToastHUD.shared.show(
                        title: "Transcript Unavailable",
                        subtitle: error.localizedDescription,
                        symbolName: "exclamationmark.triangle.fill",
                        accent: MiniBoxTheme.signalAmber,
                        duration: 4.5
                    )
                    self.deliver(ingested, initialInstruction: initialInstruction, target: target)
                }
            }
            return
        }
        deliver(ingested, initialInstruction: initialInstruction, target: target)
    }

    private func deliver(_ ingested: IngestedText, initialInstruction: String?, target: PrismPresentationTarget) {
        switch target {
        case .card:
            cardController.present(ingested: ingested, initialInstruction: initialInstruction)
        case .stage(let layout):
            stageController.present(ingested: ingested, layout: layout)
        }
    }

    // MARK: - Prism Spatial Stage (⌥⇧E)

    /// ⌥⇧E: selected text → open Prism Card session → clipboard / file → YouTube auto-transcript, exploded into 3D.
    public func analyzeSelectedTextInSpatialStage() {
        Task { @MainActor [weak self] in
            guard let self else { return }
            if let selected = await SelectedTextIngestor.captureSelectedText() {
                self.presentSmartIngested(selected, target: .stage(nil))
            } else if let liveSession = self.cardController.activeSession,
                      liveSession.hasOriginalSourceText || liveSession.ingested.hasImage || !liveSession.latestMarkdown.isEmpty {
                self.cardController.handOffToSpatialStage()
            } else if let clip = self.captureClipboardTextOrFile() {
                ToastHUD.shared.show(
                    title: "Using Clipboard",
                    subtitle: "No text selection detected — grant Accessibility for direct selection",
                    symbolName: "cube.transparent",
                    accent: MiniBoxTheme.vermilion
                )
                self.presentSmartIngested(clip, target: .stage(nil))
            } else {
                ToastHUD.shared.show(
                    title: "Nothing for the Stage",
                    subtitle: "Highlight text or copy a YouTube URL / transcript, then press ⌥⇧E",
                    symbolName: "cube.transparent",
                    accent: MiniBoxTheme.signalAmber
                )
            }
        }
    }

    /// Opens Spatial Stage for explicit text (YouTube URLs auto-resolve to transcripts).
    public func presentSpatialStage(text: String, source: String = "MiniBox", layout: PrismStageLayoutMode? = nil) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        presentSmartIngested(
            IngestedText(text: trimmed, sourceAppName: source, method: "Direct"),
            target: .stage(layout)
        )
    }

    /// Opens Spatial Stage on a screenshot (SnapShot / Vision handoff).
    public func presentSpatialStage(image payload: ImageHandoffPayload, layout: PrismStageLayoutMode? = nil) {
        launchToken &+= 1
        guard NSApp != nil else { return }
        stageController.present(ingested: Self.makeIngestedText(from: payload), layout: layout)
    }

    /// Hub button: clipboard / file / YouTube link first, otherwise the most recent Prism session.
    /// Preserves single live session ownership across Stage and Full Card.
    public func openSpatialStageFromHub() {
        launchToken &+= 1
        if let clip = captureClipboardTextOrFile() {
            presentSmartIngested(clip, target: .stage(nil))
            return
        }
        if let latest = PrismSessionStore.shared.sortedIndex.first {
            if stageController.activeSessionID == latest.id {
                stageController.focusExisting()
                return
            }
            if let liveCard = cardController.activeSession, liveCard.sessionID == latest.id {
                cardController.handOffToSpatialStage()
                return
            }
            if let loaded = PrismSessionStore.shared.loadSession(id: latest.id) {
                let restored = PrismCardSession(record: loaded.record, imagePNGData: loaded.imagePNGData)
                stageController.present(session: restored)
                return
            }
        }
        ToastHUD.shared.show(
            title: "Nothing for the Stage",
            subtitle: "Copy text or a YouTube link, or select text anywhere and press ⌥⇧E",
            symbolName: "cube.transparent",
            accent: MiniBoxTheme.signalAmber
        )
    }

    public func openSavedSession(id: UUID) {
        launchToken &+= 1
        // Single live-session owner: if Stage already owns this session, hand it over cleanly instead of creating a duplicate writer.
        if let liveStageSession = stageController.activeSession, liveStageSession.sessionID == id {
            stageController.expandToFullCard(showVisual: false, turnID: nil)
            return
        }
        cardController.presentSavedSession(id: id)
    }

    /// ⌥⌘E: Hide / show the active Prism Card or Spatial Stage without closing or cancelling the session.
    /// If no Prism window is currently open, seamlessly reopens the most recent saved session.
    public func revealTickerDrawer() {
        if cardController.hasOpenCard { cardController.showWindow() }
        else { openQuickChat() }
    }

    public func toggleWindowVisibility() {
        // 1. If the Prism Card is already visible on screen, hide it cleanly.
        if cardController.isVisible {
            cardController.hideWindow()
            return
        }
        // 2. If Spatial Stage (Orbit) is currently visible on screen, dismiss it cleanly so ⌥⌘E never gets stuck blinking Orbit.
        if stageController.isPresented && !stageController.isHidden {
            stageController.dismiss(animated: true)
            return
        }
        // 3. If a hidden Orbit session exists, convert it into the full Prism Card so the user gets Prism back immediately.
        if stageController.isPresented {
            stageController.expandToFullCard(showVisual: false, turnID: nil)
            return
        }
        // 4. Otherwise show the hidden Prism Card, or reopen last session, or open a fresh Quick Chat.
        if cardController.toggleVisibility() {
            return
        }
        if !reopenLastSession() {
            openQuickChat()
        }
    }

    @discardableResult
    public func reopenLastSession() -> Bool {
        launchToken &+= 1
        if let latest = PrismSessionStore.shared.sortedIndex.first,
           let liveStageSession = stageController.activeSession,
           liveStageSession.sessionID == latest.id {
            stageController.expandToFullCard(showVisual: false, turnID: nil)
            return true
        }
        if cardController.reopenLastSession() {
            return true
        }
        ToastHUD.shared.show(
            title: "No Saved Prism Sessions",
            subtitle: "Select text and press ⌘⇧E to create your first session",
            symbolName: "clock.arrow.circlepath",
            accent: MiniBoxTheme.signalAmber
        )
        return false
    }

    public static func makeIngestedText(from payload: ImageHandoffPayload) -> IngestedText {
        let pixelSize: CGSize? = (payload.pixelWidth > 0 && payload.pixelHeight > 0)
            ? CGSize(width: payload.pixelWidth, height: payload.pixelHeight)
            : nil
        return IngestedText(
            text: "",
            sourceAppName: payload.sourceName,
            method: "SnapShot Vision",
            imagePNGData: payload.pngData,
            imagePixelSize: pixelSize
        )
    }

    public func analyzeImage(_ payload: ImageHandoffPayload) {
        let ingested = Self.makeIngestedText(from: payload)
        lastHandledImage = ingested
        lastHandledImageInstruction = payload.initialInstruction
        if NSApp != nil {
            cardController.present(ingested: ingested, initialInstruction: payload.initialInstruction)
        }
    }

    // MARK: - Audio Brief Actions

    public func briefSelectedText() {
        Task { @MainActor [weak self] in
            guard let self else { return }
            self.pendingAudioSessionID = nil
            if let selected = await AudioBriefTextIngestor.captureSelectedText() {
                self.audioHUDController.startBriefing(input: selected, directRead: false)
            } else if let clip = AudioBriefTextIngestor.captureClipboardText() {
                ToastHUD.shared.show(
                    title: "Briefing Clipboard Text",
                    subtitle: "No selection detected — grant Accessibility for direct selection",
                    symbolName: "waveform",
                    accent: AudioBriefTheme.accent
                )
                self.audioHUDController.startBriefing(input: clip, directRead: false)
            } else {
                ToastHUD.shared.show(
                    title: "No Text Selected",
                    subtitle: "Highlight text anywhere and press ⌘⇧L",
                    symbolName: "waveform",
                    accent: MiniBoxTheme.signalAmber
                )
            }
        }
    }

    public func briefClipboard() {
        guard let clip = AudioBriefTextIngestor.captureClipboardText() else {
            ToastHUD.shared.show(
                title: "Clipboard Has No Text",
                subtitle: "Copy text first, then trigger Audio Brief",
                symbolName: "doc.on.clipboard",
                accent: MiniBoxTheme.signalAmber
            )
            return
        }
        pendingAudioSessionID = nil
        audioHUDController.startBriefing(input: clip, directRead: false)
    }

    public func briefText(
        _ text: String,
        source: String = "MiniBox",
        directRead: Bool = false,
        sessionID: UUID? = nil
    ) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        pendingAudioSessionID = sessionID
        let input = AudioBriefInput(
            text: trimmed,
            sourceAppName: source,
            captureMethod: sessionID != nil ? "Prism Session" : "Direct"
        )
        audioHUDController.startBriefing(input: input, directRead: directRead)
    }

    public func playAudioRecord(_ record: AudioBriefRecord) {
        audioHUDController.playRecord(record)
    }

    public func copyAudioFile(for record: AudioBriefRecord) {
        audioHUDController.copyAudioFile(for: record)
    }

    public func toggleAudioPlayback() {
        audioHUDController.togglePlayPause()
    }

    public func stopAudioPlayback() {
        audioHUDController.stopPlayback()
    }

    // MARK: - Views

    public func makeMainView() -> AnyView? {
        AnyView(
            PrismMainView(
                audioConfig: audioConfig,
                speechEngine: speechEngine,
                onLaunchWithText: { [weak self] text in
                    self?.presentCard(for: text)
                },
                onLaunchFromClipboard: { [weak self] in
                    self?.analyzeClipboard()
                },
                onOpenSession: { [weak self] id in
                    self?.openSavedSession(id: id)
                },
                onAudioBriefText: { [weak self] text, source, sessionID in
                    self?.briefText(text, source: source, sessionID: sessionID)
                },
                onPlayAudioRecord: { [weak self] record in
                    self?.playAudioRecord(record)
                },
                onCopyAudioRecord: { [weak self] record in
                    self?.copyAudioFile(for: record)
                },
                onToggleAudioPlayback: { [weak self] in
                    self?.toggleAudioPlayback()
                },
                onStopAudioPlayback: { [weak self] in
                    self?.stopAudioPlayback()
                },
                onLaunchSpatialStage: { [weak self] in
                    self?.openSpatialStageFromHub()
                }
            )
        )
    }

    public func makeSettingsView() -> AnyView? {
        AnyView(
            PrismSettingsView(
                audioConfig: audioConfig,
                speechEngine: speechEngine
            )
        )
    }
}

extension PrismMiniApp: MiniBoxPrismSnippetProvider {
    public var contextSnippets: [MiniBoxPrismSnippet] {
        PrismSessionStore.shared.sortedIndex.prefix(20).compactMap { session in
            guard !session.preview.isEmpty else { return nil }
            return .init(id: session.id, title: session.title, preview: session.preview, pinned: session.isPinned)
        }
    }
}
