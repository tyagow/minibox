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
        carbonModifiers: UInt32(cmdKey | shiftKey)
    )
    /// Global shortcut ⌘⇧T toggles the live scrolling desktop HUD directly without opening a duplicate window.
    public let supportsStandaloneWindow = false

    public let store: TickerStore
    public let config: TickerConfigStore
    public let hudController: TickerHUDController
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
        let poller = TickerFeedPoller(store: store)
        self.feedPoller = poller

        let handler = TickerMCPHandler(
            store: store,
            config: config,
            onSetHUDVisible: { visible in
                if visible {
                    hud.showHUD()
                } else {
                    hud.hideHUD()
                }
            },
            onLayoutChanged: {
                hud.refreshLayout()
            },
            onIncomingItem: { item in
                guard !TickerUrgencyStore.shared.dndEnabled,
                      !config.isChannelMuted(item.channel),
                      item.priority == .breaking else {
                    return
                }
                ToastHUD.shared.show(
                    title: "Breaking · \(item.source)",
                    subtitle: item.text,
                    symbolName: "dot.radiowaves.left.and.right",
                    accent: TickerTheme.breaking
                )
            }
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

        store.onItemPosted = { [weak self] item, _ in
            guard let self else { return }
            let decision = TickerUrgencyStore.shared.evaluate(
                item,
                mutedChannels: self.config.mutedChannels
            )
            if decision.sound != .none {
                TickerUrgencyStore.shared.playSound(decision.sound)
            }
            if item.hasPendingInteraction
                && self.config.autoPromoteInteractiveToInbox
                && !TickerUrgencyStore.shared.dndEnabled
                && !self.config.isChannelMuted(item.channel)
                && TickerHUDModeStore.shared.viewMode == .calmPill {
                TickerHUDModeStore.shared.viewMode = .inboxStack
                self.hudController.refreshLayout()
            }
            if decision.wakeHUD && self.config.autoShowOnIncoming && NSApp != nil {
                self.showHUD()
            }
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
                        guard let self else { return }
                        self.config.activeTab = .warRoom
                        TickerUrgencyStore.shared.requestWarRoomNeedsActionFilter()
                        NotificationCenter.default.post(
                            name: MiniAppRegistry.selectToolNotification,
                            object: self.id
                        )
                        if NSApp != nil {
                            NSApp.activate(ignoringOtherApps: true)
                            if let hubWindow = NSApp.windows.first(where: { !($0 is NSPanel) }) {
                                hubWindow.makeKeyAndOrderFront(nil)
                            }
                        }
                    }
                )
            }

            let unreadAlerts = self.store.activeItems.filter {
                !$0.isRead && !$0.hasPendingInteraction && ($0.priority == .breaking || $0.priority == .urgent)
            }
            if !unreadAlerts.isEmpty {
                let hasBreaking = unreadAlerts.contains(where: { $0.priority == .breaking })
                let count = unreadAlerts.count
                let label = count == 1 ? "1 alerta · Ticker" : "\(count) alertas · Ticker"
                signals.append(
                    MiniBoxRadarSignal(
                        id: "ticker.alerts",
                        appID: self.id,
                        label: label,
                        detail: unreadAlerts.first?.source,
                        symbolName: "dot.radiowaves.left.and.right",
                        accent: hasBreaking ? TickerTheme.breaking : TickerTheme.urgent,
                        urgency: hasBreaking ? .urgent : .attention
                    ) { [weak self] in
                        guard let self else { return }
                        self.config.activeTab = .board
                        NotificationCenter.default.post(
                            name: MiniAppRegistry.selectToolNotification,
                            object: self.id
                        )
                        if NSApp != nil {
                            self.hudController.showHUD()
                        }
                    }
                )
            }

            return signals
        }

        // Start embedded MCP server, feed poller & secure remote streams only when running inside the live macOS app (not headless tests)
        if startServerAutomatically && NSApp != nil {
            if config.mcpEnabled {
                mcpServer.start(port: config.mcpPort, allowExternalBind: config.allowExternalBind)
            }
            poller.start()
            TickerRemoteStreamManager.shared.startAllEnabled()
            if config.isHUDVisible {
                hud.showHUD()
            }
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
                shortcutHint: "⌘⇧T"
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
        hudController.showHUD()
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
            subtitle: hudController.isVisible ? "Hide scrolling desktop news bar" : "Show scrolling desktop news bar",
            extra: "ticker hud bar marquee news overlay"
        ) {
            results.append(
                MiniBoxSearchResult(
                    id: "ticker.action.toggle-hud",
                    title: "Toggle Ticker HUD",
                    subtitle: hudController.isVisible ? "Hide live scrolling desktop HUD" : "Show live scrolling desktop HUD",
                    category: .action,
                    symbolName: "dot.radiowaves.left.and.right",
                    accent: TickerTheme.accent,
                    badge: "⌘⇧T",
                    score: query.isEmpty ? 58 : toggleScore + 5
                ) { [weak self] in
                    self?.triggerPrimaryAction()
                }
            )
        }

        if let warRoomScore = MiniBoxCommandSearch.matchScore(
            query: query,
            title: "Open Ticker War Room",
            subtitle: "Live encrypted team streams & incident monitoring board",
            extra: "ticker war room warroom stream incident alerts live"
        ) {
            results.append(
                MiniBoxSearchResult(
                    id: "ticker.action.open-war-room",
                    title: "Open Ticker War Room",
                    subtitle: "Live encrypted team streams & incident monitoring board",
                    category: .action,
                    symbolName: "shield.lefthalf.filled",
                    accent: TickerTheme.accent,
                    badge: "War Room",
                    score: query.isEmpty ? 52 : warRoomScore + 5
                ) { [weak self] in
                    guard let self else { return }
                    self.config.activeTab = .warRoom
                    NotificationCenter.default.post(
                        name: MiniAppRegistry.selectToolNotification,
                        object: self.id
                    )
                    if NSApp != nil {
                        NSApp.activate(ignoringOtherApps: true)
                        if let hubWindow = NSApp.windows.first(where: { !($0 is NSPanel) }) {
                            hubWindow.makeKeyAndOrderFront(nil)
                        }
                    }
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
                onToggleHUD: { [weak self] in self?.hudController.toggleHUD() },
                onLayoutChanged: { [weak self] in self?.hudController.refreshLayout() },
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
                onLayoutChanged: { [weak self] in self?.hudController.refreshLayout() },
                onResetFloatingPosition: { [weak self] in self?.hudController.resetFloatingPosition() },
                onRestartServer: { [weak self] in self?.restartServer() }
            )
        )
    }
}
