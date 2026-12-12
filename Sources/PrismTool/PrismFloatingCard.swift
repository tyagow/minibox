import AppKit
import MiniBoxCore
import Observation
import SwiftUI
import UniformTypeIdentifiers

private let prismAccent = Color(red: 0.36, green: 0.44, blue: 0.96)
private let prismAccentNS = NSColor(srgbRed: 0.36, green: 0.44, blue: 0.96, alpha: 1)

public struct PrismConversationTurn: Identifiable, Equatable, Sendable {
    public let id: UUID
    public let prompt: String?
    public let displayPrompt: String?
    public var markdown: String {
        didSet { segments = PrismRichMarkdownParser.parse(markdown, isRunning: isRunning) }
    }
    private(set) var segments: [PrismMarkdownSegment]
    let promptSegments: [PrismMarkdownSegment]
    public var visualArtifact: PrismVisualArtifact?
    public var deSlopReport: DeSlopReport?
    public var calmBrief: PrismCalmBrief?
    public var webSources: [PrismWebSource]
    // Transient provider output. Never put reasoning in history, context or handoffs.
    var thinkingText = ""
    /// What Prism did for the model in this run: searches and pages. Shown live.
    var steps: [String] = []
    var thinkingStarted: ContinuousClock.Instant?
    var thinkingDurationMs: Int?
    var tokensPerSecond: Double?
    /// Another model answered. The user always sees which one and why.
    static let fallbackPrefix = "Seu modelo não respondeu. "
    var fallbackNotice: String? { metrics.flatMap { $0.hasPrefix(Self.fallbackPrefix) ? $0 : nil } }
    var speedLabel: String? { tokensPerSecond.map { String(format: "%.0f tok/s", $0) } }

    mutating func receiveThinking(_ text: String, at now: ContinuousClock.Instant = .now) {
        if thinkingStarted == nil { thinkingStarted = now }
        thinkingText = text
    }

    mutating func finishThinking(at now: ContinuousClock.Instant = .now) {
        guard let start = thinkingStarted, thinkingDurationMs == nil else { return }
        let parts = (now - start).components
        thinkingDurationMs = Int(parts.seconds * 1000 + parts.attoseconds / 1_000_000_000_000_000)
    }

    public var status: String
    public var metrics: String?
    public var error: String?
    public var isRunning: Bool {
        didSet { if oldValue != isRunning { segments = PrismRichMarkdownParser.parse(markdown, isRunning: isRunning) } }
    }
    public let tier: PrismTier

    public init(
        id: UUID = UUID(),
        prompt: String?,
        displayPrompt: String? = nil,
        markdown: String = "",
        visualArtifact: PrismVisualArtifact? = nil,
        deSlopReport: DeSlopReport? = nil,
        calmBrief: PrismCalmBrief? = nil,
        webSources: [PrismWebSource] = [],
        status: String = "",
        metrics: String? = nil,
        error: String? = nil,
        isRunning: Bool = true,
        tier: PrismTier
    ) {
        self.id = id
        self.prompt = prompt
        self.displayPrompt = displayPrompt
        self.promptSegments = PrismRichMarkdownParser.parse(displayPrompt ?? prompt ?? "", isRunning: false)
        self.markdown = markdown
        self.segments = PrismRichMarkdownParser.parse(markdown, isRunning: isRunning)
        self.visualArtifact = visualArtifact ?? PrismOutputParser.extractVisualArtifact(from: markdown)
        self.deSlopReport = deSlopReport
        self.calmBrief = calmBrief
        self.webSources = webSources
        self.status = status
        self.metrics = metrics
        self.error = error
        self.isRunning = isRunning
        self.tier = tier
    }

    /// The model stopped to use a tool. Its next thoughts replace the old ones.
    mutating func beginStep(_ step: String) {
        steps.append(step)
        status = step + "…"
        markdown = ""
        thinkingText = ""
        thinkingStarted = nil
        thinkingDurationMs = nil
    }

    static let interruptedLabel = "Interrompido"

    /// True when the request stopped before its answer finished. The question and any partial answer stay.
    public var isInterrupted: Bool { error == Self.interruptedLabel || metrics == Self.interruptedLabel }

    /// Ends a running turn. Without an answer it becomes retryable, and a partial answer stays readable.
    mutating func interrupt() {
        guard isRunning else { return }
        finishThinking()
        status = ""
        isRunning = false
        if markdown.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { error = Self.interruptedLabel }
        else { metrics = Self.interruptedLabel }
    }

    public init(stored: PrismStoredTurn) {
        self.id = stored.id
        self.prompt = stored.prompt
        self.displayPrompt = stored.displayPrompt
        self.promptSegments = PrismRichMarkdownParser.parse(stored.displayPrompt ?? stored.prompt ?? "", isRunning: false)
        self.markdown = stored.markdown
        self.segments = PrismRichMarkdownParser.parse(stored.markdown, isRunning: false)
        self.visualArtifact = stored.visualArtifact ?? PrismOutputParser.extractVisualArtifact(from: stored.markdown)
        self.deSlopReport = stored.deSlopReport
        self.calmBrief = stored.calmBrief
        self.webSources = stored.webSources ?? []
        self.status = ""
        self.metrics = stored.metrics
        self.error = stored.error
        // Before v5.1.1 an unanswered tool request was saved as the answer.
        if !PrismToolText.requests(in: stored.markdown).isEmpty, PrismToolText.visible(stored.markdown).isEmpty {
            self.markdown = ""
            self.segments = []
            self.error = "O modelo pediu uma busca na web e parou. Agora o Chat faz a busca."
        }
        self.isRunning = false
        self.tier = stored.tier
    }

    public func toStoredTurn() -> PrismStoredTurn {
        PrismStoredTurn(
            id: id,
            prompt: prompt,
            displayPrompt: displayPrompt,
            markdown: markdown,
            visualKind: visualArtifact?.kind,
            visualSource: visualArtifact?.rawSource,
            visualCaption: nil,
            deSlopReport: deSlopReport,
            calmBrief: calmBrief,
            webSources: webSources.isEmpty ? nil : webSources,
            metrics: metrics,
            error: error,
            tier: tier
        )
    }

    /// Extracts the sharpest single-line takeaway / TL;DR from this turn for 1-click memory capture.
    public func extractMemorySnippet() -> String? {
        if let tldr = deSlopReport?.tldr.trimmingCharacters(in: .whitespacesAndNewlines), !tldr.isEmpty {
            return tldr
        }
        let raw = markdown.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !raw.isEmpty else { return nil }
        for rawLine in raw.components(separatedBy: .newlines) {
            var line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            if line.isEmpty || line.hasPrefix("```") { continue }
            line = line
                .replacingOccurrences(of: "**TL;DR:**", with: "")
                .replacingOccurrences(of: "**TL;DR**:", with: "")
                .replacingOccurrences(of: "TL;DR:", with: "")
                .replacingOccurrences(of: "**", with: "")
                .replacingOccurrences(of: "### ", with: "")
                .replacingOccurrences(of: "## ", with: "")
                .replacingOccurrences(of: "# ", with: "")
                .trimmingCharacters(in: CharacterSet(charactersIn: " -•*"))
            if line.count >= 6 {
                if line.count > 220 {
                    return String(line.prefix(218)).trimmingCharacters(in: .whitespaces) + "…"
                }
                return line
            }
        }
        return nil
    }
}

private struct DistilledMemoryPayload: Decodable {
    let summary: String?
    let notes: [String]?
}

@MainActor
@Observable
public final class PrismCardSession {
    public static let glassModeDefaultsKey = "minibox.prism.glassMode"
    public static let autoScrollDefaultsKey = "minibox.prism.autoScrollOnFinish"
    public static let windowPinDefaultsKey = "minibox.prism.cardPinned"
    public static let windowFrameDefaultsKey = "minibox.prism.cardFrame"

    public let sessionID: UUID
    public let createdAt: Date
    /// An anonymous conversation lives only in memory. It never reaches the history, the search, the memory or another app.
    public let isEphemeral: Bool
    static let ephemeralTitle = "Conversa anônima"
    public var title: String
    public var ingested: IngestedText
    public var selectedTier: PrismTier = .quickSummary
    public var chatMode: PrismChatMode = .fast
    public var profileOverride: PrismProfile? = nil
    public var isTickerDraft = false
    public var workspacePath: String? = nil
    public var commandText: String = ""
    var studioID: PrismChatArtifact.ID?
    private var lastStreamedVisual: PrismChatArtifact.ID?

    public var turns: [PrismConversationTurn] = []
    fileprivate var splashRecovery: String?
    public var isPinned: Bool {
        didSet {
            UserDefaults.standard.set(isPinned, forKey: Self.windowPinDefaultsKey)
        }
    }
    public var isSessionPinned: Bool = false
    public var showSourcePreview: Bool = false
    public var memory: PrismItemMemory
    public var systemContext: PrismSystemContext?
    public var audioFilePath: String?
    public var isDistillingMemory: Bool = false
    private var healingSources: [UUID: Set<String>] = [:]
    var healingTurnIDs: Set<UUID> { Set(healingSources.keys) }
    public var isHealingMermaid: Bool { !healingTurnIDs.isEmpty }
    public var loadedFromCache: Bool = false
    public var isTranslucent: Bool {
        didSet {
            UserDefaults.standard.set(isTranslucent, forKey: Self.glassModeDefaultsKey)
        }
    }

    public var effectiveProfile: PrismProfile {
        profileOverride ?? PrismConfigStore.shared.routing[chatMode.routingTier]
    }

    public var workspaceDisplayName: String? {
        guard let workspacePath, !workspacePath.isEmpty else { return nil }
        let name = URL(fileURLWithPath: workspacePath).lastPathComponent
        return name.isEmpty ? "/" : name
    }

    public var isFullPowerWorkspaceActive: Bool {
        workspacePath != nil && !effectiveProfile.backend.usesHTTP
    }

    /// Resolves the runtime execution profile for a tier, hydrating any inline API key configured for the same
    /// backend AND byte-identical `resolvedEndpointURL` in `PrismConfigStore` without ever persisting raw secrets in session JSON.
    public func resolvedExecutionProfile(for tier: PrismTier) -> PrismProfile {
        guard var profile = profileOverride else {
            return PrismConfigStore.shared.routing[tier]
        }
        if profile.apiKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            let targetEndpoint = profile.resolvedEndpointURL
            let routing = PrismConfigStore.shared.routing
            let candidates = [routing[tier], routing.summary, routing.visual, routing.agent, routing.audioBrief]
            if let matched = candidates.first(where: {
                $0.backend == profile.backend
                    && $0.resolvedEndpointURL.utf8.elementsEqual(targetEndpoint.utf8)
                    && !$0.apiKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            }) {
                profile.apiKey = matched.apiKey
            }
        }
        return profile
    }

    public var isRunning: Bool {
        turns.contains(where: \.isRunning)
    }

    public var latestMarkdown: String {
        guard let last = turns.last(where: { !$0.markdown.isEmpty }) else { return "" }
        return last.deSlopReport?.formattedMarkdown ?? last.markdown
    }

    public var hasOriginalSourceText: Bool {
        !ingested.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    /// Canonical full-source handoff text used for the header Audio Brief.
    /// Always prefers the complete original selected text so Audio Brief never summarizes a summary,
    /// falling back to `latestMarkdown` only when no source text exists (e.g. screenshot Vision or scratchpad).
    public var fullSourceHandoffText: String {
        let raw = ingested.text.trimmingCharacters(in: .whitespacesAndNewlines)
        if !raw.isEmpty { return raw }
        return latestMarkdown.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    @ObservationIgnored
    public var onTurnCompleted: (@MainActor (_ session: PrismCardSession) -> Void)?

    private var activeTask: Task<Void, Never>?
    private var distillTask: Task<Void, Never>?
    @ObservationIgnored private var attemptedMermaidRepairs: [UUID: Set<String>] = [:]
    private var hasDerivedAnswerTitle: Bool = false
    private var lastAutoDistilledTurnCount: Int = 0

    public init(ingested: IngestedText, isEphemeral: Bool = false) {
        self.isEphemeral = isEphemeral
        self.sessionID = UUID()
        self.createdAt = Date()
        self.ingested = ingested
        let hasContent = !ingested.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || ingested.hasImage
        if isEphemeral {
            self.title = Self.ephemeralTitle
        } else if hasContent {
            self.title = PrismSessionRecord.deriveTitle(
                sourceText: ingested.text,
                firstMarkdown: "",
                sourceAppName: ingested.sourceAppName,
                hasImage: ingested.hasImage
            )
        } else {
            self.title = (ingested.method == "Quick Chat" || ingested.sourceAppName == "Quick Chat")
                ? "Quick Chat"
                : "New Scratchpad"
        }
        self.memory = PrismItemMemory()
        self.systemContext = nil
        self.audioFilePath = nil
        self.isSessionPinned = false
        self.showSourcePreview = ingested.hasImage
        self.isPinned = UserDefaults.standard.bool(forKey: Self.windowPinDefaultsKey)
        if UserDefaults.standard.object(forKey: Self.glassModeDefaultsKey) == nil {
            self.isTranslucent = true
        } else {
            self.isTranslucent = UserDefaults.standard.bool(forKey: Self.glassModeDefaultsKey)
        }
        if hasContent {
            persistToStore()
        }
    }

    public init(record: PrismSessionRecord, imagePNGData: Data?) {
        self.isEphemeral = false
        self.sessionID = record.id
        self.createdAt = record.createdAt
        self.title = record.title
        let pixelSize: CGSize? = {
            if let width = record.imagePixelWidth, let height = record.imagePixelHeight, width > 0, height > 0 {
                return CGSize(width: width, height: height)
            }
            return nil
        }()
        let restoredIngested = IngestedText(
            text: record.sourceText,
            sourceAppName: record.sourceAppName,
            method: record.captureMethod,
            imagePNGData: imagePNGData,
            imagePixelSize: pixelSize
        )
        let restoredTurns = record.turns.map { PrismConversationTurn(stored: $0) }
        self.ingested = restoredIngested
        self.turns = restoredTurns
        self.memory = record.memory
        self.systemContext = record.systemContext
        self.audioFilePath = record.audioFilePath
        self.selectedTier = record.selectedTier
        self.chatMode = record.chatMode ?? PrismChatMode(tier: record.selectedTier)
        self.profileOverride = record.profileOverride?.sanitizedForSessionStorage()
        self.workspacePath = record.workspacePath
        self.isSessionPinned = record.isPinned
        self.isTickerDraft = record.isTickerDraft
        self.hasDerivedAnswerTitle = record.turns.contains(where: { !$0.markdown.isEmpty })
        self.lastAutoDistilledTurnCount = restoredTurns.filter { !$0.isRunning && $0.error == nil && !$0.markdown.isEmpty }.count
        self.showSourcePreview = restoredIngested.hasImage
        if UserDefaults.standard.object(forKey: Self.glassModeDefaultsKey) == nil {
            self.isTranslucent = true
        } else {
            self.isTranslucent = UserDefaults.standard.bool(forKey: Self.glassModeDefaultsKey)
        }
        self.isPinned = UserDefaults.standard.bool(forKey: Self.windowPinDefaultsKey)
    }

    @discardableResult
    public func persistToStore() -> Bool {
        guard !isEphemeral else { return false }
        // A running turn is stored as interrupted, so its question survives a session switch or a quit.
        let storedTurns = turns.map { turn in
            var stored = turn
            stored.interrupt()
            return stored
        }
        let hasText = !ingested.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        // A folder or a system context alone is only setup. An empty chat never reaches the history.
        guard hasText || ingested.hasImage || !storedTurns.isEmpty || !memory.isEmpty || audioFilePath != nil else {
            return false
        }

        // Avoid clobbering audioFilePath if AudioBrief attached one asynchronously to this session
        if audioFilePath == nil,
           let existingPath = PrismSessionStore.shared.index.first(where: { $0.id == sessionID })?.audioFilePath {
            audioFilePath = existingPath
        }

        // Update title cleanly from first completed answer (or first question in pure Quick Chat)
        let isDefaultTitle = title == "New Scratchpad"
            || title == "Quick Chat"
            || ["Nota ·", "Imagem ·", "Prism Note ·", "Vision Capture ·"].contains { title.hasPrefix($0) }
        if let firstAnswerTurn = turns.first(where: { !$0.isRunning && $0.error == nil && !$0.markdown.isEmpty }) {
            let answerMarkdown = firstAnswerTurn.calmBrief?.onlyThingThatMatters
                ?? firstAnswerTurn.deSlopReport?.formattedMarkdown ?? firstAnswerTurn.markdown
            if !hasDerivedAnswerTitle || isDefaultTitle {
                let firstQuestion = (storedTurns.first?.prompt ?? storedTurns.first?.displayPrompt ?? "")
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                if !hasText && !ingested.hasImage && !firstQuestion.isEmpty {
                    title = PrismSessionRecord.deriveTitle(
                        sourceText: firstQuestion,
                        firstMarkdown: "",
                        sourceAppName: ingested.sourceAppName,
                        hasImage: false
                    )
                } else {
                    title = PrismSessionRecord.deriveTitle(
                        sourceText: ingested.text,
                        firstMarkdown: answerMarkdown,
                        sourceAppName: ingested.sourceAppName,
                        hasImage: ingested.hasImage
                    )
                }
                hasDerivedAnswerTitle = true
            }

            // Auto-seed memory summary from first TL;DR sentence if empty
            if memory.summary.isEmpty, let snippet = firstAnswerTurn.extractMemorySnippet() {
                memory.summary = snippet
                memory.updatedAt = Date()
            }
        } else if title == "New Scratchpad" || title == "Quick Chat" {
            let fallbackPrompt = storedTurns.first?.prompt ?? storedTurns.first?.displayPrompt ?? ""
            if hasText || !fallbackPrompt.isEmpty || ingested.hasImage {
                title = PrismSessionRecord.deriveTitle(
                    sourceText: hasText ? ingested.text : fallbackPrompt,
                    firstMarkdown: "",
                    sourceAppName: ingested.sourceAppName,
                    hasImage: ingested.hasImage
                )
            }
        }

        let record = PrismSessionRecord(
            id: sessionID,
            title: title,
            sourceAppName: ingested.sourceAppName,
            captureMethod: ingested.method,
            sourceText: ingested.text,
            imageFileName: ingested.hasImage ? "\(sessionID.uuidString).png" : nil,
            imagePixelWidth: ingested.imagePixelSize.map { Double($0.width) },
            imagePixelHeight: ingested.imagePixelSize.map { Double($0.height) },
            turns: storedTurns.map { $0.toStoredTurn() },
            memory: memory,
            systemContext: systemContext,
            audioFilePath: audioFilePath,
            selectedTier: selectedTier,
            chatMode: chatMode,
            profileOverride: profileOverride?.sanitizedForSessionStorage(),
            workspacePath: workspacePath,
            createdAt: createdAt,
            updatedAt: Date(),
            isPinned: isSessionPinned,
            isTickerDraft: isTickerDraft
        )
        return PrismSessionStore.shared.saveSession(record, imagePNGData: ingested.imagePNGData)
    }

    public func updateIngestedSource(_ newIngested: IngestedText) {
        ingested = newIngested
        if !hasDerivedAnswerTitle, !isEphemeral {
            title = PrismSessionRecord.deriveTitle(
                sourceText: newIngested.text,
                firstMarkdown: "",
                sourceAppName: newIngested.sourceAppName,
                hasImage: newIngested.hasImage
            )
        }
        persistToStore()
    }

    public func setExplicitTitle(_ newTitle: String) {
        let cleaned = newTitle
            .replacingOccurrences(of: "\n", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty, !isEphemeral else { return }
        title = cleaned
        hasDerivedAnswerTitle = true
    }

    public func setChatMode(_ mode: PrismChatMode) {
        let didChange = (chatMode != mode || selectedTier != mode.routingTier)
        chatMode = mode
        selectedTier = mode.routingTier
        if didChange {
            persistToStore()
        }
    }

    /// Switches model, harness, and/or effort on the fly without resetting turns, memory, or visual state.
    public func setProfileOverride(_ profile: PrismProfile?) {
        let sanitized = profile?.sanitizedForSessionStorage()
        guard profileOverride != sanitized else { return }
        profileOverride = sanitized
        splashRecovery = nil
        persistToStore()
    }

    fileprivate func switchSplash(to tier: MiniBoxSplashTier) {
        let state = MiniBoxSplashTierState.shared
        guard state.installedTiers.contains(tier), state.switchingTo == nil else { return }
        let previous = profileOverride
        let next = PrismProfile(backend: .splashLocal, model: tier.defaultModelID, effort: effectiveProfile.effort,
                                endpointURL: tier.endpointURL, timeoutSeconds: effectiveProfile.timeoutSeconds)
        setProfileOverride(next)
        Task {
            let ready = await state.switchTo(tier)
            guard profileOverride == next else { return }
            if ready {
                splashRecovery = nil
                PrismModelSwitcherSearch.remember(next)
            } else {
                setProfileOverride(previous)
                splashRecovery = state.statusMessage ?? "Splash indisponível"
            }
        }
    }

    /// Attaches, navigates, or detaches a workspace folder on this session without losing turns or memory.
    /// When attaching a folder on an HTTP backend with `autoEnableFullPower == true` and `pi` installed,
    /// automatically activates Pi CLI Full Power (`default`, `.low`).
    public func setWorkspacePath(_ path: String?, autoEnableFullPower: Bool = true) {
        guard let rawPath = path else {
            if workspacePath != nil {
                workspacePath = nil
                persistToStore()
            }
            return
        }

        guard let validURL = PrismWorkspaceStore.validateDirectory(rawPath) else {
            return
        }
        let validPath = validURL.path
        workspacePath = validPath
        PrismWorkspaceStore.shared.recordRecentFolder(validPath)

        if autoEnableFullPower,
           PrismWorkspaceStore.shared.autoActivatePiOnFolderAttach,
           PrismWorkspaceStore.isPiCLIInstalled(),
           effectiveProfile.backend.usesHTTP {
            profileOverride = PrismProfile(backend: .piCLI, model: "default", effort: .low)
            let folderLabel = validURL.lastPathComponent.isEmpty ? "/" : validURL.lastPathComponent
            ToastHUD.shared.show(
                title: "Pi Full Power Ativo · \(folderLabel)",
                subtitle: "Qwen 4 com acesso real a read/bash/edit/write nesta pasta",
                symbolName: "bolt.fill",
                accent: MiniBoxTheme.signalGreen
            )
        }
        persistToStore()
    }

    /// 1-click switch to Pi CLI Full Power (`default` / `.low`) preserving all turns and memory.
    public func activatePiFullPower() {
        profileOverride = PrismProfile(backend: .piCLI, model: "default", effort: .low)
        persistToStore()
        let folderSuffix = workspaceDisplayName.map { " · \($0)" } ?? ""
        ToastHUD.shared.show(
            title: "Pi Full Power Ativo\(folderSuffix)",
            subtitle: "Pi CLI · Qwen 4 pronto com ferramentas reais",
            symbolName: "bolt.fill",
            accent: MiniBoxTheme.signalGreen
        )
    }

    /// Appends `@relative/path ` cleanly into `commandText` for quick file references.
    public func insertFileMention(_ relativePath: String) {
        var cleaned = relativePath.trimmingCharacters(in: .whitespacesAndNewlines)
        if cleaned.hasPrefix("@") {
            cleaned.removeFirst()
            cleaned = cleaned.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        guard !cleaned.isEmpty else { return }
        let token = "@\(cleaned) "
        if commandText.isEmpty {
            commandText = token
        } else if commandText.last?.isWhitespace == true {
            commandText += token
        } else {
            commandText += " \(token)"
        }
    }

    public func run(
        tier: PrismTier? = nil,
        instruction: String? = nil,
        displayPrompt: String? = nil,
        useWebSearch: Bool = false,
        includeVault: Bool = false,
        executionProfile: PrismProfile? = nil
    ) {
        interruptActiveRun()
        let effectiveTier = tier ?? chatMode.routingTier
        selectedTier = effectiveTier
        if executionProfile == nil, useWebSearch && effectiveTier == .quickSummary {
            chatMode = .web
        } else if tier != nil && executionProfile == nil {
            chatMode = PrismChatMode(tier: effectiveTier)
        }
        let profile = executionProfile ?? resolvedExecutionProfile(for: effectiveTier)

        let trimmedInstruction = instruction?.trimmingCharacters(in: .whitespacesAndNewlines)
        let normalizedPrompt = (trimmedInstruction?.isEmpty == false) ? trimmedInstruction : nil

        // Capture completed prior turns for real multi-turn conversation context
        let priorContext: [(question: String, answer: String)] = turns.compactMap { turn in
            guard !turn.markdown.isEmpty, turn.error == nil else { return nil }
            let q = turn.displayPrompt ?? turn.prompt ?? (ingested.hasImage ? "Analyze the screenshot." : "Summarize the selected text.")
            return (q, turn.deSlopReport?.formattedMarkdown ?? turn.markdown)
        }

        // Resolve the best web search query when live web search is requested (current prompt, or prior topic when verifying)
        let resolvedWebQuery: String? = {
            guard useWebSearch else { return nil }
            if let q = normalizedPrompt, !q.isEmpty {
                let lower = q.lowercased()
                let isFollowUpVerify = lower.contains("verifique") || lower.contains("confira") || lower.contains("atualize") || lower.contains("fontes atuais")
                if isFollowUpVerify, let topic = priorContext.last?.question, !topic.isEmpty {
                    return topic
                }
                return q
            }
            return priorContext.last?.question ?? (ingested.text.isEmpty ? nil : String(ingested.text.prefix(160)))
        }()

        let newTurn = PrismConversationTurn(
            prompt: normalizedPrompt,
            displayPrompt: displayPrompt,
            status: useWebSearch ? "Buscando na web…" : "Chamando \(profile.badgeLabel)…",
            isRunning: true,
            tier: effectiveTier
        )
        let turnID = newTurn.id
        splashRecovery = nil
        turns.append(newTurn)
        persistToStore()

        let sourceText = ingested.text
        let imagePNGData = ingested.imagePNGData
        let memoryBlock = memory.promptBlock()
        let injection = includeVault ? MiniBoxContextVault.shared.injection : nil
        let allowProviderFallback = (injection?.text.isEmpty ?? true) && !isTickerDraft
        var loadedSystemInstructions = injection?.merging(systemContext?.instructions) ?? systemContext?.instructions
        if !hasOriginalSourceText, !ingested.hasImage, let feed = MiniBoxUnifiedSurfaceBus.shared.feedSnapshot() {
            let note = "[MiniBox Live Context] Radar ativo: \(feed.total) mensagens, \(feed.pending) decisões pendentes. Este resumo contém só contagens. Para detalhes, use Skills/Contexto."
            loadedSystemInstructions = [loadedSystemInstructions, note].compactMap { $0 }.joined(separator: "\n\n")
        }
        let activeWorkspacePath = workspacePath
        let shouldUseCalmMode = normalizedPrompt == nil
            && effectiveTier == .quickSummary
            && !useWebSearch
            && priorContext.isEmpty
            && PrismReadingMode.current().usesCalmStructuredPrompt

        // A search sends words to the web. Private evidence stays here unless the user chose the web mode.
        let canUseTools = normalizedPrompt != nil && !isTickerDraft && (useWebSearch || injection?.text.isEmpty ?? true)
        let knownPages = turns.flatMap { $0.webSources.map(\.url) + PrismToolLoop.addresses(in: $0.prompt ?? "") }
            + PrismToolLoop.addresses(in: String(sourceText.prefix(20_000)))
        if canUseTools, profile.backend.usesHTTP {
            loadedSystemInstructions = [loadedSystemInstructions, PrismToolLoop.note()].compactMap { $0 }.joined(separator: "\n\n")
        }

        activeTask = Task { @MainActor [weak self] in
            guard let strongSelf = self else { return }
            do {
                var webContextBlock: String?

                if let webQuery = resolvedWebQuery, !webQuery.isEmpty {
                    let bundle = await PrismWebSearchService.shared.search(
                        query: webQuery,
                        maxResults: 5,
                        enrichTopPages: 3,
                        onStatus: { [weak strongSelf] status in
                            Task { @MainActor in
                                strongSelf?.updateTurn(id: turnID) { $0.status = status }
                            }
                        }
                    )
                    guard !Task.isCancelled else { return }
                    if !bundle.sources.isEmpty {
                        webContextBlock = bundle.formattedPromptBlock()
                        strongSelf.updateTurn(id: turnID) { turn in
                            turn.webSources = bundle.sources
                            turn.status = "Sintetizando \(bundle.sources.count) fontes (\(profile.badgeLabel))…"
                        }
                    } else {
                        strongSelf.updateTurn(id: turnID) {
                            $0.status = "Sem resultados web — respondendo com \(profile.badgeLabel)…"
                        }
                    }
                }

                // Providers send full snapshots. Keep only the newest while the native text view lays out.
                let (partials, continuation) = AsyncStream<String>.makeStream(bufferingPolicy: .bufferingNewest(1))
                let presentation = Task { @MainActor in
                    for await text in partials {
                        guard !Task.isCancelled, strongSelf.turns.last?.id == turnID,
                              strongSelf.turns.last?.isRunning == true else { break }
                        let shown = PrismToolText.visible(text)
                        strongSelf.updateTurn(id: turnID) {
                            if !text.isEmpty { $0.finishThinking() }
                            $0.markdown = shown
                        }
                        try? await Task.sleep(for: .milliseconds(50))
                    }
                }
                defer {
                    continuation.finish()
                    presentation.cancel()
                }
                let loop = PrismToolLoop(
                    isAllowed: canUseTools,
                    knownPages: Set(knownPages),
                    search: { await PrismWebSearchService.shared.search(query: $0) },
                    open: { await PrismWebSearchService.shared.page($0) },
                    onStep: { step in strongSelf.updateTurn(id: turnID) { $0.beginStep(step) } },
                    onSources: { found in
                        strongSelf.updateTurn(id: turnID) { turn in
                            let known = Set(turn.webSources.map(\.url))
                            turn.webSources += found.filter { !known.contains($0.url) }
                        }
                    }
                )
                let (result, answer) = try await loop.run(context: webContextBlock) { context in try await PrismHarnessRunner.shared.run(
                    tier: effectiveTier,
                    profile: profile,
                    selectedText: sourceText,
                    instruction: normalizedPrompt,
                    priorTurns: priorContext,
                    imagePNGData: imagePNGData,
                    itemMemoryBlock: memoryBlock,
                    webSearchContext: context,
                    customSystemContext: loadedSystemInstructions,
                    workspacePath: activeWorkspacePath,
                    calmMode: shouldUseCalmMode,
                    allowFallback: allowProviderFallback,
                    onSplashUnavailable: { [weak strongSelf] fallback in
                        guard let strongSelf, strongSelf.turns.last?.id == turnID,
                              strongSelf.isRunning, !Task.isCancelled else { return }
                        strongSelf.splashRecovery = fallback.map { "Modelo deste Mac desligado. Quem respondeu foi \($0)." }
                            ?? "O modelo deste Mac está desligado."
                    },
                    onStatus: { [weak strongSelf] status in
                        Task { @MainActor in
                            strongSelf?.updateTurn(id: turnID) { $0.status = status }
                        }
                    },
                    onThinkingPartial: { [weak strongSelf] text in
                        guard !Task.isCancelled else { return }
                        strongSelf?.updateTurn(id: turnID) { $0.receiveThinking(text) }
                    },
                    onTokensPerSecond: { [weak strongSelf] speed in
                        guard !Task.isCancelled else { return }
                        strongSelf?.updateTurn(id: turnID) { $0.tokensPerSecond = speed }
                    },
                    onPartial: { partial in continuation.yield(partial) }
                ) }
                guard !Task.isCancelled else { return }
                strongSelf.updateTurn(id: turnID) { turn in
                    turn.finishThinking()
                    turn.markdown = answer
                    turn.visualArtifact = result.visualArtifact
                    turn.deSlopReport = result.deSlopReport
                    turn.calmBrief = result.calmBrief
                    turn.status = ""
                    turn.metrics = result.usedFallback
                        ? PrismConversationTurn.fallbackPrefix + (result.fallbackReason ?? "Quem respondeu foi \(result.profile.badgeLabel).")
                        : "\(result.profile.badgeLabel) · 1ª palavra em \(result.ttftMs) ms · \(turn.speedLabel ?? "\(result.totalMs) ms")"
                    turn.isRunning = false
                }
                strongSelf.persistToStore()
                let completedValidCount = strongSelf.turns.filter { !$0.isRunning && $0.error == nil && !$0.markdown.isEmpty }.count
                if !strongSelf.isTickerDraft, completedValidCount >= 3,
                   completedValidCount % 3 == 0,
                   completedValidCount > strongSelf.lastAutoDistilledTurnCount {
                    strongSelf.distillMemory(silent: true, autoDistillTurnCount: completedValidCount)
                }
                if !strongSelf.isRunning {
                    strongSelf.onTurnCompleted?(strongSelf)
                }
            } catch {
                guard !Task.isCancelled else { return }
                strongSelf.updateTurn(id: turnID) { turn in
                    turn.status = ""
                    turn.finishThinking()
                    turn.error = error.localizedDescription
                    turn.isRunning = false
                }
                strongSelf.persistToStore()
                if !strongSelf.isRunning {
                    strongSelf.onTurnCompleted?(strongSelf)
                }
            }
        }
    }

    /// Automatically repairs a broken Mermaid diagram at most once using the exact parser error from WKWebView.
    public func healMermaidIfNeeded(turnID: UUID, brokenSource: String, errorMessage: String) {
        let normalized = brokenSource.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !normalized.isEmpty, let turn = turns.first(where: { $0.id == turnID }), !turn.isRunning,
              turn.visualArtifact == .mermaid(normalized) ||
                PrismRichMarkdownParser.parse(turn.markdown, isRunning: false).contains(.visual(.mermaid(brokenSource))),
              attemptedMermaidRepairs[turnID, default: []].insert(normalized).inserted else { return }

        healingSources[turnID, default: []].insert(normalized)
        let profile = resolvedExecutionProfile(for: .visualCanvas)

        let repairInstruction = """
        The Mermaid diagram below failed to parse in Mermaid v11 with this exact error:
        \(errorMessage)

        Broken Mermaid code:
        ```mermaid
        \(normalized)
        ```

        Fix ONLY the syntax error(s) (wrap labels with parentheses, colons, brackets, or punctuation in double quotes; avoid HTML tags; keep valid Mermaid v11 syntax) and return ONLY ONE fenced ```mermaid block. Zero explanation.
        """

        Task { @MainActor [weak self] in
            guard let strongSelf = self else { return }
            defer {
                strongSelf.healingSources[turnID]?.remove(normalized)
                if strongSelf.healingSources[turnID]?.isEmpty == true { strongSelf.healingSources[turnID] = nil }
            }
            do {
                let result = try await PrismHarnessRunner.shared.run(
                    tier: .visualCanvas,
                    profile: profile,
                    selectedText: "",
                    instruction: repairInstruction,
                    priorTurns: [],
                    imagePNGData: nil,
                    itemMemoryBlock: nil,
                    customSystemContext: nil,
                    allowFallback: !strongSelf.isTickerDraft
                )
                guard !Task.isCancelled, case .mermaid(let fixed) = result.visualArtifact,
                      let index = strongSelf.turns.firstIndex(where: { $0.id == turnID }) else { return }
                let current = strongSelf.turns[index]
                let updated = PrismRichMarkdownParser.replacingMermaid(normalized, with: fixed, in: current.markdown)
                guard updated != nil || current.visualArtifact == .mermaid(normalized) else { return }
                strongSelf.attemptedMermaidRepairs[turnID, default: []].insert(fixed)
                if let updated { strongSelf.turns[index].markdown = updated }
                if current.visualArtifact == .mermaid(normalized) {
                    strongSelf.turns[index].visualArtifact = .mermaid(fixed)
                }
                strongSelf.persistToStore()
            } catch {
                // Silent fallback: keep showing the raw Mermaid source in the canvas fallback view
            }
        }
    }

    // MARK: - Per-Item Memory Helpers

    public func addMemoryNote(_ note: String) {
        let trimmed = note.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        let normalized = trimmed.lowercased()
        if memory.notes.contains(where: { $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == normalized }) {
            return
        }
        memory.notes.append(trimmed)
        memory.updatedAt = Date()
        persistToStore()
    }

    public func removeMemoryNote(at index: Int) {
        guard memory.notes.indices.contains(index) else { return }
        memory.notes.remove(at: index)
        memory.updatedAt = Date()
        persistToStore()
    }

    public func updateMemorySummary(_ summary: String) {
        let trimmed = summary.trimmingCharacters(in: .whitespacesAndNewlines)
        guard memory.summary != trimmed else { return }
        memory.summary = trimmed
        memory.updatedAt = Date()
        persistToStore()
    }

    public enum DistillApplyStatus: Equatable, Sendable {
        case persisted
        case noChange
        case writeFailed
    }

    /// Merges distilled memory safely without clobbering concurrent manual edits or re-adding notes
    /// deleted while the async request ran. Rolls back in-memory mutations if disk persistence fails.
    @discardableResult
    public func applyDistilledMemoryWithStatus(
        summary newSummary: String?,
        notes newNotes: [String]?,
        expectedMemoryUpdatedAt: Date,
        expectedSummary: String,
        expectedNotes: [String]? = nil
    ) -> DistillApplyStatus {
        var candidate = memory
        var didMutate = false
        let summaryUnchanged = (candidate.updatedAt == expectedMemoryUpdatedAt && candidate.summary == expectedSummary)
        if summaryUnchanged,
           let cleanedSummary = newSummary?.trimmingCharacters(in: .whitespacesAndNewlines),
           !cleanedSummary.isEmpty,
           candidate.summary != cleanedSummary {
            candidate.summary = cleanedSummary
            didMutate = true
        }
        if let notes = newNotes {
            let currentLower = Set(candidate.notes.map { $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() })
            let deletedDuringRun: Set<String>
            if let expectedNotes {
                let expectedLower = Set(expectedNotes.map { $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() })
                deletedDuringRun = expectedLower.subtracting(currentLower)
            } else {
                deletedDuringRun = []
            }

            for rawNote in notes.prefix(4) {
                let cleaned = rawNote.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !cleaned.isEmpty else { continue }
                let lower = cleaned.lowercased()
                guard !deletedDuringRun.contains(lower) else { continue }
                if !candidate.notes.contains(where: { $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == lower }) {
                    candidate.notes.append(cleaned)
                    didMutate = true
                }
            }
            if candidate.notes.count > 12 {
                candidate.notes = Array(candidate.notes.suffix(12))
                didMutate = true
            }
        }
        guard didMutate else { return .noChange }

        let previousMemory = memory
        candidate.updatedAt = Date()
        memory = candidate
        guard persistToStore() else {
            memory = previousMemory
            return .writeFailed
        }
        return .persisted
    }

    /// Merges distilled memory safely without clobbering concurrent manual edits or re-adding notes
    /// deleted while the async request ran. Returns `true` only when memory actually mutated AND persisted to disk.
    @discardableResult
    public func applyDistilledMemory(
        summary newSummary: String?,
        notes newNotes: [String]?,
        expectedMemoryUpdatedAt: Date,
        expectedSummary: String,
        expectedNotes: [String]? = nil
    ) -> Bool {
        applyDistilledMemoryWithStatus(
            summary: newSummary,
            notes: newNotes,
            expectedMemoryUpdatedAt: expectedMemoryUpdatedAt,
            expectedSummary: expectedSummary,
            expectedNotes: expectedNotes
        ) == .persisted
    }

    public func distillMemory(silent: Bool = false) {
        distillMemory(silent: silent, autoDistillTurnCount: nil)
    }

    private func distillMemory(silent: Bool, autoDistillTurnCount: Int?) {
        guard !isDistillingMemory, !isEphemeral else { return }
        let completedTurns: [(question: String, answer: String)] = turns.compactMap { turn in
            guard !turn.isRunning, turn.error == nil, !turn.markdown.isEmpty else { return nil }
            let q = turn.displayPrompt ?? turn.prompt ?? "Analyze content"
            let a = turn.deSlopReport?.formattedMarkdown ?? turn.markdown
            return (q, String(a.prefix(1600)))
        }
        let sourceSnippet = String(ingested.text.trimmingCharacters(in: .whitespacesAndNewlines).prefix(4000))
        guard !sourceSnippet.isEmpty || !completedTurns.isEmpty else {
            if !silent {
                ToastHUD.shared.show(
                    title: "Nothing to Distill Yet",
                    subtitle: "Add source text or run a turn first",
                    symbolName: "bookmark",
                    accent: MiniBoxTheme.signalAmber
                )
            }
            return
        }

        isDistillingMemory = true
        var profile = resolvedExecutionProfile(for: .quickSummary)
        if profileOverride != nil && profile.effort != .off && profile.effort != .low {
            profile.effort = .low
        }
        let existingMemoryBlock = memory.promptBlock()
        let memorySnapshotTimestamp = memory.updatedAt
        let summarySnapshot = memory.summary
        let notesSnapshot = memory.notes
        let allowFallback = !silent && !profile.backend.isLocal
        let instruction = """
        Distill durable per-item memory from the source text and conversation in the SAME language as the content.
        Return ONLY a single compact JSON object with this exact schema (no commentary outside JSON):
        {"summary": "One crisp sentence capturing the core topic and state (max 24 words)", "notes": ["Up to 4 crisp facts, decisions, numbers, or open next steps"]}
        """

        distillTask?.cancel()
        distillTask = Task { @MainActor [weak self] in
            guard let strongSelf = self else { return }
            defer { strongSelf.isDistillingMemory = false }
            do {
                let result = try await PrismHarnessRunner.shared.run(
                    tier: .quickSummary,
                    profile: profile,
                    selectedText: sourceSnippet,
                    instruction: instruction,
                    priorTurns: Array(completedTurns.suffix(6)),
                    imagePNGData: nil,
                    itemMemoryBlock: existingMemoryBlock,
                    customSystemContext: nil,
                    allowFallback: allowFallback && !strongSelf.isTickerDraft
                )
                guard !Task.isCancelled else { return }
                if let distilled = Self.parseDistilledMemory(from: result.cleanedMarkdown) {
                    let applyStatus = strongSelf.applyDistilledMemoryWithStatus(
                        summary: distilled.summary,
                        notes: distilled.notes,
                        expectedMemoryUpdatedAt: memorySnapshotTimestamp,
                        expectedSummary: summarySnapshot,
                        expectedNotes: notesSnapshot
                    )
                    if applyStatus == .persisted, let autoDistillTurnCount {
                        strongSelf.lastAutoDistilledTurnCount = max(strongSelf.lastAutoDistilledTurnCount, autoDistillTurnCount)
                    }
                    if !silent {
                        switch applyStatus {
                        case .persisted:
                            ToastHUD.shared.show(
                                title: "Memory Distilled",
                                subtitle: "\(strongSelf.memory.notes.count) notes saved",
                                symbolName: "sparkles",
                                accent: prismAccent
                            )
                        case .noChange:
                            ToastHUD.shared.show(
                                title: "Memory Up to Date",
                                subtitle: "No new facts to add",
                                symbolName: "checkmark.circle",
                                accent: prismAccent
                            )
                        case .writeFailed:
                            ToastHUD.shared.show(
                                title: "Distill Save Failed",
                                subtitle: "Could not persist session to disk",
                                symbolName: "exclamationmark.triangle.fill",
                                accent: MiniBoxTheme.signalAmber
                            )
                        }
                    }
                } else if !silent {
                    ToastHUD.shared.show(
                        title: "Distill Parsed Empty",
                        subtitle: "Try again after another turn",
                        symbolName: "exclamationmark.triangle",
                        accent: MiniBoxTheme.signalAmber
                    )
                }
            } catch {
                guard !Task.isCancelled else { return }
                if !silent {
                    ToastHUD.shared.show(
                        title: "Distill Failed",
                        subtitle: error.localizedDescription,
                        symbolName: "exclamationmark.triangle.fill",
                        accent: MiniBoxTheme.signalAmber
                    )
                }
            }
        }
    }

    // MARK: - System Context & Pin Helpers

    public func applySystemContext(_ context: PrismSystemContext?) {
        systemContext = context
        if let context, !isEphemeral,
           !PrismSystemContext.builtInPresets.contains(where: { $0.id == context.id }) {
            PrismSessionStore.shared.rememberSystemContext(context)
        }
        persistToStore()
    }

    public func toggleSessionPin() {
        isSessionPinned.toggle()
        persistToStore()
    }

    public func retryTurn(_ turn: PrismConversationTurn) {
        if studioID?.turn == turn.id { studioID = nil }
        turns.removeAll(where: { $0.id == turn.id })
        run(
            tier: turn.tier,
            instruction: turn.prompt,
            displayPrompt: turn.displayPrompt,
            useWebSearch: !turn.webSources.isEmpty || (turn.isInterrupted && chatMode == .web)
        )
    }

    public func cancel() {
        distillTask?.cancel()
        distillTask = nil
        isDistillingMemory = false
        if interruptActiveRun() { persistToStore() }
    }

    /// The only place that cancels a request. It settles the turn in the same step, so no spinner can stay behind.
    @discardableResult
    private func interruptActiveRun() -> Bool {
        activeTask?.cancel()
        activeTask = nil
        guard isRunning else { return false }
        for i in turns.indices { turns[i].interrupt() }
        return true
    }

    private func updateTurn(id: UUID, _ mutate: (inout PrismConversationTurn) -> Void) {
        guard let idx = turns.firstIndex(where: { $0.id == id }) else { return }
        mutate(&turns[idx])
        guard turns[idx].error == nil, studioID != nil else { return }
        let segments = turns[idx].segments
        guard let index = segments.lastIndex(where: { if case .visual = $0 { true } else { false } }) else { return }
        let latest = PrismChatArtifact.ID(turn: id, index: index)
        if latest != lastStreamedVisual {
            lastStreamedVisual = latest
            studioID = latest
        }
    }

    private static func parseDistilledMemory(from raw: String) -> DistilledMemoryPayload? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let start = trimmed.firstIndex(of: "{"),
              let end = trimmed.lastIndex(of: "}"),
              start <= end else {
            return nil
        }
        let jsonString = String(trimmed[start...end])
        guard let data = jsonString.data(using: .utf8) else { return nil }
        return try? JSONDecoder().decode(DistilledMemoryPayload.self, from: data)
    }
}

// MARK: - Observable Host State

@MainActor
@Observable
final class PrismCardHostState {
    var activeSession: PrismCardSession
    var showHistorySidebar: Bool = false
    var historyQuery: String = ""
    var isHistorySearchFocused: Bool = false
    var showModelSwitcherPopover = false
    @ObservationIgnored var handleChatKey: ((UInt16) -> Bool)?
    @ObservationIgnored var handleModelKey: ((UInt16) -> Bool)?
    var commandFocusTrigger: Int = 0
    /// The dock icon under the pointer, or nil.
    var hoveredTool: String?
    var voiceStartTrigger: Int = 0
    /// Set by the card while it is on screen. Returns true when it was listening and sent what was said.
    var sendDictation: (() -> Bool)?
    /// Preserves live sessions that have unsent `commandText` drafts (including 0-turn Quick Chats
    /// not yet flushed to disk) when the user changes conversation.
    var stashedDraftSessions: [UUID: PrismCardSession] = [:]
    private var stashedDraftOrder: [UUID] = []
    private static let maxStashedDrafts = 12
    /// The one anonymous conversation. This is its only reference, so it ends with the window or with `endEphemeral`.
    private(set) var ephemeral: PrismCardSession?

    init(initialSession: PrismCardSession) {
        self.activeSession = initialSession
        ephemeral = initialSession.isEphemeral ? initialSession : nil
    }

    /// Forgets the anonymous conversation and stops its request. There is no undo.
    func endEphemeral() {
        ephemeral?.onTurnCompleted = nil
        ephemeral?.cancel()
        ephemeral = nil
    }

    private func stashActiveSessionIfDraft() {
        guard !activeSession.isEphemeral else { return }
        let id = activeSession.sessionID
        let hasUnsentDraft = !activeSession.commandText
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .isEmpty
        if hasUnsentDraft {
            stashedDraftSessions[id] = activeSession
            stashedDraftOrder.removeAll(where: { $0 == id })
            stashedDraftOrder.append(id)
            while stashedDraftOrder.count > Self.maxStashedDrafts {
                let oldest = stashedDraftOrder.removeFirst()
                stashedDraftSessions.removeValue(forKey: oldest)
            }
        } else {
            stashedDraftSessions.removeValue(forKey: id)
            stashedDraftOrder.removeAll(where: { $0 == id })
        }
    }

    func popStashedDraftSession(id: UUID) -> PrismCardSession? {
        stashedDraftOrder.removeAll(where: { $0 == id })
        return stashedDraftSessions.removeValue(forKey: id)
    }

    func pushSession(_ session: PrismCardSession) {
        let previousPin = activeSession.isPinned
        activeSession.onTurnCompleted = nil
        activeSession.cancel()
        if activeSession.sessionID != session.sessionID {
            stashActiveSessionIfDraft()
        }
        stashedDraftSessions.removeValue(forKey: session.sessionID)
        stashedDraftOrder.removeAll(where: { $0 == session.sessionID })
        session.isPinned = previousPin
        if session.isEphemeral, ephemeral !== session {
            endEphemeral()
            ephemeral = session
        }
        activeSession = session
    }

    func dropDraft(_ id: UUID) {
        stashedDraftSessions.removeValue(forKey: id)
        stashedDraftOrder.removeAll(where: { $0 == id })
    }
}

extension PrismCardSession {
    func transform(_ command: PrismSlashCommand, text: String, prompt: String? = nil) {
        let diagram = command == .diagrama
        let instruction = diagram
            ? "Mostre o conteúdo abaixo em um diagrama Mermaid claro, no mesmo idioma."
            : "Organize as informações em uma tabela Markdown com cabeçalho, separador e critérios claros."
        run(tier: diagram ? .visualCanvas : .quickSummary, instruction: instruction + "\n\n" + text,
            displayPrompt: prompt ?? (diagram ? "Criar diagrama" : "Organizar em tabela"), includeVault: true,
            executionProfile: resolvedExecutionProfile(for: chatMode.routingTier))
    }
}

// MARK: - Floating Card Controller

@MainActor
public final class PrismFloatingCardController: NSObject, NSWindowDelegate {
    public var onTriggerAudioBrief: (@MainActor (_ text: String, _ source: String, _ sessionID: UUID?) -> Void)?

    private var panel: PrismCardWindow?
    private var hostState: PrismCardHostState?
    private var visibilityGeneration: UInt64 = 0

    /// Whether a live Prism Card window currently exists (visible or temporarily hidden).
    public var hasOpenCard: Bool {
        panel != nil
    }

    /// Whether the Prism Card window is currently visible on screen.
    public var isCardVisible: Bool {
        panel?.isVisible == true
    }

    /// Smoothly hides the active Prism window WITHOUT closing or cancelling its live session.
    public func hideWindow() {
        guard let currentPanel = panel, currentPanel.isVisible else { return }
        MiniBoxUnifiedSurfaceBus.shared.notifySurfaceHidden(window: currentPanel)
        savePanelFrame(currentPanel)
        visibilityGeneration &+= 1
        let gen = visibilityGeneration
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = 0.12
            ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
            currentPanel.animator().alphaValue = 0
        }, completionHandler: { [weak self, weak currentPanel] in
            Task { @MainActor in
                guard let self, let currentPanel, self.visibilityGeneration == gen else { return }
                currentPanel.orderOut(nil)
            }
        })
    }

    /// Brings a temporarily hidden Prism window back on screen with its exact live session intact.
    public func showWindow() {
        guard let currentPanel = panel else { return }
        visibilityGeneration &+= 1
        movePanelToActiveScreenIfNeeded(currentPanel)
        applyPinLevel(to: currentPanel, pinned: hostState?.activeSession.isPinned ?? false)
        // No fade: animations do not run while the screen is locked, and the window would stay invisible.
        currentPanel.alphaValue = 1
        bringPanelToFront(currentPanel)
    }

    public var isVisible: Bool {
        panel?.isVisible == true
    }

    /// Toggles visibility of the active Prism window without losing its live session.
    /// Returns `true` if an active Prism window was toggled, or `false` if no card is currently open.
    @discardableResult
    public func toggleVisibility() -> Bool {
        guard let currentPanel = panel else { return false }
        if currentPanel.isVisible {
            hideWindow()
        } else {
            showWindow()
        }
        return true
    }

    public override init() {
        super.init()
    }

    public func present(
        ingested: IngestedText,
        initialInstruction: String? = nil,
        forceRefresh: Bool = false
    ) {
        if initialInstruction == nil,
           !forceRefresh,
           let cached = PrismSessionStore.shared.findCachedSession(
               sourceText: ingested.text,
               imagePNGData: ingested.imagePNGData,
               systemContextID: nil
           ),
           let loaded = PrismSessionStore.shared.loadSession(id: cached.id),
           loaded.record.turns.contains(where: { $0.error == nil && $0.metrics != PrismConversationTurn.interruptedLabel
               && !$0.markdown.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }) {
            let restored = PrismCardSession(record: loaded.record, imagePNGData: loaded.imagePNGData)
            restored.loadedFromCache = true
            presentSession(restored, autoRunInstruction: nil, shouldAutoRun: false)
            ToastHUD.shared.show(
                title: "Resposta guardada",
                subtitle: String(cached.title.prefix(48)),
                symbolName: "bolt.fill",
                accent: MiniBoxTheme.signalGreen,
                actionTitle: "Re-executar"
            ) { [weak self] in
                self?.present(ingested: ingested, initialInstruction: nil, forceRefresh: true)
            }
            return
        }

        let newSession = PrismCardSession(ingested: ingested)
        presentSession(newSession, autoRunInstruction: initialInstruction, shouldAutoRun: true)
    }

    /// Opens the text and draws it, or makes a table of it, without one more click.
    func present(ingested: IngestedText, command: PrismSlashCommand) {
        let session = PrismCardSession(ingested: ingested)
        if command == .diagrama { session.setChatMode(.visual) }
        presentSession(session, autoRunInstruction: nil, shouldAutoRun: false)
        session.transform(command, text: "Use o texto fornecido.")
    }

    func present(ingested: IngestedText, request: String, draws: Bool, profile: PrismProfile) {
        let session = PrismCardSession(ingested: ingested)
        session.setProfileOverride(profile)
        if draws {
            session.setChatMode(.visual)
            presentSession(session, autoRunInstruction: nil, shouldAutoRun: false)
            session.transform(.diagrama, text: "\(request). Use o texto fornecido.")
        } else {
            presentSession(session, autoRunInstruction: "\(request). Use o texto fornecido, que veio da minha tela.", shouldAutoRun: true)
        }
    }

    /// Opens the text as the subject and starts to listen.
    func presentVoice(about ingested: IngestedText) {
        let session = PrismCardSession(ingested: ingested)
        session.showSourcePreview = true
        presentSession(session, autoRunInstruction: nil, shouldAutoRun: false)
        hostState?.voiceStartTrigger &+= 1
    }

    func sendDictation() -> Bool {
        isVisible && hostState?.sendDictation?() == true
    }

    public func presentSavedSession(id: UUID) {
        if let stashed = hostState?.popStashedDraftSession(id: id) {
            presentSession(stashed, autoRunInstruction: nil, shouldAutoRun: false)
            return
        }
        guard let loaded = PrismSessionStore.shared.loadSession(id: id) else {
            ToastHUD.shared.show(
                title: "Session Not Found",
                subtitle: "It may have been removed from history",
                symbolName: "clock.arrow.circlepath",
                accent: MiniBoxTheme.signalAmber
            )
            return
        }
        let restored = PrismCardSession(record: loaded.record, imagePNGData: loaded.imagePNGData)
        presentSession(restored, autoRunInstruction: nil, shouldAutoRun: false)
    }

    @discardableResult
    public func reopenLastSession() -> Bool {
        guard let latest = PrismSessionStore.shared.sortedIndex.first,
              let loaded = PrismSessionStore.shared.loadSession(id: latest.id) else {
            return false
        }
        let restored = PrismCardSession(record: loaded.record, imagePNGData: loaded.imagePNGData)
        presentSession(restored, autoRunInstruction: nil, shouldAutoRun: false)
        return true
    }

    public func dismiss() {
        hostState?.handleChatKey = nil
        hostState?.activeSession.onTurnCompleted = nil
        hostState?.activeSession.cancel()
        guard let currentPanel = panel else {
            hostState = nil
            return
        }
        savePanelFrame(currentPanel)
        // Detach before the delayed close so `windowWillClose` can never clobber a card reopened meanwhile.
        currentPanel.delegate = nil
        self.panel = nil
        self.hostState = nil

        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = 0.12
            ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
            currentPanel.animator().alphaValue = 0
        }, completionHandler: {
            Task { @MainActor in
                currentPanel.orderOut(nil)
                currentPanel.close()
            }
        })
    }

    /// The live session currently shown in the card, if any.
    public var activeSession: PrismCardSession? {
        hostState?.activeSession
    }

    public func windowDidMove(_ notification: Notification) {
        if let moved = notification.object as? NSWindow {
            savePanelFrame(moved)
        }
    }

    public func windowDidResize(_ notification: Notification) {
        if let resized = notification.object as? NSWindow {
            savePanelFrame(resized)
        }
    }

    public func windowWillClose(_ notification: Notification) {
        if let closing = notification.object as? NSWindow {
            savePanelFrame(closing)
        }
        hostState?.handleChatKey = nil
        hostState?.activeSession.onTurnCompleted = nil
        hostState?.activeSession.cancel()
        panel = nil
        hostState = nil
    }

    private func savePanelFrame(_ window: NSWindow) {
        let frame = window.frame
        guard frame.width >= 700, frame.height >= 440 else { return }
        UserDefaults.standard.set(NSStringFromRect(frame), forKey: PrismCardSession.windowFrameDefaultsKey)
    }

    private func activeCursorScreenVisibleFrame() -> NSRect {
        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first(where: { $0.frame.contains(mouse) }) ?? NSScreen.main
        return screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
    }

    private func resolvedInitialFrame(showSidebar: Bool) -> NSRect {
        let activeVisible = activeCursorScreenVisibleFrame()

        if let savedRaw = UserDefaults.standard.string(forKey: PrismCardSession.windowFrameDefaultsKey) {
            let saved = NSRectFromString(savedRaw)
            if saved.width >= 740, saved.height >= 480 {
                let w = min(saved.width, max(740, activeVisible.width - 32))
                let h = min(saved.height, max(480, activeVisible.height - 32))
                // If the saved frame is already on the active monitor, keep its exact position;
                // otherwise center cleanly on the active monitor where the cursor currently is!
                if activeVisible.intersects(saved) {
                    let x = max(activeVisible.minX + 16, min(activeVisible.maxX - w - 16, saved.origin.x))
                    let y = max(activeVisible.minY + 16, min(activeVisible.maxY - h - 16, saved.origin.y))
                    return NSRect(x: x, y: y, width: w, height: h)
                }
                let x = activeVisible.midX - w / 2
                let y = activeVisible.midY - h / 2
                return NSRect(x: x, y: y, width: w, height: h)
            }
        }

        let desiredWidth: CGFloat = showSidebar ? 1080 : 900
        let width: CGFloat = min(desiredWidth, max(740, activeVisible.width - 48))
        let height: CGFloat = min(650, max(500, activeVisible.height - 64))
        let x = activeVisible.midX - width / 2
        let y = activeVisible.midY - height / 2
        return NSRect(x: x, y: y, width: width, height: height)
    }

    /// Moves an existing Prism panel onto the monitor containing the mouse cursor when triggered
    /// from a different screen so Quick Chat / Prism never appears silently off on another display.
    private func movePanelToActiveScreenIfNeeded(_ window: NSWindow) {
        let activeVisible = activeCursorScreenVisibleFrame()
        let current = window.frame
        if activeVisible.intersects(current) {
            return
        }
        let w = min(current.width, max(740, activeVisible.width - 32))
        let h = min(current.height, max(480, activeVisible.height - 32))
        let x = activeVisible.midX - w / 2
        let y = activeVisible.midY - h / 2
        window.setFrame(NSRect(x: x, y: y, width: w, height: h), display: true, animate: false)
    }

    /// Reliably activates MiniBox (even as a background Menu Bar accessory app on macOS 14/15/26)
    /// and orders the Prism card to the front as key window.
    private func bringPanelToFront(_ window: NSWindow) {
        NSRunningApplication.current.activate(options: [.activateAllWindows])
        NSApp?.activate(ignoringOtherApps: true)
        if window.isMiniaturized { window.deminiaturize(nil) }
        window.orderFrontRegardless()
        window.makeKeyAndOrderFront(nil)
    }

    private func applyPinLevel(to window: NSWindow?, pinned: Bool) {
        guard let window else { return }
        // Keep pinned Prism smoothly above regular windows without covering system status menus,
        // and unpinned Prism at normal layer so it behaves like a standard macOS window (never vanishing!).
        window.level = pinned ? .floating : .normal
        window.collectionBehavior = pinned
            ? [.canJoinAllSpaces, .fullScreenAuxiliary]
            : [.fullScreenPrimary, .managed, .participatesInCycle]
    }

    // MARK: - Hidden-Ready Toast Binding

    private func bindTurnCompletionCallback(to session: PrismCardSession) {
        session.onTurnCompleted = { [weak self] completedSession in
            self?.handleSessionTurnCompleted(completedSession)
        }
    }

    private func handleSessionTurnCompleted(_ session: PrismCardSession) {
        guard hasOpenCard,
              !isCardVisible,
              hostState?.activeSession.sessionID == session.sessionID else {
            return
        }
        let titlePreview = session.title.trimmingCharacters(in: .whitespacesAndNewlines)
        let subtitle = titlePreview.isEmpty ? "Resposta pronta" : String(titlePreview.prefix(56))
        ToastHUD.shared.show(
            title: "Resposta pronta",
            subtitle: subtitle,
            symbolName: "diamond.fill",
            accent: Color(red: 0.36, green: 0.44, blue: 0.96),
            actionTitle: "Abrir (⌥⌘E)"
        ) { [weak self] in
            self?.showWindow()
        }
    }

    // MARK: - In-Place Navigation & Session Management

    func openSession(id: UUID) {
        guard let host = hostState else {
            presentSavedSession(id: id)
            return
        }
        guard host.activeSession.sessionID != id else { return }
        if let ephemeral = host.ephemeral, ephemeral.sessionID == id {
            host.pushSession(ephemeral)
            bindTurnCompletionCallback(to: ephemeral)
            return
        }
        if let stashed = host.popStashedDraftSession(id: id) {
            host.pushSession(stashed)
            bindTurnCompletionCallback(to: stashed)
            return
        }
        guard let loaded = PrismSessionStore.shared.loadSession(id: id) else { return }
        let restored = PrismCardSession(record: loaded.record, imagePNGData: loaded.imagePNGData)
        host.pushSession(restored)
        bindTurnCompletionCallback(to: restored)
    }

    public func presentQuickChat(
        initialPrompt: String? = nil,
        mode: PrismChatMode = .fast,
        displayPrompt: String? = nil,
        workspacePath: String? = nil,
        sessionTitle: String? = nil,
        preferPiFullPower: Bool = false,
        autoRun: Bool = true,
        forceNew: Bool = false,
        startVoiceListening: Bool = false
    ) {
        let trimmedPrompt = initialPrompt?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let cleanedTitle: String? = {
            guard let raw = sessionTitle?.replacingOccurrences(of: "\n", with: " ")
                .trimmingCharacters(in: .whitespacesAndNewlines),
                  !raw.isEmpty else { return nil }
            if raw.count > 76 {
                return String(raw.prefix(74)).trimmingCharacters(in: .whitespaces) + "…"
            }
            return raw
        }()

        // If no initial prompt and we're already on an untouched empty Quick Chat, reveal & focus it.
        // When the user has an unsent draft in `commandText`, preserve both the draft and its original
        // workspace/profile untouched (never discard the draft or retarget it to another app's folder).
        if !forceNew,
           trimmedPrompt.isEmpty,
           let existingPanel = panel,
           let host = hostState,
           host.activeSession.turns.isEmpty,
           !host.activeSession.isEphemeral,
           !host.activeSession.hasOriginalSourceText,
           !host.activeSession.ingested.hasImage {
            let hasUnsentDraft = !host.activeSession.commandText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            visibilityGeneration &+= 1
            if !hasUnsentDraft {
                host.activeSession.setChatMode(mode)
                if let cleanedTitle {
                    host.activeSession.setExplicitTitle(cleanedTitle)
                }
                if let workspacePath {
                    host.activeSession.setWorkspacePath(workspacePath, autoEnableFullPower: !preferPiFullPower)
                } else {
                    // Switching to an unprofiled app with no workspace must not carry a previous app's repo or Pi override.
                    if host.activeSession.workspacePath != nil {
                        host.activeSession.setWorkspacePath(nil)
                    }
                    if !preferPiFullPower && host.activeSession.profileOverride?.backend == .piCLI {
                        host.activeSession.setProfileOverride(nil)
                    }
                }
                if preferPiFullPower && PrismWorkspaceStore.isPiCLIInstalled() {
                    host.activeSession.activatePiFullPower()
                }
            }
            movePanelToActiveScreenIfNeeded(existingPanel)
            applyPinLevel(to: existingPanel, pinned: host.activeSession.isPinned)
            existingPanel.alphaValue = 1
            bringPanelToFront(existingPanel)
            host.commandFocusTrigger &+= 1
            if startVoiceListening {
                host.voiceStartTrigger &+= 1
            }
            return
        }

        let chatSession = PrismCardSession(
            ingested: IngestedText(text: "", sourceAppName: "Quick Chat", method: "Quick Chat")
        )
        chatSession.setChatMode(mode)
        if let cleanedTitle {
            chatSession.setExplicitTitle(cleanedTitle)
        }
        if let workspacePath {
            chatSession.setWorkspacePath(workspacePath, autoEnableFullPower: !preferPiFullPower)
        }
        if preferPiFullPower {
            if PrismWorkspaceStore.isPiCLIInstalled() {
                chatSession.activatePiFullPower()
            } else {
                // Keep Pi/Ticker handoff strictly local when Pi CLI is absent so Enter never silently sends evidence to cloud.
                let summaryRouting = PrismConfigStore.shared.routing.summary
                let localModel = summaryRouting.backend == .splashLocal && !summaryRouting.model.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    ? summaryRouting.model
                    : MiniBoxAIBackend.splashLocal.defaultModel
                chatSession.setProfileOverride(PrismProfile(
                    backend: .splashLocal,
                    model: localModel,
                    effort: .off
                ))
            }
        }
        presentSession(chatSession, autoRunInstruction: nil, shouldAutoRun: false)
        hostState?.commandFocusTrigger &+= 1
        if startVoiceListening {
            hostState?.voiceStartTrigger &+= 1
        }

        if !trimmedPrompt.isEmpty {
            if autoRun {
                let parsed = PrismParsedCommand.parse(trimmedPrompt)
                let resolvedMode = parsed.overrideChatMode ?? mode
                let resolvedPrompt = parsed.prompt.isEmpty ? trimmedPrompt : parsed.prompt
                let resolvedDisplay = displayPrompt ?? parsed.displayPrompt
                chatSession.setChatMode(resolvedMode)
                chatSession.run(
                    tier: resolvedMode.routingTier,
                    instruction: resolvedPrompt,
                    displayPrompt: resolvedDisplay,
                    useWebSearch: resolvedMode.usesLiveWebSearch
                )
            } else {
                // Stage draft for explicit user review & Enter confirmation before running CLI tools
                chatSession.isTickerDraft = true
                chatSession.commandText = trimmedPrompt
            }
        }
    }

    /// The one new-chat action behind `+ Novo`, `⌘N`, the history rail and `⌘⇧E` without a selection.
    /// It reuses an untouched empty chat and keeps an unsent draft in its own session.
    func newChat() {
        let hasDraft = hostState?.activeSession.commandText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false
        presentQuickChat(forceNew: hasDraft)
    }

    /// Opens the anonymous conversation, or starts one.
    public func openEphemeral() {
        let session = hostState?.ephemeral ?? PrismCardSession(
            ingested: IngestedText(text: "", sourceAppName: "Quick Chat", method: "Quick Chat"), isEphemeral: true
        )
        if hostState?.activeSession !== session {
            presentSession(session, autoRunInstruction: nil, shouldAutoRun: false)
        } else {
            showWindow()
        }
        hostState?.commandFocusTrigger &+= 1
    }

    func endEphemeral() {
        let wasActive = hostState?.activeSession.isEphemeral == true
        hostState?.endEphemeral()
        if wasActive { presentQuickChat(forceNew: true) }
    }

    func deleteSession(id: UUID) {
        let deletedSnapshot = PrismSessionStore.shared.loadSession(id: id)
        // Stop the request first. A later cancel would save the deleted session again.
        if hostState?.activeSession.sessionID == id { hostState?.activeSession.cancel() }
        PrismSessionStore.shared.deleteSession(id: id)
        if let host = hostState {
            let deletingActive = (host.activeSession.sessionID == id)
            host.dropDraft(id)
            if deletingActive {
                if let next = PrismSessionStore.shared.sortedIndex.first {
                    if let loaded = PrismSessionStore.shared.loadSession(id: next.id) {
                        let restored = PrismCardSession(record: loaded.record, imagePNGData: loaded.imagePNGData)
                        host.pushSession(restored)
                        bindTurnCompletionCallback(to: restored)
                    } else {
                        newChat()
                    }
                } else {
                    newChat()
                }
            }
        }
        if let loaded = deletedSnapshot {
            ToastHUD.shared.show(
                title: "Sessão removida",
                subtitle: String(loaded.record.title.prefix(48)),
                symbolName: "trash",
                accent: MiniBoxTheme.signalAmber,
                actionTitle: "Desfazer"
            ) { [weak self] in
                PrismSessionStore.shared.restoreSession(loaded.record, imagePNGData: loaded.imagePNGData)
                self?.openSession(id: loaded.record.id)
            }
        }
    }

    func toggleHistoryPin(id: UUID) {
        if let host = hostState, host.activeSession.sessionID == id {
            host.activeSession.toggleSessionPin()
            return
        }
        PrismSessionStore.shared.togglePin(id: id)
    }

    private func presentSession(
        _ newSession: PrismCardSession,
        autoRunInstruction: String?,
        shouldAutoRun: Bool
    ) {
        if let existingPanel = panel, let host = hostState {
            visibilityGeneration &+= 1
            host.pushSession(newSession)
            bindTurnCompletionCallback(to: newSession)
            movePanelToActiveScreenIfNeeded(existingPanel)
            applyPinLevel(to: existingPanel, pinned: host.activeSession.isPinned)
            existingPanel.alphaValue = 1
            bringPanelToFront(existingPanel)
            if shouldAutoRun {
                newSession.run(tier: .quickSummary, instruction: autoRunInstruction)
            }
            return
        }

        let host = PrismCardHostState(initialSession: newSession)
        self.hostState = host
        bindTurnCompletionCallback(to: newSession)

        let initialFrame = resolvedInitialFrame(showSidebar: host.showHistorySidebar)

        let cardPanel = PrismCardWindow(
            contentRect: initialFrame,
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        cardPanel.title = "Veto Chat"
        cardPanel.titleVisibility = .hidden
        cardPanel.titlebarAppearsTransparent = true
        cardPanel.titlebarSeparatorStyle = .none
        let unifiedToolbar = NSToolbar(identifier: NSToolbar.Identifier("PrismUnifiedHeaderToolbar"))
        unifiedToolbar.showsBaselineSeparator = false
        cardPanel.toolbar = unifiedToolbar
        cardPanel.toolbarStyle = .unifiedCompact
        cardPanel.appearance = NSAppearance(named: .darkAqua)
        cardPanel.isOpaque = false
        cardPanel.backgroundColor = .clear
        cardPanel.hasShadow = true
        cardPanel.isReleasedWhenClosed = false
        applyPinLevel(to: cardPanel, pinned: newSession.isPinned)
        cardPanel.minSize = NSSize(width: 560, height: 440)
        cardPanel.delegate = self
        cardPanel.hostState = host
        cardPanel.onClearHistorySearchIfFocused = { [weak self] in
            guard let host = self?.hostState,
                  host.isHistorySearchFocused,
                  !host.historyQuery.isEmpty else {
                return false
            }
            host.historyQuery = ""
            return true
        }
        cardPanel.onEscape = { [weak self] in
            guard let self, let host = self.hostState else { return }
            if !host.historyQuery.isEmpty {
                host.historyQuery = ""
                return
            }
            // Never accidentally dismiss a pinned Prism window on Esc; only close when unpinned.
            // Closing also ends an anonymous conversation, which has no copy. One stray key must not do that.
            guard host.activeSession.isPinned == false, host.ephemeral?.turns.isEmpty ?? true else { return }
            self.dismiss()
        }

        let rootView = PrismFloatingCardView(
            hostState: host,
            onShowStudio: { [weak cardPanel] extra in
                guard let panel = cardPanel, let visible = panel.screen?.visibleFrame,
                      !panel.styleMask.contains(.fullScreen) else { return }
                var frame = panel.frame
                let target = min(visible.width, frame.width + extra)
                guard target > frame.width else { return }
                frame.size.width = target
                frame.origin.x = min(frame.minX, visible.maxX - target)
                panel.setFrame(frame, display: true, animate: true)
            },
            onTogglePin: { [weak self, weak cardPanel] pinned in
                self?.applyPinLevel(to: cardPanel, pinned: pinned)
            },
            onToggleSidebar: { [weak cardPanel, weak host] in
                guard let host else { return }
                let willShow = !host.showHistorySidebar
                withAnimation(.easeInOut(duration: 0.18)) {
                    host.showHistorySidebar = willShow
                }
                if willShow, let cardPanel, cardPanel.frame.width < 1040 {
                    let screenFrame = cardPanel.screen?.visibleFrame ?? NSScreen.main?.visibleFrame
                    let maxW = (screenFrame?.width ?? 1440) - 48
                    let targetW = min(maxW, max(1040, cardPanel.frame.width + 200))
                    var frame = cardPanel.frame
                    frame.size.width = targetW
                    if let screenFrame, frame.maxX > screenFrame.maxX - 16 {
                        frame.origin.x = max(screenFrame.minX + 16, screenFrame.maxX - frame.width - 16)
                    }
                    cardPanel.setFrame(frame, display: true, animate: true)
                }
            },
            onOpenSession: { [weak self] id in
                self?.openSession(id: id)
            },
            onNewChat: { [weak self] in
                self?.newChat()
            },
            onOpenEphemeral: { [weak self] in
                self?.openEphemeral()
            },
            onEndEphemeral: { [weak self] in
                self?.endEphemeral()
            },
            onNewQuickChatInWorkspace: { [weak self] path in
                self?.presentQuickChat(workspacePath: path, forceNew: true)
            },
            onDeleteSession: { [weak self] id in
                self?.deleteSession(id: id)
            },
            onToggleHistoryPin: { [weak self] id in
                self?.toggleHistoryPin(id: id)
            },
            onTriggerAudioBrief: { [weak self] text, source, sessionID in
                self?.onTriggerAudioBrief?(text, source, sessionID)
            },
            canTriggerAudioBrief: { [weak self] in
                self?.onTriggerAudioBrief != nil
            },
            onLoadNewIngested: { [weak self] ingested in
                self?.present(ingested: ingested)
            },
            onHideWindow: { [weak self] in
                self?.hideWindow()
            },
            onReRunFresh: { [weak self] in
                guard let self, let current = self.hostState?.activeSession else { return }
                self.present(ingested: current.ingested, initialInstruction: nil, forceRefresh: true)
            }
        )

        let hosting = NSHostingView(rootView: rootView.miniBoxDisplay())
        hosting.sizingOptions = []
        cardPanel.contentView = hosting
        MiniBoxWindowDragInstaller.install(on: cardPanel)
        self.panel = cardPanel

        bringPanelToFront(cardPanel)

        if shouldAutoRun {
            newSession.run(tier: .quickSummary, instruction: autoRunInstruction)
        }
    }
}

private final class PrismCardWindow: NSWindow {
    weak var hostState: PrismCardHostState?
    var onEscape: (() -> Void)?
    var onClearHistorySearchIfFocused: (() -> Bool)?

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }

    // AppKit's field editor consumes Escape and vertical arrows before SwiftUI sees them.
    override func sendEvent(_ event: NSEvent) {
        if event.type == .keyDown, let hostState, hostState.showModelSwitcherPopover {
            if event.keyCode == 53 {
                cancelOperation(nil)
                return
            }
            if event.modifierFlags.intersection([.command, .option, .control, .shift]).isEmpty,
               (firstResponder as? NSTextView)?.hasMarkedText() != true,
               hostState.handleModelKey?(event.keyCode) == true { return }
        }
        if event.type == .keyDown, hostState?.showModelSwitcherPopover == false,
           event.modifierFlags.intersection([.command, .option, .control, .shift]).isEmpty,
           (firstResponder as? NSTextView)?.hasMarkedText() != true,
           hostState?.handleChatKey?(event.keyCode) == true { return }
        super.sendEvent(event)
    }

    override func cancelOperation(_ sender: Any?) {
        if let hostState, hostState.showModelSwitcherPopover {
            hostState.showModelSwitcherPopover = false
            return
        }
        if let onClearHistorySearchIfFocused, onClearHistorySearchIfFocused() {
            if firstResponder is NSTextView {
                makeFirstResponder(nil)
            }
            return
        }
        if firstResponder is NSTextView {
            makeFirstResponder(nil)
        } else {
            onEscape?()
        }
    }
}

enum PrismSlashCommand: String, CaseIterable, Identifiable {
    case diagrama, tabela, deep, fast, web, ticker, audio
    var id: String { "/" + rawValue }
    var info: (icon: String, detail: String) {
        switch self {
        case .diagrama: ("point.3.connected.trianglepath.dotted", "Criar um diagrama Mermaid no Studio")
        case .tabela: ("tablecells", "Comparar opções em uma tabela")
        case .deep: ("brain", "Analisar em profundidade com o Deep")
        case .fast: ("bolt", "Usar o Qwen4 Fast local")
        case .web: ("globe", "Pesquisar na web ao vivo")
        case .ticker: ("dot.radiowaves.left.and.right", "Mandar o resumo ao Radar")
        case .audio: ("waveform", "Ouvir a resposta em português")
        }
    }

    static func matches(_ draft: String) -> [Self] {
        guard draft.first == "/" else { return [] }
        let prefix = draft.lowercased()
        return allCases.filter { $0.id.hasPrefix(prefix) }
    }
}

struct PrismChatArtifact: Identifiable {
    struct ID: Hashable {
        let turn: UUID
        let index: Int
        var inPrompt = false
    }
    let id: ID
    let title: String
    let segment: PrismMarkdownSegment

    static func extract(_ turns: [PrismConversationTurn]) -> [Self] {
        turns.flatMap { turn -> [Self] in
            let prompt = collect(turn.promptSegments, turn: turn.id, title: "Sua mensagem", inPrompt: true)
            let title = turn.promptSegments.count == 1 && prompt.isEmpty ? (turn.displayPrompt ?? turn.prompt) : nil
            return prompt + collect(turn.segments, turn: turn.id, title: title ?? "Resposta", inPrompt: false)
        }
    }

    private static func collect(_ segments: [PrismMarkdownSegment], turn: UUID, title: String, inPrompt: Bool) -> [Self] {
        var title = title
        return segments.enumerated().compactMap { index, segment in
            switch segment {
            case .prose(let text):
                if let heading = text.split(separator: "\n").last(where: { $0.hasPrefix("#") }) {
                    title = String(heading.drop(while: { $0 == "#" || $0 == " " }))
                }
                return nil
            case .pendingMermaid: return nil
            default: return Self(id: ID(turn: turn, index: index, inPrompt: inPrompt), title: title, segment: segment)
            }
        }
    }

    var badge: String {
        switch segment {
        case .visual(.mermaid): "Mermaid"
        case .visual(.svg): "SVG"
        case .visual(.html): "HTML"
        case .table: "Tabela"
        default: "Código"
        }
    }

    var source: String {
        switch segment {
        case .visual(let artifact): return artifact.rawSource
        case .codeBlock(_, let code): return code
        case .table(let headers, let rows):
            return ([headers, headers.map { _ in "---" }] + rows).map { row in
                "| " + row.map { $0.replacingOccurrences(of: "|", with: "\\|") }.joined(separator: " | ") + " |"
            }.joined(separator: "\n")
        default: return ""
        }
    }
}

private struct PrismArtifactStudioPane: View {
    @Environment(\.miniboxScale) private var metrics
    let session: PrismCardSession
    let artifacts: [PrismChatArtifact]
    let index: Int
    let select: (PrismChatArtifact.ID?) -> Void
    @State private var sourceMode = false

    var body: some View {
        let item = artifacts[index]
        VStack(alignment: .leading, spacing: metrics.space(13)) {
            HStack(spacing: metrics.space(8)) {
                Image(systemName: "square.stack.3d.up").foregroundStyle(.indigo)
                Text("Studio").font(metrics.font(14, weight: .semibold))
                Spacer(minLength: 4)
                if artifacts.count > 1 {
                    Button { select(artifacts[index - 1].id) } label: { Image(systemName: "chevron.left") }
                        .disabled(index == 0).help("Anterior")
                    Text("\(index + 1) / \(artifacts.count)").monospacedDigit().fixedSize()
                    Button { select(artifacts[index + 1].id) } label: { Image(systemName: "chevron.right") }
                        .disabled(index + 1 == artifacts.count).help("Próximo")
                    Divider().frame(height: 16)
                }
                Button { select(nil) } label: {
                    Image(systemName: "xmark").frame(width: 25, height: 25).background(.white.opacity(0.07), in: Circle())
                }.help("Fechar (Esc)").accessibilityLabel("Fechar (Esc)")
            }
            .font(metrics.font(11, weight: .medium)).buttonStyle(.plain)
            .miniBoxWindowDragHandle()
            HStack {
                Text(item.title).font(metrics.font(17, weight: .semibold)).lineLimit(2)
                Spacer(minLength: 0)
                Text(item.badge).font(metrics.font(10, weight: .semibold, design: .monospaced))
                    .foregroundStyle(Color(red: 0.72, green: 0.77, blue: 1)).fixedSize()
                    .padding(.horizontal, 9).padding(.vertical, 5).background(.indigo.opacity(0.18), in: Capsule())
            }
            HStack {
                Picker("Exibição", selection: $sourceMode) {
                    Text("Prévia").tag(false)
                    Text("Código").tag(true)
                }.pickerStyle(.segmented).labelsHidden().fixedSize()
                Spacer(minLength: 4)
                Button {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(item.source, forType: .string)
                    ToastHUD.shared.show(title: "Código copiado", symbolName: "doc.on.clipboard", accent: prismAccent)
                } label: { Label("Copiar", systemImage: "doc.on.doc") }
                    .buttonStyle(.plain).font(metrics.font(.caption)).fixedSize()
            }
            Group {
                if sourceMode {
                    ScrollView([.horizontal, .vertical]) {
                        Text(verbatim: item.source).font(metrics.font(.mono)).textSelection(.enabled)
                            .lineSpacing(4).fixedSize().padding(metrics.space(12))
                    }
                    .background(.black.opacity(0.28), in: RoundedRectangle(cornerRadius: 10))
                } else if case .visual(let artifact) = item.segment {
                    PrismInlineVisual(artifact: artifact,
                                      isRunning: !item.id.inPrompt && session.turns.first(where: { $0.id == item.id.turn })?.isRunning == true,
                                      isHealing: session.healingTurnIDs.contains(item.id.turn),
                                      onMermaidError: { source, message in
                        guard !item.id.inPrompt else { return }
                        session.healMermaidIfNeeded(turnID: item.id.turn, brokenSource: source, errorMessage: message)
                    }, inStudio: true)
                } else {
                    ScrollView { PrismRichMarkdownView(segments: [item.segment], isRunning: false) }
                }
            }
            .id(item.id)
            .transition(.opacity)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .padding(metrics.space(14))
        .background(Color(red: 0.078, green: 0.085, blue: 0.111))
        .onChange(of: item.id) { sourceMode = false }
    }
}

private struct PrismThinkingDrawer: View {
    @Environment(\.miniboxScale) private var metrics
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let turn: PrismConversationTurn
    @State private var expanded = false
    private var active: Bool { turn.isRunning && turn.thinkingDurationMs == nil }

    var body: some View {
        VStack(alignment: .leading, spacing: metrics.space(8)) {
            Button { expanded.toggle() } label: {
                HStack(spacing: 7) {
                    if active {
                        TimelineView(.periodic(from: .now, by: 0.1)) { time in
                            Circle().fill(.indigo).frame(width: 7, height: 7)
                                .opacity(reduceMotion ? 1 : 0.7 + 0.3 * sin(time.date.timeIntervalSinceReferenceDate * 5))
                            Text("Pensando… (\(seconds(PrismHarnessRunner.elapsedMs(since: turn.thinkingStarted ?? .now))))")
                        }
                    } else {
                        Image(systemName: "sparkles")
                        Text("Raciocínio · \(seconds(turn.thinkingDurationMs ?? 0)) · \(turn.thinkingText.split(whereSeparator: \.isWhitespace).count) palavras")
                    }
                    Image(systemName: expanded ? "chevron.up" : "chevron.down").imageScale(.small)
                }
                .font(metrics.font(11, weight: .medium)).monospacedDigit()
                .foregroundStyle(.white.opacity(0.69))
                .padding(.horizontal, metrics.space(10)).padding(.vertical, metrics.space(5))
                .background(.white.opacity(0.055), in: Capsule())
            }.buttonStyle(.plain)
            if expanded {
                ScrollView {
                    Text(verbatim: turn.thinkingText).font(metrics.font(.callout)).foregroundStyle(.secondary)
                        .textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
                }
                .defaultScrollAnchor(.bottom)
                .frame(maxHeight: metrics.space(160))
                .fixedSize(horizontal: false, vertical: true)
                .padding(.leading, 12).overlay(alignment: .leading) { Rectangle().fill(.indigo.opacity(0.5)).frame(width: 2) }
            }
        }
        .onChange(of: active) { if !active { expanded = false } }
    }

    private func seconds(_ ms: Int) -> String {
        String(format: "%.1fs", Double(ms) / 1000).replacingOccurrences(of: ".", with: ",")
    }
}

/// A second question about the last answer, kept in its "…" menu.
private struct PrismFollowUp: Identifiable {
    let title: String
    let tier: PrismTier
    let prompt: String
    var web = false
    var id: String { title }

    static let essentials = "Só decisões, fatos e riscos"
    static let all = [
        PrismFollowUp(title: "Conferir na web", tier: .quickSummary,
                      prompt: "Verifique e atualize os pontos principais da conversa acima com fontes atuais da web. Destaque o que mudou e cite os links.", web: true),
        PrismFollowUp(title: "Resumir em 3 pontos", tier: .quickSummary,
                      prompt: "Reduza a resposta acima a no máximo 3 pontos práticos, sem enrolação, no mesmo idioma."),
        PrismFollowUp(title: essentials, tier: .quickSummary, prompt: """
            Strip all LLM fluff, filler, hedging, and preamble. Distill the core signal in the SAME language as the input and return ONLY a single fenced ```json block with this exact schema:
            ```json
            {
              "tldr": "One razor-sharp sentence (max 22 words)",
              "decisions": ["Concrete decision that actually requires the user's call"],
              "facts": ["Hard fact, number, date, or concrete change — zero filler"],
              "risks": ["Hidden risk, caveat, edge case, or blind spot buried in the content"]
            }
            ```
            Keep each array to 2–5 crisp, high-signal strings. Use an empty array [] only if genuinely nothing applies.
            """),
        PrismFollowUp(title: "Lista de tarefas", tier: .quickSummary,
                      prompt: "Extraia as tarefas concretas, os responsáveis (se houver) e as perguntas em aberto como uma lista de verificação curta."),
        PrismFollowUp(title: "Comparar em uma tabela", tier: .quickSummary,
                      prompt: "Compare as opções acima em uma tabela Markdown com critérios claros. Termine com a melhor escolha em uma frase."),
        PrismFollowUp(title: "Aprofundar", tier: .agentAction,
                      prompt: "Aprofunde a conversa acima: custos escondidos, casos extremos, números concretos e a recomendação prática mais clara."),
        PrismFollowUp(title: "Traduzir PT ↔ EN", tier: .quickSummary,
                      prompt: "Traduza a resposta acima: de português para inglês natural, ou de inglês para português do Brasil natural.")
    ]
}

// MARK: - Main Floating Card View

/// One conversation. The tools live in the dock above the field; the "…" menu keeps only rare window options.
struct PrismFloatingCardView: View {
    private enum Panel: String, Identifiable {
        case shortcuts, instructions, memory, context, folder
        var id: String { rawValue }
    }

    @Environment(\.miniboxScale) private var metrics
    @Bindable var hostState: PrismCardHostState
    var onShowStudio: (CGFloat) -> Void = { _ in }
    var onTogglePin: (Bool) -> Void = { _ in }
    var onToggleSidebar: () -> Void = {}
    var onOpenSession: (UUID) -> Void = { _ in }
    var onNewChat: () -> Void = {}
    var onOpenEphemeral: () -> Void = {}
    var onEndEphemeral: () -> Void = {}
    var onNewQuickChatInWorkspace: (String) -> Void = { _ in }
    var onDeleteSession: (UUID) -> Void = { _ in }
    var onToggleHistoryPin: (UUID) -> Void = { _ in }
    var onTriggerAudioBrief: (_ text: String, _ source: String, _ sessionID: UUID?) -> Void = { _, _, _ in }
    var canTriggerAudioBrief: () -> Bool = { true }
    var onLoadNewIngested: (IngestedText) -> Void = { _ in }
    var onHideWindow: () -> Void = {}
    var onReRunFresh: () -> Void = {}

    @AppStorage(PrismReadingMode.defaultsKey) private var readingModeRaw: String = PrismReadingMode.relief.rawValue
    @State private var historyFilter: PrismSessionFilter = .all
    @State private var isDropTargeted = false
    @FocusState private var isHistorySearchFocused: Bool
    @FocusState private var isCommandFocused: Bool
    @State private var panel: Panel?
    private let splash = MiniBoxSplashTierState.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private var showModelSwitcherPopover: Bool { hostState.showModelSwitcherPopover }
    @State private var slashIndex = 0
    @State private var slashDismissed = false
    @State private var studioFraction: CGFloat = 0.49
    @GestureState private var dividerDelta: CGFloat = 0
    @State private var hoveredTurnID: UUID?
    @State private var voiceController = MiniBoxVoiceDictationController()
    @State private var voiceBaseCommandText: String = ""

    private var readingMode: PrismReadingMode { PrismReadingMode(rawValue: readingModeRaw) ?? .relief }
    private var session: PrismCardSession { hostState.activeSession }
    private var sessionStore: PrismSessionStore { PrismSessionStore.shared }
    private var historyWidth: CGFloat { min(320, max(210, metrics.space(232) + (metrics.text - 1) * 64)) }
    private var isPureQuickChat: Bool { !session.hasOriginalSourceText && !session.ingested.hasImage }
    private var isEmptyQuickChat: Bool { session.turns.isEmpty && isPureQuickChat }

    // MARK: - Header: history, title, new, menu

    private var header: some View {
        HStack(spacing: metrics.space(6)) {
            headerButton("sidebar.left", "Histórico (⌘F busca)", active: hostState.showHistorySidebar, action: onToggleSidebar)
            title
            Spacer(minLength: metrics.space(8))
            MiniBoxToolDock(groups: [windowTools], hovered: $hostState.hoveredTool, size: 28, isFramed: false, labelEdge: .bottom)
            headerButton("plus", "Nova conversa (⌘N)", title: "Novo", action: onNewChat)
            menu
        }
        .buttonStyle(.plain)
        .padding(.leading, 84).padding(.trailing, metrics.space(10))
        .frame(height: max(44, ceil(metrics.controlHeight(38))))
        .miniBoxWindowDragHandle(zoomOnDoubleClick: true)
        .zIndex(2)
    }

    private var windowTools: [MiniBoxDockItem] {
        [MiniBoxDockItem(id: "pin", symbol: session.isPinned ? "pin.fill" : "pin", title: "Manter acima",
                                   color: MiniBoxTheme.signalAmber, isOn: session.isPinned) {
            session.isPinned.toggle()
            onTogglePin(session.isPinned)
        },
        MiniBoxDockItem(id: "ephemeral", symbol: "theatermasks", title: "Conversa anônima", hint: "⌘⇧N",
                        color: PrismChatMode.web.color, isOn: hostState.ephemeral != nil, action: onOpenEphemeral)]
    }

    private var dockGroups: [[MiniBoxDockItem]] {
        let suggested = session.chatMode == .fast ? PrismChatMode.suggestion(for: session.commandText) : nil
        let modes = PrismChatMode.allCases.map { mode in
            MiniBoxDockItem(id: "mode." + mode.rawValue, symbol: mode.symbolName, title: mode.title, hint: mode.shortcutHint,
                          color: mode.color, isOn: session.chatMode == mode, isExclusive: true, isSuggested: suggested == mode) {
                if mode != .visual || !drawNow() { switchChatMode(mode) }
            }
        }
        let folder = session.workspaceDisplayName
        let canEdit = session.isFullPowerWorkspaceActive
        let notes = session.memory.isEmpty ? "" : "\(session.memory.noteCount)"
        let knowledge = [
            MiniBoxDockItem(id: "folder", symbol: folder == nil ? "folder" : "folder.fill", title: folder ?? "Pasta",
                          hint: folder == nil ? "⌘O" : canEdit ? "pode editar" : "só leitura",
                          color: canEdit ? MiniBoxTheme.signalAmber : PrismChatMode.web.color, isOn: folder != nil) { panel = .folder },
            MiniBoxDockItem(id: "skills", symbol: "square.stack.3d.up", title: "Skills e contexto", hint: "@",
                          color: PrismChatMode.visual.color, isOn: !MiniBoxContextVault.shared.injection.entries.isEmpty) { panel = .context },
            MiniBoxDockItem(id: "memory", symbol: "bookmark", title: "Memória", hint: notes,
                          color: PrismChatMode.deep.color, isOn: !session.memory.isEmpty) { panel = .memory },
            MiniBoxDockItem(id: "instructions", symbol: "text.badge.star", title: session.systemContext?.shortLabel ?? "Instruções",
                          color: PrismChatMode.fast.color, isOn: session.systemContext != nil) { panel = .instructions }
        ]
        var sources = [
            MiniBoxDockItem(id: "clipboard", symbol: "doc.on.clipboard", title: "Usar o texto copiado", action: useClipboard),
            MiniBoxDockItem(id: "file", symbol: "paperclip", title: "Abrir arquivo", action: openDocumentFromCard)
        ]
        // A capture is saved in the gallery.
        if MiniBoxHandoff.shared.canCaptureScreen, !session.isEphemeral {
            sources.append(.init(id: "capture", symbol: "camera.viewfinder", title: "Capturar a tela") {
                MiniBoxHandoff.shared.requestScreenCapture()
            })
        }
        // Memory is kept on disk, so an anonymous conversation has none.
        return [modes, session.isEphemeral ? knowledge.filter { $0.id != "memory" } : knowledge, sources]
    }

    private var dock: some View {
        ViewThatFits(in: .horizontal) {
            MiniBoxToolDock(groups: dockGroups, hovered: $hostState.hoveredTool)
            MiniBoxToolDock(groups: dockGroups, hovered: $hostState.hoveredTool, size: 30, showsActiveTitle: false)
            MiniBoxToolDock(groups: dockGroups, hovered: $hostState.hoveredTool, size: 24, showsActiveTitle: false)
        }
        .popover(isPresented: .init(get: { panel != nil && panel != .shortcuts }, set: { if !$0 { panel = nil } }), arrowEdge: .top) {
            if let panel { panelContent(panel) }
        }
    }

    @ViewBuilder private var title: some View {
        let generic = session.turns.isEmpty && isPureQuickChat || ["Quick Chat", "New Scratchpad"].contains(session.title)
        let text = Text(generic && !session.isEphemeral ? "Conversa nova" : session.title).font(metrics.font(.callout).weight(.semibold))
        if isPureQuickChat {
            text.foregroundStyle(.white.opacity(0.84)).lineLimit(1)
        } else {
            Button { session.showSourcePreview.toggle() } label: {
                HStack(spacing: metrics.space(5)) {
                    text.lineLimit(1)
                    Image(systemName: session.showSourcePreview ? "chevron.up" : "chevron.down").imageScale(.small)
                }.foregroundStyle(.white.opacity(0.84)).contentShape(Rectangle())
            }.help("Ver o original: " + sourceLabel)
        }
    }

    private func headerButton(_ symbol: String, _ help: String, title: String? = nil, active: Bool = false,
                              action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: metrics.space(5)) {
                Image(systemName: symbol).font(.system(size: metrics.icon(12), weight: .semibold))
                if let title { Text(title).font(metrics.font(.callout).weight(.semibold)) }
            }
            .foregroundStyle(.white.opacity(active ? 1 : 0.82))
            .padding(.horizontal, title == nil ? 0 : metrics.space(10))
            .frame(minWidth: metrics.controlHeight(28), minHeight: metrics.controlHeight(28))
            .background(.white.opacity(active ? 0.16 : title == nil ? 0 : 0.08), in: RoundedRectangle(cornerRadius: metrics.corner(8)))
            .contentShape(Rectangle())
        }.fixedSize().help(help).accessibilityLabel(help)
    }

    private var menu: some View {
        Menu { menuContent } label: {
            Image(systemName: "ellipsis").font(.system(size: metrics.icon(13), weight: .semibold))
                .frame(width: metrics.controlHeight(28), height: metrics.controlHeight(28)).contentShape(Rectangle())
        }
        .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().help("Mais").accessibilityLabel("Mais")
        .popover(isPresented: .init(get: { panel == .shortcuts }, set: { if !$0 { panel = nil } }), arrowEdge: .bottom) {
            panelContent(.shortcuts)
        }
    }

    @ViewBuilder private var menuContent: some View {
        Section {
            if session.loadedFromCache { Button("Refazer do zero", action: onReRunFresh) }
            let targets = MiniBoxHandoff.shared.actions(for: .text, excludingAppID: "prism")
            if !targets.isEmpty, !session.fullSourceHandoffText.isEmpty {
                Menu("Enviar para") { ForEach(targets) { target in Button(target.title) { send(to: target) } } }
            }
        }
        Section {
            Toggle("Fundo transparente", isOn: .init(get: { session.isTranslucent }, set: { session.isTranslucent = $0 }))
            let scale = MiniBoxDisplayScale.shared
            Button("Texto maior (⌘+)") { scale.set(readingScale: scale.metrics.text + 0.1) }
            Button("Texto menor (⌘−)") { scale.set(readingScale: scale.metrics.text - 0.1) }
            Button("Atalhos…") { panel = .shortcuts }
            Button("Esconder (⌥⌘E)", action: onHideWindow)
        }
    }

    @ViewBuilder private func panelContent(_ panel: Panel) -> some View {
        switch panel {
        case .shortcuts: PrismShortcutsHelperPopover()
        case .memory: PrismItemMemoryPopover(session: session)
        case .context: MiniBoxContextPanel(inPopover: true)
        case .instructions:
            PrismSystemContextPopover(
                activeContext: session.systemContext,
                recentContexts: sessionStore.recentSystemContexts,
                onSelect: { context in
                    session.applySystemContext(context)
                    self.panel = nil
                },
                onRemoveRecent: { sessionStore.removeRecentSystemContext(id: $0) },
                onOpenFilePicker: {
                    let target = session
                    self.panel = nil
                    presentSystemFilePicker(for: target)
                }
            )
        case .folder:
            PrismWorkspacePopover(
                session: session,
                onInsertFileMention: { path in
                    session.insertFileMention(path)
                    self.panel = nil
                    scheduleCommandFocus()
                },
                onNewQuickChatInWorkspace: { path in
                    self.panel = nil
                    onNewQuickChatInWorkspace(path)
                }
            )
        }
    }

    private func send(to target: MiniBoxEntityAction) {
        let entity = MiniBoxEntity.text(session.fullSourceHandoffText, title: session.title, sourceAppID: "prism",
                                        sourceName: session.ingested.sourceAppName)
        guard MiniBoxHandoff.shared.dispatch(entity: entity, toActionID: target.id) else { return }
        ToastHUD.shared.show(title: target.title, subtitle: entity.title ?? entity.sourceName, symbolName: target.symbolName, accent: prismAccent)
    }

    private func useClipboard() {
        guard let clip = SelectedTextIngestor.captureClipboardText() else {
            ToastHUD.shared.show(title: "Nada copiado", subtitle: "Copie um texto ou um link do YouTube antes",
                                 symbolName: "doc.on.clipboard", accent: MiniBoxTheme.signalAmber)
            return
        }
        if PrismYouTubeTranscriptFetcher.extractVideoID(from: clip.text) != nil {
            loadDroppedTextOrYouTube(clip.text)
        } else {
            load(clip, into: session)
        }
    }

    /// New content opens its own conversation. An anonymous one keeps it inside, so nothing is saved.
    private func open(_ ingested: IngestedText, from origin: PrismCardSession) {
        if origin.isEphemeral { load(ingested, into: origin) } else { onLoadNewIngested(ingested) }
    }

    private func load(_ ingested: IngestedText, into target: PrismCardSession) {
        target.updateIngestedSource(ingested)
        target.showSourcePreview = true
        scheduleCommandFocus()
    }

    // MARK: - Layout

    var body: some View {
        GeometryReader { proxy in
            ZStack {
                cardContent
                    .disabled(showModelSwitcherPopover)
                    .allowsHitTesting(!showModelSwitcherPopover)
                    .accessibilityHidden(showModelSwitcherPopover)
                if showModelSwitcherPopover {
                    Button { hostState.showModelSwitcherPopover = false } label: {
                        Color.black.opacity(0.42).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .focusable(false)
                    .accessibilityHidden(true)
                    .ignoresSafeArea()
                    .transition(.opacity)
                    PrismModelCommandOverlay(hostState: hostState)
                        .frame(width: max(0, min(metrics.space(540), proxy.size.width - 32)),
                               height: max(0, min(metrics.space(560), proxy.size.height - 40)))
                        .transition(reduceMotion ? .opacity : .opacity.combined(with: .scale(scale: 0.97)))
                }
            }
        }
        .animation(.easeOut(duration: 0.16), value: showModelSwitcherPopover)
        .environment(\.prismAsk) { question in
            session.run(tier: .quickSummary, instruction: question, includeVault: true,
                        executionProfile: session.resolvedExecutionProfile(for: session.chatMode.routingTier))
        }
        .background {
            hidden(Button("") { hostState.showModelSwitcherPopover.toggle() }
                .keyboardShortcut("m", modifiers: .command))
        }
        .preferredColorScheme(.dark)
    }

    /// A control that exists only for its keyboard shortcut.
    private func hidden(_ content: some View) -> some View {
        content.frame(width: 0, height: 0).opacity(0.001).accessibilityHidden(true)
    }

    private var chatWorkspace: some View {
        GeometryReader { geo in
            let items = session.studioID == nil ? [] : PrismChatArtifact.extract(session.turns)
            let index = items.firstIndex { $0.id == session.studioID }
            let width = geo.size.width
            let split = index != nil && width >= 760
            let pane = split ? min(width - 380, max(360, width * studioFraction - dividerDelta)) : width
            HStack(spacing: 0) {
                if index == nil || split {
                    chatColumn
                        .frame(width: split ? width - pane : width)
                        .clipped()
                }
                if let index {
                    PrismArtifactStudioPane(session: session, artifacts: items, index: index) { id in
                        session.studioID = id
                        if id == nil { scheduleCommandFocus() }
                    }
                    .frame(width: pane)
                    .overlay(alignment: .leading) {
                        if split {
                            Rectangle().fill(.white.opacity(0.12)).frame(width: 1)
                                .overlay { Capsule().fill(.secondary).frame(width: 3, height: 32) }
                                .frame(width: 10).contentShape(Rectangle())
                                .gesture(DragGesture(coordinateSpace: .global)
                                    .updating($dividerDelta) { drag, value, _ in value = drag.translation.width }
                                    .onEnded { drag in
                                        studioFraction = min(width - 380, max(360, width * studioFraction - drag.translation.width)) / width
                                    })
                                .onHover { if $0 { NSCursor.resizeLeftRight.push() } else { NSCursor.pop() } }
                        }
                    }
                    .transition(.opacity)
                }
            }
            .animation(reduceMotion ? nil : .easeOut(duration: 0.16), value: session.studioID)
            .onChange(of: session.studioID) { old, new in
                if old == nil, new != nil, width < 960 {
                    onShowStudio(960 - width)
                }
            }
        }
    }

    private var ephemeralNote: some View {
        let profile = session.resolvedExecutionProfile(for: session.chatMode.routingTier)
        return HStack(spacing: metrics.space(8)) {
            Image(systemName: "theatermasks.fill").foregroundStyle(PrismChatMode.web.color)
            Text(MiniBoxPrivateEndpoint.isPrivate(profile)
                 ? "Some ao fechar a janela. Nada sai da sua rede."
                 : "Some ao fechar a janela. O texto vai para \(profile.badgeLabel).")
                .foregroundStyle(.white.opacity(0.78)).lineLimit(2)
            Spacer(minLength: 4)
            if !session.turns.isEmpty {
                Button(action: onEndEphemeral) {
                    Label("Apagar agora", systemImage: "trash").padding(.horizontal, metrics.space(10))
                        .frame(height: metrics.controlHeight(28)).background(.white.opacity(0.08), in: Capsule()).contentShape(Capsule())
                }.buttonStyle(.plain)
            }
        }
        .font(metrics.font(.callout)).padding(.horizontal, metrics.space(18)).padding(.bottom, metrics.space(6))
    }

    private var chatColumn: some View {
        VStack(spacing: 0) {
            if session.showSourcePreview {
                sourceDrawer
                Divider()
            }
            contentArea
                .miniBoxPinch()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .overlay(alignment: .bottom) { if !slashMatches.isEmpty { slashMenu } }
            if session.isEphemeral { ephemeralNote.frame(maxWidth: 808) }
            commandBar.frame(maxWidth: 808)
            // An empty conversation is only the field, in the middle of the window.
            if isEmptyQuickChat { Color.clear.frame(maxWidth: .infinity, maxHeight: .infinity) }
        }
    }

    // Three parts, because Swift 6.1 (the release compiler) gives up on one long expression.
    private var cardLayout: some View {
        VStack(spacing: 0) {
            header
            Rectangle().fill(Color.white.opacity(0.10)).frame(height: 1)
            splashBanner

            HStack(spacing: 0) {
                if hostState.showHistorySidebar {
                    PrismHistoryRailView(
                        activeSessionID: session.sessionID,
                        isTranslucent: session.isTranslucent,
                        query: $hostState.historyQuery,
                        filter: $historyFilter,
                        isSearchFocused: $isHistorySearchFocused,
                        onOpenSession: onOpenSession,
                        onTogglePin: onToggleHistoryPin,
                        onDeleteSession: onDeleteSession
                    )
                    .frame(width: historyWidth)
                    .transition(.move(edge: .leading).combined(with: .opacity))

                    Rectangle().fill(Color.white.opacity(0.10)).frame(width: 1)
                }

                chatWorkspace
            }
            .onGeometryChange(for: Bool.self) { [historyWidth] proxy in
                proxy.size.width >= 320 + historyWidth
            } action: { fits in
                if !fits { hostState.showHistorySidebar = false }
            }
            .animation(.easeInOut(duration: 0.18), value: hostState.showHistorySidebar)
            .task(id: session.workspacePath) {
                let projects = PrismWorkspaceStore.shared.savedProjects.map(\.path)
                MiniBoxContextVault.shared.refresh(workspaces: projects + [session.workspacePath].compactMap { $0 })
            }
        }
        .background {
            ZStack {
                if session.isTranslucent { VisualEffectBlur(material: .hudWindow, blendingMode: .behindWindow) }
                Color(red: 0.047, green: 0.051, blue: 0.067).opacity(session.isTranslucent ? 0.86 : 1)
            }.ignoresSafeArea()
        }
    }

    private var cardWithKeys: some View {
        cardLayout
        .background {
            hidden(Group {
                Button("", action: onNewChat).keyboardShortcut("n", modifiers: .command)
                Button("", action: onOpenEphemeral).keyboardShortcut("n", modifiers: [.command, .shift])
            })
        }
        .background {
            hidden(Group {
                Button("", action: focusHistorySearch).keyboardShortcut("f", modifiers: .command)
                Button("") { switchChatMode(.fast) }.keyboardShortcut("1", modifiers: .command)
                Button("") { switchChatMode(.web) }.keyboardShortcut("2", modifiers: .command)
                Button("") { if !drawNow() { switchChatMode(.visual) } }.keyboardShortcut("3", modifiers: .command)
                Button("") { switchChatMode(.deep) }.keyboardShortcut("4", modifiers: .command)
                Button("") { panel = panel == .folder ? nil : .folder }.keyboardShortcut("o", modifiers: .command)
            })
        }
    }

    private var cardWithEvents: some View {
        cardWithKeys
        .onAppear {
            hostState.handleChatKey = handleChatKey
            hostState.sendDictation = {
                guard voiceController.state.isListening else { return false }
                submitCommand()
                return true
            }
            bindVoiceTranscriptHandler()
            // The request came before this view was on screen.
            if hostState.voiceStartTrigger > 0 { startVoiceDictation() }
            if isEmptyQuickChat {
                scheduleCommandFocus()
            }
        }
        .onChange(of: session.commandText) { slashIndex = 0; slashDismissed = false }
        .onDisappear {
            hostState.handleChatKey = nil
            hostState.sendDictation = nil
            if voiceController.state.isListening || voiceController.state == .requestingPermission {
                voiceController.stopListening(commitFinal: false)
            }
        }
    }

    private var cardContent: some View {
        cardWithEvents
        .onChange(of: hostState.commandFocusTrigger) { _, _ in
            scheduleCommandFocus()
        }
        .onChange(of: hostState.voiceStartTrigger) { _, _ in
            startVoiceDictation()
        }
        .onChange(of: session.sessionID) { _, _ in
            hostState.showModelSwitcherPopover = false
            slashDismissed = false
            slashIndex = 0
            if isEmptyQuickChat {
                scheduleCommandFocus()
            }
        }
        .onChange(of: isHistorySearchFocused) { _, focused in
            hostState.isHistorySearchFocused = focused
        }
        .onChange(of: showModelSwitcherPopover) { _, open in if !open { scheduleCommandFocus() } }
        .overlay {
            if isDropTargeted {
                ZStack {
                    Color.black.opacity(0.8)
                    Text("Solte o arquivo, o texto ou o link do YouTube").font(metrics.font(.headline)).foregroundStyle(.white)
                }
                .ignoresSafeArea()
                .allowsHitTesting(false)
            }
        }
        .ignoresSafeArea(.container, edges: .top)
        .onDrop(of: [.fileURL, .url, .plainText], isTargeted: $isDropTargeted) { providers in
            !showModelSwitcherPopover && handleDroppedProviders(providers)
        }
    }

    private func scheduleCommandFocus() {
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(35))
            guard !showModelSwitcherPopover else { return }
            isCommandFocused = true
        }
    }

    /// Draws what is already here: the text in the field, the last answer, or the attached text.
    /// Returns false when there is nothing yet, and then the mode waits for a question.
    private func drawNow() -> Bool {
        let draft = session.commandText.trimmingCharacters(in: .whitespacesAndNewlines)
        let answer = session.turns.last { !$0.isRunning && $0.error == nil && !$0.markdown.isEmpty }
        guard !session.isRunning, !draft.isEmpty || answer != nil || !isPureQuickChat else { return false }
        session.commandText = ""
        if draft.isEmpty {
            let text = answer.map { $0.deSlopReport?.formattedMarkdown ?? $0.markdown }
            transform(.diagrama, text: text ?? "Use o texto fornecido.")
        } else {
            transform(.diagrama, text: draft, prompt: "Diagrama: " + draft)
        }
        return true
    }

    private func switchChatMode(_ mode: PrismChatMode) {
        session.setChatMode(mode)
        scheduleCommandFocus()
    }

    private func focusHistorySearch() {
        if !hostState.showHistorySidebar {
            onToggleSidebar()
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(40))
                isHistorySearchFocused = true
            }
        } else {
            isHistorySearchFocused = true
        }
    }

    private var sourceLabel: String {
        let source = session.ingested
        let name = ["", "Quick Chat", "Scratchpad"].contains(source.sourceAppName) ? "texto" : source.sourceAppName
        return source.hasImage ? "\(name) · imagem" : "\(name) · \(source.wordCount) palavras"
    }

    private func openDocumentFromCard() {
        let panel = NSOpenPanel()
        panel.title = "Abrir arquivo no Chat"
        panel.prompt = "Abrir"
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.allowedContentTypes = PrismDocumentLoader.allowedContentTypes

        guard panel.runModal() == .OK, let url = panel.url else { return }
        loadDroppedFileURL(url)
    }

    private func handleDroppedProviders(_ providers: [NSItemProvider]) -> Bool {
        guard let provider = providers.first else { return false }

        if provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
            provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, _ in
                let resolvedURL: URL?
                if let data = item as? Data {
                    resolvedURL = URL(dataRepresentation: data, relativeTo: nil)
                } else if let url = item as? URL {
                    resolvedURL = url
                } else {
                    resolvedURL = nil
                }
                guard let fileURL = resolvedURL, fileURL.isFileURL else { return }
                Task { @MainActor in
                    loadDroppedFileURL(fileURL)
                }
            }
            return true
        }

        if provider.hasItemConformingToTypeIdentifier(UTType.url.identifier) {
            provider.loadItem(forTypeIdentifier: UTType.url.identifier, options: nil) { item, _ in
                let resolvedString: String?
                if let url = item as? URL {
                    resolvedString = url.absoluteString
                } else if let data = item as? Data, let url = URL(dataRepresentation: data, relativeTo: nil) {
                    resolvedString = url.absoluteString
                } else {
                    resolvedString = nil
                }
                guard let raw = resolvedString else { return }
                Task { @MainActor in
                    loadDroppedTextOrYouTube(raw)
                }
            }
            return true
        }

        if provider.hasItemConformingToTypeIdentifier(UTType.plainText.identifier) {
            provider.loadItem(forTypeIdentifier: UTType.plainText.identifier, options: nil) { item, _ in
                let raw: String?
                if let str = item as? String {
                    raw = str
                } else if let data = item as? Data {
                    raw = String(data: data, encoding: .utf8)
                } else {
                    raw = nil
                }
                guard let text = raw else { return }
                Task { @MainActor in
                    loadDroppedTextOrYouTube(text)
                }
            }
            return true
        }

        return false
    }

    private func loadDroppedFileURL(_ url: URL) {
        do {
            let ingested = try PrismDocumentLoader.loadIngestedText(from: url)
            guard !ingested.text.isEmpty else { return }
            open(ingested, from: session)
        } catch {
            ToastHUD.shared.show(
                title: "Não consegui ler o arquivo",
                subtitle: error.localizedDescription,
                symbolName: "exclamationmark.triangle.fill",
                accent: MiniBoxTheme.signalAmber
            )
        }
    }

    private func loadDroppedTextOrYouTube(_ raw: String) {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        if let videoID = PrismYouTubeTranscriptFetcher.extractVideoID(from: trimmed) {
            ToastHUD.shared.show(
                title: "Buscando a transcrição do YouTube…",
                subtitle: videoID,
                symbolName: "play.rectangle.fill",
                accent: Color(red: 0.92, green: 0.24, blue: 0.22)
            )
            let origin = session
            Task { @MainActor in
                do {
                    let transcript = try await PrismYouTubeTranscriptFetcher.fetchTranscript(for: videoID, isSaved: !origin.isEphemeral)
                    let sourceLabel = transcript.author.map { "YouTube · \($0)" } ?? "YouTube"
                    open(IngestedText(text: transcript.formattedForPrism, sourceAppName: sourceLabel, method: "YouTube Transcript"),
                         from: origin)
                } catch {
                    ToastHUD.shared.show(
                        title: "Vídeo sem transcrição",
                        subtitle: error.localizedDescription,
                        symbolName: "exclamationmark.triangle.fill",
                        accent: MiniBoxTheme.signalAmber
                    )
                }
            }
        } else {
            open(IngestedText(text: trimmed, sourceAppName: "Texto solto", method: "Drag & Drop"), from: session)
        }
    }

    /// Listening saves an audio file, so an anonymous conversation does not offer it.
    private var canListen: Bool { canTriggerAudioBrief() && !session.isEphemeral }

    private func triggerAudioBrief(text: String) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, canListen else { return }
        onTriggerAudioBrief(trimmed, session.ingested.sourceAppName, session.sessionID)
    }

    private func broadcastToTicker(_ body: String) {
        guard !body.isEmpty else { return }
        let firstLine = body
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .first(where: { !$0.isEmpty }) ?? "Resposta do Chat"
        let headline = firstLine
            .replacingOccurrences(of: #"^[#>*\-\s]+"#, with: "", options: .regularExpression)
            .prefix(120)
        let entity = MiniBoxEntity.text(
            String(headline),
            title: String(headline),
            details: body,
            sourceAppID: "prism",
            sourceName: "Chat"
        )
        let sent = MiniBoxHandoff.shared.broadcastToTicker(entity)
        if sent {
            ToastHUD.shared.show(
                title: "Mandado ao Radar",
                subtitle: String(headline.prefix(48)),
                symbolName: "dot.radiowaves.left.and.right",
                accent: prismAccent
            )
        }
    }

    private func presentSystemFilePicker(for targetSession: PrismCardSession) {
        let openPanel = NSOpenPanel()
        openPanel.title = "Carregar instruções"
        openPanel.message = "Escolha um arquivo .md, .txt, .yaml ou .json"
        openPanel.allowsMultipleSelection = false
        openPanel.canChooseDirectories = false
        openPanel.canChooseFiles = true
        openPanel.level = .modalPanel

        var allowed: [UTType] = [.plainText, .text, .yaml, .json]
        if let mdType = UTType(filenameExtension: "md") {
            allowed.append(mdType)
        }
        if let markdownType = UTType(filenameExtension: "markdown") {
            allowed.append(markdownType)
        }
        openPanel.allowedContentTypes = allowed

        openPanel.begin { response in
            guard response == .OK, let url = openPanel.url else { return }
            Task { @MainActor in
                do {
                    let loaded = try PrismSystemContext.loadFromFile(url: url)
                    targetSession.applySystemContext(loaded)
                    ToastHUD.shared.show(
                        title: "Instruções carregadas",
                        subtitle: loaded.shortLabel,
                        symbolName: "cpu",
                        accent: prismAccent
                    )
                } catch {
                    ToastHUD.shared.show(
                        title: "Não consegui carregar o arquivo",
                        subtitle: error.localizedDescription,
                        symbolName: "exclamationmark.triangle.fill",
                        accent: MiniBoxTheme.signalAmber
                    )
                }
            }
        }
    }

    // MARK: - Original text

    private var sourceDrawer: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: metrics.space(10)) {
                Text(sourceLabel).font(metrics.font(.caption)).foregroundStyle(.white.opacity(0.6))
                if let data = session.ingested.imagePNGData, let image = NSImage(data: data) {
                    Image(nsImage: image).resizable().aspectRatio(contentMode: .fit)
                        .frame(maxHeight: metrics.space(130)).clipShape(RoundedRectangle(cornerRadius: metrics.corner(7)))
                }
                if session.hasOriginalSourceText {
                    Text(verbatim: session.ingested.text).font(metrics.font(.callout)).foregroundStyle(.white.opacity(0.8))
                        .textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .frame(maxWidth: 780, alignment: .leading)
            .padding(.horizontal, metrics.space(22)).padding(.vertical, metrics.space(12))
            .frame(maxWidth: .infinity)
        }
        .frame(maxHeight: metrics.space(170))
        .background(Color.black.opacity(0.24))
    }

    // MARK: - Conversation

    @ViewBuilder
    private var contentArea: some View {
        if session.turns.isEmpty {
            if isPureQuickChat {
                Color.clear
            } else {
                VStack(spacing: metrics.space(12)) {
                    Text("Pronto para ler: " + sourceLabel).foregroundStyle(.white.opacity(0.75))
                    Button("Resumir") { session.run(tier: .quickSummary, includeVault: true) }
                        .buttonStyle(.plain).fontWeight(.semibold).foregroundStyle(.black)
                        .padding(.horizontal, metrics.space(16)).frame(minHeight: metrics.controlHeight(32))
                        .background(.white.opacity(0.92), in: Capsule())
                }.font(metrics.font(.body))
            }
        } else {
            PrismStickyScroll(anchor: "prism-thread-bottom", turn: session.turns.last, count: session.turns.count) {
                VStack(alignment: .leading, spacing: metrics.space(28)) {
                    ForEach(session.turns) { turn in
                        turnCard(turn, isLatest: turn.id == session.turns.last?.id)
                    }
                }
                .frame(maxWidth: 780, alignment: .leading)
                .frame(maxWidth: .infinity)
                .padding(.horizontal, metrics.space(22))
                .padding(.vertical, metrics.space(20))
            }
        }
    }

    private func turnCard(_ turn: PrismConversationTurn, isLatest: Bool) -> some View {
        let segments = turn.segments
        let plain = segments.allSatisfy { if case .prose = $0 { true } else { false } }
        let selected = session.studioID

        return VStack(alignment: .leading, spacing: metrics.space(12)) {
            if let visiblePrompt = turn.displayPrompt ?? turn.prompt {
                let rich = turn.promptSegments.contains(where: { if case .prose = $0 { false } else { true } })
                HStack(spacing: 0) {
                    Spacer(minLength: metrics.space(56))
                    Group {
                        if rich {
                            PrismRichMarkdownView(segments: turn.promptSegments, isRunning: false,
                                                  onStudio: { session.studioID = .init(turn: turn.id, index: $0, inPrompt: true) },
                                                  selectedIndex: selected?.turn == turn.id && selected?.inPrompt == true ? selected?.index : nil)
                        } else {
                            Text(visiblePrompt).font(metrics.font(.body)).foregroundStyle(.white.opacity(0.94)).lineSpacing(3)
                                .textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    .padding(.horizontal, metrics.space(14)).padding(.vertical, metrics.space(9))
                    .background(.white.opacity(0.085), in: RoundedRectangle(cornerRadius: metrics.corner(14)))
                }
            }

            if let error = turn.error, !turn.isInterrupted {
                Text(error).font(metrics.font(.callout)).foregroundStyle(MiniBoxTheme.signalAmber)
                    .textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                retryButton("Tentar de novo", turn)
            } else {
                if !turn.webSources.isEmpty { sources(turn.webSources) }
                if turn.isRunning, !turn.steps.isEmpty { steps(turn) }
                // A finished summary stands alone. The reasoning is there to follow along, or in the full text.
                if !turn.thinkingText.isEmpty, turn.isRunning || readingMode == .classic || turn.calmBrief == nil {
                    PrismThinkingDrawer(turn: turn)
                }
                if turn.isRunning && ((turn.markdown.isEmpty && turn.thinkingText.isEmpty) || isStreamingJSON(turn)) {
                    // The live step already says what happens, so the status shows only when it adds something.
                    if isStreamingJSON(turn) || turn.steps.last.map({ $0 + "…" }) != turn.status {
                        HStack(spacing: metrics.space(9)) {
                            ProgressView().controlSize(.small)
                            Text(isStreamingJSON(turn) ? "Separando o que importa…" : turn.status.isEmpty ? "Pensando…" : turn.status)
                                .font(metrics.font(.callout)).foregroundStyle(.white.opacity(0.65))
                        }
                    }
                } else if !turn.isRunning, plain, let report = turn.deSlopReport {
                    PrismDeSlopView(report: report)
                } else if !turn.isRunning, readingMode != .classic, plain, let brief = turn.calmBrief {
                    PrismCalmBriefView(brief: brief, mode: readingMode, accent: prismAccent)
                } else {
                    PrismRichMarkdownView(segments: segments, isRunning: turn.isRunning,
                                          isHealing: session.healingTurnIDs.contains(turn.id),
                                          onStudio: { session.studioID = .init(turn: turn.id, index: $0) },
                                          selectedIndex: selected?.turn == turn.id && selected?.inPrompt == false ? selected?.index : nil) { source, message in
                        session.healMermaidIfNeeded(turnID: turn.id, brokenSource: source, errorMessage: message)
                    }
                }
                if let notice = turn.fallbackNotice {
                    Text(notice).font(metrics.font(.caption)).foregroundStyle(MiniBoxTheme.signalAmber)
                        .textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                }
                if turn.isInterrupted { retryButton("Interrompido. Tentar de novo", turn) }
                if !turn.isRunning && !turn.markdown.isEmpty {
                    answerActions(turn, isLatest: isLatest).opacity(isLatest || hoveredTurnID == turn.id ? 1 : 0)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
        .onHover { hovering in
            if hovering { hoveredTurnID = turn.id } else if hoveredTurnID == turn.id { hoveredTurnID = nil }
        }
    }

    private func retryButton(_ title: String, _ turn: PrismConversationTurn) -> some View {
        Button { session.retryTurn(turn) } label: { Label(title, systemImage: "arrow.clockwise") }
            .buttonStyle(.plain).font(metrics.font(.callout).weight(.semibold)).foregroundStyle(.white.opacity(0.85))
            .disabled(session.isRunning)
    }

    /// The user sees each search and each page while it happens.
    private func steps(_ turn: PrismConversationTurn) -> some View {
        VStack(alignment: .leading, spacing: metrics.space(6)) {
            ForEach(Array(turn.steps.enumerated()), id: \.offset) { index, step in
                let isLive = index == turn.steps.count - 1 && turn.markdown.isEmpty && turn.thinkingText.isEmpty
                Label(step, systemImage: step.hasPrefix("Lendo") ? "doc.text.magnifyingglass" : "globe.americas.fill")
                    .symbolEffect(.pulse, isActive: isLive && !reduceMotion)
                    .foregroundStyle(isLive ? PrismChatMode.web.color : .white.opacity(0.55))
                    .transition(.move(edge: .leading).combined(with: .opacity))
            }
        }
        .font(metrics.font(.callout)).lineLimit(1)
        .animation(reduceMotion ? nil : .spring(response: 0.3, dampingFraction: 0.8), value: turn.steps.count)
    }

    private func sources(_ sources: [PrismWebSource]) -> some View {
        var seen = Set<String>()
        let sites = sources.filter { seen.insert($0.domain).inserted }
        return FlowWrapRow(spacing: metrics.space(10)) {
            Text("Fontes").foregroundStyle(.white.opacity(0.55))
            ForEach(sites) { source in
                Button(source.domain) { if let url = URL(string: source.url) { NSWorkspace.shared.open(url) } }
                    .buttonStyle(.plain).underline().foregroundStyle(.white.opacity(0.8)).help(source.title + "\n" + source.url)
            }
        }.font(metrics.font(.caption))
    }

    private func answerActions(_ turn: PrismConversationTurn, isLatest: Bool) -> some View {
        let text = turn.deSlopReport?.formattedMarkdown ?? turn.markdown
        let id = turn.id.uuidString
        let actions = [
            MiniBoxDockItem(id: id + ".copy", symbol: "doc.on.doc", title: "Copiar") { copyText(text, title: "Resposta copiada") },
            MiniBoxDockItem(id: id + ".listen", symbol: "speaker.wave.2", title: "Ouvir", color: PrismChatMode.web.color,
                          isDisabled: !canListen) { listen(text) },
            MiniBoxDockItem(id: id + ".diagram", symbol: "wand.and.stars", title: "Ver em diagrama", color: PrismChatMode.visual.color,
                          isDisabled: session.isRunning) { transform(.diagrama, text: text) }
        ]
        let reading = turn.calmBrief == nil ? [] : PrismReadingMode.allCases.map { mode in
            MiniBoxDockItem(id: id + mode.rawValue, symbol: mode.symbolName, title: mode.label, hint: mode.description,
                          color: PrismChatMode.deep.color, isOn: readingMode == mode, isExclusive: true) { readingModeRaw = mode.rawValue }
        }
        return HStack(spacing: metrics.space(8)) {
            MiniBoxToolDock(groups: [actions, reading].filter { !$0.isEmpty }, hovered: $hostState.hoveredTool, size: 30, isFramed: false)
            Menu {
                if isLatest {
                    Section { ForEach(PrismFollowUp.all) { item in Button(item.title) { run(item) } } }.disabled(session.isRunning)
                }
                Section {
                    Button("Mandar ao Radar") { sendTakeaway(turn) }
                    Button("Salvar na memória") {
                        guard let snippet = turn.extractMemorySnippet() else { return }
                        session.addMemoryNote(snippet)
                        ToastHUD.shared.show(title: "Salvo na memória", symbolName: "bookmark.fill", accent: prismAccent)
                    }
                    Button("Refazer") { session.retryTurn(turn) }.disabled(session.isRunning)
                }
                if turn.fallbackNotice == nil, let timing = turn.metrics ?? turn.speedLabel { Section(timing) {} }
            } label: { Image(systemName: "ellipsis").frame(width: metrics.controlHeight(24), height: metrics.controlHeight(24)) }
                .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().help("Mais sobre esta resposta")
        }
        .buttonStyle(.plain).font(metrics.font(.callout).weight(.medium)).foregroundStyle(.white.opacity(0.72))
    }

    private func run(_ item: PrismFollowUp) {
        session.commandText = ""
        session.run(tier: item.tier, instruction: item.prompt, displayPrompt: item.title, useWebSearch: item.web, includeVault: true)
    }

    /// The raw JSON of a structured answer never shows on screen.
    private func isStreamingJSON(_ turn: PrismConversationTurn) -> Bool {
        guard turn.displayPrompt == PrismFollowUp.essentials || (turn.prompt == nil && turn.tier == .quickSummary) else { return false }
        let text = turn.markdown.trimmingCharacters(in: .whitespacesAndNewlines)
        return text.hasPrefix("{") || text.hasPrefix("```")
    }

    // MARK: - Composer: field, model, microphone, send

    private var commandTextBinding: Binding<String> {
        Binding(
            get: { hostState.activeSession.commandText },
            set: { hostState.activeSession.commandText = $0 }
        )
    }

    private var commandPlaceholder: String {
        if voiceController.state.isListening { return "Pode falar…" }
        if let mode = PrismChatMode.allCases.first(where: { "mode." + $0.rawValue == hostState.hoveredTool }) { return mode.promise }
        if session.isEphemeral, session.turns.isEmpty { return "Pergunte. Nada desta conversa fica salvo neste Mac." }
        guard session.chatMode == .fast else { return session.chatMode.promise }
        if let folder = session.workspaceDisplayName { return "Pergunte sobre \(folder)…" }
        return isPureQuickChat ? PrismChatMode.fast.promise : "Pergunte sobre o texto…"
    }

    @ViewBuilder
    private var splashBanner: some View {
        if let tier = splash.switchingTo, let start = splash.switchStartedAt,
           session.effectiveProfile.backend == .splashLocal {
            HStack(spacing: metrics.space(9)) {
                ProgressView().controlSize(.small)
                TimelineView(.periodic(from: start, by: 1)) { clock in
                    Text("Carregando \(tier.tierName) · \(max(0, Int(clock.date.timeIntervalSince(start)))) de ~15 s")
                        .monospacedDigit()
                }
            }
            .font(metrics.font(.callout)).padding(metrics.space(9)).frame(maxWidth: .infinity)
            .background(prismAccent.opacity(0.12))
        } else if let message = session.splashRecovery {
            VStack(spacing: metrics.space(6)) {
                Text(message).foregroundStyle(MiniBoxTheme.signalAmber)
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: metrics.space(8)) { splashActions }.fixedSize()
                    VStack(spacing: metrics.space(5)) { splashActions }
                }
            }
            .font(metrics.font(.callout))
            .buttonStyle(.bordered)
            .padding(metrics.space(8))
            .frame(maxWidth: .infinity)
            .background(MiniBoxTheme.signalAmber.opacity(0.08))
            .task { await splash.refresh() }
        }
    }

    @ViewBuilder
    private var splashActions: some View {
        ForEach(MiniBoxSplashTier.allCases) { tier in
            Button("Ligar \(tier.tierName)") { session.switchSplash(to: tier) }
                .disabled(!splash.installedTiers.contains(tier) || splash.switchingTo != nil)
                .help(splash.installedTiers.contains(tier) ? tier.summary : "Não instalado")
        }
        Button("Trocar modelo (⌘M)") { hostState.showModelSwitcherPopover = true }
    }

    private var modelPill: some View {
        let profile = session.effectiveProfile
        let local = profile.backend == .splashLocal
        let managed = local && MiniBoxSplashTier.allCases.contains { $0.endpointURL == profile.resolvedEndpointURL }
        let pinned = MiniBoxSplashTier.from(profile: profile)
        let changing = local && splash.switchingTo != nil
        let resident = managed && profile.model == "auto" ? splash.activeTier : nil
        // Gray means that the private model on this Mac is not loaded yet.
        let ready = !managed || splash.activeTier != nil && (pinned ?? resident) == splash.activeTier
        let badge = resident.map { "\($0.shortBadge) · \(profile.effort.label)" } ?? profile.badgeLabel
        return Button { hostState.showModelSwitcherPopover.toggle() } label: {
            HStack(spacing: metrics.space(6)) {
                if changing { ProgressView().controlSize(.mini) }
                else { Circle().fill(ready ? MiniBoxTheme.signalGreen : .white.opacity(0.42)).frame(width: 6, height: 6) }
                Text(changing ? "Carregando…" : badge).lineLimit(1).truncationMode(.middle)
                Image(systemName: "chevron.down").imageScale(.small).opacity(0.6)
            }
            .font(metrics.font(.caption).weight(.medium)).foregroundStyle(.white.opacity(0.8))
            .padding(.horizontal, metrics.space(10)).frame(minHeight: metrics.controlHeight(26))
            .background(.white.opacity(0.07), in: Capsule()).contentShape(Capsule())
        }
        .buttonStyle(.plain).help("Modelo: \(badge) (⌘M)")
        .task(id: local && !session.isRunning) { if local && !session.isRunning { await splash.refresh() } }
    }

    /// A chip exists only while something other than the default is on.
    private func chip(_ title: String, _ help: String, color: Color = .white, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title).lineLimit(1).truncationMode(.middle).font(metrics.font(.caption).weight(.semibold)).foregroundStyle(color)
                .padding(.horizontal, metrics.space(9)).frame(minHeight: metrics.controlHeight(26))
                .background(color.opacity(0.14), in: Capsule()).contentShape(Capsule())
        }.buttonStyle(.plain).help(help)
    }

    private func roundButton(_ symbol: String, _ help: String, foreground: Color, fill: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: metrics.icon(12), weight: .bold)).foregroundStyle(foreground)
                .frame(width: metrics.controlHeight(30), height: metrics.controlHeight(30))
                .background(fill, in: Circle()).contentShape(Circle())
        }.buttonStyle(.plain).help(help).accessibilityLabel(help)
    }

    private var commandBar: some View {
        let listening = voiceController.state.isListening
        let hasText = !session.commandText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let shape = RoundedRectangle(cornerRadius: metrics.corner(16), style: .continuous)

        return VStack(alignment: .leading, spacing: metrics.space(8)) {
            MiniBoxContextBar(draft: commandTextBinding, showsPicker: false)
            if let voiceError = voiceController.state.errorMessage {
                HStack {
                    Text(voiceError).foregroundStyle(MiniBoxTheme.signalAmber).lineLimit(2)
                    Spacer(minLength: 4)
                    Button("Fechar") { voiceController.clearError() }.buttonStyle(.plain)
                }.font(metrics.font(.caption))
            }

            dock.frame(maxWidth: .infinity).zIndex(1)

            VStack(alignment: .leading, spacing: metrics.space(10)) {
                // Return sends. Shift+Return adds a line.
                TextField(commandPlaceholder, text: commandTextBinding, axis: .vertical)
                    .textFieldStyle(.plain)
                    .font(metrics.font(.body))
                    .foregroundStyle(.white.opacity(0.95))
                    .lineLimit(1...6)
                    .focused($isCommandFocused)
                    .onSubmit { submitCommand() }

                HStack(spacing: metrics.space(6)) {
                    modelPill
                    Spacer(minLength: 0)
                    if listening {
                        PrismVoiceWaveform(level: voiceController.audioLevel, isListening: true)
                        chip(voiceController.language.shortLabel, "Trocar o idioma do ditado") { voiceController.toggleLanguage() }
                    }
                    if session.isRunning {
                        roundButton("stop.fill", "Parar", foreground: .black, fill: .white.opacity(0.94)) { session.cancel() }
                    } else {
                        roundButton(listening ? "stop.fill" : "mic.fill", listening ? "Parar o ditado" : "Ditar (⌥⇧V)",
                                    foreground: .white.opacity(0.85), fill: listening ? MiniBoxTheme.vermilion : .white.opacity(0.07),
                                    action: toggleVoiceDictation)
                        roundButton("arrow.up", "Enviar (Return)", foreground: hasText ? .black : .white.opacity(0.4),
                                    fill: hasText ? session.chatMode.color : .white.opacity(0.07), action: submitCommand).disabled(!hasText)
                    }
                }
            }
            .padding(.horizontal, metrics.space(14)).padding(.top, metrics.space(13)).padding(.bottom, metrics.space(10))
            .background(Color(red: 0.095, green: 0.102, blue: 0.128), in: shape)
            .overlay(shape.strokeBorder(listening ? MiniBoxTheme.vermilion.opacity(0.62) : session.chatMode.color.opacity(isCommandFocused ? 0.5 : 0.26)))
            .animation(reduceMotion ? nil : .easeOut(duration: 0.25), value: session.chatMode)
        }
        .padding(.horizontal, 14)
        .padding(.top, 6)
        .padding(.bottom, 14)
    }

    private func bindVoiceTranscriptHandler() {
        voiceController.onTranscript = { transcript, _ in
            let trimmed = transcript.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { return }
            if voiceBaseCommandText.isEmpty {
                session.commandText = trimmed
            } else {
                session.commandText = "\(voiceBaseCommandText) \(trimmed)"
            }
        }
    }

    private func startVoiceDictation() {
        bindVoiceTranscriptHandler()
        if !voiceController.state.isListening && voiceController.state != .requestingPermission {
            voiceBaseCommandText = session.commandText.trimmingCharacters(in: .whitespacesAndNewlines)
            voiceController.startListening()
            isCommandFocused = true
        }
    }

    private func toggleVoiceDictation() {
        bindVoiceTranscriptHandler()
        if voiceController.state.isListening || voiceController.state == .requestingPermission {
            voiceController.stopListening(commitFinal: true)
        } else {
            voiceBaseCommandText = session.commandText.trimmingCharacters(in: .whitespacesAndNewlines)
            voiceController.startListening()
            isCommandFocused = true
        }
    }

    private var slashMatches: [PrismSlashCommand] {
        guard !slashDismissed, !session.isRunning else { return [] }
        return PrismSlashCommand.matches(session.commandText)
    }

    private var slashMenu: some View {
        let matches = slashMatches
        return VStack(spacing: 0) {
            HStack {
                Text("Comandos")
                Spacer()
                Text("↑ ↓ ↵")
            }
            .font(metrics.font(10, weight: .medium, design: .monospaced)).foregroundStyle(.secondary)
            .padding(metrics.space(11))
            Divider()
            ScrollViewReader { reader in
                ScrollView {
                    VStack(spacing: 2) {
                        ForEach(matches.indices, id: \.self) { index in
                            let command = matches[index]
                            let selected = index == slashIndex
                            Button { selectSlash(command) } label: {
                                HStack(spacing: metrics.space(10)) {
                                    Image(systemName: command.info.icon).frame(width: metrics.space(20))
                                        .foregroundStyle(selected ? Color.white : Color.secondary)
                                    Text(command.id).font(metrics.font(12, weight: .semibold, design: .monospaced))
                                        .frame(width: metrics.text * 74, alignment: .leading)
                                    Text(command.info.detail).font(metrics.font(12)).foregroundStyle(.white.opacity(0.72))
                                        .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                                    Spacer(minLength: 0)
                                    if selected { Image(systemName: "return").imageScale(.small) }
                                }
                                .padding(.horizontal, metrics.space(10)).padding(.vertical, metrics.space(9))
                                .background(selected ? Color.indigo.opacity(0.28) : .clear, in: RoundedRectangle(cornerRadius: 8))
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain).id(index)
                            .onHover { if $0 { slashIndex = index } }
                        }
                    }.padding(6)
                }
                .frame(maxHeight: CGFloat(matches.count) * (metrics.space(18) + metrics.text * 15 + 2) + 12)
                .onChange(of: slashIndex) { reader.scrollTo(slashIndex) }
            }
        }
        .frame(maxWidth: 780)
        .background(Color(red: 0.105, green: 0.114, blue: 0.148), in: RoundedRectangle(cornerRadius: 16))
        .overlay(RoundedRectangle(cornerRadius: 16).strokeBorder(.white.opacity(0.16)))
        .shadow(color: .black.opacity(0.42), radius: 16, y: 6)
        .padding(.horizontal, 14).padding(.vertical, 6)
    }

    private func handleChatKey(_ code: UInt16) -> Bool {
        let matches = slashMatches
        if !matches.isEmpty && (isCommandFocused || code == 53) {
            switch code {
            case 125: slashIndex = (slashIndex + 1) % matches.count
            case 126: slashIndex = (slashIndex + matches.count - 1) % matches.count
            case 36, 48, 76: selectSlash(matches[min(slashIndex, matches.count - 1)])
            case 53: slashDismissed = true
            default: return false
            }
            return true
        }
        if code == 53, session.studioID != nil, !isHistorySearchFocused {
            session.studioID = nil
            scheduleCommandFocus()
            return true
        }
        return false
    }

    private func selectSlash(_ command: PrismSlashCommand) {
        session.commandText = command.id
        submitCommand()
        scheduleCommandFocus()
    }

    private func listen(_ text: String) {
        // AudioBrief snapshots the language synchronously before starting generation.
        let audio = AudioBriefConfigStore.shared
        let previous = audio.languageMode
        audio.languageMode = .portugueseBR
        defer { audio.languageMode = previous }
        triggerAudioBrief(text: text)
    }

    private func sendTakeaway(_ turn: PrismConversationTurn) {
        broadcastToTicker(turn.extractMemorySnippet() ?? String(turn.markdown.prefix(180)))
    }

    private func transform(_ command: PrismSlashCommand, text: String, prompt: String? = nil) {
        session.transform(command, text: text, prompt: prompt)
    }

    private func performSlash(_ command: PrismSlashCommand, argument: String) {
        let answer = session.turns.last { !$0.isRunning && $0.error == nil && !$0.markdown.isEmpty }
        session.commandText = ""
        switch command {
        case .diagrama, .tabela:
            if argument.isEmpty && answer == nil && !session.hasOriginalSourceText && !session.ingested.hasImage {
                session.commandText = command.id + " "
            } else {
                transform(command, text: argument.isEmpty ? "Use o contexto da conversa e o texto fornecido." : argument,
                          prompt: argument.isEmpty ? nil : command.id + " " + argument)
            }
        case .deep, .fast:
            let tier: MiniBoxSplashTier = command == .deep ? .deep : .fast
            let mode: PrismChatMode = command == .deep ? .deep : .fast
            let active = session.resolvedExecutionProfile(for: mode.routingTier)
            let remote = (active.backend == .splashLocal || active.backend == .openAICompatible)
                && !MiniBoxSplashTier.allCases.contains { $0.endpointURL == active.resolvedEndpointURL }
                && (active.backend == .splashLocal || active.model.localizedCaseInsensitiveContains("qwen"))
            if tier == .deep && remote {
                if argument.isEmpty { switchChatMode(mode) }
                else { session.run(tier: mode.routingTier, instruction: argument, includeVault: true, executionProfile: active) }
            } else if argument.isEmpty {
                if splash.installedTiers.contains(tier) {
                    switchChatMode(mode)
                    session.switchSplash(to: tier)
                } else {
                    session.commandText = command.id + " "
                    ToastHUD.shared.show(title: "Controle local indisponível", symbolName: "externaldrive", accent: prismAccent)
                }
            } else {
                let profile = PrismProfile(backend: .splashLocal, model: tier.defaultModelID, effort: active.effort,
                                           endpointURL: tier.endpointURL, timeoutSeconds: active.timeoutSeconds)
                session.run(tier: mode.routingTier, instruction: argument, includeVault: true, executionProfile: profile)
            }
        case .web:
            if argument.isEmpty { switchChatMode(.web) }
            else { session.run(tier: .quickSummary, instruction: argument, useWebSearch: true, includeVault: true) }
        case .ticker, .audio:
            guard let answer else {
                ToastHUD.shared.show(title: "Ainda não há uma resposta", symbolName: "text.bubble", accent: prismAccent)
                return
            }
            if command == .ticker { sendTakeaway(answer) }
            else { listen(answer.deSlopReport?.formattedMarkdown ?? answer.markdown) }
        }
    }

    private func submitCommand() {
        if voiceController.state.isListening || voiceController.state == .requestingPermission {
            voiceController.stopListening(commitFinal: true)
        }
        let rawPrompt = session.commandText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !rawPrompt.isEmpty else { return }
        if PrismYouTubeTranscriptFetcher.extractVideoID(from: rawPrompt) != nil, !rawPrompt.contains(" ") {
            session.commandText = ""
            loadDroppedTextOrYouTube(rawPrompt)
            return
        }

        let parts = rawPrompt.split(maxSplits: 1, whereSeparator: \.isWhitespace)
        if let name = parts.first, let command = PrismSlashCommand.allCases.first(where: { $0.id == name.lowercased() }),
           parts.count == 1 || ![.ticker, .audio].contains(command) {
            performSlash(command, argument: parts.count > 1 ? String(parts[1]) : "")
            return
        }

        let parsed = PrismParsedCommand.parse(rawPrompt)

        if parsed.attachClipboard {
            if let clip = SelectedTextIngestor.captureClipboardText() {
                session.updateIngestedSource(clip)
            } else {
                ToastHUD.shared.show(
                    title: "Nada copiado",
                    subtitle: "Copie um texto antes de usar /clip",
                    symbolName: "doc.on.clipboard",
                    accent: MiniBoxTheme.signalAmber
                )
                return
            }
        }

        // If the user typed only `/web`, `/visual`, `/deep`, or `/fast` without a question, switch mode cleanly and keep focus.
        if parsed.prefix != .none && !parsed.attachClipboard && parsed.prompt.isEmpty {
            if let overrideMode = parsed.overrideChatMode {
                switchChatMode(overrideMode)
            }
            session.commandText = ""
            return
        }

        session.commandText = ""

        if parsed.attachClipboard && parsed.prompt.isEmpty {
            session.run(tier: .quickSummary, instruction: nil, displayPrompt: parsed.displayPrompt, includeVault: true)
            return
        }

        let prompt = parsed.prompt
        let lower = prompt.lowercased()
        let wantsVisual = lower.contains("diagram")
            || lower.contains("mermaid")
            || lower.contains("fluxo")
            || lower.contains("fluxograma")
            || lower.contains("desenha")
            || lower.contains("chart")
            || lower.contains("tabela visual")
            || lower.contains("visual")

        let effectiveMode: PrismChatMode
        if let overrideMode = parsed.overrideChatMode {
            effectiveMode = overrideMode
        } else if !session.isTickerDraft && wantsVisual && session.chatMode == .fast {
            effectiveMode = .visual
        } else {
            effectiveMode = session.chatMode
        }

        let resolvedDisplay: String? = parsed.displayPrompt
            ?? (effectiveMode == .web ? "Na web: \(prompt)" : nil)

        session.run(
            tier: effectiveMode.routingTier,
            instruction: prompt,
            displayPrompt: resolvedDisplay,
            useWebSearch: effectiveMode.usesLiveWebSearch,
            includeVault: true
        )
    }

    private func copyText(_ text: String, title: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        ToastHUD.shared.show(title: title, symbolName: "doc.on.clipboard.fill", accent: MiniBoxTheme.signalGreen)
    }
}

// MARK: - Collapsible Left History Rail

private struct PrismHistoryRailView: View {
    @Environment(\.miniboxScale) private var metrics
    let activeSessionID: UUID
    let isTranslucent: Bool
    @Binding var query: String
    @Binding var filter: PrismSessionFilter
    let isSearchFocused: FocusState<Bool>.Binding
    let onOpenSession: (UUID) -> Void
    let onTogglePin: (UUID) -> Void
    let onDeleteSession: (UUID) -> Void

    private var store: PrismSessionStore { PrismSessionStore.shared }

    private var filteredItems: [PrismSessionSummary] {
        store.filteredIndex(query: query, filter: filter)
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: metrics.space(6)) {
                Text("Histórico")
                    .font(metrics.font(.caption).weight(.semibold))
                    .foregroundStyle(.white.opacity(0.55))

                Text("\(filteredItems.count)")
                    .font(metrics.font(9.5, weight: .semibold, design: .monospaced))
                    .foregroundStyle(.white.opacity(0.65))
                    .padding(.horizontal, metrics.space(5.5))
                    .padding(.vertical, metrics.space(1.5))
                    .background(Capsule().fill(Color.white.opacity(0.08)))

                Spacer()
            }
            .padding(.horizontal, metrics.space(10))
            .padding(.top, metrics.space(10))
            .padding(.bottom, metrics.space(7))

            // Instant Search Input
            HStack(spacing: metrics.space(6)) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: metrics.icon(10.5)))
                    .foregroundStyle(.white.opacity(0.42))
                TextField("Buscar…", text: $query)
                    .textFieldStyle(.plain)
                    .font(metrics.font(11.5))
                    .foregroundStyle(.white)
                    .focused(isSearchFocused)
                if !query.isEmpty {
                    Button {
                        query = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: metrics.icon(11)))
                            .foregroundStyle(.white.opacity(0.45))
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, metrics.space(8))
            .padding(.vertical, metrics.space(5.5))
            .background(RoundedRectangle(cornerRadius: metrics.corner(7), style: .continuous).fill(Color.white.opacity(0.06)))
            .overlay(RoundedRectangle(cornerRadius: metrics.corner(7), style: .continuous).strokeBorder(Color.white.opacity(0.09), lineWidth: 0.6))
            .padding(.horizontal, metrics.space(10))
            .padding(.bottom, metrics.space(7))

            // 1-Click Compact Type Filter Pills (All · Chat · YT · Transc. · Snap)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: metrics.space(4)) {
                    ForEach(PrismSessionFilter.allCases) { option in
                        let isSelected = filter == option
                        Button {
                            withAnimation(.easeInOut(duration: 0.12)) {
                                filter = (isSelected && option != .all) ? .all : option
                            }
                        } label: {
                            HStack(spacing: metrics.space(3)) {
                                if option != .all {
                                    Image(systemName: option.symbolName)
                                        .font(.system(size: metrics.icon(8.5), weight: .semibold))
                                }
                                Text(option.compactLabel)
                                    .font(metrics.font(9.5, weight: isSelected ? .semibold : .medium))
                                    .lineLimit(1)
                            }
                            .foregroundStyle(isSelected ? .white : .white.opacity(0.62))
                            .padding(.horizontal, option == .all ? 6.5 : 5.5)
                            .padding(.vertical, metrics.space(3.5))
                            .background(
                                Capsule().fill(isSelected ? option.tintColor.opacity(0.34) : Color.white.opacity(0.05))
                            )
                            .overlay(
                                Capsule().strokeBorder(
                                    isSelected ? option.tintColor.opacity(0.68) : Color.white.opacity(0.08),
                                    lineWidth: 0.65
                                )
                            )
                        }
                        .buttonStyle(.plain)
                        .help(option == .all ? "Mostrar tudo" : "Só \(option.title). Clique de novo para tirar")
                    }
                }
                .padding(.horizontal, metrics.space(10))
            }
            .padding(.bottom, metrics.space(8))

            Rectangle().fill(Color.white.opacity(0.08)).frame(height: 1)

            // Session List
            if filteredItems.isEmpty {
                VStack(spacing: metrics.space(6)) {
                    Spacer()
                    Image(systemName: filter == .all ? (query.isEmpty ? "clock.arrow.circlepath" : "magnifyingglass") : filter.symbolName)
                        .font(.system(size: metrics.icon(18)))
                        .foregroundStyle(.white.opacity(0.28))
                    Text(filter == .all ? (query.isEmpty ? "Nenhuma conversa salva" : "Nada encontrado") : "Nada em \(filter.title)")
                        .font(metrics.font(11))
                        .foregroundStyle(.white.opacity(0.45))
                    if filter != .all || !query.isEmpty {
                        Button("Mostrar tudo") {
                            filter = .all
                            query = ""
                        }
                        .font(metrics.font(10.5, weight: .semibold))
                        .foregroundStyle(prismAccent)
                        .buttonStyle(.plain)
                    }
                    Spacer()
                }
                .frame(maxWidth: .infinity)
            } else {
                ScrollView {
                    LazyVStack(spacing: metrics.space(4)) {
                        ForEach(filteredItems) { item in
                            PrismHistoryRowView(
                                item: item,
                                isActive: item.id == activeSessionID,
                                onSelect: { onOpenSession(item.id) },
                                onTogglePin: { onTogglePin(item.id) },
                                onDelete: { onDeleteSession(item.id) }
                            )
                        }
                    }
                    .padding(metrics.space(8))
                }
            }
        }
        .background(Color.black.opacity(isTranslucent ? 0.22 : 0.28))
    }
}

private struct PrismHistoryRowView: View {
    @Environment(\.miniboxScale) private var metrics
    let item: PrismSessionSummary
    let isActive: Bool
    let onSelect: () -> Void
    let onTogglePin: () -> Void
    let onDelete: () -> Void

    @State private var isHovering: Bool = false

    var body: some View {
        Button(action: onSelect) {
            VStack(alignment: .leading, spacing: metrics.space(3.5)) {
                HStack(spacing: metrics.space(4)) {
                    if item.isPinned {
                        Image(systemName: "pin.fill")
                            .font(.system(size: metrics.icon(8.5), weight: .bold))
                            .foregroundStyle(prismAccent)
                    }
                    Text(item.title)
                        .font(metrics.font(11.5, weight: isActive ? .semibold : .medium))
                        .foregroundStyle(isActive ? .white : .white.opacity(0.86))
                        .lineLimit(1)
                    Spacer(minLength: 2)
                    if isHovering {
                        HStack(spacing: metrics.space(3)) {
                            Button(action: onTogglePin) {
                                Image(systemName: item.isPinned ? "pin.slash" : "pin")
                                    .font(.system(size: metrics.icon(9.5), weight: .semibold))
                                    .foregroundStyle(item.isPinned ? prismAccent : .white.opacity(0.65))
                                    .frame(width: metrics.controlHeight(18), height: metrics.controlHeight(18))
                                    .background(Circle().fill(Color.white.opacity(0.10)))
                            }
                            .buttonStyle(.plain)
                            .help(item.isPinned ? "Desafixar" : "Fixar no topo")

                            Button(action: onDelete) {
                                Image(systemName: "xmark")
                                    .font(.system(size: metrics.icon(8.5), weight: .bold))
                                    .foregroundStyle(.white.opacity(0.65))
                                    .frame(width: metrics.controlHeight(18), height: metrics.controlHeight(18))
                                    .background(Circle().fill(Color.white.opacity(0.10)))
                            }
                            .buttonStyle(.plain)
                            .help("Apagar conversa")
                        }
                    }
                }

                HStack(spacing: metrics.space(5)) {
                    Text("\(item.sourceAppName) · \(item.shortAgeLabel)")
                        .font(metrics.font(9.5, design: .monospaced))
                        .foregroundStyle(.white.opacity(0.48))
                        .lineLimit(1)

                    Spacer(minLength: 4)

                    HStack(spacing: metrics.space(4)) {
                        if item.isYouTube {
                            Image(systemName: "play.rectangle.fill")
                                .font(.system(size: metrics.icon(8.5)))
                                .foregroundStyle(PrismSessionFilter.youtube.tintColor)
                        } else if item.isScreenshot {
                            Image(systemName: "photo.fill")
                                .font(.system(size: metrics.icon(8.5)))
                                .foregroundStyle(PrismSessionFilter.screenshot.tintColor)
                        } else if item.isTranscript {
                            Image(systemName: "doc.text.fill")
                                .font(.system(size: metrics.icon(8.5)))
                                .foregroundStyle(PrismSessionFilter.transcript.tintColor)
                        } else if item.isChat {
                            Image(systemName: "bubble.left.and.text.bubble.right.fill")
                                .font(.system(size: metrics.icon(8.5)))
                                .foregroundStyle(PrismSessionFilter.chat.tintColor)
                        }
                        if item.audioFilePath != nil {
                            Image(systemName: "waveform")
                                .font(.system(size: metrics.icon(8.5)))
                                .foregroundStyle(MiniBoxTheme.signalGreen.opacity(0.85))
                        }
                        if item.memoryNoteCount > 0 {
                            Image(systemName: "bookmark.fill")
                                .font(.system(size: metrics.icon(8.5)))
                                .foregroundStyle(prismAccent.opacity(0.9))
                        }
                        if item.systemContextName != nil {
                            Image(systemName: "cpu")
                                .font(.system(size: metrics.icon(8.5)))
                                .foregroundStyle(.white.opacity(0.62))
                        }
                    }
                }
            }
            .padding(.horizontal, metrics.space(8.5))
            .padding(.vertical, metrics.space(6.5))
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: metrics.corner(8), style: .continuous)
                    .fill(isActive ? prismAccent.opacity(0.20) : (isHovering ? Color.white.opacity(0.06) : Color.clear))
            )
            .overlay(
                RoundedRectangle(cornerRadius: metrics.corner(8), style: .continuous)
                    .strokeBorder(isActive ? prismAccent.opacity(0.55) : Color.clear, lineWidth: 0.85)
            )
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            isHovering = hovering
        }
    }
}

// MARK: - Load System Context Popover ("Carregar Sistema")

private struct PrismSystemContextPopover: View {
    @Environment(\.miniboxScale) private var metrics
    let activeContext: PrismSystemContext?
    let recentContexts: [PrismSystemContext]
    let onSelect: (PrismSystemContext?) -> Void
    let onRemoveRecent: (String) -> Void
    let onOpenFilePicker: () -> Void

    @State private var customName: String = ""
    @State private var customInstructions: String = ""

    var body: some View {
        VStack(alignment: .leading, spacing: metrics.space(10)) {
            HStack {
                Label("Instruções desta conversa", systemImage: "cpu")
                    .font(metrics.font(12, weight: .bold))
                    .foregroundStyle(.white)
                Spacer()
                if let activeContext {
                    Text(activeContext.shortLabel)
                        .font(metrics.font(10, weight: .semibold, design: .monospaced))
                        .foregroundStyle(prismAccent)
                        .lineLimit(1)
                }
            }

            ScrollView {
                VStack(alignment: .leading, spacing: metrics.space(10)) {
                    // Default Prism (None)
                    presetRow(
                        title: "Padrão do Chat",
                        subtitle: "Sem instruções extras",
                        symbol: "sparkles",
                        isSelected: activeContext == nil
                    ) {
                        onSelect(nil)
                    }

                    // Built-in Presets
                    sectionHeader("Prontas")
                    VStack(spacing: metrics.space(4)) {
                        ForEach(PrismSystemContext.builtInPresets) { preset in
                            presetRow(
                                title: preset.name,
                                subtitle: String(preset.instructions.prefix(74)),
                                symbol: "slider.horizontal.3",
                                isSelected: activeContext?.id == preset.id
                            ) {
                                onSelect(preset)
                            }
                        }
                    }

                    // Recent Files & Custom Contexts
                    if !recentContexts.isEmpty {
                        sectionHeader("RECENT LOADED")
                        VStack(spacing: metrics.space(4)) {
                            ForEach(recentContexts) { recent in
                                HStack(spacing: metrics.space(6)) {
                                    presetRow(
                                        title: recent.shortLabel,
                                        subtitle: recent.sourceFilePath ?? String(recent.instructions.prefix(64)),
                                        symbol: recent.isFileBacked ? "doc.text" : "text.badge.star",
                                        isSelected: activeContext?.id == recent.id
                                    ) {
                                        onSelect(recent)
                                    }

                                    Button {
                                        onRemoveRecent(recent.id)
                                    } label: {
                                        Image(systemName: "xmark")
                                            .font(.system(size: metrics.icon(9), weight: .bold))
                                            .foregroundStyle(.white.opacity(0.45))
                                            .frame(width: metrics.controlHeight(20), height: metrics.controlHeight(20))
                                    }
                                    .buttonStyle(.plain)
                                    .help("Tirar das recentes")
                                }
                            }
                        }
                    }

                    // Load File (.md / .txt)
                    Button(action: onOpenFilePicker) {
                        HStack(spacing: metrics.space(7)) {
                            Image(systemName: "folder.badge.plus")
                                .font(.system(size: metrics.icon(11.5), weight: .semibold))
                                .foregroundStyle(prismAccent)
                            Text("Abrir arquivo (.md, .txt)…")
                                .font(metrics.font(11.5, weight: .semibold))
                                .foregroundStyle(.white)
                            Spacer()
                            Text("≤ 16KB")
                                .font(metrics.font(9.5, design: .monospaced))
                                .foregroundStyle(.white.opacity(0.45))
                        }
                        .padding(.horizontal, metrics.space(10))
                        .padding(.vertical, metrics.space(8))
                        .background(RoundedRectangle(cornerRadius: metrics.corner(8), style: .continuous).fill(prismAccent.opacity(0.14)))
                        .overlay(RoundedRectangle(cornerRadius: metrics.corner(8), style: .continuous).strokeBorder(prismAccent.opacity(0.38), lineWidth: 0.75))
                    }
                    .buttonStyle(.plain)

                    // Inline Custom System Editor
                    sectionHeader("CUSTOM SYSTEM INSTRUCTIONS")
                    VStack(alignment: .leading, spacing: metrics.space(6)) {
                        TextField("Name (e.g. Security Reviewer)", text: $customName)
                            .textFieldStyle(.plain)
                            .font(metrics.font(11.5))
                            .foregroundStyle(.white)
                            .padding(.horizontal, metrics.space(8))
                            .padding(.vertical, metrics.space(6))
                            .background(RoundedRectangle(cornerRadius: metrics.corner(6), style: .continuous).fill(Color.white.opacity(0.06)))

                        ZStack(alignment: .topLeading) {
                            if customInstructions.isEmpty {
                                Text("Escreva as regras desta conversa…")
                                    .font(metrics.font(11.5))
                                    .foregroundStyle(.white.opacity(0.32))
                                    .padding(.horizontal, metrics.space(10))
                                    .padding(.vertical, metrics.space(8))
                                    .allowsHitTesting(false)
                            }
                            TextEditor(text: $customInstructions)
                                .font(metrics.font(11.5))
                                .foregroundStyle(.white)
                                .scrollContentBackground(.hidden)
                                .padding(metrics.space(5))
                                .frame(height: 76)
                        }
                        .background(RoundedRectangle(cornerRadius: metrics.corner(6), style: .continuous).fill(Color.white.opacity(0.06)))
                        .overlay(RoundedRectangle(cornerRadius: metrics.corner(6), style: .continuous).strokeBorder(Color.white.opacity(0.10), lineWidth: 0.6))

                        HStack {
                            Spacer()
                            Button("Usar estas") {
                                let trimmedInstructions = customInstructions.trimmingCharacters(in: .whitespacesAndNewlines)
                                guard !trimmedInstructions.isEmpty else { return }
                                let trimmedName = customName.trimmingCharacters(in: .whitespacesAndNewlines)
                                let ctx = PrismSystemContext(
                                    name: trimmedName.isEmpty ? "Custom System" : trimmedName,
                                    instructions: trimmedInstructions
                                )
                                onSelect(ctx)
                            }
                            .buttonStyle(.borderedProminent)
                            .tint(prismAccent)
                            .controlSize(.small)
                            .disabled(customInstructions.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                        }
                    }
                }
            }
            .frame(maxHeight: 390)
        }
        .padding(metrics.space(14))
        .frame(width: 330)
        .onAppear {
            if let activeContext, !activeContext.isFileBacked,
               !PrismSystemContext.builtInPresets.contains(where: { $0.id == activeContext.id }) {
                customName = activeContext.name
                customInstructions = activeContext.instructions
            }
        }
        .preferredColorScheme(.dark)
    }

    private func sectionHeader(_ text: String) -> some View {
        Text(text)
            .font(metrics.font(9.5, weight: .bold, design: .monospaced))
            .tracking(0.8)
            .foregroundStyle(.white.opacity(0.45))
            .padding(.top, metrics.space(2))
    }

    private func presetRow(
        title: String,
        subtitle: String,
        symbol: String,
        isSelected: Bool,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(alignment: .center, spacing: metrics.space(8)) {
                Image(systemName: symbol)
                    .font(.system(size: metrics.icon(11), weight: .semibold))
                    .foregroundStyle(isSelected ? prismAccent : .white.opacity(0.60))
                    .frame(width: metrics.icon(16))
                VStack(alignment: .leading, spacing: metrics.space(1.5)) {
                    Text(title)
                        .font(metrics.font(11.5, weight: .semibold))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                    Text(subtitle)
                        .font(metrics.font(10))
                        .foregroundStyle(.white.opacity(0.50))
                        .lineLimit(1)
                }
                Spacer(minLength: 4)
                if isSelected {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: metrics.icon(12)))
                        .foregroundStyle(prismAccent)
                }
            }
            .padding(.horizontal, metrics.space(8))
            .padding(.vertical, metrics.space(6))
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: metrics.corner(7), style: .continuous)
                    .fill(isSelected ? prismAccent.opacity(0.18) : Color.white.opacity(0.04))
            )
            .overlay(
                RoundedRectangle(cornerRadius: metrics.corner(7), style: .continuous)
                    .strokeBorder(isSelected ? prismAccent.opacity(0.45) : Color.white.opacity(0.06), lineWidth: 0.7)
            )
        }
        .buttonStyle(.plain)
    }
}

// MARK: - Per-Item Persistent Memory Popover

private struct PrismItemMemoryPopover: View {
    @Environment(\.miniboxScale) private var metrics
    @Bindable var session: PrismCardSession
    @State private var summaryDraft: String = ""
    @State private var newNoteText: String = ""

    var body: some View {
        VStack(alignment: .leading, spacing: metrics.space(11)) {
            HStack(spacing: metrics.space(8)) {
                Label("Memória desta conversa", systemImage: "bookmark.fill")
                    .font(metrics.font(12, weight: .bold))
                    .foregroundStyle(.white)

                if !session.memory.isEmpty {
                    Text("\(session.memory.noteCount)")
                        .font(metrics.font(9.5, weight: .semibold, design: .monospaced))
                        .foregroundStyle(prismAccent)
                        .padding(.horizontal, metrics.space(6))
                        .padding(.vertical, metrics.space(1.5))
                        .background(Capsule().fill(prismAccent.opacity(0.18)))
                }

                Spacer()

                Button {
                    session.distillMemory()
                } label: {
                    HStack(spacing: metrics.space(4)) {
                        if session.isDistillingMemory {
                            ProgressView()
                                .controlSize(.mini)
                        } else {
                            Image(systemName: "sparkles")
                                .font(.system(size: metrics.icon(10), weight: .semibold))
                        }
                        Text(session.isDistillingMemory ? "Resumindo…" : "Resumir agora")
                            .font(metrics.font(10.5, weight: .semibold))
                    }
                    .foregroundStyle(.white)
                    .padding(.horizontal, metrics.space(8.5))
                    .padding(.vertical, metrics.space(4))
                    .background(Capsule().fill(prismAccent.opacity(0.35)))
                    .overlay(Capsule().strokeBorder(prismAccent.opacity(0.65), lineWidth: 0.7))
                }
                .buttonStyle(.plain)
                .disabled(session.isDistillingMemory)
                .help("Extrai o resumo e os fatos desta conversa")
            }

            // Editable Summary
            VStack(alignment: .leading, spacing: metrics.space(5)) {
                Text("Resumo")
                    .font(metrics.font(9.5, weight: .bold, design: .monospaced))
                    .tracking(0.8)
                    .foregroundStyle(.white.opacity(0.45))

                TextField("Short persistent summary for future follow-ups…", text: $summaryDraft, axis: .vertical)
                    .textFieldStyle(.plain)
                    .font(metrics.font(11.5))
                    .foregroundStyle(.white)
                    .lineLimit(2...4)
                    .padding(metrics.space(8))
                    .background(RoundedRectangle(cornerRadius: metrics.corner(7), style: .continuous).fill(Color.white.opacity(0.06)))
                    .overlay(RoundedRectangle(cornerRadius: metrics.corner(7), style: .continuous).strokeBorder(Color.white.opacity(0.10), lineWidth: 0.6))
                    .onSubmit {
                        session.updateMemorySummary(summaryDraft)
                    }
                    .onChange(of: summaryDraft) { _, updated in
                        session.updateMemorySummary(updated)
                    }
            }

            // Remembered Notes List
            VStack(alignment: .leading, spacing: metrics.space(6)) {
                Text("Fatos e decisões")
                    .font(metrics.font(9.5, weight: .bold, design: .monospaced))
                    .tracking(0.8)
                    .foregroundStyle(.white.opacity(0.45))

                if session.memory.notes.isEmpty {
                    Text("Nada salvo ainda. Escreva abaixo ou use “Resumir agora”.")
                        .font(metrics.font(11))
                        .foregroundStyle(.white.opacity(0.45))
                        .padding(.vertical, metrics.space(4))
                } else {
                    ScrollView {
                        VStack(alignment: .leading, spacing: metrics.space(5)) {
                            ForEach(Array(session.memory.notes.enumerated()), id: \.offset) { idx, note in
                                HStack(alignment: .top, spacing: metrics.space(7)) {
                                    Circle()
                                        .fill(prismAccent)
                                        .frame(width: 5, height: 5)
                                        .padding(.top, metrics.space(5))
                                    Text(note)
                                        .font(metrics.font(11.5))
                                        .foregroundStyle(.white.opacity(0.88))
                                        .fixedSize(horizontal: false, vertical: true)
                                    Spacer(minLength: 4)
                                    Button {
                                        session.removeMemoryNote(at: idx)
                                    } label: {
                                        Image(systemName: "xmark")
                                            .font(.system(size: metrics.icon(8.5), weight: .bold))
                                            .foregroundStyle(.white.opacity(0.48))
                                            .frame(width: metrics.controlHeight(18), height: metrics.controlHeight(18))
                                            .background(Circle().fill(Color.white.opacity(0.07)))
                                    }
                                    .buttonStyle(.plain)
                                    .help("Apagar")
                                }
                                .padding(.horizontal, metrics.space(8))
                                .padding(.vertical, metrics.space(6))
                                .background(RoundedRectangle(cornerRadius: metrics.corner(7), style: .continuous).fill(Color.white.opacity(0.045)))
                            }
                        }
                    }
                    .frame(maxHeight: 165)
                }
            }

            // Quick Add Note Input
            HStack(spacing: metrics.space(6)) {
                TextField("+ Add fact or decision…", text: $newNoteText)
                    .textFieldStyle(.plain)
                    .font(metrics.font(11.5))
                    .foregroundStyle(.white)
                    .padding(.horizontal, metrics.space(8))
                    .padding(.vertical, metrics.space(6))
                    .background(RoundedRectangle(cornerRadius: metrics.corner(7), style: .continuous).fill(Color.white.opacity(0.06)))
                    .overlay(RoundedRectangle(cornerRadius: metrics.corner(7), style: .continuous).strokeBorder(Color.white.opacity(0.10), lineWidth: 0.6))
                    .onSubmit {
                        addNewNote()
                    }

                Button("Salvar") {
                    addNewNote()
                }
                .buttonStyle(.borderedProminent)
                .tint(prismAccent)
                .controlSize(.small)
                .disabled(newNoteText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(metrics.space(14))
        .frame(width: 345)
        .onAppear {
            summaryDraft = session.memory.summary
        }
        .onChange(of: session.memory.summary) { _, newValue in
            if summaryDraft.trimmingCharacters(in: .whitespacesAndNewlines) != newValue {
                summaryDraft = newValue
            }
        }
        .preferredColorScheme(.dark)
    }

    private func addNewNote() {
        let trimmed = newNoteText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        session.addMemoryNote(trimmed)
        newNoteText = ""
    }
}

// MARK: - Model command palette (⌘M)

enum PrismModelSwitcherSearch {
    static let recentKey = "minibox.prism.recentModels"

    // Persist identifiers only. Always use the live catalog for credentials and availability.
    static func remember(_ profile: PrismProfile, defaults: UserDefaults = .standard) {
        let id = "\(profile.backend.rawValue):\(profile.model)"
        let previous = defaults.stringArray(forKey: recentKey) ?? []
        defaults.set([id] + previous.filter { $0 != id }.prefix(2), forKey: recentKey)
    }

    static func prioritize(_ rows: [Row], recent: [String], active: PrismProfile) -> [Row] {
        let current = "\(active.backend.rawValue):\(MiniBoxSplashTier.from(profile: active)?.defaultModelID ?? active.model)"
        var remaining = rows
        var first: [Row] = []
        // Return switches back to the previous model instead of reselecting the active one.
        for id in recent.filter({ $0 != current }) + recent.filter({ $0 == current }) {
            guard let index = remaining.firstIndex(where: { $0.id == id }) else { continue }
            var row = remaining.remove(at: index)
            row.isRecent = true
            first.append(row)
        }
        return first + remaining
    }

    enum Category: String, CaseIterable {
        case all = "Todos", local = "Local", cli = "CLI / MCP", cloud = "Cloud"
    }

    struct Row: Identifiable {
        let backend: MiniBoxAIBackend
        let model: MiniBoxModelOption
        var tier: MiniBoxSplashTier?
        var missingKey = false
        var isRecent = false
        /// A server on another Mac of the user, such as the M5 Max. It is not a cloud.
        var isOwnServer = false

        var id: String { "\(backend.rawValue):\(model.id)" }
        var category: Category { backend.isLocal || isOwnServer ? .local : backend.usesHTTP ? .cloud : .cli }
        var provider: String { isOwnServer ? "M5 Max" : backend.shortName }
        var name: String { isOwnServer ? Self.shortName(model.id) : model.displayName }

        /// "org/Qwen3.8-Flash-Next-GSQ-…-GGUF:IQ3_S" reads as "Qwen3.8 Flash Next".
        static func shortName(_ id: String) -> String {
            let build: Set<String> = ["gsq", "rco", "gguf", "mlx", "mtp", "uncensored", "abliterated", "aggressive"]
            let words = (id.split(separator: "/").last.map(String.init) ?? id).split(separator: ":").first.map(String.init) ?? id
            let kept = words.split(separator: "-").prefix { !build.contains($0.lowercased()) }
            return kept.isEmpty ? words : kept.joined(separator: " ")
        }

        init(backend: MiniBoxAIBackend, model: MiniBoxModelOption, missingKey: Bool = false) {
            self.backend = backend
            self.model = model
            self.missingKey = missingKey
        }

        init(tier: MiniBoxSplashTier) {
            self.init(backend: .splashLocal, model: .init(id: tier.defaultModelID, displayName: tier.displayName))
            self.tier = tier
        }
    }

    // Keep provider and catalog order within each rank, including an unfiltered search.
    static func filter(_ rows: [Row], query: String, category: Category = .all) -> [Row] {
        let candidates = rows.filter { category == .all || $0.category == category }
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !term.isEmpty else { return candidates }
        return candidates.compactMap { row -> (Int, Row)? in
            let names = [row.tier?.rawValue ?? "", row.provider.lowercased(),
                         row.model.displayName.lowercased(), row.model.id.lowercased()]
            if names.contains(term) { return (0, row) }
            if names.contains(where: { $0.hasPrefix(term) }) { return (1, row) }
            // Prefix-only provider matches keep "pi" distinct from "API" and "Anthropic".
            let provider = row.backend.displayName.lowercased().split { !$0.isLetter && !$0.isNumber }
            if (term.count >= 3 && names.suffix(2).contains(where: { $0.contains(term) }))
                || provider.contains(where: { $0.hasPrefix(term) })
                || row.category.rawValue.lowercased().contains(term) { return (2, row) }
            return nil
        }.sorted { $0.0 < $1.0 }.map(\.1)
    }
}

private struct PrismModelCommandOverlay: View {
    private typealias Search = PrismModelSwitcherSearch
    private enum Field { case search, model, endpoint, command }

    @Environment(\.miniboxScale) private var metrics
    let hostState: PrismCardHostState
    private var session: PrismCardSession { hostState.activeSession }
    private func dismiss() { hostState.showModelSwitcherPopover = false }
    private let splash = MiniBoxSplashTierState.shared
    private let catalog = MiniBoxModelCatalog.shared

    @State private var query = ""
    @State private var category = Search.Category.all
    @State private var selection: String?
    @State private var custom: PrismProfile?
    @FocusState private var focus: Field?

    private var active: PrismProfile { session.effectiveProfile }
    /// The user's own server stays in the list also while another model is active.
    private let ownServer = MiniBoxPrivateEndpoint.preferredFlashProfile()

    private func profile(for backend: MiniBoxAIBackend) -> PrismProfile {
        if backend == active.backend {
            return session.resolvedExecutionProfile(for: session.chatMode.routingTier)
        }
        if backend == .openAICompatible, var server = ownServer {
            server.effort = active.effort
            return server
        }
        return PrismProfile(backend: backend, effort: active.effort)
    }

    private func state(for profile: PrismProfile) -> MiniBoxProviderModelsState {
        catalog.state(for: profile.backend, endpointURL: profile.endpointURL,
                      apiKey: profile.apiKey, apiKeyEnvVar: profile.apiKeyEnvVar)
    }

    private func refresh(_ backend: MiniBoxAIBackend, force: Bool) async {
        guard backend.usesHTTP else { return }
        let profile = profile(for: backend)
        await catalog.refreshModels(for: backend, endpointURL: profile.endpointURL,
                                    apiKey: profile.apiKey, apiKeyEnvVar: profile.apiKeyEnvVar, force: force)
    }

    private var results: [Search.Row] {
        let providers: [MiniBoxAIBackend] = [
            .openAICompatible, .splashLocal, .ollama, .lmStudio, .codexCLI, .claudeCLI, .piCLI, .customCLI,
            .openAI, .anthropic, .gemini, .openRouter
        ]
        var rows = MiniBoxSplashTier.allCases.filter { splash.installedTiers.contains($0) }.map(Search.Row.init(tier:))
        for backend in providers {
            let profile = profile(for: backend)
            let missing = backend.requiresAPIKey && profile.resolvedAPIKey() == nil
            var options = state(for: profile).models
            let isOwnServer = MiniBoxPrivateEndpoint.isRemote(profile)
            if backend == active.backend || isOwnServer, !profile.model.isEmpty, !options.contains(where: { $0.id == profile.model }) {
                options.insert(MiniBoxModelOption(id: profile.model), at: 0)
            }
            for model in options {
                if backend == .splashLocal, !splash.installedTiers.isEmpty {
                    var candidate = profile
                    candidate.model = model.id
                    if MiniBoxSplashTier.from(profile: candidate) != nil { continue }
                }
                var row = Search.Row(backend: backend, model: model, missingKey: missing)
                row.isOwnServer = isOwnServer
                rows.append(row)
            }
        }
        let filtered = Search.filter(rows, query: query, category: category)
        guard query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return filtered }
        return Search.prioritize(filtered, recent: UserDefaults.standard.stringArray(forKey: Search.recentKey) ?? [],
                                 active: active)
    }

    var body: some View {
        let rows = results
        let choices = rows.filter(canSelect)
        let selected = choices.first { $0.id == selection } ?? choices.first
        let shape = RoundedRectangle(cornerRadius: metrics.corner(18), style: .continuous)
        VStack(spacing: 0) {
            searchHeader
            Divider()
            filters
            if let draft = Binding($custom) {
                customEditor(draft)
            } else {
                modelList(rows, selected: selected?.id)
            }
            Divider()
            effortStrip
            footer
        }
        .buttonStyle(.plain)
        .font(metrics.font(.callout))
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .contentShape(Rectangle())
        .background(Color(red: 0.065, green: 0.072, blue: 0.105).opacity(0.88))
        .background(.ultraThinMaterial)
        .clipShape(shape)
        .overlay(shape.strokeBorder(.white.opacity(0.17)))
        .shadow(color: .black.opacity(0.42), radius: 22, y: 10)
        .onAppear {
            focus = .search
            hostState.handleModelKey = handleKey
        }
        .onDisappear { hostState.handleModelKey = nil }
        .task { await splash.refresh() }
        .task(id: active.backend) { await refresh(active.backend, force: false) }
        .task { if ownServer != nil { await refresh(.openAICompatible, force: false) } }
        .onChange(of: query) { selection = nil; custom = nil }
        .onExitCommand(perform: dismiss)
    }

    private func canSelect(_ row: Search.Row) -> Bool {
        row.tier == nil || splash.switchingTo == nil
    }

    private func handleKey(_ code: UInt16) -> Bool {
        // Return, keypad Enter, Down and Up. Read the live selection even during a catalog refresh.
        guard custom == nil, [36, 76, 125, 126].contains(code) else { return false }
        let choices = results.filter(canSelect)
        guard !choices.isEmpty else { return true }
        let index = choices.firstIndex { $0.id == selection } ?? 0
        if code == 36 || code == 76 {
            apply(choices[index])
        } else {
            let step = code == 125 ? 1 : -1
            selection = choices[(index + step + choices.count) % choices.count].id
        }
        return true
    }

    private var searchHeader: some View {
        HStack(spacing: metrics.space(9)) {
            Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
            TextField("Buscar modelo, provedor ou CLI", text: $query, prompt: Text(""))
                .textFieldStyle(.plain)
                .font(metrics.font(13, weight: .medium))
                .focused($focus, equals: .search)
                .overlay(alignment: .leading) {
                    if query.isEmpty {
                        Text("Buscar modelo, provedor ou CLI… (qwen, deep, codex, opus, pi)")
                            .font(metrics.font(13, weight: .medium))
                            .foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.35)
                            .allowsHitTesting(false).accessibilityHidden(true)
                    }
                }
            KeycapPill("Esc", compact: true)
            Button(action: dismiss) {
                Image(systemName: "xmark").frame(width: 24, height: 24)
                    .background(.white.opacity(0.08), in: Circle())
            }.accessibilityLabel("Fechar")
        }
        .padding(.horizontal, metrics.space(15)).padding(.vertical, metrics.space(12))
    }

    private var filters: some View {
        HStack(spacing: metrics.space(6)) {
            ForEach(Search.Category.allCases, id: \.self) { group in
                MiniBoxPopoverSegment(group.rawValue, selected: category == group, accent: prismAccent) {
                    category = group
                    selection = nil
                    custom = nil
                    focus = .search
                }
            }
        }
        .padding(.horizontal, metrics.space(12)).padding(.vertical, metrics.space(9))
    }

    private func modelList(_ rows: [Search.Row], selected: String?) -> some View {
        ScrollViewReader { scroll in
            ScrollView {
                LazyVStack(spacing: metrics.space(3)) {
                    let term = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                    let recent = rows.filter(\.isRecent)
                    if !recent.isEmpty {
                        recentStrip(recent, selected: selected).id("recent-models")
                    }
                    if (category == .all || category == .local), !splash.installedTiers.isEmpty,
                       rows.contains(where: { $0.tier != nil }) || term == "fast" || term == "deep" {
                        splashStrip(selected: recent.contains { $0.id == selected } ? nil : selected).id("splash-tiers")
                    }
                    ForEach(rows.filter { $0.tier == nil && !$0.isRecent }) { row in
                        modelRow(row, selected: row.id == selected)
                    }
                    if rows.isEmpty {
                        Text("Nenhum modelo encontrado").foregroundStyle(.secondary).padding()
                    }
                }
                .padding(.horizontal, metrics.space(10)).padding(.bottom, metrics.space(8))
            }
            .onChange(of: selected) { _, id in
                if let row = rows.first(where: { $0.id == id }) {
                    if row.isRecent { scroll.scrollTo("recent-models", anchor: .top) }
                    else if row.tier != nil { scroll.scrollTo("splash-tiers", anchor: .top) }
                    else { scroll.scrollTo(row.id) }
                }
            }
        }
    }

    private func recentStrip(_ rows: [Search.Row], selected: String?) -> some View {
        VStack(alignment: .leading, spacing: metrics.space(4)) {
            Text("Recentes").font(metrics.font(.caption)).foregroundStyle(.secondary)
            HStack(spacing: metrics.space(6)) {
                ForEach(rows) { row in
                    let label = row.tier.map { $0 == .fast ? "Qwen4 Fast" : "Qwen3.8 Deep" }
                        ?? "\(row.provider) · \(row.name)"
                    Button { apply(row) } label: {
                        HStack(spacing: metrics.space(4)) {
                            Text(label).lineLimit(1).truncationMode(.middle)
                            if row.id == selected { Image(systemName: "return") }
                        }
                        .font(metrics.font(11, weight: .semibold))
                        .padding(.horizontal, metrics.space(6))
                        .frame(maxWidth: .infinity, minHeight: metrics.controlHeight(30))
                        .background(row.id == selected ? prismAccent.opacity(0.4) : .white.opacity(0.08), in: Capsule())
                    }
                    .disabled(!canSelect(row))
                    .help(label)
                    .accessibilityAddTraits(row.id == selected ? .isSelected : [])
                }
            }
        }
        .padding(.bottom, metrics.space(6))
    }

    private func splashStrip(selected: String?) -> some View {
        VStack(spacing: metrics.space(6)) {
            HStack(spacing: metrics.space(8)) {
                ForEach(MiniBoxSplashTier.allCases) { tier in
                    let row = Search.Row(tier: tier)
                    let installed = splash.installedTiers.contains(tier)
                    let resident = splash.activeTier == tier && splash.switchingTo == nil
                    Button { apply(row) } label: {
                        MiniBoxPopoverCard(isSelected: selected == row.id, accent: prismAccent) {
                            VStack(alignment: .leading, spacing: metrics.space(5)) {
                                HStack(spacing: metrics.space(5)) {
                                    Image(systemName: tier == .fast ? "bolt.fill" : "brain")
                                        .foregroundStyle(tier == .fast ? MiniBoxTheme.signalAmber : Color.purple)
                                    Text("\(tier == .fast ? "Fast" : "Deep") · \(tier.displayName)")
                                        .font(metrics.font(13, weight: .semibold))
                                    Spacer(minLength: 0)
                                    if resident {
                                        Circle().fill(MiniBoxTheme.signalGreen).frame(width: 7, height: 7)
                                            .accessibilityLabel("Residente")
                                    }
                                }
                                Text(tier == .fast ? ":8000 · ~65–100 t/s · 1M ctx" : ":8001 · ~14–18 t/s · 256K ctx")
                                    .font(metrics.font(.caption)).foregroundStyle(.secondary)
                            }
                            .lineLimit(1).minimumScaleFactor(0.5)
                            .padding(metrics.space(10))
                        }
                    }
                    .id(row.id)
                    .disabled(!installed || splash.switchingTo != nil)
                    .help(installed ? tier.summary : "Não instalado")
                }
            }
            Text(splash.statusMessage ?? "Splash · 48 GB · um modelo por vez")
                .font(metrics.font(.caption)).foregroundStyle(.secondary)
        }
        .padding(.bottom, metrics.space(5))
    }

    private func modelRow(_ row: Search.Row, selected: Bool) -> some View {
        let backend = row.backend
        let current = backend == active.backend && row.model.id == active.model
        let symbol = row.isOwnServer ? "desktopcomputer" : backend.isLocal ? "cpu" : backend.usesHTTP ? "cloud" : "terminal"
        let badge = row.missingKey ? "Sem chave" : current ? "Ativo" : row.isOwnServer ? "Sua rede" : row.category == .cli ? "CLI" : row.category.rawValue
        return HStack(spacing: metrics.space(6)) {
            Button { apply(row) } label: {
                HStack(spacing: metrics.space(8)) {
                    Image(systemName: symbol).frame(width: metrics.icon(18)).foregroundStyle(.secondary)
                    Text(row.provider).foregroundStyle(.secondary)
                    Text(row.name).font(metrics.font(13, weight: .medium))
                        .truncationMode(.middle).layoutPriority(1)
                    Spacer(minLength: 0)
                    if current { Image(systemName: "checkmark").foregroundStyle(.mint) }
                    Text(badge)
                        .font(metrics.font(10, weight: .semibold))
                        .foregroundStyle(row.missingKey ? MiniBoxTheme.signalAmber : .white)
                        .padding(.horizontal, metrics.space(7)).padding(.vertical, metrics.space(3))
                        .background(.white.opacity(0.09), in: Capsule())
                        .fixedSize()
                    if selected { Image(systemName: "return").foregroundStyle(.secondary) }
                }
                .lineLimit(1)
                .frame(maxWidth: .infinity, minHeight: metrics.controlHeight(35))
                .contentShape(Rectangle())
            }
            .help(row.missingKey ? "Configure a chave de \(backend.shortName) em Ajustes" : row.model.id)
            .accessibilityAddTraits(selected ? .isSelected : [])
            if backend.usesHTTP {
                let loading = state(for: profile(for: backend)).isLoading
                Button { Task { await refresh(backend, force: true) } } label: {
                    if loading {
                        ProgressView().controlSize(.mini)
                    } else {
                        Image(systemName: "arrow.clockwise").foregroundStyle(.secondary)
                    }
                }
                .frame(width: metrics.controlHeight(24), height: metrics.controlHeight(24))
                .disabled(loading)
                .help("Atualizar modelos de \(backend.shortName)")
            }
        }
        .padding(.horizontal, metrics.space(9))
        .background(selected ? prismAccent.opacity(0.35) : .clear, in: RoundedRectangle(cornerRadius: metrics.corner(9)))
    }

    private func apply(_ row: Search.Row) {
        if let tier = row.tier {
            session.switchSplash(to: tier)
        } else {
            var next = profile(for: row.backend)
            next.model = row.model.id
            if (row.backend == .customCLI && next.customCommand.isEmpty)
                || (row.backend == .openAICompatible && active.backend != .openAICompatible && !row.isOwnServer) {
                edit(next)
                return
            }
            applyProfile(next)
        }
        dismiss()
    }

    private func applyProfile(_ profile: PrismProfile) {
        var next = profile
        if let tier = MiniBoxSplashTier.from(profile: next) {
            next.endpointURL = tier.endpointURL
        } else if next.backend == .splashLocal, next.model == "auto", MiniBoxSplashTier.from(profile: active) != nil {
            next.endpointURL = next.backend.defaultEndpointURL
        }
        session.setProfileOverride(next)
        Search.remember(next)
    }

    private func edit(_ profile: PrismProfile) {
        custom = profile.sanitizedForSessionStorage()
        focus = profile.backend == .customCLI ? .command : profile.backend == .openAICompatible ? .endpoint : .model
    }

    private func customEditor(_ draft: Binding<PrismProfile>) -> some View {
        let backend = draft.wrappedValue.backend
        return ScrollView {
            VStack(alignment: .leading, spacing: metrics.space(8)) {
                Text(backend.displayName).font(metrics.font(.headline))
                if backend == .openAICompatible {
                    field("Endpoint URL", text: draft.endpointURL, target: .endpoint)
                } else if backend == .customCLI {
                    field("Comando CLI que lê stdin", text: draft.customCommand, target: .command)
                }
                field("ID do modelo", text: draft.model, target: .model)
            }
            .padding(.horizontal, metrics.space(14))
        }
        .onSubmit { finish() }
    }

    private func field(_ label: String, text: Binding<String>, target: Field) -> some View {
        VStack(alignment: .leading, spacing: metrics.space(3)) {
            Text(label).font(metrics.font(.caption)).foregroundStyle(.secondary)
            MiniBoxPopoverCard {
                TextField(label, text: text).textFieldStyle(.plain)
                    .font(metrics.font(.mono)).padding(metrics.space(8))
                    .focused($focus, equals: target)
            }
        }
    }

    private func finish() {
        if var custom {
            custom.model = custom.model.trimmingCharacters(in: .whitespacesAndNewlines)
            custom.endpointURL = custom.endpointURL.trimmingCharacters(in: .whitespacesAndNewlines)
            custom.customCommand = custom.customCommand.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !custom.model.isEmpty else { focus = .model; return }
            guard custom.backend != .customCLI || !custom.customCommand.isEmpty else { focus = .command; return }
            custom.effort = active.effort
            applyProfile(custom)
        }
        dismiss()
    }

    private var effortStrip: some View {
        let levels: [(PrismEffort, String)] = [(.low, "Baixo"), (.medium, "Médio"), (.high, "Alto"), (.xhigh, "Máx")]
        return HStack(spacing: metrics.space(6)) {
            Image(systemName: "brain").foregroundStyle(.secondary).help("Effort / Thinking")
            ForEach(levels, id: \.0) { effort, label in
                MiniBoxPopoverSegment(label, selected: active.effort == effort, accent: prismAccent) {
                    var profile = active
                    profile.effort = effort
                    session.setProfileOverride(profile)
                }
            }
        }
        .padding(.horizontal, metrics.space(13)).padding(.vertical, metrics.space(9))
    }

    private var footer: some View {
        HStack(spacing: metrics.space(9)) {
            Button {
                if custom == nil { edit(active) } else { custom = nil; focus = .search }
            } label: {
                Label(metrics.text > 1.35 ? "ID / URL" : "ID / Endpoint customizado",
                      systemImage: custom == nil ? "plus" : "minus")
            }
            Spacer(minLength: 0)
            if session.profileOverride != nil {
                Button(metrics.text > 1.35 ? "Auto" : "Voltar para Auto") {
                    session.setProfileOverride(nil)
                    custom = nil
                    focus = .search
                }
            }
            Button {
                let tier = session.chatMode.routingTier
                let current = session.resolvedExecutionProfile(for: tier)
                PrismConfigStore.shared.routing[tier] = current
                ToastHUD.shared.show(title: "Padrão \(tier.shortLabel) atualizado", subtitle: current.badgeLabel,
                                     symbolName: "checkmark.circle.fill", accent: prismAccent)
            } label: { Image(systemName: "star") }
            .disabled(custom != nil)
            .help("Salvar como padrão para \(session.chatMode.routingTier.shortLabel)")
            Button(action: finish) {
                Text("Concluído").fontWeight(.semibold)
                    .padding(.horizontal, metrics.space(12)).padding(.vertical, metrics.space(7))
                    .background(prismAccent.opacity(0.8), in: Capsule())
            }.help("Concluído (⌘M / Esc)")
        }
        .font(metrics.font(12, weight: .medium))
        .lineLimit(1).minimumScaleFactor(0.5)
        .padding(.horizontal, metrics.space(14)).padding(.bottom, metrics.space(12))
    }
}

// MARK: - Workspace / Project Context & Navigation Popover (⌘O)

private struct PrismWorkspacePopover: View {
    @Environment(\.miniboxScale) private var metrics
    @Bindable var session: PrismCardSession
    @Bindable private var store = PrismWorkspaceStore.shared

    let onInsertFileMention: (String) -> Void
    let onNewQuickChatInWorkspace: (String) -> Void

    @State private var entries: [PrismWorkspaceEntry] = []
    @State private var filterText: String = ""
    @State private var isPiInstalled: Bool = PrismWorkspaceStore.isPiCLIInstalled()

    private var activePath: String? {
        session.workspacePath
    }

    private var filteredEntries: [PrismWorkspaceEntry] {
        let q = filterText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return entries }
        return entries.filter { $0.name.lowercased().contains(q) }
    }

    var body: some View {
        MiniBoxPopoverShell(size: .standard) {
            activeFolderHeader

            if activePath != nil {
                modeBanner
            }

            if let path = activePath {
                Rectangle().fill(Color.white.opacity(0.08)).frame(height: 1)
                explorerSection(for: path)
            }

            if !store.savedProjects.isEmpty {
                Rectangle().fill(Color.white.opacity(0.08)).frame(height: 1)
                pinnedProjectsSection
            }

            if !store.recentFolders.isEmpty {
                Rectangle().fill(Color.white.opacity(0.08)).frame(height: 1)
                recentFoldersSection
            }

            Rectangle().fill(Color.white.opacity(0.08)).frame(height: 1)

            Toggle(isOn: $store.autoActivatePiOnFolderAttach) {
                Text("Auto-ativar Pi Full Power ao anexar pasta")
                    .font(metrics.font(12, weight: .medium))
                    .foregroundStyle(.white.opacity(0.76))
            }
            .toggleStyle(.switch)
            .controlSize(.small)
        }
        .onAppear {
            isPiInstalled = PrismWorkspaceStore.isPiCLIInstalled()
            reloadEntries()
        }
        .onChange(of: session.workspacePath) { _, _ in
            filterText = ""
            reloadEntries()
        }
    }

    private var activeFolderHeader: some View {
        VStack(alignment: .leading, spacing: metrics.space(10)) {
            MiniBoxPopoverHeader(icon: activePath == nil ? "folder.badge.plus" : "folder.fill", accent: prismAccent,
                                 title: session.workspaceDisplayName ?? "Pasta / Projeto",
                                 subtitle: activePath.map { PrismWorkspaceStore.shortDisplayPath($0) }
                                     ?? "Anexe uma pasta para navegar e ativar o Pi Full Power.")
            HStack(spacing: metrics.space(6)) {
                Button {
                    chooseFolderViaPanel()
                } label: {
                    HStack(spacing: metrics.space(5)) {
                        Image(systemName: "folder.badge.plus")
                            .font(.system(size: metrics.icon(10), weight: .semibold))
                        Text("Escolher…")
                            .font(metrics.font(12, weight: .semibold))
                    }
                    .foregroundStyle(.white)
                    .padding(.horizontal, metrics.space(10))
                    .padding(.vertical, metrics.space(5))
                    .background(Capsule().fill(prismAccent.opacity(0.28)))
                    .overlay(Capsule().strokeBorder(prismAccent.opacity(0.60), lineWidth: 0.7))
                }
                .buttonStyle(.plain)

                if let path = activePath {
                    let pinned = store.isPinned(path: path)
                    Button {
                        if pinned {
                            store.unpinProject(path: path)
                        } else {
                            store.pinProject(path: path)
                        }
                    } label: {
                        HStack(spacing: metrics.space(4)) {
                            Image(systemName: pinned ? "star.fill" : "star")
                                .font(.system(size: metrics.icon(12), weight: .semibold))
                                .foregroundStyle(pinned ? MiniBoxTheme.signalAmber : .white.opacity(0.72))
                            Text(pinned ? "Fixado" : "Fixar")
                                .font(metrics.font(12, weight: .semibold))
                                .foregroundStyle(.white.opacity(0.86))
                        }
                        .padding(.horizontal, metrics.space(9))
                        .padding(.vertical, metrics.space(5))
                        .background(Capsule().fill(Color.white.opacity(0.07)))
                        .overlay(Capsule().strokeBorder(Color.white.opacity(0.12), lineWidth: 0.65))
                    }
                    .buttonStyle(.plain)
                }

                Spacer(minLength: 4)
                if let path = activePath {
                    let parent = PrismWorkspaceStore.parentDirectory(of: path)
                    Button {
                        if let parent {
                            session.setWorkspacePath(parent, autoEnableFullPower: false)
                        }
                    } label: {
                        Image(systemName: "arrow.up")
                            .font(.system(size: metrics.icon(10), weight: .bold))
                            .foregroundStyle(parent != nil ? .white.opacity(0.86) : .white.opacity(0.24))
                            .frame(width: 22, height: 22)
                            .background(RoundedRectangle(cornerRadius: metrics.corner(6), style: .continuous).fill(Color.white.opacity(0.08)))
                    }
                    .buttonStyle(.plain)
                    .disabled(parent == nil)
                    .help("Subir para a pasta pai")

                    Button {
                        session.setWorkspacePath(nil)
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: metrics.icon(12), weight: .bold))
                            .foregroundStyle(.white.opacity(0.66))
                            .frame(width: 22, height: 22)
                            .background(RoundedRectangle(cornerRadius: metrics.corner(6), style: .continuous).fill(Color.white.opacity(0.08)))
                    }
                    .buttonStyle(.plain)
                    .help("Desanexar pasta desta conversa")
                }
            }

        }
    }

    private var modeBanner: some View {
        let isFullPower = session.isFullPowerWorkspaceActive
        let backend = session.effectiveProfile.backend
        return VStack(alignment: .leading, spacing: metrics.space(6)) {
            if isFullPower {
                HStack(alignment: .top, spacing: metrics.space(7)) {
                    Image(systemName: "bolt.fill")
                        .font(.system(size: metrics.icon(10.5), weight: .bold))
                        .foregroundStyle(MiniBoxTheme.signalGreen)
                        .padding(.top, metrics.space(1))
                    Text("Full Power Ativo (\(backend.shortName)) — acesso real a read/bash/edit/write nesta pasta")
                        .font(metrics.font(12, weight: .semibold))
                        .foregroundStyle(MiniBoxTheme.signalGreen.opacity(0.95))
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.horizontal, metrics.space(9))
                .padding(.vertical, metrics.space(7))
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(
                    RoundedRectangle(cornerRadius: metrics.corner(8), style: .continuous)
                        .fill(MiniBoxTheme.signalGreen.opacity(0.13))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: metrics.corner(8), style: .continuous)
                        .strokeBorder(MiniBoxTheme.signalGreen.opacity(0.36), lineWidth: 0.7)
                )
            } else {
                HStack(spacing: metrics.space(8)) {
                    HStack(spacing: metrics.space(5)) {
                        Image(systemName: "eye.fill")
                            .font(.system(size: metrics.icon(12), weight: .semibold))
                            .foregroundStyle(MiniBoxTheme.signalAmber)
                        Text("Leitura · HTTP")
                            .font(metrics.font(12, weight: .semibold))
                            .foregroundStyle(MiniBoxTheme.signalAmber)
                    }

                    Spacer(minLength: 4)

                    Button {
                        session.activatePiFullPower()
                    } label: {
                        HStack(spacing: metrics.space(4)) {
                            Image(systemName: "bolt.fill")
                                .font(.system(size: metrics.icon(9), weight: .bold))
                            Text("Ativar Pi Full Power")
                                .font(metrics.font(12, weight: .bold))
                                .lineLimit(1)
                        }
                        .foregroundStyle(.white)
                        .padding(.horizontal, metrics.space(8.5))
                        .padding(.vertical, metrics.space(4.5))
                        .background(Capsule().fill(MiniBoxTheme.signalGreen.opacity(isPiInstalled ? 0.34 : 0.14)))
                        .overlay(Capsule().strokeBorder(MiniBoxTheme.signalGreen.opacity(isPiInstalled ? 0.72 : 0.25), lineWidth: 0.7))
                    }
                    .buttonStyle(.plain)
                    .disabled(!isPiInstalled)
                    .help(isPiInstalled
                        ? "Trocar sessão para Pi CLI (Qwen 4) com acesso real a ferramentas nesta pasta"
                        : "Instale o CLI `pi` em ~/.local/bin/pi para ativar Full Power")
                }
                .padding(.horizontal, metrics.space(9))
                .padding(.vertical, metrics.space(7))
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(
                    RoundedRectangle(cornerRadius: metrics.corner(8), style: .continuous)
                        .fill(MiniBoxTheme.signalAmber.opacity(0.11))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: metrics.corner(8), style: .continuous)
                        .strokeBorder(MiniBoxTheme.signalAmber.opacity(0.32), lineWidth: 0.7)
                )
            }
        }
    }

    private func explorerSection(for path: String) -> some View {
        MiniBoxPopoverSection(title: "Explorar pasta", trailing: {
            Text("\(entries.count) itens").font(metrics.font(.caption)).foregroundStyle(.secondary)
        }) {
            if entries.count > 10 {
                HStack(spacing: metrics.space(5)) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: metrics.icon(12)))
                        .foregroundStyle(.white.opacity(0.45))
                    TextField("Filtrar arquivos e subpastas…", text: $filterText)
                        .textFieldStyle(.plain)
                        .font(metrics.font(12))
                        .foregroundStyle(.white)
                    if !filterText.isEmpty {
                        Button {
                            filterText = ""
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .font(.system(size: metrics.icon(10)))
                                .foregroundStyle(.white.opacity(0.45))
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, metrics.space(7))
                .padding(.vertical, metrics.space(4.5))
                .background(RoundedRectangle(cornerRadius: metrics.corner(6), style: .continuous).fill(Color.white.opacity(0.06)))
                .overlay(RoundedRectangle(cornerRadius: metrics.corner(6), style: .continuous).strokeBorder(Color.white.opacity(0.10), lineWidth: 0.6))
            }

            if filteredEntries.isEmpty {
                Text(entries.isEmpty ? "Pasta vazia" : "Nenhum item corresponde ao filtro")
                    .font(metrics.font(12))
                    .foregroundStyle(.white.opacity(0.42))
                    .padding(.vertical, metrics.space(6))
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: metrics.space(2)) {
                        ForEach(filteredEntries) { entry in
                            Button {
                                if entry.isDirectory {
                                    session.setWorkspacePath(entry.fullPath, autoEnableFullPower: false)
                                } else {
                                    onInsertFileMention(entry.relativePath)
                                }
                            } label: {
                                HStack(spacing: metrics.space(7)) {
                                    Image(systemName: entry.isDirectory ? "folder.fill" : "doc.text")
                                        .font(.system(size: metrics.icon(10.5), weight: .medium))
                                        .foregroundStyle(entry.isDirectory ? MiniBoxTheme.signalAmber.opacity(0.88) : .white.opacity(0.58))
                                        .frame(width: metrics.icon(14))

                                    Text(entry.isDirectory ? "\(entry.name)/" : entry.name)
                                        .font(metrics.font(12, weight: entry.isDirectory ? .semibold : .regular, design: .monospaced))
                                        .foregroundStyle(.white.opacity(entry.isDirectory ? 0.92 : 0.80))
                                        .lineLimit(1)
                                        .truncationMode(.middle)

                                    Spacer(minLength: 4)

                                    if entry.isDirectory {
                                        Image(systemName: "chevron.right")
                                            .font(.system(size: metrics.icon(11), weight: .semibold))
                                            .foregroundStyle(.white.opacity(0.36))
                                    } else {
                                        Text("@")
                                            .font(metrics.font(11, weight: .bold, design: .monospaced))
                                            .foregroundStyle(prismAccent.opacity(0.82))
                                    }
                                }
                                .padding(.horizontal, metrics.space(7))
                                .padding(.vertical, metrics.space(4.5))
                                .contentShape(Rectangle())
                                .background(
                                    RoundedRectangle(cornerRadius: metrics.corner(5), style: .continuous)
                                        .fill(Color.white.opacity(0.035))
                                )
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                .frame(height: min(210, CGFloat(filteredEntries.count) * metrics.controlHeight(30)))
            }
        }
    }

    private var pinnedProjectsSection: some View {
        MiniBoxPopoverSection(title: "Projetos fixados") {
            ForEach(store.savedProjects.prefix(6)) { project in
                let isCurrent = activePath == project.path
                HStack(spacing: metrics.space(6)) {
                    Button {
                        session.setWorkspacePath(project.path)
                    } label: {
                        HStack(spacing: metrics.space(6)) {
                            Image(systemName: isCurrent ? "checkmark.circle.fill" : "star.fill")
                                .font(.system(size: metrics.icon(12), weight: .semibold))
                                .foregroundStyle(isCurrent ? MiniBoxTheme.signalGreen : MiniBoxTheme.signalAmber)
                                .frame(width: metrics.icon(13))
                            VStack(alignment: .leading, spacing: 0.5) {
                                Text(project.name)
                                    .font(metrics.font(12, weight: .semibold))
                                    .foregroundStyle(.white.opacity(0.92))
                                    .lineLimit(1)
                                Text(PrismWorkspaceStore.shortDisplayPath(project.path))
                                    .font(metrics.font(11, design: .monospaced))
                                    .foregroundStyle(.white.opacity(0.42))
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                            }
                            Spacer(minLength: 4)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)

                    Button {
                        onNewQuickChatInWorkspace(project.path)
                    } label: {
                        Image(systemName: "plus.bubble")
                            .font(.system(size: metrics.icon(10), weight: .semibold))
                            .foregroundStyle(.white.opacity(0.70))
                            .frame(width: 22, height: 22)
                            .background(RoundedRectangle(cornerRadius: metrics.corner(5), style: .continuous).fill(Color.white.opacity(0.07)))
                    }
                    .buttonStyle(.plain)
                    .help("Abrir um novo Quick Chat em \(project.name)")

                    Button {
                        store.unpinProject(path: project.path)
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: metrics.icon(11), weight: .bold))
                            .foregroundStyle(.white.opacity(0.45))
                            .frame(width: metrics.controlHeight(18), height: metrics.controlHeight(18))
                    }
                    .buttonStyle(.plain)
                    .help("Remover dos projetos fixados")
                }
                .padding(.horizontal, metrics.space(6))
                .padding(.vertical, metrics.space(4))
                .background(
                    RoundedRectangle(cornerRadius: metrics.corner(6), style: .continuous)
                        .fill(isCurrent ? MiniBoxTheme.signalGreen.opacity(0.11) : Color.white.opacity(0.04))
                )
            }
        }
    }

    private var recentFoldersSection: some View {
        MiniBoxPopoverSection(title: "Pastas recentes") {
            ForEach(store.recentFolders.prefix(5), id: \.self) { path in
                let isCurrent = activePath == path
                let name = URL(fileURLWithPath: path).lastPathComponent
                Button {
                    session.setWorkspacePath(path)
                } label: {
                    HStack(spacing: metrics.space(6)) {
                        Image(systemName: isCurrent ? "checkmark.circle.fill" : "clock")
                            .font(.system(size: metrics.icon(12), weight: .medium))
                            .foregroundStyle(isCurrent ? MiniBoxTheme.signalGreen : .white.opacity(0.46))
                            .frame(width: metrics.icon(13))
                        Text(name.isEmpty ? "/" : name)
                            .font(metrics.font(12, weight: .semibold))
                            .foregroundStyle(.white.opacity(0.88))
                            .lineLimit(1)
                        Text(PrismWorkspaceStore.shortDisplayPath(path))
                            .font(metrics.font(11, design: .monospaced))
                            .foregroundStyle(.white.opacity(0.40))
                            .lineLimit(1)
                            .truncationMode(.middle)
                        Spacer(minLength: 4)
                    }
                    .padding(.horizontal, metrics.space(6))
                    .padding(.vertical, metrics.space(3.5))
                    .contentShape(Rectangle())
                    .background(
                        RoundedRectangle(cornerRadius: metrics.corner(5), style: .continuous)
                            .fill(isCurrent ? MiniBoxTheme.signalGreen.opacity(0.09) : Color.white.opacity(0.03))
                    )
                }
                .buttonStyle(.plain)
            }
        }
    }

    private func reloadEntries() {
        guard let path = session.workspacePath else {
            entries = []
            return
        }
        entries = PrismWorkspaceStore.listDirectoryEntries(at: path, maxEntries: 80)
    }

    private func chooseFolderViaPanel() {
        let panel = NSOpenPanel()
        panel.title = "Escolher a pasta do projeto"
        panel.prompt = "Anexar Pasta"
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.canCreateDirectories = true
        if let current = session.workspacePath,
           let url = PrismWorkspaceStore.validateDirectory(current) {
            panel.directoryURL = url
        }
        NSApp?.activate(ignoringOtherApps: true)
        guard panel.runModal() == .OK, let url = panel.url else { return }
        session.setWorkspacePath(url.path)
    }
}

// MARK: - Compact Prism Shortcuts Helper Popover

struct PrismShortcutsHelperPopover: View {
    @Environment(\.miniboxScale) private var metrics
    private struct ShortcutRow: Identifiable {
        let id: String
        let keys: [String]
        let label: String
    }

    private static func resolvedShortcutLabel(for actionID: String, fallback: String) -> String {
        MiniAppRegistry.persistedHotkeyDisplayString(
            forActionID: actionID,
            defaultHotkey: nil
        ) ?? fallback
    }

    private static var globalShortcuts: [ShortcutRow] {
        [
            ShortcutRow(id: "g.center", keys: [resolvedShortcutLabel(for: MiniBoxCenterController.openActionID, fallback: "⌥⇧Space")], label: "Central: todas as ações"),
            ShortcutRow(id: "g.chat", keys: [resolvedShortcutLabel(for: "prism", fallback: "⌘⇧E")], label: "Chat vazio"),
            ShortcutRow(id: "g.anonymous", keys: [resolvedShortcutLabel(for: PrismMiniApp.anonymousActionID, fallback: "⌥⇧A")], label: "Chat anônimo"),
            ShortcutRow(id: "g.diagram", keys: [resolvedShortcutLabel(for: PrismMiniApp.diagramActionID, fallback: "⌥⇧D")], label: "Diagrama do texto copiado"),
            ShortcutRow(id: "g.voice", keys: [resolvedShortcutLabel(for: PrismMiniApp.voiceChatActionID, fallback: "⌥⇧V")], label: "Falar sobre o texto copiado"),
            ShortcutRow(id: "g.selection", keys: [resolvedShortcutLabel(for: PrismMiniApp.selectionActionID, fallback: "⌥⇧E")], label: "Explicar a seleção"),
            ShortcutRow(id: "g.hide", keys: [resolvedShortcutLabel(for: PrismMiniApp.toggleVisibilityActionID, fallback: "⌥⌘E")], label: "Esconder / Mostrar"),
            ShortcutRow(id: "g.audio", keys: [resolvedShortcutLabel(for: PrismMiniApp.audioBriefActionID, fallback: "⌘⇧L")], label: "Ouvir a seleção"),
            ShortcutRow(id: "g.ticker", keys: [resolvedShortcutLabel(for: PrismMiniApp.sendToTickerActionID, fallback: "⌃⇧T")], label: "Mandar ao Radar"),
            ShortcutRow(id: "g.palette", keys: [resolvedShortcutLabel(for: MiniBoxCommandSearch.openPaletteActionID, fallback: "⌘⇧K")], label: "Paleta de comandos")
        ]
    }

    private static let localShortcuts: [ShortcutRow] = [
        ShortcutRow(id: "l.modes", keys: ["⌘1–4"], label: "Rápido / Web / Diagrama / Profundo"),
        ShortcutRow(id: "l.folder", keys: ["⌘O"], label: "Pasta de trabalho"),
        ShortcutRow(id: "l.model", keys: ["⌘M"], label: "Trocar modelo"),
        ShortcutRow(id: "l.new", keys: ["⌘N"], label: "Nova conversa"),
        ShortcutRow(id: "l.search", keys: ["⌘F"], label: "Buscar histórico"),
        ShortcutRow(id: "l.esc", keys: ["Esc"], label: "Limpar / Fechar"),
        ShortcutRow(id: "l.focus", keys: ["Tab", "⌘C"], label: "Focar / Copiar")
    ]

    var body: some View {
        MiniBoxPopoverShell(size: .compact) {
            MiniBoxPopoverHeader(icon: "keyboard", accent: prismAccent, title: "Atalhos",
                                 subtitle: "Em qualquer programa e no Chat", badge: "?")
            section(title: "Global", rows: Self.globalShortcuts)
            Divider()
            section(title: "No Chat", rows: Self.localShortcuts)
        }
    }

    private func section(title: String, rows: [ShortcutRow]) -> some View {
        MiniBoxPopoverSection(title: title) {
            ForEach(rows) { row in
                HStack(spacing: metrics.space(8)) {
                    Text(row.label)
                        .font(metrics.font(12, weight: .medium))
                        .foregroundStyle(.white.opacity(0.88))
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 6)
                    HStack(spacing: metrics.space(3)) {
                        ForEach(Array(row.keys.enumerated()), id: \.offset) { idx, key in
                            if idx > 0 {
                                Text("+")
                                    .font(metrics.font(11, weight: .semibold))
                                    .foregroundStyle(.white.opacity(0.35))
                            }
                            keycap(key).fixedSize()
                        }
                    }
                }
            }
        }
    }

    private func keycap(_ text: String) -> some View {
        Text(text)
            .font(metrics.font(11, weight: .semibold, design: .monospaced))
            .foregroundStyle(.white.opacity(0.92))
            .padding(.horizontal, metrics.space(6))
            .frame(minHeight: metrics.controlHeight(19))
            .background(
                RoundedRectangle(cornerRadius: metrics.corner(5), style: .continuous)
                    .fill(Color.white.opacity(0.09))
            )
            .overlay(
                RoundedRectangle(cornerRadius: metrics.corner(5), style: .continuous)
                    .strokeBorder(Color.white.opacity(0.16), lineWidth: 0.65)
            )
    }
}

// MARK: - Centered Wrapping Flow Row & Live Voice Waveform

private struct FlowWrapRow: Layout {
    var spacing: CGFloat = 7

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let maxWidth = proposal.width ?? 520
        var rowWidth: CGFloat = 0
        var rowHeight: CGFloat = 0
        var totalHeight: CGFloat = 0
        var widestRow: CGFloat = 0

        for subview in subviews {
            let size = subview.sizeThatFits(.init(width: maxWidth, height: nil))
            if rowWidth > 0 && rowWidth + spacing + size.width > maxWidth {
                widestRow = max(widestRow, rowWidth)
                totalHeight += rowHeight + spacing
                rowWidth = size.width
                rowHeight = size.height
            } else {
                rowWidth = rowWidth > 0 ? rowWidth + spacing + size.width : size.width
                rowHeight = max(rowHeight, size.height)
            }
        }
        widestRow = max(widestRow, rowWidth)
        totalHeight += rowHeight
        return CGSize(width: min(maxWidth, widestRow), height: totalHeight)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var rows: [[(LayoutSubview, CGSize)]] = [[]]
        var currentWidth: CGFloat = 0

        for subview in subviews {
            let size = subview.sizeThatFits(.init(width: bounds.width, height: nil))
            if !rows[rows.count - 1].isEmpty && currentWidth + spacing + size.width > bounds.width {
                rows.append([(subview, size)])
                currentWidth = size.width
            } else {
                rows[rows.count - 1].append((subview, size))
                currentWidth = currentWidth > 0 ? currentWidth + spacing + size.width : size.width
            }
        }

        var y = bounds.minY
        for row in rows {
            let rowTotalWidth = row.reduce(CGFloat(0)) { $0 + $1.1.width } + CGFloat(max(0, row.count - 1)) * spacing
            let rowMaxHeight = row.map(\.1.height).max() ?? 0
            var x = bounds.minX + max(0, (bounds.width - rowTotalWidth) / 2)
            for (subview, size) in row {
                subview.place(
                    at: CGPoint(x: x, y: y + (rowMaxHeight - size.height) / 2),
                    proposal: ProposedViewSize(size)
                )
                x += size.width + spacing
            }
            y += rowMaxHeight + spacing
        }
    }
}

private struct PrismVoiceWaveform: View {
    let level: Double
    let isListening: Bool

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: !isListening)) { timeline in
            let t = timeline.date.timeIntervalSinceReferenceDate
            Canvas { ctx, size in
                let barCount = 7
                let barWidth: CGFloat = 2.4
                let spacing: CGFloat = 2.6
                let totalWidth = CGFloat(barCount) * barWidth + CGFloat(barCount - 1) * spacing
                let startX = (size.width - totalWidth) / 2
                let midY = size.height / 2

                for i in 0..<barCount {
                    let normIdx = Double(i) / Double(barCount - 1)
                    let envelope = sin(normIdx * .pi)
                    let wave = 0.5 + 0.5 * sin(t * 7.2 + Double(i) * 0.95)
                    let energy = max(0.18, min(1.0, level * 1.15 + 0.14))
                    let barHeight = max(3.5, CGFloat(envelope * (0.30 + 0.70 * wave) * energy) * size.height)

                    let x = startX + CGFloat(i) * (barWidth + spacing)
                    let rect = CGRect(x: x, y: midY - barHeight / 2, width: barWidth, height: barHeight)
                    let path = Path(roundedRect: rect, cornerRadius: barWidth / 2)
                    let color = Color(
                        red: 0.98,
                        green: 0.42 + 0.25 * envelope,
                        blue: 0.38 + 0.35 * (1 - envelope)
                    )
                    ctx.fill(path, with: .color(color.opacity(0.92)))
                }
            }
        }
        .frame(width: 38, height: 18)
    }
}

// MARK: - Shared conversation scrolling

/// Layout can add hundreds of points below the viewport in one pass. Only a reader's
/// movement away from the end should pause following, even inside the 48pt return zone.
struct PrismScrollFollow {
    private(set) var userScrolledUp = false
    private(set) var isNearBottom = true

    mutating func observe(distance: CGFloat, movementTowardEnd: CGFloat = 0) {
        isNearBottom = distance <= 48
        if movementTowardEnd < 0 && distance > 0 {
            userScrolledUp = true
        } else if distance <= 0 || (movementTowardEnd > 0 && isNearBottom) {
            userScrolledUp = false
        }
    }

    mutating func resume() { userScrolledUp = false }
    func shouldFollow(enabled: Bool) -> Bool { enabled && !userScrolledUp }
}

struct PrismStickyScroll<Content: View>: View {
    let anchor: String
    let turn: PrismConversationTurn?
    var count = 1
    @ViewBuilder let content: Content
    @Environment(\.miniboxScale) private var metrics
    @AppStorage(PrismCardSession.autoScrollDefaultsKey) private var autoScrollOnFinish = true
    @State private var away = false
    @State private var jump = 0

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(spacing: 0) {
                    content
                    Color.clear.frame(height: 1).id(anchor)
                }
                .background {
                    PrismScrollBottomTracker(turn: turn, count: count, enabled: autoScrollOnFinish, jump: jump,
                                             away: $away) { proxy.scrollTo(anchor, anchor: .bottom) }
                }
            }
            .overlay(alignment: .bottomTrailing) {
                if away || !autoScrollOnFinish {
                    HStack(spacing: metrics.space(6)) {
                        if away {
                            Button { jump += 1 } label: {
                                HStack(spacing: metrics.space(5)) {
                                    Image(systemName: "arrow.down")
                                    if turn?.isRunning == true {
                                        Text("Nova resposta")
                                        Image(systemName: "circle.fill")
                                            .font(.system(size: metrics.icon(6)))
                                            .foregroundStyle(prismAccent)
                                            .symbolEffect(.pulse, options: .repeating)
                                    } else {
                                        Text("Ir para o final")
                                    }
                                }
                            }
                            Divider().frame(height: metrics.space(12))
                        }
                        Button {
                            autoScrollOnFinish.toggle()
                        } label: {
                            Image(systemName: autoScrollOnFinish ? "lock.fill" : "lock.open")
                                .foregroundStyle(.white.opacity(0.72))
                                .frame(width: metrics.controlHeight(20), height: metrics.controlHeight(22))
                        }
                        .help(autoScrollOnFinish ? "Pausar rolagem automática" : "Seguir novas respostas")
                    }
                    .buttonStyle(.plain)
                    .font(metrics.font(11, weight: .medium))
                    .foregroundStyle(.white.opacity(0.92))
                    .padding(.leading, metrics.space(away ? 12 : 6))
                    .padding(.trailing, metrics.space(6))
                    .padding(.vertical, metrics.space(3))
                    .background(Capsule().fill(Color(white: 0.105)))
                    .overlay(Capsule().strokeBorder(.white.opacity(0.14), lineWidth: 0.75))
                    .shadow(color: .black.opacity(0.32), radius: 8, y: 3)
                    .padding(metrics.space(12))
                }
            }
        }
    }
}

private struct PrismScrollBottomTracker: NSViewRepresentable {
    let turn: PrismConversationTurn?
    let count: Int
    let enabled: Bool
    let jump: Int
    @Binding var away: Bool
    let fallback: () -> Void

    func makeNSView(context: Context) -> Probe { Probe() }

    func updateNSView(_ probe: Probe, context: Context) {
        let old = probe.settings
        probe.settings = self
        let submitted = old?.turn?.id != turn?.id && (turn?.isRunning == true || count > (old?.count ?? count))
        if submitted || (old != nil && (old?.jump != jump || (enabled && old?.enabled == false))) {
            probe.resume()
        } else if old?.turn != turn || old?.count != count || old?.enabled != enabled {
            probe.schedule()
        }
    }

    final class Probe: NSView {
        var settings: PrismScrollBottomTracker?
        private var follow = PrismScrollFollow()
        private var pending = false
        private var force = false
        private var previousVisible = CGRect.null
        private var previousHeight: CGFloat = 0
        private weak var scroll: NSScrollView?

        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            let center = NotificationCenter.default
            center.removeObserver(self)
            scroll = nil
            guard window != nil else { return }
            if let host = enclosingScrollView, let document = host.documentView {
                scroll = host
                host.contentView.postsBoundsChangedNotifications = true
                document.postsFrameChangedNotifications = true
                center.addObserver(self, selector: #selector(boundsChanged), name: NSView.boundsDidChangeNotification, object: host.contentView)
                center.addObserver(self, selector: #selector(boundsChanged), name: NSScrollView.didLiveScrollNotification, object: host)
                center.addObserver(self, selector: #selector(schedule), name: NSView.frameDidChangeNotification, object: document)
            }
            schedule()
        }

        private func measure(readerMovement: Bool) {
            guard let scroll, let document = scroll.documentView else { return }
            let visible = scroll.documentVisibleRect
            let height = document.bounds.height
            let flipped = document.isFlipped
            let distance = flipped ? document.bounds.maxY - visible.maxY : visible.minY - document.bounds.minY
            let stable = previousVisible.size == visible.size && previousHeight == height
            let delta = (visible.minY - previousVisible.minY) * (flipped ? 1 : -1)
            follow.observe(distance: distance, movementTowardEnd: readerMovement && stable ? delta : 0)
            previousVisible = visible
            previousHeight = height
        }

        @objc private func boundsChanged() {
            // Wheel, trackpad, keyboard and scrollbar changes all move the clip view.
            measure(readerMovement: true)
            if follow.userScrolledUp { force = false }
            schedule()
        }

        func resume() {
            follow.resume()
            force = true
            schedule()
        }

        @objc func schedule() {
            guard !pending else { return }
            pending = true
            DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(16)) { [weak self] in
                guard let self else { return }
                pending = false
                guard window != nil, let settings else { return }
                measure(readerMovement: false)
                if force || follow.shouldFollow(enabled: settings.enabled) {
                    force = false
                    scrollEnclosingScrollViewToBottom()
                    measure(readerMovement: false)
                }
                let away = follow.userScrolledUp || !follow.isNearBottom
                if settings.away != away { settings.away = away }
            }
        }

        private func scrollEnclosingScrollViewToBottom() {
            guard let scroll, let document = scroll.documentView else {
                settings?.fallback()
                return
            }
            let clip = scroll.contentView
            var target = clip.bounds
            target.origin.y = document.isFlipped ? max(0, document.frame.maxY - target.height) : document.frame.minY
            target = clip.constrainBoundsRect(target)
            guard abs(target.minY - clip.bounds.minY) > 0.5 else { return }
            clip.scroll(to: target.origin)
            scroll.reflectScrolledClipView(clip)
        }
    }
}
