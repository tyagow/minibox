import AppKit
import Carbon.HIToolbox
import MiniBoxCore
import SwiftUI

@MainActor
public final class TickerMiniApp: MiniApp {
    public static let quickPostActionID = "ticker.post"

    public let id = "ticker"
    public let name = "Ticker"
    public let tagline = "Customizable macOS desktop news HUD with live RSS/Atom feeds and an embedded MCP board for you and external AI agents."
    public let symbolName = "dot.radiowaves.left.and.right"
    public let accentColor = TickerTheme.accent
    public let category: MiniAppCategory = .productivity
    public let defaultHotkey: HotkeyDescriptor? = HotkeyDescriptor(
        keyCode: UInt32(kVK_ANSI_T),
        carbonModifiers: UInt32(cmdKey | optionKey | shiftKey)
    )
    /// Global shortcut ⌥⇧⌘T toggles the live scrolling desktop HUD directly without opening a duplicate window.
    public let supportsStandaloneWindow = false

    public let store: TickerStore
    public let config: TickerConfigStore
    /// The floating window.
    public let hudController: TickerHUDController
    /// The Radar inside the MiniBox window. It has its own view, selection and options.
    public let mainRadar: TickerHUDController
    public let feedPoller: TickerFeedPoller
    public let mcpHandler: TickerMCPHandler
    public let mcpServer: TickerMCPServer

    public init(
        store: TickerStore = .shared,
        config: TickerConfigStore = .shared,
        startServerAutomatically: Bool = true
    ) {
        self.store = store
        self.config = config
        let hud = TickerHUDController(store: store, config: config)
        self.hudController = hud
        mainRadar = TickerHUDController(store: store, config: config, place: .main)
        let poller = TickerFeedPoller(store: store)
        self.feedPoller = poller

        let handler = TickerMCPHandler(
            store: store,
            config: config,
            isHUDProtected: { hud.isProtected },
            onSetHUDVisible: { visible in
                if visible {
                    hud.showHUD()
                } else {
                    hud.hideHUD()
                }
            },
            onHUDCommand: { hud.applyCommand($0, userInitiated: false) },
            hudPresentation: { hud.presentation }
        )
        self.mcpHandler = handler
        self.mcpServer = TickerMCPServer(handler: handler)

        store.focusPromotionEvaluator = { [weak self] item in
            guard let self else { return false }
            return TickerUrgencyStore.shared.evaluate(
                item,
                mutedChannels: self.config.mutedChannels
            ).promoteToFocus
        }

        store.onItemPosted = { [weak hud, mainRadar] item, _ in
            mainRadar.refreshAnswered(item)
            hud?.receiveIncoming(item)
        }

        MiniBoxHandoff.shared.onBroadcastToTicker = { [weak self] entity in
            self?.receiveBroadcastEntity(entity)
        }

        MiniBoxHandoff.shared.registerEntityAction(
            MiniBoxEntityAction(
                id: "ticker.broadcast",
                targetAppID: "ticker",
                title: "Broadcast to Ticker HUD",
                symbolName: "dot.radiowaves.left.and.right",
                acceptedKinds: [.text, .link]
            ) { [weak self] entity in
                self?.receiveBroadcastEntity(entity)
            }
        )

        MiniBoxCommandSearch.shared.registerProvider(id: "ticker") { [weak self] query in
            self?.commandSearchResults(for: query) ?? []
        }

        MiniBoxCalmRadar.shared.registerProvider(id: "ticker") { [weak self] in
            guard let self else { return [] }
            var signals: [MiniBoxRadarSignal] = []

            let pendingActions = self.store.pendingActionItems
            if !pendingActions.isEmpty {
                let count = pendingActions.count
                let label = count == 1 ? "1 ação pendente · Ticker" : "\(count) ações pendentes · Ticker"
                signals.append(
                    MiniBoxRadarSignal(
                        id: "ticker.pending-actions",
                        appID: self.id,
                        label: label,
                        detail: pendingActions.first?.interaction?.provenance ?? pendingActions.first?.source,
                        symbolName: "bolt.horizontal.circle.fill",
                        accent: MiniBoxTheme.vermilion,
                        urgency: .urgent
                    ) { [weak self] in
                        guard let self, let firstPending = self.store.pendingActionItems.first else { return }
                        self.hudController.openPendingDecision(firstPending)
                    }
                )
            }

            // The reading decides what is an alert, not the sender.
            let unreadAlerts = self.store.activeItems.filter {
                !$0.isRead && !$0.hasPendingInteraction && self.hudController.reader.placement($0) == .needsYou
            }
            if !unreadAlerts.isEmpty {
                let count = unreadAlerts.count
                let label = count == 1 ? "1 alerta · Ticker" : "\(count) alertas · Ticker"
                signals.append(
                    MiniBoxRadarSignal(
                        id: "ticker.alerts",
                        appID: self.id,
                        label: label,
                        detail: unreadAlerts.first?.source,
                        symbolName: "dot.radiowaves.left.and.right",
                        accent: TickerTheme.urgent,
                        urgency: .attention
                    ) { [weak self] in
                        self?.hudController.showHUD(userInitiated: true)
                    }
                )
            }

            return signals
        }

        if startServerAutomatically && NSApp != nil {
            Self.restoreRetiredProfileOverrides(config: config, urgency: .shared)
            if config.mcpEnabled {
                mcpServer.start(port: config.mcpPort, allowExternalBind: config.allowExternalBind)
            }
            poller.start()
            TickerRemoteStreamManager.shared.startAllEnabled()
            if config.isHUDVisible { hud.showHUD() }
            hud.readBacklog()
        }
    }

    public var additionalShortcuts: [MiniAppShortcutAction] {
        [
            MiniAppShortcutAction(
                id: Self.quickPostActionID,
                title: "Quick Post to Ticker HUD",
                symbolName: "plus.bubble.fill",
                defaultHotkey: nil
            ) { [weak self] in
                self?.openQuickPost()
            }
        ]
    }

    public var menuActions: [MiniAppMenuAction] {
        [
            MiniAppMenuAction(
                id: "ticker.toggle",
                title: hudController.isVisible ? "Hide Ticker HUD" : "Show Ticker HUD",
                symbolName: "dot.radiowaves.left.and.right",
                shortcutHint: "⌥⇧⌘T"
            ) { [weak self] in
                self?.triggerPrimaryAction()
            },
            MiniAppMenuAction(
                id: Self.quickPostActionID,
                title: "Quick Post Headline",
                symbolName: "plus.bubble.fill"
            ) { [weak self] in
                self?.openQuickPost()
            },
            MiniAppMenuAction(
                id: "ticker.refreshfeeds",
                title: "Refresh Feeds Now",
                symbolName: "arrow.clockwise"
            ) { [weak self] in
                guard let self else { return }
                Task { @MainActor in
                    await self.feedPoller.refreshAllFeeds()
                    ToastHUD.shared.show(
                        title: "Feeds Refreshed",
                        subtitle: "\(self.store.feeds.count) subscribed feed(s) checked",
                        symbolName: "arrow.clockwise.circle.fill",
                        accent: TickerTheme.accent
                    )
                }
            },
            MiniAppMenuAction(
                id: "ticker.copymcp",
                title: "Copy MCP Endpoint URL",
                symbolName: "doc.on.clipboard"
            ) { [weak self] in
                guard let self else { return }
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(self.config.mcpEndpointURL, forType: .string)
                ToastHUD.shared.show(
                    title: "MCP URL Copied",
                    subtitle: self.config.mcpEndpointURL,
                    symbolName: "doc.on.clipboard.fill",
                    accent: TickerTheme.accent
                )
            }
        ]
    }

    public func triggerPrimaryAction() {
        hudController.toggleHUD()
    }

    public func showHUD() {
        hudController.showHUD(userInitiated: true)
    }

    /// Versions before 5.1 changed Do Not Disturb and visibility per app. If one of them quit inside such an app,
    /// this puts the user's own values back one time.
    static func restoreRetiredProfileOverrides(config: TickerConfigStore, urgency: TickerUrgencyStore,
                                               defaults: UserDefaults = .standard) {
        struct Saved: Decodable {
            var dndEnabled: Bool?
            var lastAppliedDND: Bool?
            var isHUDVisible: Bool?
            var lastAppliedHUDVisible: Bool?
        }
        let key = "minibox.ticker.appContextBaseline"
        guard let data = defaults.data(forKey: key) else { return }
        defaults.removeObject(forKey: key)
        guard let saved = try? JSONDecoder().decode(Saved.self, from: data) else { return }
        if let dnd = saved.dndEnabled, saved.lastAppliedDND ?? urgency.dndEnabled == urgency.dndEnabled {
            urgency.dndEnabled = dnd
        }
        if let visible = saved.isHUDVisible, saved.lastAppliedHUDVisible ?? config.isHUDVisible == config.isHUDVisible {
            config.isHUDVisible = visible
        }
    }

    public func openQuickPost() {
        hudController.presentQuickPost()
    }

    public func openAIAgentsStudio() {
        config.activeTab = .agents
        if NSApp != nil {
            NSApp.activate(ignoringOtherApps: true)
            if let hubWindow = NSApp.windows.first(where: { !($0 is NSPanel) }) {
                hubWindow.makeKeyAndOrderFront(nil)
            }
        }
        ToastHUD.shared.show(
            title: "Ticker AI Agents Studio",
            subtitle: "Standing rules & Unified MCP Hub",
            symbolName: "sparkles.rectangle.stack",
            accent: TickerTheme.accent
        )
    }

    public func commandSearchResults(for query: String) -> [MiniBoxSearchResult] {
        var results: [MiniBoxSearchResult] = []

        if let toggleScore = MiniBoxCommandSearch.matchScore(
            query: query,
            title: "Toggle Ticker HUD",
            subtitle: hudController.isVisible ? "Hide the Ticker window" : "Show the Ticker window",
            extra: "ticker hud bar marquee news overlay"
        ) {
            results.append(
                MiniBoxSearchResult(
                    id: "ticker.action.toggle-hud",
                    title: "Toggle Ticker HUD",
                    subtitle: hudController.isVisible ? "Hide the Ticker window" : "Show the Ticker window",
                    category: .action,
                    symbolName: "dot.radiowaves.left.and.right",
                    accent: TickerTheme.accent,
                    badge: "⌥⇧⌘T",
                    score: query.isEmpty ? 58 : toggleScore + 5
                ) { [weak self] in
                    self?.triggerPrimaryAction()
                }
            )
        }

        if let studioScore = MiniBoxCommandSearch.matchScore(
            query: query,
            title: "Open Ticker AI Agents Studio",
            subtitle: "Standing AI rules, copyable prompts & Unified MiniBox MCP Hub",
            extra: "ticker ai agents mcp instructions claude codex curl webhook"
        ) {
            results.append(
                MiniBoxSearchResult(
                    id: "ticker.action.open-agents-studio",
                    title: "Open Ticker AI Agents Studio",
                    subtitle: "Standing AI instructions, copyable packs & Unified MCP Hub",
                    category: .action,
                    symbolName: "sparkles.rectangle.stack",
                    accent: TickerTheme.accent,
                    badge: "MCP Hub",
                    score: query.isEmpty ? 54 : studioScore + 4
                ) { [weak self] in
                    self?.openAIAgentsStudio()
                }
            )
        }

        for item in store.activeItems.prefix(20) {
            let subtitleBase = "\(item.source) · #\(item.channel)"
            let subtitle = item.details.map { "\(subtitleBase) — \($0)" } ?? subtitleBase
            guard let baseScore = MiniBoxCommandSearch.matchScore(
                query: query,
                title: item.text,
                subtitle: subtitle,
                extra: "\(item.priority.rawValue) \(item.urlString ?? "")"
            ) else {
                continue
            }

            let priorityBoost = (item.priority == .breaking ? 8 : (item.priority == .urgent ? 4 : 0))
            let score = query.isEmpty ? (45 + priorityBoost) : (baseScore + priorityBoost)

            results.append(
                MiniBoxSearchResult(
                    id: "ticker.item.\(item.id.uuidString)",
                    title: item.text,
                    subtitle: subtitle,
                    category: .ticker,
                    symbolName: item.symbolName ?? "dot.radiowaves.left.and.right",
                    accent: item.priority.accentColor,
                    badge: item.priority.badgeLabel ?? "#\(item.channel)",
                    score: score
                ) { [weak self] in
                    guard let self else { return }
                    if let url = item.url {
                        NSWorkspace.shared.open(url)
                    } else {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(item.text, forType: .string)
                        if NSApp != nil {
                            self.hudController.showHUD()
                        }
                        ToastHUD.shared.show(
                            title: "Headline Copied",
                            subtitle: item.text,
                            symbolName: "doc.on.clipboard.fill",
                            accent: item.priority.accentColor
                        )
                    }
                }
            )
        }

        return results
    }

    public func receiveBroadcastEntity(_ entity: MiniBoxEntity) {
        let headline = (entity.title ?? entity.text ?? entity.combinedText)
            .replacingOccurrences(of: "\n", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !headline.isEmpty else { return }
        let cappedHeadline = headline.count > 180 ? String(headline.prefix(177)) + "…" : headline
        let details = entity.details ?? (headline.count > 180 ? entity.text : nil)
        let targetChannel = entity.channel ?? entity.sourceAppID
        let targetPriority = TickerPriority.normalized(from: entity.priority)
        store.post(
            text: cappedHeadline,
            details: details,
            source: entity.sourceName,
            channel: targetChannel,
            priority: targetPriority,
            urlString: entity.urlString,
            ttlMinutes: entity.ttlMinutes
        )
    }

    public func restartServer() {
        if config.mcpEnabled {
            mcpServer.start(port: config.mcpPort, allowExternalBind: config.allowExternalBind)
        } else {
            mcpServer.stop()
        }
    }

    public func makeMainView() -> AnyView? {
        AnyView(
            TickerMainView(
                store: store,
                config: config,
                server: mcpServer,
                feedPoller: feedPoller,
                hud: hudController,
                onResetFloatingPosition: { [weak self] in self?.hudController.resetFloatingPosition() },
                onRestartServer: { [weak self] in self?.restartServer() }
            )
        )
    }

    public func makeSettingsView() -> AnyView? {
        AnyView(
            TickerSettingsView(
                config: config,
                server: mcpServer,
                onResetFloatingPosition: { [weak self] in self?.hudController.resetFloatingPosition() },
                onRestartServer: { [weak self] in self?.restartServer() }
            )
        )
    }
}

extension TickerHUDController {
    /// Questions reach the user at once. Everything else waits for the private reading, and noise stays silent.
    @discardableResult
    func receiveIncoming(_ item: TickerItem, patience: Double = 20) -> Task<Void, Never>? {
        reader.read(item)
        refreshAnswered(item)
        guard !(item.hasPendingInteraction && item.streamID == nil) else {
            alert(item, config.autoPromoteInteractiveToInbox ? true : nil)
            return nil
        }
        // The answer to the user's own question does not wait for a verdict.
        if item.interaction?.response?.asksForContext == true {
            alert(item, true)
            return nil
        }
        return Task { [weak self] in
            guard let self else { return }
            let reading = await reader.waitForReading(item, seconds: patience)
            guard let current = store.activeItems.first(where: { $0.id == item.id }), !current.isRead else { return }
            switch (reader.placement(current), reading) {
            case (.filtered, _): return
            case (_, nil): alert(current, nil)
            case (.needsYou, _): alert(current, true)
            case (.goodToKnow, _): alert(current, false)
            }
        }
    }

    /// `needsUser` is the verdict. Without one, the older rules apply, sender priority included.
    private func alert(_ item: TickerItem, _ needsUser: Bool?) {
        let rule = urgency.evaluate(item, mutedChannels: config.mutedChannels)
        guard !urgency.dndEnabled, !config.isChannelMuted(item.channel) else { return }
        let wake = rule.isUserChoice && !item.hasPendingInteraction ? rule.wakeHUD : needsUser ?? rule.wakeHUD
        let sound = wake || rule.isUserChoice ? rule.sound : .none
        if !isProtected { urgency.playSound(sound) }
        if wake && config.autoShowOnIncoming { announce(item) }
    }

    /// Items that arrived while the app was closed also get a reading.
    func readBacklog() {
        for item in store.activeItems.reversed() where !item.isRead || item.hasPendingInteraction { reader.read(item) }
    }
}
