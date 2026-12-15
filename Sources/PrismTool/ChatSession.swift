import AppKit
import MiniBoxCore
import Observation
import SwiftUI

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

struct DistilledMemoryPayload: Decodable {
    let summary: String?
    let notes: [String]?
}

@MainActor
@Observable
public final class PrismCardSession {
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
    /// The Image Studio of this conversation. It lives in memory; each edit leaves one line in the turns.
    public private(set) var imageStudio: ChatImageStudioState?
    /// True while the Studio fills the left of the window.
    public var isImageStudioVisible = false
    private var lastStreamedVisual: PrismChatArtifact.ID?

    public var turns: [PrismConversationTurn] = []
    var splashRecovery: String?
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

    func switchSplash(to tier: MiniBoxSplashTier) {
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

    /// A new chat starts in the default folder, when there is one. A folder already chosen is never replaced,
    /// and an anonymous chat reads no folder.
    func startInDefaultFolder(_ store: PrismWorkspaceStore = .shared) {
        guard !isEphemeral, workspacePath == nil, let folder = store.defaultFolder else { return }
        setWorkspacePath(folder, announces: false, store: store)
    }

    /// Attaches, navigates, or detaches a workspace folder on this session without losing turns or memory.
    /// When attaching a folder on an HTTP backend with `autoEnableFullPower == true` and `pi` installed,
    /// automatically activates Pi CLI Full Power (`default`, `.low`).
    public func setWorkspacePath(_ path: String?, autoEnableFullPower: Bool = true) {
        setWorkspacePath(path, autoEnableFullPower: autoEnableFullPower, announces: true, store: .shared)
    }

    private func setWorkspacePath(_ path: String?, autoEnableFullPower: Bool = true, announces: Bool, store: PrismWorkspaceStore) {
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
        store.recordRecentFolder(validPath)

        if autoEnableFullPower,
           store.autoActivatePiOnFolderAttach,
           PrismWorkspaceStore.isPiCLIInstalled(),
           effectiveProfile.backend.usesHTTP {
            profileOverride = PrismProfile(backend: .piCLI, model: "default", effort: .low)
            guard announces else { persistToStore(); return }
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

    /// True when a first answer comes as the calm digest (a status, the one thing that matters, what to ignore).
    /// The Estúdio's chat is a conversation about the picture, never that Radar-style digest.
    func usesCalmDigest(instruction: String?, tier: PrismTier, useWebSearch: Bool = false) -> Bool {
        let asked = instruction?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false
        return !asked && imageStudio == nil && tier == .quickSummary && !useWebSearch
            && PrismReadingMode.current().usesCalmStructuredPrompt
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
        let shouldUseCalmMode = priorContext.isEmpty
            && usesCalmDigest(instruction: normalizedPrompt, tier: effectiveTier, useWebSearch: useWebSearch)

        // A search sends words to the web. Private evidence stays here unless the user chose the web mode.
        let canUseTools = normalizedPrompt != nil && !isTickerDraft && (useWebSearch || injection?.text.isEmpty ?? true)
        let knownPages = turns.flatMap { $0.webSources.map(\.url) + PrismToolLoop.addresses(in: $0.prompt ?? "") }
            + PrismToolLoop.addresses(in: String(sourceText.prefix(20_000)))
        let baseSystemInstructions = loadedSystemInstructions

        activeTask = Task { @MainActor [weak self] in
            guard !Task.isCancelled, let strongSelf = self else { return }
            MiniBoxCenterController.signal(.started(turnID))
            defer {
                let failed = Task.isCancelled || strongSelf.turns.last?.error != nil
                MiniBoxCenterController.signal(failed ? .cancelled(turnID) : .finished(turnID))
            }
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
                let (result, answer) = try await loop.run(context: webContextBlock) { context, allowTools in
                    let roundSystem: String?
                    if profile.backend.usesHTTP {
                        let toolInstruction = allowTools ? PrismToolLoop.note() : PrismToolLoop.noToolsNote()
                        roundSystem = [baseSystemInstructions, toolInstruction].compactMap { $0 }.joined(separator: "\n\n")
                    } else {
                        roundSystem = baseSystemInstructions
                    }
                    return try await PrismHarnessRunner.shared.run(
                    tier: effectiveTier,
                    profile: profile,
                    selectedText: sourceText,
                    instruction: normalizedPrompt,
                    priorTurns: priorContext,
                    imagePNGData: imagePNGData,
                    itemMemoryBlock: memoryBlock,
                    webSearchContext: context,
                    customSystemContext: roundSystem,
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
                                title: "Memória atualizada",
                                subtitle: "\(strongSelf.memory.notes.count) notas salvas",
                                symbolName: "sparkles",
                                accent: prismAccent
                            )
                        case .noChange:
                            ToastHUD.shared.show(
                                title: "Memória em dia",
                                subtitle: "Nenhum fato novo para guardar",
                                symbolName: "checkmark.circle",
                                accent: prismAccent
                            )
                        case .writeFailed:
                            ToastHUD.shared.show(
                                title: "Não foi possível salvar a nota",
                                subtitle: "Falha ao gravar a conversa no disco",
                                symbolName: "exclamationmark.triangle.fill",
                                accent: MiniBoxTheme.signalAmber
                            )
                        }
                    }
                } else if !silent {
                    ToastHUD.shared.show(
                        title: "Nada novo para guardar",
                        subtitle: "Tente de novo depois de mais uma resposta",
                        symbolName: "exclamationmark.triangle",
                        accent: MiniBoxTheme.signalAmber
                    )
                }
            } catch {
                guard !Task.isCancelled else { return }
                if !silent {
                    ToastHUD.shared.show(
                        title: "Não foi possível resumir a memória",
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

// MARK: - Image Studio

extension PrismCardSession {
    /// Opens the Studio with this picture as `Original`. A new picture starts a new history.
    @discardableResult
    public func openImageStudio(with handoff: MiniBoxImageStudioHandoff, state: ChatImageStudioState? = nil) -> ChatImageStudioState {
        let studio = state ?? imageStudio ?? ChatImageStudioState()
        if studio.original?.imageData != handoff.imagePNGData || studio.versions.isEmpty { studio.load(handoff) }
        else if let prompt = handoff.initialPrompt { studio.prompt = prompt }
        imageStudio = studio
        isImageStudioVisible = true
        showSourcePreview = false
        studioID = nil
        return studio
    }

    /// Opens the Studio on the image this conversation already has. False when it has none.
    @discardableResult
    public func openImageStudioFromSource() -> Bool {
        if imageStudio != nil {
            isImageStudioVisible = true
            showSourcePreview = false
            studioID = nil
            return true
        }
        guard let data = ingested.imagePNGData, !data.isEmpty else { return false }
        openImageStudio(with: MiniBoxImageStudioHandoff(imagePNGData: data, sourceLabel: ingested.sourceAppName))
        return true
    }

    /// Hides the Studio. The versions stay, so it opens again where it was.
    public func closeImageStudio() {
        imageStudio?.cancel()
        isImageStudioVisible = false
    }

    /// One short line in the conversation for each Studio edit, so the history shows what was made and how.
    func recordImageStudioTurn(prompt: String, version: ImageStudioVersion, elapsedSeconds: Double?, note: String?) {
        let seconds = elapsedSeconds.map { String(format: " em %.1f s", $0) } ?? ""
        var markdown = "**\(version.label)** pronta no Estúdio de Imagem com \(version.modelDisplayName)\(seconds)."
        if let note = note?.trimmingCharacters(in: .whitespacesAndNewlines), !note.isEmpty {
            markdown += "\n\n" + note
        }
        turns.append(PrismConversationTurn(
            prompt: prompt,
            displayPrompt: "Estúdio · " + prompt,
            markdown: markdown,
            metrics: "Estúdio de Imagem",
            isRunning: false,
            tier: .visualCanvas
        ))
        persistToStore()
    }

    /// Asks the normal Chat about the selected Studio version. HTML answers render live in the conversation.
    func askChatAboutStudioImage(instruction: String, displayPrompt: String) {
        if let version = imageStudio?.selectedVersion, version.imageData != ingested.imagePNGData {
            updateIngestedSource(IngestedText(
                text: ingested.text,
                sourceAppName: ingested.sourceAppName,
                method: ingested.method,
                imagePNGData: version.imageData,
                imagePixelSize: ChatImageStudioState.pixelSize(of: version.imageData)
            ))
        }
        run(tier: .quickSummary, instruction: instruction, displayPrompt: displayPrompt,
            executionProfile: resolvedExecutionProfile(for: chatMode.routingTier))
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
