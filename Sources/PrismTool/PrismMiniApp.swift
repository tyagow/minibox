import AppKit
import Carbon.HIToolbox
import MiniBoxCore
import Observation
import SwiftUI
import UniformTypeIdentifiers

@MainActor
public final class PrismMiniApp: MiniApp {
    public static let clipboardActionID = "prism.clipboard"
    public static let sendToTickerActionID = "prism.send-to-ticker"
    public static let audioBriefActionID = "prism.audiobrief"
    public static let audioToggleActionID = "prism.audiobrief.toggle"
    public static let reopenHistoryActionID = "prism.history"
    public static let toggleVisibilityActionID = "prism.toggle-visibility"
    public static let anonymousActionID = "prism.anonymous"
    public static let diagramActionID = "prism.diagram"
    public static let voiceChatActionID = "prism.voice-chat"
    public static let selectionActionID = "prism.selection"

    /// One family for the direct actions: ⌥⇧ and the first letter, all under the left hand.
    private static func direct(_ key: Int) -> HotkeyDescriptor {
        HotkeyDescriptor(keyCode: UInt32(key), carbonModifiers: UInt32(optionKey | shiftKey))
    }
    /// ⌥⌘E — Toggle Prism window visibility (hide / show active Prism Card without losing the session).
    public static let toggleVisibilityHotkey = HotkeyDescriptor(
        keyCode: UInt32(kVK_ANSI_E),
        carbonModifiers: UInt32(optionKey | cmdKey)
    )
    public static let tickerTTLDefaultsKey = "minibox.prism.tickerStreamTTLMinutes"
    public static let defaultTickerTTLMinutes = 45

    public let id = "prism"
    public let name = "Chat"
    public let tagline = "Interactive AI studio: instant summary card, Vision, De-Slop, 30s neural Audio Briefs & per-item memory."
    public let symbolName = "diamond.fill"
    /// Prism's own signature accent (Electric Indigo) — expresses its own identity while converging on MiniBoxContainer.
    public let accentColor = PrismMiniApp.indigoSRGB.color
    /// Electric Indigo (#5C70F5), the Chat module's own accent: the mini-app tile, its search results and the De-Slop
    /// facts card. One value for the four places that wrote it (2026-12-15).
    public static let indigoSRGB = MiniBoxTheme.SRGB(r: 0.36, g: 0.44, b: 0.96)
    public let category: MiniAppCategory = .text
    public let defaultHotkey: HotkeyDescriptor? = HotkeyDescriptor(
        keyCode: UInt32(kVK_ANSI_E),
        carbonModifiers: UInt32(cmdKey | shiftKey)
    )
    /// ⌘⇧E opens an empty chat. It reads nothing: not the selection, not the clipboard.
    public let supportsStandaloneWindow = false

    public let audioConfig: AudioBriefConfigStore
    public let speechEngine: SpeechEngine
    public let audioHUDController: AudioBriefPlayerHUDController

    let chat = ChatCoordinator()
    private let floating: ChatFloatingWindow
    /// The host sets this to open its main window on the Chat page. The floating window then offers "Levar para a janela principal".
    public var onOpenMainWindow: (() -> Void)? {
        get { floating.onOpenMainWindow }
        set { floating.onOpenMainWindow = newValue }
    }
    /// The host sets this to hand the latest SnapShot capture to the Estúdio place, so it never opens on nothing.
    public var latestCaptureForStudio: (@MainActor () -> MiniBoxImageStudioHandoff?)?
    /// The Studio of the Estúdio place when the Chat has none open.
    let studioPlace = PrismStudioPlaceModel()
    private var pendingAudioSessionID: UUID?
    private var audioRecordSessionMap: [UUID: UUID] = [:]
    private var launchToken: UInt64 = 0
    private var selectionCapture: Task<Void, Never>?

    public private(set) var lastHandledImage: IngestedText?
    public private(set) var lastHandledImageInstruction: String?

    public init(
        audioConfig: AudioBriefConfigStore = .shared
    ) {
        self.audioConfig = audioConfig
        floating = ChatFloatingWindow(chat: chat)
        let engine = SpeechEngine()
        self.speechEngine = engine
        self.audioHUDController = AudioBriefPlayerHUDController(
            speechEngine: engine,
            config: audioConfig
        )
        // Every place that speaks (Radar included) reads with this engine and the voice of Ajustes › Voz.
        MiniBoxVoice.shared.register(PrismSharedVoice(engine: engine, config: audioConfig))

        _ = PrismConfigStore.shared
        _ = PrismSessionStore.shared
        _ = PrismWorkspaceStore.shared

        chat.speak = { [weak self] text, source, sessionID in
            self?.briefText(text, source: source, sessionID: sessionID)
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
            // Security (P1): Only use an explicit trusted workspacePath or the user's own pinned project — never let untrusted Ticker card text auto-execute shell tools.
            let targetWorkspace: String? = {
                if let explicit = workspacePath, PrismWorkspaceStore.validateDirectory(explicit) != nil {
                    return explicit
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

        MiniBoxHandoff.shared.registerEntityAction(
            MiniBoxEntityAction(
                id: "prism.open",
                targetAppID: "prism",
                title: "Perguntar ao Chat",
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
                title: "Perguntar ao Chat sobre a imagem",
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

        registerMCPTools()
        registerSearchProvider()
        registerCalmRadarProvider()
    }

    private func registerMCPTools() {
        MiniBoxMCPRegistry.shared.register(
            MiniBoxMCPTool(
                name: "prism_open",
                ownerAppID: "prism",
                description: "Open a Veto Chat window on the user's screen with text or an AI report (optionally running an initial instruction like a diagram or De-Slop).",
                inputSchemaJSON: #"{"type":"object","properties":{"text":{"type":"string","description":"Text or report to open in Veto Chat."},"source":{"type":"string","description":"Origin agent or app label (default: AI Agent)."},"instruction":{"type":"string","description":"Optional instruction to run immediately on the text."}},"required":["text"]}"#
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
                        self.floating.present(ingested: ingested, instruction: instruction?.isEmpty == false ? instruction : nil)
                    }
                }
                return ("Opened in Veto Chat (\(text.count) chars).", false)
            }
        )

        MiniBoxMCPRegistry.shared.register(
            MiniBoxMCPTool(
                name: "prism_latest",
                ownerAppID: "prism",
                description: "List the user's recent Veto Chat conversations (titles, IDs, source apps, and saved per-item memories) so agents can build on what the user was just reading.",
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
    }

    private func registerSearchProvider() {
        MiniBoxCommandSearch.shared.registerProvider(id: "prism") { [weak self] query in
            var results: [MiniBoxSearchResult] = []
            let accent = PrismMiniApp.indigoSRGB.color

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
                            subtitle: "\(item.sourceAppName) · \(item.turnCount) \(item.turnCount == 1 ? "pergunta" : "perguntas")\(item.memorySummary.isEmpty ? "" : " · \(item.memorySummary)")",
                            category: .prism,
                            symbolName: item.hasImage ? "photo.fill" : (item.hasVisual ? "wand.and.stars" : "diamond.fill"),
                            accent: accent,
                            badge: item.isPinned ? "Fixada" : nil,
                            score: score + (item.isPinned ? 6 : 0)
                        ) { [weak self] in
                            self?.openSavedSession(id: sid)
                        }
                    )
                }
            }
            let trimmedQuery = query.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmedQuery.isEmpty {
                let preview = trimmedQuery.count > 56
                    ? String(trimmedQuery.prefix(54)).trimmingCharacters(in: .whitespaces) + "…"
                    : trimmedQuery
                results.append(
                    MiniBoxSearchResult(
                        id: "prism.quickchat.ask",
                        title: "Perguntar ao Chat: “\(preview)”",
                        subtitle: "Resposta rápida numa conversa nova",
                        category: .action,
                        symbolName: "bubble.left.and.text.bubble.right.fill",
                        accent: accent,
                        badge: "Rápido",
                        // A question should not reopen an old conversation that contains the same words.
                        score: trimmedQuery.hasSuffix("?") ? 120 : (trimmedQuery.count < 3 ? 79 : 18)
                    ) { [weak self] in
                        self?.openQuickChat(initialPrompt: trimmedQuery, mode: .fast)
                    }
                )
                // The titles above are only the newest 30. This row searches every line of every conversation.
                results.append(
                    MiniBoxSearchResult(
                        id: "prism.search.all",
                        title: "Buscar “\(preview)” nas conversas",
                        subtitle: "Todas as conversas, com o trecho que achou",
                        category: .prism,
                        symbolName: "text.magnifyingglass",
                        accent: accent,
                        badge: "⌘F",
                        score: 16
                    ) { [weak self] in
                        self?.searchConversations(trimmedQuery)
                    }
                )
                results.append(
                    MiniBoxSearchResult(
                        id: "prism.quickchat.web",
                        title: "Buscar na web: “\(preview)”",
                        subtitle: "Resposta curta com os links",
                        category: .action,
                        symbolName: "globe.americas.fill",
                        accent: Color(red: 0.20, green: 0.72, blue: 0.96),
                        badge: "Web",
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
                    label: "Última conversa · \(relativeLabel)",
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
                id: Self.anonymousActionID,
                title: "Chat anônimo",
                symbolName: "theatermasks.fill",
                defaultHotkey: Self.direct(kVK_ANSI_A)
            ) { [weak self] in
                self?.openAnonymousChat()
            },
            MiniAppShortcutAction(
                id: Self.diagramActionID,
                title: "Diagrama do texto copiado",
                symbolName: "point.3.connected.trianglepath.dotted",
                defaultHotkey: Self.direct(kVK_ANSI_D)
            ) { [weak self] in
                self?.drawClipboard()
            },
            MiniAppShortcutAction(
                id: Self.voiceChatActionID,
                title: "Falar sobre o texto copiado",
                symbolName: "mic.fill",
                defaultHotkey: Self.direct(kVK_ANSI_V)
            ) { [weak self] in
                self?.talkAboutClipboard()
            },
            MiniAppShortcutAction(
                id: Self.selectionActionID,
                title: "Explicar o texto selecionado",
                symbolName: "text.viewfinder",
                defaultHotkey: Self.direct(kVK_ANSI_E)
            ) { [weak self] in
                self?.analyzeSelectedText()
            },
            MiniAppShortcutAction(
                id: Self.clipboardActionID,
                title: "Explicar o texto copiado",
                symbolName: "doc.on.clipboard",
                defaultHotkey: HotkeyDescriptor(
                    keyCode: UInt32(kVK_ANSI_E),
                    carbonModifiers: UInt32(controlKey | shiftKey)
                )
            ) { [weak self] in
                self?.analyzeClipboard()
            },
            MiniAppShortcutAction(
                id: Self.sendToTickerActionID,
                title: "Mandar a seleção para o Radar",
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
                title: "Ouvir o texto selecionado",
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
                title: "Pausar ou continuar o áudio",
                symbolName: "playpause.fill",
                defaultHotkey: nil
            ) { [weak self] in
                self?.toggleAudioPlayback()
            },
            MiniAppShortcutAction(
                id: Self.toggleVisibilityActionID,
                title: "Mostrar ou esconder o Chat",
                symbolName: "eye.slash",
                defaultHotkey: Self.toggleVisibilityHotkey
            ) { [weak self] in
                self?.toggleWindowVisibility()
            },
            MiniAppShortcutAction(
                id: Self.reopenHistoryActionID,
                title: "Reabrir a última conversa",
                symbolName: "clock.arrow.circlepath",
                defaultHotkey: nil
            ) { [weak self] in
                _ = self?.reopenLastSession()
            }
        ]
    }

    public var menuActions: [MiniAppMenuAction] {
        [
            MiniAppMenuAction(id: id, title: "Chat vazio", symbolName: "bubble.left.fill", shortcutHint: "⌘⇧E") { [weak self] in
                self?.openQuickChat()
            },
            MiniAppMenuAction(id: Self.anonymousActionID, title: "Chat anônimo", symbolName: "theatermasks.fill",
                              shortcutHint: "⌥⇧A") { [weak self] in
                self?.openAnonymousChat()
            },
            MiniAppMenuAction(id: Self.diagramActionID, title: "Diagrama do texto copiado",
                              symbolName: "point.3.connected.trianglepath.dotted", shortcutHint: "⌥⇧D") { [weak self] in
                self?.drawClipboard()
            },
            MiniAppMenuAction(id: Self.voiceChatActionID, title: "Falar sobre o texto copiado", symbolName: "mic.fill",
                              shortcutHint: "⌥⇧V") { [weak self] in
                self?.talkAboutClipboard()
            },
            MiniAppMenuAction(id: Self.selectionActionID, title: "Explicar o texto selecionado", symbolName: "text.viewfinder",
                              shortcutHint: "⌥⇧E") { [weak self] in
                self?.analyzeSelectedText()
            },
            MiniAppMenuAction(
                id: Self.sendToTickerActionID,
                title: "Mandar a seleção para o Radar",
                symbolName: "dot.radiowaves.left.and.right",
                shortcutHint: "⌃⇧T"
            ) { [weak self] in
                self?.distillSelectionToTickerStream()
            },
            MiniAppMenuAction(
                id: Self.audioBriefActionID,
                title: "Ouvir o texto selecionado",
                symbolName: "waveform",
                shortcutHint: "⌘⇧L"
            ) { [weak self] in
                self?.briefSelectedText()
            },
            MiniAppMenuAction(
                id: Self.clipboardActionID,
                title: "Explicar o texto copiado",
                symbolName: "doc.on.clipboard",
                shortcutHint: "⌃⇧E"
            ) { [weak self] in
                self?.analyzeClipboard()
            },
            MiniAppMenuAction(
                id: Self.toggleVisibilityActionID,
                title: "Mostrar ou esconder o Chat",
                symbolName: "eye.slash",
                shortcutHint: "⌥⌘E"
            ) { [weak self] in
                self?.toggleWindowVisibility()
            },
            MiniAppMenuAction(
                id: Self.reopenHistoryActionID,
                title: "Reabrir a última conversa",
                symbolName: "clock.arrow.circlepath"
            ) { [weak self] in
                _ = self?.reopenLastSession()
            },
            MiniAppMenuAction(
                id: "prism.open-file",
                title: "Abrir arquivo ou transcrição…",
                symbolName: "doc.text.magnifyingglass"
            ) { [weak self] in
                self?.openTranscriptOrFile()
            },
            MiniAppMenuAction(
                id: Self.audioToggleActionID,
                title: "Pausar ou continuar o áudio",
                symbolName: "playpause.fill"
            ) { [weak self] in
                self?.toggleAudioPlayback()
            }
        ]
    }

    public func triggerPrimaryAction() {
        launchToken &+= 1
        floating.newChat()
    }

    // MARK: - Prism Card Actions

    /// Opens the conversation that is never saved. It reads nothing.
    public func openAnonymousChat() {
        launchToken &+= 1
        floating.openAnonymous()
    }

    public static var hasCopiedText: Bool { SelectedTextIngestor.clipboardHasText }

    /// Draws the copied text at once. With nothing copied, the chat opens in diagram mode and waits for words.
    public func drawClipboard() {
        guard let clip = captureClipboardTextOrFile() else {
            openQuickChat(mode: .visual)
            return
        }
        withTranscript(clip) { [weak self] in self?.floating.present(ingested: $0, command: .diagrama) }
    }

    /// Does one thing with a text the center read from the screen. It stays on the model that read it, never another one.
    public func act(
        on text: String,
        from app: String,
        request: String,
        draws: Bool,
        with profile: PrismProfile,
        imagePNGData: Data? = nil,
        imagePixelSize: CGSize? = nil
    ) {
        launchToken &+= 1
        let source = IngestedText(
            text: text,
            sourceAppName: app,
            method: "Tela",
            imagePNGData: imagePNGData,
            imagePixelSize: imagePixelSize
        )
        floating.present(ingested: source, request: request, draws: draws, profile: profile)
    }

    /// Opens the chat already listening, with the copied text as the subject. A second press sends what was said.
    public func talkAboutClipboard() {
        if floating.sendDictation() { return }
        guard let clip = captureClipboardTextOrFile() else {
            openQuickChat(startVoiceListening: true)
            return
        }
        withTranscript(clip) { [weak self] in self?.floating.presentVoice(about: $0) }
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
        let isAutoRunningPrompt = autoRun
            && !(initialPrompt?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
        let resolvedWorkspace = workspacePath.flatMap { PrismWorkspaceStore.validateDirectory($0) == nil ? nil : $0 }
        // Security (P1): never switch an auto-running prompt to Pi Full Power with shell and file tools.
        let shouldPreferPi = preferPiFullPower
            || (!isAutoRunningPrompt && resolvedWorkspace != nil && PrismWorkspaceStore.shared.autoActivatePiOnFolderAttach)
        floating.presentQuickChat(
            prompt: initialPrompt,
            mode: mode,
            displayPrompt: displayPrompt,
            workspacePath: resolvedWorkspace,
            title: sessionTitle,
            preferPiFullPower: shouldPreferPi,
            autoRun: autoRun,
            startVoiceListening: startVoiceListening
        )
    }

    /// Opens the selected text. Without a selection it opens an empty chat and never sends the clipboard.
    /// Presses during a capture are ignored.
    public func analyzeSelectedText() {
        guard selectionCapture == nil else { return }
        selectionCapture = Task { @MainActor [weak self] in
            let selected = await SelectedTextIngestor.captureSelectedText()
            guard let self else { return }
            self.selectionCapture = nil
            if let selected {
                self.presentSmartIngested(selected)
                return
            }
            self.launchToken &+= 1
            self.floating.newChat()
            if !AXIsProcessTrusted() {
                ToastHUD.shared.show(
                    title: "Sem acesso ao texto selecionado",
                    subtitle: "Ative o Veto em Ajustes › Privacidade › Acessibilidade",
                    symbolName: "hand.raised",
                    accent: MiniBoxTheme.signalAmber
                )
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
                title: "O Radar está desligado",
                subtitle: "Ligue nos ajustes do Veto",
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
                title: "Resumindo para o Radar…",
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
                sourceName: "Chat · \(ingested.sourceAppName)",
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
                    title: "Está no Radar por \(Self.formatTTL(ttl))",
                    subtitle: "\(distilled.headline) · guardado no Chat",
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

    public func presentCard(for text: String, source: String = "Veto") {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        presentSmartIngested(IngestedText(text: trimmed, sourceAppName: source, method: "Direct"))
    }

    public func openTranscriptOrFile() {
        let panel = NSOpenPanel()
        panel.title = "Abrir documento no Chat"
        panel.prompt = "Abrir"
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.allowedContentTypes = PrismDocumentLoader.allowedContentTypes

        MiniBoxFilePicker.open(panel) { [weak self] urls in
            guard let url = urls.first else { return }
            self?.openDocumentURL(url)
        }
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
            floating.present(ingested: ingested)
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

    private func presentSmartIngested(_ ingested: IngestedText) {
        withTranscript(ingested) { [weak self] in self?.floating.present(ingested: $0) }
    }

    /// A video link becomes its transcript first. A newer request cancels the older one.
    private func withTranscript(_ ingested: IngestedText, then open: @escaping @MainActor (IngestedText) -> Void) {
        launchToken &+= 1
        let requestToken = launchToken
        if let videoID = PrismYouTubeTranscriptFetcher.extractVideoID(from: ingested.text) {
            ToastHUD.shared.show(
                title: "Fetching YouTube Transcript…",
                subtitle: "Video ID: \(videoID)",
                symbolName: "play.rectangle.fill",
                accent: MiniBoxTheme.signalRed,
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
                    open(resolved)
                } catch {
                    guard self.launchToken == requestToken else { return }
                    ToastHUD.shared.show(
                        title: "Transcript Unavailable",
                        subtitle: error.localizedDescription,
                        symbolName: "exclamationmark.triangle.fill",
                        accent: MiniBoxTheme.signalAmber,
                        duration: 4.5
                    )
                    open(ingested)
                }
            }
            return
        }
        open(ingested)
    }

    // MARK: - Saved Sessions

    /// Opens the main window on the Chat with "buscar nas conversas" already holding the words.
    public func searchConversations(_ query: String) {
        onOpenMainWindow?()
        let window = chat.main
        window.search.reset()
        window.isSearchOpen = true
        window.search.query = query
    }

    public func openSavedSession(id: UUID) {
        launchToken &+= 1
        guard !floating.presentSaved(id) else { return }
        ToastHUD.shared.show(title: "Não achei esta conversa", subtitle: "Ela pode ter sido apagada", symbolName: "bubble.left",
                             accent: MiniBoxTheme.signalAmber)
    }

    /// ⌥⌘E: Hide / show the active Prism Card without closing or cancelling the session.
    /// If no Prism window is currently open, seamlessly reopens the most recent saved session.
    public func toggleWindowVisibility() {
        if floating.toggleVisibility() { return }
        if !reopenLastSession() {
            openQuickChat()
        }
    }

    @discardableResult
    public func reopenLastSession() -> Bool {
        launchToken &+= 1
        if floating.reopenLast() {
            return true
        }
        ToastHUD.shared.show(
            title: "Nenhuma conversa ainda",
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
            floating.present(ingested: ingested, instruction: payload.initialInstruction)
        }
    }

    // MARK: - Image Studio

    /// The last picture opened in the Studio, for tests and for the host.
    public private(set) var lastImageStudioHandoff: MiniBoxImageStudioHandoff?

    /// Opens a picture in the Image Studio of a new conversation in the main window. The host shows the Chat page first.
    @discardableResult
    public func openImageStudio(_ handoff: MiniBoxImageStudioHandoff) -> PrismCardSession {
        launchToken &+= 1
        lastImageStudioHandoff = handoff
        let size = ChatImageStudioState.pixelSize(of: handoff.imagePNGData)
        let session: PrismCardSession
        if chat.main.session.imageStudio?.original?.imageData == handoff.imagePNGData {
            session = chat.main.session
        } else {
            session = PrismCardSession(ingested: IngestedText(
                text: "",
                sourceAppName: handoff.sourceLabel,
                method: "Estúdio de Imagem",
                imagePNGData: handoff.imagePNGData,
                imagePixelSize: size
            ))
        }
        session.openImageStudio(with: handoff)
        chat.show(session, in: chat.main)
        return session
    }

    /// The Chat session the main window shows now.
    public var mainWindowSession: PrismCardSession { chat.main.session }

    // MARK: - Audio Brief Actions

    public func briefSelectedText() {
        Task { @MainActor [weak self] in
            guard let self else { return }
            self.pendingAudioSessionID = nil
            if let selected = await SelectedTextIngestor.captureSelectedText() {
                self.audioHUDController.startBriefing(input: .init(selected), directRead: false)
            } else if let clip = SelectedTextIngestor.captureClipboardText() {
                ToastHUD.shared.show(
                    title: "Briefing Clipboard Text",
                    subtitle: "No selection detected — grant Accessibility for direct selection",
                    symbolName: "waveform",
                    accent: AudioBriefTheme.accent
                )
                self.audioHUDController.startBriefing(input: .init(clip), directRead: false)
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

    public func briefText(
        _ text: String,
        source: String = "Veto",
        directRead: Bool = false,
        sessionID: UUID? = nil
    ) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        pendingAudioSessionID = sessionID
        let input = AudioBriefInput(
            text: trimmed,
            sourceAppName: source,
            captureMethod: sessionID != nil ? "Conversa" : "Direct"
        )
        audioHUDController.startBriefing(input: input, directRead: directRead)
    }

    public func toggleAudioPlayback() {
        audioHUDController.togglePlayPause()
    }

    // MARK: - Views

    public func makeMainView() -> AnyView? {
        AnyView(
            ChatHome(chat: chat) { [weak self] in self?.floating.moveToFloating() }
        )
    }
}

// MARK: - Estúdio place

extension PrismMiniApp {
    /// The Darkroom Image Studio as its own place of the main window. It shows the Studio the Chat has open, else the
    /// latest SnapShot capture, else the empty stage that takes a dropped picture.
    public func makeStudioView() -> AnyView {
        AnyView(PrismStudioPlace(chat: chat, place: studioPlace, latest: latestCaptureForStudio) { [weak self] in
            self?.onOpenMainWindow?()
        })
    }
}

/// The Studio the Estúdio place owns while the Chat has none.
@MainActor @Observable
final class PrismStudioPlaceModel {
    var session: PrismCardSession?
    var emptyState: ChatImageStudioState?

    /// Opens the chat drawer beside the picture, in the Estúdio: the conversation moves into the Chat's main window state,
    /// which this place then draws. Nothing moves the window to another place.
    func openChat(_ state: ChatImageStudioState, chat: ChatCoordinator, ask: ((PrismCardSession) -> Void)? = nil) {
        let chatSession = chat.main.session.imageStudio != nil && chat.main.session.isImageStudioVisible ? chat.main.session : nil
        // A file opened on the empty stage or a first generation has no conversation yet.
        if chatSession == nil, session == nil, let original = state.original {
            let handoff = MiniBoxImageStudioHandoff(imagePNGData: original.imageData, sourceLabel: state.sourceLabel)
            session = Self.session(for: handoff, state: state)
            emptyState = nil
        }
        guard let target = chatSession ?? session else { return }
        // A question shows its answer: the conversation opens as a column even in a narrow window.
        if ask != nil { state.revealChat() } else { state.isChatDrawerOpen = true }
        ask?(target)
        if target !== chat.main.session {
            chat.show(target, in: chat.main)
            session = nil
        }
    }

    /// Loads the latest capture once; with none, keeps one empty stage.
    func prepare(chatHasStudio: Bool, latest: (@MainActor () -> MiniBoxImageStudioHandoff?)?) {
        guard !chatHasStudio, session == nil else { return }
        if let handoff = latest?() {
            session = Self.session(for: handoff)
            emptyState = nil
        } else if emptyState == nil {
            emptyState = ChatImageStudioState()
        }
    }

    static func session(for handoff: MiniBoxImageStudioHandoff, state: ChatImageStudioState? = nil) -> PrismCardSession {
        let session = PrismCardSession(ingested: IngestedText(
            text: "",
            sourceAppName: handoff.sourceLabel,
            method: "Estúdio de Imagem",
            imagePNGData: handoff.imagePNGData,
            imagePixelSize: ChatImageStudioState.pixelSize(of: handoff.imagePNGData)
        ))
        session.openImageStudio(with: handoff, state: state)
        return session
    }
}

/// The Estúdio place hands the same image history to Chat when its conversation is requested.
struct PrismStudioPlace: View {
    let chat: ChatCoordinator
    @Bindable var place: PrismStudioPlaceModel
    let latest: (@MainActor () -> MiniBoxImageStudioHandoff?)?
    let onOpenChat: () -> Void

    /// The Chat's own Studio, while it is open there.
    private var chatSession: PrismCardSession? {
        let session = chat.main.session
        return session.imageStudio != nil && session.isImageStudioVisible ? session : nil
    }
    private var session: PrismCardSession? { chatSession ?? place.session }
    private var state: ChatImageStudioState? { session?.imageStudio ?? place.emptyState }

    var body: some View {
        ZStack {
            if chatSession != nil {
                // The conversation opens as the Estúdio's own drawer, here: the window stays on the Estúdio.
                ChatView(chat: chat, window: chat.main)
            } else if let state {
                ChatImageStudioView(state: state, session: session, onOpenChat: { place.openChat(state, chat: chat) },
                                    onAskChat: { instruction, title in
                    place.openChat(state, chat: chat) { $0.askChatAboutStudioImage(instruction: instruction, displayPrompt: title) }
                })
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onAppear { place.prepare(chatHasStudio: chatSession != nil, latest: latest) }
        .onChange(of: chatSession == nil) { wasGone, isGone in
            // "Fechar o Estúdio" leaves the picture: the conversation about it goes on in the Chat.
            if !wasGone, isGone { onOpenChat() }
        }
        .onDrop(of: [.fileURL], isTargeted: nil, perform: drop)
    }

    private func drop(_ providers: [NSItemProvider]) -> Bool {
        guard let provider = providers.first else { return false }
        let model = place
        _ = provider.loadObject(ofClass: URL.self) { url, _ in
            guard let url, let png = Self.pngData(at: url) else { return }
            let name = url.lastPathComponent
            Task { @MainActor in
                model.session = PrismStudioPlaceModel.session(for: MiniBoxImageStudioHandoff(imagePNGData: png, sourceLabel: name))
                model.emptyState = nil
            }
        }
        return true
    }

    /// The picture of a dropped file as PNG, or nil when the file is not a picture.
    nonisolated static func pngData(at url: URL) -> Data? {
        guard let data = try? Data(contentsOf: url), let image = NSBitmapImageRep(data: data) else { return nil }
        return image.representation(using: .png, properties: [:])
    }
}

extension PrismMiniApp {
    /// Notes that an answer in Radar may quote.
    public var contextSnippets: [MiniBoxPrismSnippet] {
        PrismSessionStore.shared.sortedIndex.prefix(20).compactMap { session in
            guard !session.preview.isEmpty else { return nil }
            return .init(id: session.id, title: session.title, preview: session.preview, pinned: session.isPinned)
        }
    }
}
