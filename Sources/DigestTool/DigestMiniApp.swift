import AppKit
import ApplicationServices
import Carbon.HIToolbox
import Foundation
import MiniBoxCore
import SwiftUI

// MARK: - Self-Contained Selection Capture Helper (Rule R01: zero PrismTool dependency)

@MainActor
public enum DigestSelectionCapture {
    /// Captures the currently selected text from the frontmost macOS application.
    /// 1. Attempts direct Accessibility (`AXSelectedText`) with zero clipboard side-effects.
    /// 2. Falls back to saving clipboard → synthetic `⌘C` → reading selection → restoring clipboard.
    public static func captureSelectedText() async -> (text: String, sourceAppName: String)? {
        let appName = NSWorkspace.shared.frontmostApplication?.localizedName ?? "Active App"

        if let axText = readViaAccessibility(),
           !axText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return (axText, appName)
        }

        if let copyText = await readViaTemporaryCopy(),
           !copyText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return (copyText, appName)
        }

        return nil
    }

    public static func captureClipboardText() -> String? {
        guard let str = NSPasteboard.general.string(forType: .string),
              !str.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return nil
        }
        return str
    }

    private static func readViaAccessibility() -> String? {
        guard AXIsProcessTrusted() else { return nil }
        let systemWide = AXUIElementCreateSystemWide()
        var focusedRef: CFTypeRef?
        let focusStatus = AXUIElementCopyAttributeValue(
            systemWide,
            kAXFocusedUIElementAttribute as CFString,
            &focusedRef
        )
        guard focusStatus == .success, let focused = focusedRef else { return nil }

        var selectedRef: CFTypeRef?
        let selStatus = AXUIElementCopyAttributeValue(
            focused as! AXUIElement,
            kAXSelectedTextAttribute as CFString,
            &selectedRef
        )
        guard selStatus == .success, let text = selectedRef as? String else { return nil }
        return text
    }

    private static func readViaTemporaryCopy() async -> String? {
        guard AXIsProcessTrusted() else { return nil }
        let pasteboard = NSPasteboard.general
        let priorChangeCount = pasteboard.changeCount
        let priorString = pasteboard.string(forType: .string)

        // Small wait so trigger modifiers clear before synthetic Cmd+C
        try? await Task.sleep(for: .milliseconds(70))
        postSyntheticCopy()
        try? await Task.sleep(for: .milliseconds(120))

        guard pasteboard.changeCount != priorChangeCount else {
            return nil
        }
        let captured = pasteboard.string(forType: .string)

        if let priorString {
            pasteboard.clearContents()
            pasteboard.setString(priorString, forType: .string)
        }
        return captured
    }

    private static func postSyntheticCopy() {
        let source = CGEventSource(stateID: .privateState)
        let keyCode = CGKeyCode(kVK_ANSI_C)
        guard let down = CGEvent(keyboardEventSource: source, virtualKey: keyCode, keyDown: true),
              let up = CGEvent(keyboardEventSource: source, virtualKey: keyCode, keyDown: false) else {
            return
        }
        down.flags = .maskCommand
        up.flags = .maskCommand
        down.post(tap: .cghidEventTap)
        up.post(tap: .cghidEventTap)
    }
}

// MARK: - Digest Mini-App

@MainActor
public final class DigestMiniApp: MiniApp {
    public static let openWindowActionID = "digest.open"
    public static let briefingActionID = "digest.briefing"
    public static let clipboardActionID = "digest.clipboard"
    public static let entityEnqueueActionID = "digest.enqueue"
    public static let mcpEnqueueToolName = "digest_enqueue"
    public static let mcpListToolName = "digest_list"

    public let id = "digest"
    public let name = "Digest"
    public let tagline = "Silent AI reading queue & calm 1-page executive briefing from any app."
    public let symbolName = "tray.full.fill"
    public let accentColor = DigestAccent.emeraldTeal
    public let category: MiniAppCategory = .productivity
    public let defaultHotkey: HotkeyDescriptor? = .cmdShiftD
    /// Global shortcut ⌘⇧D silently drops selected text into the queue without popping a window.
    public let supportsStandaloneWindow = false

    public let store: DigestStore
    public let config: DigestConfigStore
    public let engine: DigestEngine

    private var digestWindow: NSWindow?

    public init(
        store: DigestStore = .shared,
        config: DigestConfigStore = .shared,
        engine: DigestEngine = .shared
    ) {
        self.store = store
        self.config = config
        self.engine = engine

        DigestPreferences.registerDefaults()

        registerHandoff()
        registerMCPTools()
        registerCommandSearch()
        registerCalmRadar()
    }

    // MARK: - Shortcuts & Menu Actions

    public var additionalShortcuts: [MiniAppShortcutAction] {
        [
            MiniAppShortcutAction(
                id: Self.briefingActionID,
                title: "Open Digest Executive Briefing",
                symbolName: "newspaper.fill",
                defaultHotkey: nil
            ) { [weak self] in
                self?.openDigestWindow(tab: .briefing)
            },
            MiniAppShortcutAction(
                id: Self.clipboardActionID,
                title: "Drop Clipboard to Digest",
                symbolName: "doc.on.clipboard",
                defaultHotkey: nil
            ) { [weak self] in
                self?.dropClipboard()
            },
            MiniAppShortcutAction(
                id: Self.openWindowActionID,
                title: "Open Digest Queue",
                symbolName: "tray.full.fill",
                defaultHotkey: nil
            ) { [weak self] in
                self?.openDigestWindow(tab: .queue)
            }
        ]
    }

    public var menuActions: [MiniAppMenuAction] {
        let activeCount = store.activeItems.count
        return [
            MiniAppMenuAction(
                id: "digest.drop",
                title: "Drop Selection to Digest",
                symbolName: "tray.and.arrow.down.fill",
                shortcutHint: "⌘⇧D"
            ) { [weak self] in
                self?.dropSelectedText()
            },
            MiniAppMenuAction(
                id: Self.clipboardActionID,
                title: "Drop Clipboard to Digest",
                symbolName: "doc.on.clipboard"
            ) { [weak self] in
                self?.dropClipboard()
            },
            MiniAppMenuAction(
                id: Self.openWindowActionID,
                title: activeCount > 0 ? "Open Digest Queue (\(activeCount))" : "Open Digest Queue",
                symbolName: "tray.full.fill"
            ) { [weak self] in
                self?.openDigestWindow(tab: .queue)
            },
            MiniAppMenuAction(
                id: Self.briefingActionID,
                title: "Open Executive Briefing",
                symbolName: "newspaper.fill"
            ) { [weak self] in
                self?.openDigestWindow(tab: .briefing)
            }
        ]
    }

    public func triggerPrimaryAction() {
        dropSelectedText()
    }

    // MARK: - Core Actions

    /// Silently drops selected text (with full Electron/Chrome ⌘C fallback) or clipboard text
    /// into the Digest Queue without stealing focus.
    public func dropSelectedText() {
        Task { @MainActor [weak self] in
            guard let self else { return }
            if let selected = await DigestSelectionCapture.captureSelectedText() {
                self.enqueueAndProcess(text: selected.text, source: selected.sourceAppName)
                return
            }
            if let clip = DigestSelectionCapture.captureClipboardText() {
                self.enqueueAndProcess(text: clip, source: "Clipboard")
                return
            }
            self.showToast(
                title: "Nothing to Digest",
                subtitle: "Select text or copy something, then press ⌘⇧D",
                symbolName: "tray",
                accent: MiniBoxTheme.signalAmber
            )
        }
    }

    public func dropClipboard() {
        guard let clip = DigestSelectionCapture.captureClipboardText() else {
            showToast(
                title: "Clipboard Has No Text",
                subtitle: "Copy text first, then click Drop Clipboard",
                symbolName: "doc.on.clipboard",
                accent: MiniBoxTheme.signalAmber
            )
            return
        }
        enqueueAndProcess(text: clip, source: "Clipboard")
    }

    @discardableResult
    public func enqueueAndProcess(
        text: String,
        source: String = "Clipboard",
        autoProcessOverride: Bool? = nil
    ) -> DigestItem? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        let shouldAutoProcess = autoProcessOverride ?? config.autoProcess
        let item = store.enqueue(
            rawText: trimmed,
            sourceName: source,
            status: shouldAutoProcess ? .processing : .queued
        )

        if shouldAutoProcess {
            showToast(
                title: "Dropped to Digest · Summarizing…",
                subtitle: "\(source) · \(item.wordCount) words",
                symbolName: "tray.and.arrow.down.fill",
                accent: DigestAccent.emeraldTeal,
                duration: 2.0
            )
            processItem(id: item.id)
        } else {
            showToast(
                title: "Dropped to Digest",
                subtitle: "Queued from \(source) · \(item.wordCount) words",
                symbolName: "tray.and.arrow.down.fill",
                accent: DigestAccent.emeraldTeal,
                duration: 1.8
            )
        }
        return item
    }

    public func processItem(id: UUID) {
        guard let item = store.item(withID: id) else { return }
        store.markProcessing(id: id)

        let rawText = item.rawText
        let profile = config.aiProfile
        let engine = self.engine

        Task { @MainActor [weak self] in
            do {
                let analysis = try await engine.analyzeItem(rawText, profile: profile)
                self?.store.applyAnalysis(analysis, to: id)
            } catch {
                self?.store.markFailed(id: id, errorMessage: error.localizedDescription)
            }
        }
    }

    public func generateBriefing() {
        let active = store.activeItems
        guard !active.isEmpty else {
            store.briefingError = DigestEngineError.noActiveItems.localizedDescription
            return
        }

        store.isGeneratingBriefing = true
        store.briefingError = nil

        let profile = config.aiProfile
        let engine = self.engine

        Task { @MainActor [weak self] in
            guard let self else { return }
            defer { self.store.isGeneratingBriefing = false }

            do {
                let markdown = try await engine.synthesizeBriefing(items: active, profile: profile)
                let briefing = ExecutiveBriefing(
                    generatedAt: Date(),
                    itemCount: active.count,
                    markdown: markdown
                )
                self.store.saveBriefing(briefing)
            } catch {
                self.store.briefingError = error.localizedDescription
            }
        }
    }

    public func openDigestWindow(tab: DigestTab = .queue) {
        store.activeTab = tab
        guard NSApp != nil else { return }

        if let existing = digestWindow {
            NSApp.activate(ignoringOtherApps: true)
            existing.makeKeyAndOrderFront(nil)
            return
        }

        let view = DigestMainView(
            store: store,
            config: config,
            engine: engine,
            embedded: false,
            onDropClipboard: { [weak self] in self?.dropClipboard() },
            onDropText: { [weak self] text, src in
                _ = self?.enqueueAndProcess(text: text, source: src)
            },
            onProcessItem: { [weak self] id in self?.processItem(id: id) },
            onGenerateBriefing: { [weak self] in self?.generateBriefing() }
        )

        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 840, height: 620),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        window.title = "Digest — MiniBox"
        window.isReleasedWhenClosed = false
        window.center()
        window.contentView = NSHostingView(rootView: view)
        MiniBoxWindowDragInstaller.install(on: window)

        self.digestWindow = window
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
    }

    // MARK: - Views

    public func makeMainView() -> AnyView? {
        AnyView(
            DigestMainView(
                store: store,
                config: config,
                engine: engine,
                embedded: false,
                onDropClipboard: { [weak self] in self?.dropClipboard() },
                onDropText: { [weak self] text, src in
                    _ = self?.enqueueAndProcess(text: text, source: src)
                },
                onProcessItem: { [weak self] id in self?.processItem(id: id) },
                onGenerateBriefing: { [weak self] in self?.generateBriefing() }
            )
        )
    }

    public func makeSettingsView() -> AnyView? {
        AnyView(
            DigestSettingsView(
                store: store,
                config: config,
                engine: engine
            )
        )
    }

    // MARK: - Cross-App Bus, MCP Hub & Command Palette Registration

    private func registerHandoff() {
        MiniBoxHandoff.shared.onTextForDigest = { [weak self] payload in
            _ = self?.enqueueAndProcess(text: payload.text, source: payload.sourceName)
        }

        MiniBoxHandoff.shared.registerEntityAction(
            MiniBoxEntityAction(
                id: Self.entityEnqueueActionID,
                targetAppID: "digest",
                title: "Drop to Digest Queue",
                symbolName: "tray.and.arrow.down.fill",
                acceptedKinds: [.text, .link]
            ) { [weak self] entity in
                let text = entity.combinedText
                guard !text.isEmpty else { return }
                _ = self?.enqueueAndProcess(text: text, source: entity.sourceName)
            }
        )
    }

    private func registerMCPTools() {
        let enqueueSchema = """
        {
          "type": "object",
          "properties": {
            "text": {
              "type": "string",
              "description": "Text content (AI response, thread, article, or note) to enqueue in Digest."
            },
            "source": {
              "type": "string",
              "description": "Optional source label (e.g. 'Claude Code', 'Slack', 'Email'). Defaults to 'MCP Agent'."
            },
            "auto_process": {
              "type": "boolean",
              "description": "Optional override to auto-triage & summarize immediately. Defaults to user Digest preference."
            }
          },
          "required": ["text"]
        }
        """

        MiniBoxMCPRegistry.shared.register(
            MiniBoxMCPTool(
                name: Self.mcpEnqueueToolName,
                ownerAppID: "digest",
                description: "Enqueue text directly into the MiniBox Digest reading queue and automatically triage & summarize it.",
                inputSchemaJSON: enqueueSchema
            ) { [weak self] argsJSON in
                guard let self else {
                    return ("Digest app is unavailable.", true)
                }
                let args = MiniBoxMCPRegistry.decodeArguments(argsJSON)
                let rawText = (args["text"] as? String)?
                    .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                guard !rawText.isEmpty else {
                    return ("Missing required 'text' argument.", true)
                }
                let source = (args["source"] as? String)?
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                let resolvedSource = (source?.isEmpty == false) ? source! : "MCP Agent"
                let autoProcessOverride = args["auto_process"] as? Bool

                guard let item = self.enqueueAndProcess(
                    text: rawText,
                    source: resolvedSource,
                    autoProcessOverride: autoProcessOverride
                ) else {
                    return ("Failed to enqueue empty text.", true)
                }

                let response: [String: Any] = [
                    "id": item.id.uuidString,
                    "title": item.displayTitle,
                    "source": item.sourceName,
                    "status": item.status.rawValue,
                    "wordCount": item.wordCount,
                    "activeQueueCount": self.store.activeItems.count
                ]
                return (Self.encodeJSONDictionary(response), false)
            }
        )

        let listSchema = """
        {
          "type": "object",
          "properties": {
            "priority": {
              "type": "string",
              "enum": ["all", "actToday", "decide", "fyi"],
              "description": "Optional priority filter. Defaults to 'all'."
            },
            "limit": {
              "type": "integer",
              "description": "Maximum number of items to return (1-100). Defaults to 20."
            }
          }
        }
        """

        MiniBoxMCPRegistry.shared.register(
            MiniBoxMCPTool(
                name: Self.mcpListToolName,
                ownerAppID: "digest",
                description: "List active items in the MiniBox Digest queue (optionally filtered by priority) and return the latest Executive Briefing summary.",
                inputSchemaJSON: listSchema
            ) { [weak self] argsJSON in
                guard let self else {
                    return ("Digest app is unavailable.", true)
                }
                let args = MiniBoxMCPRegistry.decodeArguments(argsJSON)
                let priorityFilterRaw = (args["priority"] as? String)?
                    .trimmingCharacters(in: .whitespacesAndNewlines) ?? "all"
                let requestedLimit = (args["limit"] as? Int) ?? 20
                let limit = min(max(requestedLimit, 1), 100)

                var filtered = self.store.activeItems
                if !priorityFilterRaw.isEmpty && priorityFilterRaw.lowercased() != "all" {
                    let target = DigestPriority.normalized(from: priorityFilterRaw)
                    filtered = filtered.filter { $0.priority == target }
                }

                let iso = ISO8601DateFormatter()
                let itemPayloads: [[String: Any]] = filtered.prefix(limit).map { item in
                    var dict: [String: Any] = [
                        "id": item.id.uuidString,
                        "title": item.displayTitle,
                        "priority": item.priority.rawValue,
                        "status": item.status.rawValue,
                        "source": item.sourceName,
                        "tldr": item.tldr,
                        "keyPoints": item.keyPoints,
                        "wordCount": item.wordCount,
                        "createdAt": iso.string(from: item.createdAt)
                    ]
                    if let action = item.actionRequired, !action.isEmpty {
                        dict["actionRequired"] = action
                    }
                    return dict
                }

                var payload: [String: Any] = [
                    "totalActive": self.store.activeItems.count,
                    "returned": itemPayloads.count,
                    "items": itemPayloads
                ]

                if let briefing = self.store.latestBriefing {
                    payload["latestBriefing"] = [
                        "generatedAt": iso.string(from: briefing.generatedAt),
                        "itemCount": briefing.itemCount,
                        "markdown": briefing.markdown
                    ]
                }

                return (Self.encodeJSONDictionary(payload), false)
            }
        )
    }

    private func registerCommandSearch() {
        MiniBoxCommandSearch.shared.registerProvider(id: "digest") { [weak self] query in
            guard let self else { return [] }
            var results: [MiniBoxSearchResult] = []

            // Quick Actions
            if let score = MiniBoxCommandSearch.matchScore(
                query: query,
                title: "Drop Clipboard to Digest",
                subtitle: "Queue clipboard text for silent AI triage",
                extra: "digest paste queue drop"
            ) {
                results.append(
                    MiniBoxSearchResult(
                        id: "digest.action.drop-clipboard",
                        title: "Drop Clipboard to Digest",
                        subtitle: "Queue current clipboard text for AI triage & summary",
                        category: .action,
                        symbolName: "doc.on.clipboard",
                        accent: DigestAccent.emeraldTeal,
                        badge: "Digest",
                        score: score + 5
                    ) { [weak self] in
                        self?.dropClipboard()
                    }
                )
            }

            if let score = MiniBoxCommandSearch.matchScore(
                query: query,
                title: "Generate Executive Briefing",
                subtitle: "Synthesize active Digest queue into 1-page Markdown briefing",
                extra: "digest briefing summary synthesize"
            ) {
                let count = self.store.activeItems.count
                results.append(
                    MiniBoxSearchResult(
                        id: "digest.action.generate-briefing",
                        title: "Generate Executive Briefing",
                        subtitle: count > 0
                            ? "Synthesize \(count) queued item(s) into a calm 1-page briefing"
                            : "Open Digest Executive Briefing view",
                        category: .action,
                        symbolName: "newspaper.fill",
                        accent: DigestAccent.emeraldTeal,
                        badge: count > 0 ? "\(count) items" : "Digest",
                        score: score + 4
                    ) { [weak self] in
                        self?.openDigestWindow(tab: .briefing)
                        if self?.store.activeItems.isEmpty == false {
                            self?.generateBriefing()
                        }
                    }
                )
            }

            // Matching Active Digest Items
            for item in self.store.activeItems {
                let subtitle = item.tldr.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    ? "\(item.sourceName) · \(item.wordCount) words"
                    : item.tldr
                let extra = [
                    item.sourceName,
                    item.priority.displayName,
                    item.keyPoints.joined(separator: " "),
                    item.actionRequired ?? "",
                    String(item.rawText.prefix(400))
                ].joined(separator: " ")

                if let score = MiniBoxCommandSearch.matchScore(
                    query: query,
                    title: item.displayTitle,
                    subtitle: subtitle,
                    extra: extra
                ) {
                    let priorityBoost = (2 - item.priority.sortOrder) * 2
                    results.append(
                        MiniBoxSearchResult(
                            id: "digest.item.\(item.id.uuidString)",
                            title: item.displayTitle,
                            subtitle: subtitle,
                            category: .digest,
                            symbolName: item.priority.symbolName,
                            accent: item.priority.color,
                            badge: item.priority.displayName,
                            score: score + priorityBoost
                        ) { [weak self] in
                            self?.openDigestWindow(tab: .queue)
                        }
                    )
                }
            }

            return results
        }
    }

    private func registerCalmRadar() {
        MiniBoxCalmRadar.shared.registerProvider(id: "digest") { [weak self] in
            guard let self else { return [] }
            let actCount = self.store.count(for: .actToday)
            if actCount > 0 {
                return [
                    MiniBoxRadarSignal(
                        id: "digest.act-today",
                        appID: self.id,
                        label: "\(actCount) Act Today · Digest",
                        symbolName: "flame.fill",
                        accent: DigestPriority.actToday.color,
                        urgency: .urgent
                    ) { [weak self] in
                        guard let self else { return }
                        self.store.activeTab = .queue
                        NotificationCenter.default.post(
                            name: MiniAppRegistry.selectToolNotification,
                            object: self.id
                        )
                        if NSApp != nil,
                           !NSApp.windows.contains(where: { !($0 is NSPanel) && $0.isVisible }) {
                            self.openDigestWindow(tab: .queue)
                        }
                    }
                ]
            }

            let decideCount = self.store.count(for: .decide)
            if decideCount > 0 {
                return [
                    MiniBoxRadarSignal(
                        id: "digest.decide",
                        appID: self.id,
                        label: "\(decideCount) para decidir · Digest",
                        symbolName: "scale.3d",
                        accent: DigestPriority.decide.color,
                        urgency: .attention
                    ) { [weak self] in
                        guard let self else { return }
                        self.store.activeTab = .queue
                        NotificationCenter.default.post(
                            name: MiniAppRegistry.selectToolNotification,
                            object: self.id
                        )
                        if NSApp != nil,
                           !NSApp.windows.contains(where: { !($0 is NSPanel) && $0.isVisible }) {
                            self.openDigestWindow(tab: .queue)
                        }
                    }
                ]
            }

            return []
        }
    }

    // MARK: - Private Utilities

    private func showToast(
        title: String,
        subtitle: String? = nil,
        symbolName: String,
        accent: Color,
        duration: TimeInterval = 1.7
    ) {
        guard NSApp != nil else { return }
        ToastHUD.shared.show(
            title: title,
            subtitle: subtitle,
            symbolName: symbolName,
            accent: accent,
            duration: duration
        )
    }

    private static func encodeJSONDictionary(_ dict: [String: Any]) -> String {
        guard let data = try? JSONSerialization.data(
            withJSONObject: dict,
            options: [.prettyPrinted, .sortedKeys]
        ),
              let string = String(data: data, encoding: .utf8) else {
            return "{}"
        }
        return string
    }
}
