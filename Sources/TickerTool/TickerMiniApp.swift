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
    public let hudController: TickerHUDController
    public let feedPoller: TickerFeedPoller
    public let mcpHandler: TickerMCPHandler
    public let mcpServer: TickerMCPServer

    private struct TickerAppContextBaseline: Codable, Equatable {
        var dndEnabled: Bool?
        var lastAppliedDND: Bool?

        var viewMode: TickerHUDViewMode?
        var autoHideOnIdle: Bool?
        var isHUDVisible: Bool?

        var lastAppliedViewMode: TickerHUDViewMode?
        var lastAppliedAutoHide: Bool?
        var lastAppliedHUDVisible: Bool?

        var isEmpty: Bool {
            dndEnabled == nil && viewMode == nil && autoHideOnIdle == nil && isHUDVisible == nil
        }
    }

    private var activeAppContextBaseline = TickerAppContextBaseline()
    public var isHUDSuppressedByAppProfile: Bool { config.isHUDSuppressedByAppProfile }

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
                guard !hud.state.isUserEditing, !TickerUrgencyStore.shared.dndEnabled,
                      !config.isChannelMuted(item.channel),
                      item.priority == .breaking else {
                    return
                }
                ToastHUD.shared.show(
                    title: "Breaking · \(item.source)",
                    subtitle: TickerAILayerEngine.shared.cleanLayer1Title(for: item),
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
            guard !self.hudController.state.isUserEditing,
                  !self.hudController.state.muteInformational || item.hasPendingInteraction || item.priority != .normal else { return }
            TickerLocalObserverEngine.prepare(item)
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
                && !self.isHUDSuppressedByAppProfile
                && !self.config.isChannelMuted(item.channel)
                && TickerHUDModeStore.shared.viewMode == .calmPill {
                TickerHUDModeStore.shared.viewMode = .inboxStack
                self.hudController.refreshLayout()
            }
            if decision.wakeHUD
                && self.config.autoShowOnIncoming
                && !self.isHUDSuppressedByAppProfile
                && NSApp != nil {
                self.hudController.showHUD()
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

            let pendingActions = self.store.foregroundDecisions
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

        // Recover any persisted per-app override baseline from a prior session that quit inside a profiled app,
        // then start embedded services & subscribe to per-app Hover OS context with initial delivery enabled.
        if startServerAutomatically && NSApp != nil {
            hud.migrateDeck()
            recoverPersistedAppContextBaseline()
            if config.mcpEnabled {
                mcpServer.start(port: config.mcpPort, allowExternalBind: config.allowExternalBind)
            }
            poller.start()
            TickerRemoteStreamManager.shared.startAllEnabled()
            if config.isHUDVisible && (MiniBoxUnifiedSurfaceBus.shared.detached || !MiniBoxUnifiedSurfaceBus.shared.isPrismAvailable) {
                hud.showHUD()
            }
            MiniBoxAppContextStore.shared.addObserver(id: "ticker.app-context", deliverInitial: true) { [weak self] snapshot in
                self?.applyAppContextSnapshot(snapshot)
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

    /// Recovers and clears any persisted per-app override baseline left over if the app quit while
    /// inside an active app profile (e.g. Zoom auto-DND or Keynote `.hidden`), respecting manual changes.
    public func recoverPersistedAppContextBaseline(
        urgencyStore: TickerUrgencyStore = .shared,
        modeStore: TickerHUDModeStore = .shared
    ) {
        guard let data = config.loadAppContextBaselineData(),
              let persisted = try? JSONDecoder().decode(TickerAppContextBaseline.self, from: data) else {
            return
        }
        activeAppContextBaseline = persisted
        restoreDNDIfUnmodified(urgencyStore: urgencyStore)
        restoreHUDIfUnmodified(modeStore: modeStore, applyVisuals: false)
        config.isHUDSuppressedByAppProfile = false
        config.appContextFocusChannels = []
        persistAppContextBaseline()
    }

    /// Applies per-app Hover OS rules (auto-DND, focus channels, and HUD mode/auto-hide/visibility) while
    /// persisting and restoring the user's pre-override baseline across app switches and restarts without
    /// clobbering manual adjustments made while inside a profile.
    public func applyAppContextSnapshot(
        _ snapshot: MiniBoxAppContextSnapshot,
        urgencyStore: TickerUrgencyStore = .shared,
        modeStore: TickerHUDModeStore = .shared
    ) {
        if hudController.state.isUserEditing {
            hudController.deferredProfile = { [weak self] in
                self?.applyAppContextSnapshot(snapshot, urgencyStore: urgencyStore, modeStore: modeStore)
            }
            return
        }
        let activeProfile = snapshot.isContextEngineEnabled ? snapshot.profile : nil

        // Before applying the next profile's rules, detect any fields the user manually diverged from our
        // last applied value so chained profile transitions never erase a manual user choice.
        reconcileManualDivergence(urgencyStore: urgencyStore, modeStore: modeStore)

        // 0. Live per-app focus channels (transient, never persisted)
        let newFocusChannels = Set(activeProfile?.focusChannels ?? [])
        var layoutDirty = false
        if config.appContextFocusChannels != newFocusChannels {
            config.appContextFocusChannels = newFocusChannels
            layoutDirty = true
        }

        // 1. Automatic DND override with persisted baseline & manual-change preservation
        if let profile = activeProfile, profile.enableDND {
            if activeAppContextBaseline.dndEnabled == nil {
                activeAppContextBaseline.dndEnabled = urgencyStore.dndEnabled
            }
            if !urgencyStore.dndEnabled {
                urgencyStore.dndEnabled = true
            }
            activeAppContextBaseline.lastAppliedDND = true
        } else {
            restoreDNDIfUnmodified(urgencyStore: urgencyStore)
        }

        let preserveFrame = hudController.hasProfileFrame || activeProfile?.surfaceRule?.frame != nil
        hudController.applyProfile(activeProfile?.surfaceRule, forBundleID: activeProfile?.bundleIdentifier)

        // 2. Per-app Ticker HUD mode / auto-hide / visibility override (only when user explicitly opts in)
        let behavior: MiniBoxAppTickerBehavior = snapshot.autoSwitchTickerLayout
            ? (activeProfile?.tickerBehavior ?? .keep)
            : .keep
        config.isHUDSuppressedByAppProfile = (behavior == .hidden)

        if behavior != .keep {
            switch behavior {
            case .keep:
                break
            case .inboxStack:
                if activeAppContextBaseline.viewMode == nil {
                    activeAppContextBaseline.viewMode = modeStore.viewMode
                }
                if activeAppContextBaseline.autoHideOnIdle == nil {
                    activeAppContextBaseline.autoHideOnIdle = config.autoHideOnIdle
                }
                if activeAppContextBaseline.isHUDVisible == nil {
                    activeAppContextBaseline.isHUDVisible = config.isHUDVisible
                }
                if modeStore.viewMode != .inboxStack {
                    modeStore.viewMode = .inboxStack
                    layoutDirty = true
                }
                if config.autoHideOnIdle {
                    config.autoHideOnIdle = false
                    layoutDirty = true
                }
                if !config.isHUDVisible {
                    config.isHUDVisible = true
                    if NSApp != nil { hudController.showHUD() }
                    layoutDirty = false
                }
                activeAppContextBaseline.lastAppliedViewMode = modeStore.viewMode
                activeAppContextBaseline.lastAppliedAutoHide = config.autoHideOnIdle
                activeAppContextBaseline.lastAppliedHUDVisible = config.isHUDVisible

            case .calmPill:
                if activeAppContextBaseline.viewMode == nil {
                    activeAppContextBaseline.viewMode = modeStore.viewMode
                }
                if activeAppContextBaseline.isHUDVisible == nil {
                    activeAppContextBaseline.isHUDVisible = config.isHUDVisible
                }
                if restoreAutoHideIfUnmodified() {
                    layoutDirty = true
                }
                if modeStore.viewMode != .calmPill {
                    modeStore.viewMode = .calmPill
                    layoutDirty = true
                }
                if !config.isHUDVisible {
                    config.isHUDVisible = true
                    if NSApp != nil { hudController.showHUD() }
                    layoutDirty = false
                }
                activeAppContextBaseline.lastAppliedViewMode = modeStore.viewMode
                activeAppContextBaseline.lastAppliedHUDVisible = config.isHUDVisible

            case .strip:
                if activeAppContextBaseline.viewMode == nil {
                    activeAppContextBaseline.viewMode = modeStore.viewMode
                }
                if activeAppContextBaseline.isHUDVisible == nil {
                    activeAppContextBaseline.isHUDVisible = config.isHUDVisible
                }
                if restoreAutoHideIfUnmodified() {
                    layoutDirty = true
                }
                if modeStore.viewMode != .strip {
                    modeStore.viewMode = .strip
                    layoutDirty = true
                }
                if !config.isHUDVisible {
                    config.isHUDVisible = true
                    if NSApp != nil { hudController.showHUD() }
                    layoutDirty = false
                }
                activeAppContextBaseline.lastAppliedViewMode = modeStore.viewMode
                activeAppContextBaseline.lastAppliedHUDVisible = config.isHUDVisible

            case .autoHide:
                if activeAppContextBaseline.viewMode == nil {
                    activeAppContextBaseline.viewMode = modeStore.viewMode
                }
                if activeAppContextBaseline.autoHideOnIdle == nil {
                    activeAppContextBaseline.autoHideOnIdle = config.autoHideOnIdle
                }
                if activeAppContextBaseline.isHUDVisible == nil {
                    activeAppContextBaseline.isHUDVisible = config.isHUDVisible
                }
                if modeStore.viewMode != .inboxStack {
                    modeStore.viewMode = .inboxStack
                    layoutDirty = true
                }
                if !config.autoHideOnIdle {
                    config.autoHideOnIdle = true
                    layoutDirty = true
                }
                if !config.isHUDVisible {
                    config.isHUDVisible = true
                    if NSApp != nil { hudController.showHUD() }
                    layoutDirty = false
                }
                activeAppContextBaseline.lastAppliedViewMode = modeStore.viewMode
                activeAppContextBaseline.lastAppliedAutoHide = config.autoHideOnIdle
                activeAppContextBaseline.lastAppliedHUDVisible = config.isHUDVisible

            case .hidden:
                // Only touch visibility — preserve viewMode and autoHideOnIdle untouched (including manual user edits).
                if activeAppContextBaseline.isHUDVisible == nil {
                    activeAppContextBaseline.isHUDVisible = config.isHUDVisible
                }
                if config.isHUDVisible {
                    config.isHUDVisible = false
                    if NSApp != nil { hudController.hideHUD() }
                    layoutDirty = false
                }
                activeAppContextBaseline.lastAppliedHUDVisible = config.isHUDVisible
            }
        } else {
            let restoredNeedsRefresh = restoreHUDIfUnmodified(modeStore: modeStore, applyVisuals: true)
            if restoredNeedsRefresh {
                layoutDirty = true
            }
        }

        persistAppContextBaseline()

        if layoutDirty && NSApp != nil && config.isHUDVisible {
            hudController.refreshLayout(preservingFrame: preserveFrame, appTransition: true)
        }
    }

    private func reconcileManualDivergence(urgencyStore: TickerUrgencyStore, modeStore: TickerHUDModeStore) {
        if let lastDND = activeAppContextBaseline.lastAppliedDND, urgencyStore.dndEnabled != lastDND {
            activeAppContextBaseline.dndEnabled = nil
            activeAppContextBaseline.lastAppliedDND = nil
        }
        if let lastMode = activeAppContextBaseline.lastAppliedViewMode, modeStore.viewMode != lastMode {
            activeAppContextBaseline.viewMode = nil
            activeAppContextBaseline.lastAppliedViewMode = nil
        }
        if let lastAutoHide = activeAppContextBaseline.lastAppliedAutoHide, config.autoHideOnIdle != lastAutoHide {
            activeAppContextBaseline.autoHideOnIdle = nil
            activeAppContextBaseline.lastAppliedAutoHide = nil
        }
        if let lastVisible = activeAppContextBaseline.lastAppliedHUDVisible, config.isHUDVisible != lastVisible {
            activeAppContextBaseline.isHUDVisible = nil
            activeAppContextBaseline.lastAppliedHUDVisible = nil
        }
    }

    @discardableResult
    private func restoreAutoHideIfUnmodified() -> Bool {
        guard let priorAutoHide = activeAppContextBaseline.autoHideOnIdle else { return false }
        var changed = false
        if activeAppContextBaseline.lastAppliedAutoHide == nil
            || config.autoHideOnIdle == activeAppContextBaseline.lastAppliedAutoHide {
            if config.autoHideOnIdle != priorAutoHide {
                config.autoHideOnIdle = priorAutoHide
                changed = true
            }
        }
        activeAppContextBaseline.autoHideOnIdle = nil
        activeAppContextBaseline.lastAppliedAutoHide = nil
        return changed
    }

    private func restoreDNDIfUnmodified(urgencyStore: TickerUrgencyStore) {
        guard let priorDND = activeAppContextBaseline.dndEnabled else { return }
        if activeAppContextBaseline.lastAppliedDND == nil
            || urgencyStore.dndEnabled == activeAppContextBaseline.lastAppliedDND {
            urgencyStore.dndEnabled = priorDND
        }
        activeAppContextBaseline.dndEnabled = nil
        activeAppContextBaseline.lastAppliedDND = nil
    }

    @discardableResult
    private func restoreHUDIfUnmodified(modeStore: TickerHUDModeStore, applyVisuals: Bool) -> Bool {
        var layoutDirty = false
        if let priorMode = activeAppContextBaseline.viewMode {
            if activeAppContextBaseline.lastAppliedViewMode == nil
                || modeStore.viewMode == activeAppContextBaseline.lastAppliedViewMode {
                if modeStore.viewMode != priorMode {
                    modeStore.viewMode = priorMode
                    layoutDirty = true
                }
            }
        }
        if let priorAutoHide = activeAppContextBaseline.autoHideOnIdle {
            if activeAppContextBaseline.lastAppliedAutoHide == nil
                || config.autoHideOnIdle == activeAppContextBaseline.lastAppliedAutoHide {
                if config.autoHideOnIdle != priorAutoHide {
                    config.autoHideOnIdle = priorAutoHide
                    layoutDirty = true
                }
            }
        }
        if let priorVisible = activeAppContextBaseline.isHUDVisible {
            if activeAppContextBaseline.lastAppliedHUDVisible == nil
                || config.isHUDVisible == activeAppContextBaseline.lastAppliedHUDVisible {
                if config.isHUDVisible != priorVisible {
                    config.isHUDVisible = priorVisible
                    if applyVisuals && NSApp != nil {
                        if priorVisible {
                            hudController.showHUD()
                        } else {
                            hudController.hideHUD()
                        }
                        layoutDirty = false
                    }
                }
            }
        }
        activeAppContextBaseline.viewMode = nil
        activeAppContextBaseline.autoHideOnIdle = nil
        activeAppContextBaseline.isHUDVisible = nil
        activeAppContextBaseline.lastAppliedViewMode = nil
        activeAppContextBaseline.lastAppliedAutoHide = nil
        activeAppContextBaseline.lastAppliedHUDVisible = nil
        return layoutDirty
    }

    private func persistAppContextBaseline() {
        if activeAppContextBaseline.isEmpty {
            config.saveAppContextBaselineData(nil)
        } else if let encoded = try? JSONEncoder().encode(activeAppContextBaseline) {
            config.saveAppContextBaselineData(encoded)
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
                    badge: "⌥⇧⌘T",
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
