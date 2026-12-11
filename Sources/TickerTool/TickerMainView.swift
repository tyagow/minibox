import AppKit
import Carbon.HIToolbox
import MiniBoxCore
import SwiftUI

@MainActor
public struct TickerMainView: View {
    @Bindable private var store: TickerStore
    @Bindable private var config: TickerConfigStore
    @Bindable private var urgencyStore: TickerUrgencyStore
    @Bindable private var principalStore: TickerPrincipalStore
    @Bindable private var hudModeStore: TickerHUDModeStore
    let server: TickerMCPServer
    let feedPoller: TickerFeedPoller
    let onToggleHUD: () -> Void
    let onSelectViewMode: (TickerHUDViewMode) -> Void
    let onLayoutChanged: () -> Void
    let onResetFloatingPosition: () -> Void
    let onRestartServer: () -> Void

    private enum AgentPackKind: String, CaseIterable, Identifiable {
        case claudeMD = "CLAUDE.md / AGENTS.md"
        case universalPrompt = "Universal AI Prompt"
        case curlUrgent = "Urgent curl Webhook"
        case mcpConfig = "MCP Server Config JSON"

        var id: String { rawValue }

        var shortTitle: String {
            switch self {
            case .claudeMD: return "CLAUDE.md"
            case .universalPrompt: return "Universal Prompt"
            case .curlUrgent: return "Urgent curl"
            case .mcpConfig: return "MCP Config JSON"
            }
        }

        var symbolName: String {
            switch self {
            case .claudeMD: return "doc.text.fill"
            case .universalPrompt: return "sparkles"
            case .curlUrgent: return "terminal.fill"
            case .mcpConfig: return "curlybraces"
            }
        }

        var toastTitle: String {
            switch self {
            case .claudeMD: return "CLAUDE.md Block Copied"
            case .universalPrompt: return "Universal Prompt Copied"
            case .curlUrgent: return "Urgent curl Copied"
            case .mcpConfig: return "MCP Config JSON Copied"
            }
        }
    }

    // Agents tab state
    @State private var selectedPackKind: AgentPackKind = .claudeMD

    // Urgency Rules inline composer state
    @State private var showNewRuleForm = false
    @State private var draftRuleName = ""
    @State private var draftRuleMatchKind: TickerUrgencyMatchKind = .channel
    @State private var draftRuleMatchValue = ""
    @State private var draftRuleSound: TickerSoundChoice = .glass
    @State private var draftRuleWakeHUD = true
    @State private var draftRulePromoteToFocus = true

    // Tailscale & Scoped Principals state
    @State private var tailscaleHostDraft: String = {
        let host = ProcessInfo.processInfo.hostName
            .replacingOccurrences(of: ".local", with: "")
            .lowercased()
        let cleaned = host.isEmpty ? "meu-mac" : host
        return "\(cleaned).tailnet.ts.net"
    }()
    @State private var draftPrincipalName = ""
    @State private var draftPrincipalScope: TickerPrincipalScope = .tickerOnly
    @State private var newlyCreatedPrincipalToken: (name: String, rawToken: String)? = nil

    // Board tab composer state
    @State private var draftText = ""
    @State private var draftDetails = ""
    @State private var draftSource = "Tiago"
    @State private var draftChannel = "general"
    @State private var draftPriority: TickerPriority = .normal
    @State private var draftURL = ""
    @State private var draftTTLMinutes: Int = 0
    @State private var draftPinned = false
    @State private var showComposerExtras = false

    // Board tab filters & expansion
    @State private var selectedChannelFilter: String? = nil
    @State private var searchQuery = ""
    @State private var selectedItemID: UUID?
    @State private var expandedItemIDs: Set<UUID> = []
    @State private var keyMonitor: Any?
    @State private var windowBox = TickerWeakWindowBox()
    @FocusState private var isSearchFocused: Bool

    // Feeds tab composer state
    @State private var draftFeedName = ""
    @State private var draftFeedURL = ""
    @State private var draftFeedChannel = "news"
    @State private var draftFeedRefreshMinutes: Int = 15

    public init(
        store: TickerStore = .shared,
        config: TickerConfigStore = .shared,
        urgencyStore: TickerUrgencyStore = .shared,
        principalStore: TickerPrincipalStore = .shared,
        hudModeStore: TickerHUDModeStore = .shared,
        server: TickerMCPServer,
        feedPoller: TickerFeedPoller,
        onToggleHUD: @escaping () -> Void,
        onSelectViewMode: ((TickerHUDViewMode) -> Void)? = nil,
        onLayoutChanged: @escaping () -> Void,
        onResetFloatingPosition: @escaping () -> Void,
        onRestartServer: @escaping () -> Void
    ) {
        self.store = store
        self.config = config
        self.urgencyStore = urgencyStore
        self.principalStore = principalStore
        self.hudModeStore = hudModeStore
        self.server = server
        self.feedPoller = feedPoller
        self.onToggleHUD = onToggleHUD
        self.onSelectViewMode = onSelectViewMode ?? { mode in
            hudModeStore.viewMode = mode
            onLayoutChanged()
        }
        self.onLayoutChanged = onLayoutChanged
        self.onResetFloatingPosition = onResetFloatingPosition
        self.onRestartServer = onRestartServer
    }

    private var filteredItems: [TickerItem] {
        var list = store.activeItems
        if let channelFilter = selectedChannelFilter {
            list = list.filter { $0.channel == channelFilter }
        }
        switch config.focusFilter {
        case .all:
            break
        case .breakingAndPinned:
            list = list.filter { $0.isPinned || $0.priority == .breaking || $0.priority == .urgent }
        case .unreadOnly:
            list = list.filter { !$0.isRead }
        }
        let needle = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if !needle.isEmpty {
            list = list.filter { item in
                item.text.lowercased().contains(needle)
                    || (item.details?.lowercased().contains(needle) ?? false)
                    || item.source.lowercased().contains(needle)
                    || item.channel.lowercased().contains(needle)
                    || (item.category?.lowercased().contains(needle) ?? false)
            }
        }
        return list
    }

    private var hasReadItems: Bool {
        store.activeItems.contains(where: { $0.isRead })
    }

    private var allHubTools: [TickerMCPToolSummary] {
        let extra = MiniBoxMCPRegistry.shared.tools.map(TickerMCPToolSummary.init(from:))
        return TickerInstructionPackBuilder.allToolSummaries(extraTools: extra)
    }

    private var currentPackSnapshot: TickerInstructionPackSnapshot {
        TickerInstructionPackSnapshot(
            config: config,
            extraMCPTools: MiniBoxMCPRegistry.shared.tools
        )
    }

    public var body: some View {
        MiniAppStageContainer(
            title: "Ticker",
            subtitle: "Desktop news HUD, live RSS/Atom feeds, AI Agent Instructions Studio, and Unified MiniBox MCP Hub.",
            symbolName: "dot.radiowaves.left.and.right",
            statusColor: server.status.isRunning ? MiniBoxTheme.signalGreen : MiniBoxTheme.signalAmber,
            statusHelp: server.status.summaryText,
            accent: TickerTheme.accent,
            density: .regular,
            scrollable: false,
            showsHeaderDivider: true
        ) {
            let isDelegatedToCapsule = hudModeStore.viewMode == .calmPill && MiniBoxAppContextStore.shared.universalWidgetEnabled
            let showsAsOpen = config.isHUDVisible && !isDelegatedToCapsule
            MiniAppActionButton(
                showsAsOpen ? "Hide HUD" : "Show HUD",
                symbolName: showsAsOpen ? "eye.slash" : "dot.radiowaves.left.and.right",
                keycap: "⌥⇧⌘T",
                variant: showsAsOpen ? .secondary : .primary,
                size: .compact
            ) {
                onToggleHUD()
            }
        } content: {
            VStack(spacing: 0) {
                MiniAppTabBar(
                    selection: $config.activeTab,
                    items: [
                        MiniAppTabItem(
                            .board,
                            title: "Board",
                            symbolName: "newspaper",
                            badge: store.activeItems.isEmpty ? nil : "\(store.activeItems.count)"
                        ),
                        MiniAppTabItem(
                            .warRoom,
                            title: "War Room",
                            symbolName: "shield.lefthalf.filled",
                            badge: !store.pendingActionItems.isEmpty
                                ? "\(store.pendingActionItems.count)"
                                : (TickerRemoteStreamManager.shared.connectedStreamCount > 0
                                    ? "\(TickerRemoteStreamManager.shared.connectedStreamCount)"
                                    : nil)
                        ),
                        MiniAppTabItem(.design, title: "Design Studio", symbolName: "paintpalette"),
                        MiniAppTabItem(
                            .feeds,
                            title: "RSS Feeds",
                            symbolName: "dot.radiowaves.up.forward",
                            badge: store.feeds.isEmpty ? nil : "\(store.feeds.count)"
                        ),
                        MiniAppTabItem(
                            .agents,
                            title: "AI Agents",
                            symbolName: "sparkles.rectangle.stack",
                            badge: config.recentMCPActivity.isEmpty ? nil : "\(config.recentMCPActivity.count)"
                        ),
                        MiniAppTabItem(
                            .mcp,
                            title: "MCP Hub",
                            symbolName: "network",
                            badge: "\(allHubTools.count)"
                        )
                    ],
                    accent: TickerTheme.accent,
                    horizontalPadding: 28
                )

                ScrollViewReader { proxy in
                    ScrollView {
                        VStack(alignment: .leading, spacing: MiniAppContentDensity.regular.sectionSpacing) {
                            switch config.activeTab {
                            case .board:
                                composerSection
                                channelAndFocusFilterBar
                                liveQueueSection
                            case .warRoom:
                                TickerWarRoomView(store: store, streamManager: .shared)
                            case .design:
                                liveMiniPreviewSection
                                themeAndAccentSection
                                placementAndGeometrySection
                                typographyAndDisplaySection
                                motionAndReadingSection
                            case .feeds:
                                starterPresetsSection
                                customFeedFormSection
                                subscribedFeedsSection
                                channelMuteControlsSection
                            case .agents:
                                agentsTabContent
                            case .mcp:
                                mcpOverviewSection
                                mcpTailscaleSetupSection
                                mcpScopedPrincipalsSection
                                mcpConfigCopySection
                                mcpToolsReferenceSection
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, MiniAppContentDensity.regular.horizontalPadding)
                        .padding(.top, MiniAppContentDensity.regular.contentTopPadding)
                        .padding(.bottom, MiniAppContentDensity.regular.contentBottomPadding)
                    }
                    .onChange(of: selectedItemID) { _, newID in
                        guard let newID, config.activeTab == .board else { return }
                        withAnimation(.easeOut(duration: 0.14)) {
                            proxy.scrollTo(newID, anchor: .center)
                        }
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } footer: {
            HStack(spacing: 10) {
                HStack(spacing: 6) {
                    Circle()
                        .fill(server.status.isRunning ? MiniBoxTheme.signalGreen : MiniBoxTheme.signalAmber)
                        .frame(width: 6, height: 6)
                    Text(server.status.isRunning ? "MCP Hub · \(config.mcpEndpointURL)" : server.status.summaryText)
                        .font(MiniBoxTheme.fontMonoCaption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }

                Spacer()

                HStack(spacing: 6) {
                    Text("\(store.activeItems.count) items · \(allHubTools.count) MCP tools · \(server.requestCount) calls")
                        .font(MiniBoxTheme.fontRowSubtitle)
                        .foregroundStyle(.secondary)
                    KeycapPill("⌥⇧⌘T", compact: true, accent: TickerTheme.accent)
                }
            }
        }
        .background(keyboardShortcutsAnchor)
        .onAppear {
            installKeyMonitor()
        }
        .onDisappear {
            removeKeyMonitor()
        }
    }

    private var keyboardShortcutsAnchor: some View {
        ZStack {
            TickerWindowObserver(box: windowBox)

            Button("") {
                config.activeTab = .board
                isSearchFocused = true
            }
            .keyboardShortcut("f", modifiers: .command)
            .opacity(0)
            .frame(width: 0, height: 0)
            .accessibilityHidden(true)
        }
    }

    // MARK: - Tab 1: Board — Composer

    private var composerSection: some View {
        VStack(alignment: .leading, spacing: MiniBoxTheme.spaceSM) {
            MiniAppSectionHeader("Broadcast to Ticker HUD") {
                HStack(spacing: 6) {
                    Button {
                        withAnimation(MiniBoxTheme.hoverAnimation) {
                            showComposerExtras.toggle()
                        }
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: showComposerExtras ? "chevron.up" : "plus")
                                .font(.system(size: 9, weight: .bold))
                            Text(showComposerExtras ? "Hide Details" : "Details & URL")
                                .font(.system(size: 10.5, weight: .medium))
                        }
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(Capsule().fill(MiniBoxTheme.subtleFill))
                        .overlay(Capsule().strokeBorder(MiniBoxTheme.hairline, lineWidth: 0.7))
                    }
                    .buttonStyle(.plain)

                    Button {
                        draftText = "Deploy #412 live — p99 latency down 38% across all regions."
                        draftDetails = "Canary passed at 100% traffic with zero 5xx errors and stable memory footprint."
                        draftSource = "MiniBox"
                        draftChannel = "deploys"
                        draftPriority = .breaking
                        showComposerExtras = true
                    } label: {
                        Text("Sample Headline")
                            .font(.system(size: 10.5, weight: .medium))
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(Capsule().fill(MiniBoxTheme.subtleFill))
                            .overlay(Capsule().strokeBorder(MiniBoxTheme.hairline, lineWidth: 0.7))
                    }
                    .buttonStyle(.plain)
                }
            }

            MiniAppSurface(cornerRadius: MiniBoxTheme.radiusMD, padding: 14, elevated: true) {
                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 8) {
                        TextField("Post breaking news, deploy alert, or status update…", text: $draftText)
                            .textFieldStyle(.roundedBorder)
                            .font(.system(size: 12.5))
                            .onSubmit(submitPost)

                        MiniAppActionButton(
                            "Post",
                            symbolName: "paperplane.fill",
                            variant: .primary,
                            size: .compact,
                            isDisabled: draftText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                        ) {
                            submitPost()
                        }
                    }

                    if showComposerExtras || !draftDetails.isEmpty || !draftURL.isEmpty {
                        VStack(alignment: .leading, spacing: 8) {
                            TextField("Optional details or context (expandable on board & HUD popover)…", text: $draftDetails)
                                .textFieldStyle(.roundedBorder)
                                .font(.system(size: 11.5))

                            TextField("Optional link URL (https://...) — clicking opens it", text: $draftURL)
                                .textFieldStyle(.roundedBorder)
                                .font(MiniBoxTheme.fontMonoCaption)
                        }
                    }

                    HStack(spacing: 10) {
                        HStack(spacing: 5) {
                            Text("SOURCE")
                                .font(.system(size: 9, weight: .semibold))
                                .foregroundStyle(.secondary)
                            TextField("Tiago", text: $draftSource)
                                .textFieldStyle(.roundedBorder)
                                .font(.system(size: 11.5))
                                .frame(width: 84)
                        }

                        HStack(spacing: 4) {
                            Text("#")
                                .font(.system(size: 10.5, weight: .bold, design: .monospaced))
                                .foregroundStyle(.secondary)
                            TextField("general", text: $draftChannel)
                                .textFieldStyle(.roundedBorder)
                                .font(.system(size: 11.5, design: .monospaced))
                                .frame(width: 88)
                        }

                        Picker("", selection: $draftPriority) {
                            ForEach(TickerPriority.allCases) { p in
                                Text(p.displayName).tag(p)
                            }
                        }
                        .pickerStyle(.segmented)
                        .labelsHidden()
                        .frame(width: 196)

                        Picker("", selection: $draftTTLMinutes) {
                            Text("No expiry").tag(0)
                            Text("15m").tag(15)
                            Text("1h").tag(60)
                            Text("6h").tag(360)
                            Text("24h").tag(1440)
                        }
                        .labelsHidden()
                        .frame(width: 88)

                        Toggle("Pin", isOn: $draftPinned)
                            .toggleStyle(.checkbox)
                            .font(.system(size: 11.5, weight: .medium))

                        Spacer(minLength: 0)
                    }
                }
            }
        }
    }

    // MARK: - Tab 1: Board — Channel & Focus Filter Bar

    private var channelAndFocusFilterBar: some View {
        MiniAppSurface(cornerRadius: MiniBoxTheme.radiusMD, padding: 10) {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            allChannelPill

                            ForEach(store.distinctChannels, id: \.self) { channel in
                                channelFilterPill(channel)
                            }
                        }
                    }

                    Spacer(minLength: 6)

                    boardSearchField

                    Picker("", selection: $config.focusFilter) {
                        ForEach(TickerFocusFilter.allCases) { filter in
                            Text(filter.displayName).tag(filter)
                        }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .frame(width: 225)
                }
            }
        }
    }

    private var boardSearchField: some View {
        HStack(spacing: 5) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundStyle(.tertiary)

            TextField("Filter headlines…", text: $searchQuery)
                .textFieldStyle(.plain)
                .font(.system(size: 11.5))
                .frame(width: 130)
                .focused($isSearchFocused)
                .onExitCommand {
                    if !searchQuery.isEmpty {
                        withAnimation(MiniBoxTheme.hoverAnimation) {
                            searchQuery = ""
                        }
                    } else {
                        isSearchFocused = false
                    }
                }

            if !searchQuery.isEmpty {
                Button {
                    withAnimation(MiniBoxTheme.hoverAnimation) {
                        searchQuery = ""
                    }
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .help("Clear filter")
            }
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 4)
        .background(
            Capsule(style: .continuous)
                .fill(MiniBoxTheme.subtleFill)
        )
        .overlay(
            Capsule(style: .continuous)
                .strokeBorder(
                    isSearchFocused ? TickerTheme.accent.opacity(0.45) : MiniBoxTheme.hairline,
                    lineWidth: 0.8
                )
        )
    }

    private var allChannelPill: some View {
        let isSelected = selectedChannelFilter == nil
        return Button {
            selectedChannelFilter = nil
        } label: {
            HStack(spacing: 5) {
                Text("All")
                    .font(.system(size: 11, weight: .semibold))
                Text("\(store.activeItems.count)")
                    .font(.system(size: 9.5, weight: .semibold, design: .monospaced))
                    .foregroundStyle(isSelected ? Color.white.opacity(0.85) : .secondary)
            }
            .foregroundStyle(isSelected ? .white : .primary.opacity(0.85))
            .padding(.horizontal, 9)
            .padding(.vertical, 4)
            .background(
                Capsule(style: .continuous)
                    .fill(isSelected ? TickerTheme.accent : MiniBoxTheme.subtleFill)
            )
            .overlay(
                Capsule(style: .continuous)
                    .strokeBorder(isSelected ? Color.white.opacity(0.2) : MiniBoxTheme.hairline, lineWidth: 0.7)
            )
        }
        .buttonStyle(.plain)
    }

    private func channelFilterPill(_ channel: String) -> some View {
        let isSelected = selectedChannelFilter == channel
        let isMuted = config.isChannelMuted(channel)
        let count = store.itemCount(inChannel: channel)

        return HStack(spacing: 4) {
            Button {
                selectedChannelFilter = isSelected ? nil : channel
            } label: {
                HStack(spacing: 4) {
                    Text("#\(channel)")
                        .font(.system(size: 11, weight: .semibold, design: .monospaced))
                        .strikethrough(isMuted, color: isSelected ? .white.opacity(0.7) : .secondary)
                    Text("\(count)")
                        .font(.system(size: 9.5, weight: .medium, design: .monospaced))
                        .foregroundStyle(isSelected ? Color.white.opacity(0.85) : .secondary)
                }
            }
            .buttonStyle(.plain)

            Button {
                config.toggleChannelMuted(channel)
            } label: {
                Image(systemName: isMuted ? "bell.slash.fill" : "bell.fill")
                    .font(.system(size: 9.5, weight: .semibold))
                    .foregroundStyle(
                        isSelected
                            ? Color.white.opacity(isMuted ? 0.65 : 0.92)
                            : (isMuted ? MiniBoxTheme.signalAmber : .secondary.opacity(0.7))
                    )
                    .padding(.leading, 2)
            }
            .buttonStyle(.plain)
            .help(isMuted ? "Unmute #\(channel) on HUD" : "Mute #\(channel) on HUD")
        }
        .foregroundStyle(isSelected ? .white : (isMuted ? .secondary : .primary.opacity(0.86)))
        .padding(.horizontal, 8.5)
        .padding(.vertical, 4)
        .background(
            Capsule(style: .continuous)
                .fill(isSelected ? TickerTheme.accent : MiniBoxTheme.subtleFill)
        )
        .overlay(
            Capsule(style: .continuous)
                .strokeBorder(
                    isSelected
                        ? Color.white.opacity(0.2)
                        : (isMuted ? MiniBoxTheme.signalAmber.opacity(0.4) : MiniBoxTheme.hairline),
                    lineWidth: 0.7
                )
        )
        .opacity(isMuted && !isSelected ? 0.75 : 1.0)
    }

    // MARK: - Tab 1: Board — Live Queue

    private var liveQueueSection: some View {
        VStack(alignment: .leading, spacing: MiniBoxTheme.spaceSM) {
            MiniAppSectionHeader("Live Headlines", count: filteredItems.count) {
                HStack(spacing: 6) {
                    if hasReadItems {
                        MiniAppActionButton(
                            "Clear Read",
                            symbolName: "checkmark.circle",
                            variant: .ghost,
                            size: .compact
                        ) {
                            clearReadItems()
                        }
                    }

                    if !store.activeItems.isEmpty {
                        MiniAppActionButton(
                            "Clear All",
                            symbolName: "trash",
                            variant: .ghost,
                            size: .compact
                        ) {
                            clearAllItems()
                        }
                    }
                }
            }

            if filteredItems.isEmpty {
                MiniAppSurface(cornerRadius: MiniBoxTheme.radiusMD, padding: 18) {
                    HStack(spacing: 12) {
                        Image(systemName: "dot.radiowaves.left.and.right")
                            .font(.system(size: 22, weight: .light))
                            .foregroundStyle(TickerTheme.accent.opacity(0.85))
                        VStack(alignment: .leading, spacing: 3) {
                            Text(store.activeItems.isEmpty ? "Ticker board is quiet" : "No headlines match this filter")
                                .font(MiniBoxTheme.fontRowTitle)
                            Text(
                                store.activeItems.isEmpty
                                    ? "Post a headline above, add an RSS feed in the Feeds tab, or push from an AI agent at \(config.mcpEndpointURL)."
                                    : "Switch channel or focus filter above to view all \(store.activeItems.count) active headlines."
                            )
                            .font(MiniBoxTheme.fontRowSubtitle)
                            .foregroundStyle(.secondary)
                        }
                        Spacer()
                        if !store.activeItems.isEmpty {
                            MiniAppActionButton("Reset Filters", variant: .secondary, size: .compact) {
                                selectedChannelFilter = nil
                                searchQuery = ""
                                config.focusFilter = .all
                            }
                        }
                    }
                }
            } else {
                VStack(spacing: 8) {
                    ForEach(filteredItems) { item in
                        headlineRow(item)
                            .id(item.id)
                    }
                }
            }
        }
    }

    private func headlineRow(_ item: TickerItem) -> some View {
        let isExpanded = expandedItemIDs.contains(item.id)
        let isSelected = selectedItemID == item.id
        let isMutedChannel = config.isChannelMuted(item.channel)

        return MiniAppSurface(
            cornerRadius: MiniBoxTheme.radiusMD,
            padding: 12,
            elevated: false,
            highlighted: isSelected || (item.priority == .breaking && !item.isRead)
        ) {
            HStack(alignment: .top, spacing: 10) {
                Circle()
                    .fill(item.isRead ? Color.secondary.opacity(0.35) : item.priority.accentColor)
                    .frame(width: 8, height: 8)
                    .padding(.top, 5)

                VStack(alignment: .leading, spacing: 5) {
                    HStack(spacing: 6) {
                        if item.isPinned {
                            Image(systemName: "pin.fill")
                                .font(.system(size: 9.5, weight: .bold))
                                .foregroundStyle(TickerTheme.accent)
                        }

                        if let badge = item.priority.badgeLabel {
                            Text(badge)
                                .font(.system(size: 9, weight: .black, design: .monospaced))
                                .foregroundStyle(.white)
                                .padding(.horizontal, 5.5)
                                .padding(.vertical, 1.5)
                                .background(Capsule().fill(item.priority.accentColor))
                        }

                        Text(item.source.uppercased())
                            .font(.system(size: 9.5, weight: .bold, design: .monospaced))
                            .foregroundStyle(TickerTheme.accent)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 1.5)
                            .background(Capsule().fill(TickerTheme.accent.opacity(0.14)))

                        Text("#\(item.channel)")
                            .font(.system(size: 9.5, weight: .semibold, design: .monospaced))
                            .foregroundStyle(isMutedChannel ? MiniBoxTheme.signalAmber : .secondary)
                            .padding(.horizontal, 5.5)
                            .padding(.vertical, 1.5)
                            .background(Capsule().fill(MiniBoxTheme.subtleFill))

                        if let category = item.category {
                            Text(category)
                                .font(MiniBoxTheme.fontMonoCaption)
                                .foregroundStyle(.secondary)
                        }

                        Spacer()

                        Text(item.shortAgeLabel)
                            .font(MiniBoxTheme.fontMonoCaption)
                            .foregroundStyle(.tertiary)
                    }

                    Text(TickerAILayerEngine.shared.cleanLayer1Title(for: item))
                        .font(.system(size: 12.5, weight: item.isRead ? .regular : .medium))
                        .foregroundStyle(item.isRead ? .secondary : .primary)
                        .textSelection(.enabled)

                    if let details = item.details {
                        VStack(alignment: .leading, spacing: 3) {
                            let takeaway = TickerAILayerEngine.shared.cleanLayer1Takeaway(for: item)
                            Text(isExpanded ? details : takeaway)
                                .font(.system(size: 11.5))
                                .foregroundStyle(.secondary)
                                .lineLimit(isExpanded ? nil : 2)
                                .textSelection(.enabled)

                            if details != takeaway {
                                Button {
                                    withAnimation(MiniBoxTheme.hoverAnimation) {
                                        if isExpanded {
                                            expandedItemIDs.remove(item.id)
                                        } else {
                                            expandedItemIDs.insert(item.id)
                                        }
                                    }
                                } label: {
                                    Text(isExpanded ? "Show less" : "Read more")
                                        .font(.system(size: 10, weight: .semibold))
                                        .foregroundStyle(TickerTheme.accent)
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }

                    if let urlStr = item.urlString {
                        Text(urlStr)
                            .font(MiniBoxTheme.fontMonoCaption)
                            .foregroundStyle(TickerTheme.accent.opacity(item.isRead ? 0.6 : 1.0))
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                }

                HStack(spacing: 4) {
                    if let url = item.url {
                        MiniAppIconButton(symbolName: "arrow.up.right", help: "Open link", size: 24) {
                            NSWorkspace.shared.open(url)
                        }
                    }

                    MiniAppIconButton(
                        symbolName: "text.book.closed",
                        help: "Send to Digest",
                        size: 24,
                        tint: .secondary
                    ) {
                        sendItemToDigest(item)
                    }

                    MiniAppIconButton(
                        symbolName: item.isRead ? "checkmark.circle.fill" : "circle",
                        help: item.isRead ? "Mark as unread" : "Mark as read",
                        size: 24,
                        tint: item.isRead ? MiniBoxTheme.signalGreen : .secondary
                    ) {
                        store.markRead(id: item.id, isRead: !item.isRead)
                    }

                    MiniAppIconButton(
                        symbolName: item.isPinned ? "pin.slash" : "pin",
                        help: item.isPinned ? "Unpin" : "Pin to front",
                        size: 24,
                        tint: item.isPinned ? TickerTheme.accent : .secondary
                    ) {
                        store.togglePin(id: item.id)
                    }

                    MiniAppIconButton(symbolName: "doc.on.doc", help: "Copy headline", size: 24) {
                        copyText(item.text, toastTitle: "Headline Copied")
                    }

                    MiniAppIconButton(symbolName: "xmark", help: "Dismiss", size: 24, tint: .secondary) {
                        dismissItem(item)
                    }
                }
            }
        }
        .overlay(
            RoundedRectangle(cornerRadius: MiniBoxTheme.radiusMD, style: .continuous)
                .strokeBorder(
                    isSelected ? TickerTheme.accent.opacity(0.62) : Color.clear,
                    lineWidth: 1.25
                )
        )
        .contentShape(RoundedRectangle(cornerRadius: MiniBoxTheme.radiusMD, style: .continuous))
        .onTapGesture {
            selectedItemID = item.id
        }
    }

    // MARK: - Tab 2: Design — Live Mini Preview

    private var liveMiniPreviewSection: some View {
        let previewItem = store.activeItems.first
        let previewHeadline = previewItem?.text ?? "MiniBox Ticker Studio — ultra-clean ambient news strip tuned to your desktop."
        let previewSource = (previewItem?.source ?? "MINIBOX").uppercased()
        let previewAge = previewItem?.shortAgeLabel ?? "now"
        let accentColor = config.accentSwatch.color
        let fgColor = config.appearanceTheme.previewForeground
        let bgColor = config.appearanceTheme.previewBackground

        return VStack(alignment: .leading, spacing: MiniBoxTheme.spaceSM) {
            MiniAppSectionHeader("Live HUD Preview") {
                Text(
                    config.displayMode == .scroll
                        ? "\(config.displayMode.displayName) · \(config.direction.displayName) · \(config.speed.displayName)"
                        : "\(config.displayMode.displayName) · \(Int(config.calmIntervalSeconds))s"
                )
                .font(MiniBoxTheme.fontMonoCaption)
                .foregroundStyle(.secondary)
            }

            ZStack {
                // Subtle desktop wallpaper backdrop so opacity & corner radius read immediately
                RoundedRectangle(cornerRadius: MiniBoxTheme.radiusMD, style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: config.appearanceTheme == .frostedLight
                                ? [Color(red: 0.78, green: 0.84, blue: 0.90), Color(red: 0.88, green: 0.86, blue: 0.91)]
                                : [Color(red: 0.14, green: 0.17, blue: 0.22), Color(red: 0.08, green: 0.10, blue: 0.14)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: MiniBoxTheme.radiusMD, style: .continuous)
                            .strokeBorder(MiniBoxTheme.hairline, lineWidth: 0.8)
                    )

                // Live miniature HUD strip
                HStack(spacing: 10) {
                    Circle()
                        .fill(accentColor)
                        .frame(width: 7, height: 7)

                    if config.showSourceBadges {
                        Text(previewSource)
                            .font(.system(size: max(9, config.fontSize - 3), weight: .bold, design: .monospaced))
                            .foregroundStyle(accentColor)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Capsule().fill(accentColor.opacity(0.18)))
                    }

                    Text(previewHeadline)
                        .font(.system(size: config.fontSize, weight: .medium, design: config.fontStyle.fontDesign))
                        .foregroundStyle(fgColor)
                        .lineLimit(1)
                        .truncationMode(.tail)

                    Spacer(minLength: 4)

                    if config.showTimestamps {
                        Text(previewAge)
                            .font(.system(size: max(9, config.fontSize - 2.5), weight: .medium, design: .monospaced))
                            .foregroundStyle(fgColor.opacity(0.55))
                    }
                }
                .padding(.horizontal, 14)
                .frame(height: config.density.barHeight)
                .frame(maxWidth: .infinity)
                .background(
                    RoundedRectangle(cornerRadius: config.cornerRadius, style: .continuous)
                        .fill(bgColor.opacity(config.opacity))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: config.cornerRadius, style: .continuous)
                        .strokeBorder(
                            config.appearanceTheme == .frostedLight
                                ? Color.black.opacity(0.12)
                                : Color.white.opacity(0.16),
                            lineWidth: 0.8
                        )
                )
                .shadow(color: Color.black.opacity(0.28), radius: 10, y: 4)
                .padding(.horizontal, config.position == .floating ? 34 : 14)
                .padding(.vertical, 20)
            }
            .frame(maxWidth: .infinity)
        }
    }

    // MARK: - Tab 2: Design — Theme & Accent Swatch

    private var themeAndAccentSection: some View {
        VStack(alignment: .leading, spacing: MiniBoxTheme.spaceSM) {
            MiniAppSectionHeader("Theme & Accent")

            MiniAppSurface(cornerRadius: MiniBoxTheme.radiusMD, padding: 14, elevated: true) {
                VStack(alignment: .leading, spacing: 14) {
                    LazyVGrid(
                        columns: [GridItem(.adaptive(minimum: 112, maximum: 180), spacing: 10)],
                        spacing: 10
                    ) {
                        ForEach(TickerAppearanceTheme.allCases) { theme in
                            themeCard(theme)
                        }
                    }

                    hairline

                    HStack(spacing: 12) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Accent Swatch")
                                .font(MiniBoxTheme.fontRowTitle)
                            Text("Subtle live indicator & source badge tint.")
                                .font(MiniBoxTheme.fontRowSubtitle)
                                .foregroundStyle(.secondary)
                        }

                        Spacer()

                        HStack(spacing: 12) {
                            ForEach(TickerAccentSwatch.allCases) { swatch in
                                accentDot(swatch)
                            }
                        }
                    }
                }
            }
        }
    }

    private func themeCard(_ theme: TickerAppearanceTheme) -> some View {
        let isSelected = config.appearanceTheme == theme
        return Button {
            config.appearanceTheme = theme
        } label: {
            VStack(alignment: .leading, spacing: 7) {
                ZStack {
                    if theme == .adaptiveSystem {
                        HStack(spacing: 0) {
                            Color(red: 0.94, green: 0.95, blue: 0.96)
                            Color(red: 0.10, green: 0.11, blue: 0.13)
                        }
                    } else {
                        theme.previewBackground
                    }

                    // Mini HUD bar inside swatch
                    HStack(spacing: 4) {
                        Circle()
                            .fill(config.accentSwatch.color)
                            .frame(width: 5, height: 5)
                        RoundedRectangle(cornerRadius: 2)
                            .fill(config.accentSwatch.color.opacity(0.45))
                            .frame(width: 18, height: 5)
                        RoundedRectangle(cornerRadius: 2)
                            .fill(theme.previewForeground.opacity(0.85))
                            .frame(height: 4.5)
                        Spacer(minLength: 2)
                    }
                    .padding(.horizontal, 7)
                    .padding(.vertical, 5)
                    .background(
                        RoundedRectangle(cornerRadius: 5, style: .continuous)
                            .fill(theme.previewBackground.opacity(0.88))
                    )
                    .padding(6)
                }
                .frame(height: 38)
                .clipShape(RoundedRectangle(cornerRadius: MiniBoxTheme.radiusSM, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: MiniBoxTheme.radiusSM, style: .continuous)
                        .strokeBorder(
                            isSelected ? TickerTheme.accent : MiniBoxTheme.hairline,
                            lineWidth: isSelected ? 1.6 : 0.8
                        )
                )

                HStack(spacing: 4) {
                    Text(theme.displayName)
                        .font(.system(size: 11, weight: isSelected ? .semibold : .medium))
                        .foregroundStyle(isSelected ? .primary : .secondary)
                        .lineLimit(1)
                    Spacer(minLength: 0)
                    if isSelected {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.system(size: 11))
                            .foregroundStyle(TickerTheme.accent)
                    }
                }
            }
            .padding(7)
            .background(
                RoundedRectangle(cornerRadius: MiniBoxTheme.radiusSM + 2, style: .continuous)
                    .fill(isSelected ? TickerTheme.accent.opacity(0.08) : MiniBoxTheme.subtleFill)
            )
            .overlay(
                RoundedRectangle(cornerRadius: MiniBoxTheme.radiusSM + 2, style: .continuous)
                    .strokeBorder(isSelected ? TickerTheme.accent.opacity(0.55) : MiniBoxTheme.hairline, lineWidth: 0.8)
            )
        }
        .buttonStyle(.plain)
        .help(theme.subtitle)
    }

    private func accentDot(_ swatch: TickerAccentSwatch) -> some View {
        let isSelected = config.accentSwatch == swatch
        return Button {
            config.accentSwatch = swatch
        } label: {
            VStack(spacing: 4) {
                ZStack {
                    Circle()
                        .fill(swatch.color)
                        .frame(width: 20, height: 20)
                        .overlay(
                            Circle()
                                .strokeBorder(Color.white.opacity(0.32), lineWidth: 0.75)
                        )

                    if isSelected {
                        Circle()
                            .strokeBorder(swatch.color, lineWidth: 2)
                            .frame(width: 26, height: 26)
                    }
                }
                .frame(width: 26, height: 26)

                Text(swatch.displayName)
                    .font(.system(size: 9.5, weight: isSelected ? .semibold : .regular))
                    .foregroundStyle(isSelected ? .primary : .secondary)
            }
        }
        .buttonStyle(.plain)
    }

    // MARK: - Tab 2: Design — Placement & Geometry

    private var placementAndGeometrySection: some View {
        VStack(alignment: .leading, spacing: MiniBoxTheme.spaceSM) {
            MiniAppSectionHeader("Placement & Geometry") {
                if config.hasCustomFrame {
                    MiniAppActionButton(
                        "Reset Drag Position",
                        symbolName: "arrow.uturn.backward",
                        variant: .ghost,
                        size: .compact
                    ) {
                        onResetFloatingPosition()
                    }
                }
            }

            MiniAppSurface(cornerRadius: MiniBoxTheme.radiusMD, padding: 14, elevated: true) {
                VStack(alignment: .leading, spacing: 14) {
                    HStack(spacing: 12) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Placement")
                                .font(MiniBoxTheme.fontRowTitle)
                            Text("Dock beneath menu bar, above Dock, or float freely anywhere.")
                                .font(MiniBoxTheme.fontRowSubtitle)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Picker("", selection: Binding(
                            get: { config.position },
                            set: { newValue in
                                config.position = newValue
                                onLayoutChanged()
                            }
                        )) {
                            ForEach(TickerPosition.allCases) { pos in
                                Text(pos.displayName).tag(pos)
                            }
                        }
                        .pickerStyle(.segmented)
                        .labelsHidden()
                        .frame(width: 255)
                    }

                    hairline

                    HStack(spacing: 12) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Bar Density")
                                .font(MiniBoxTheme.fontRowTitle)
                            Text("Height of the desktop strip (\(Int(config.density.barHeight)) pt).")
                                .font(MiniBoxTheme.fontMonoCaption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Picker("", selection: Binding(
                            get: { config.density },
                            set: { newDensity in
                                config.density = newDensity
                                onLayoutChanged()
                            }
                        )) {
                            Text("Slim 28pt").tag(TickerDensity.slim)
                            Text("Compact 34pt").tag(TickerDensity.compact)
                            Text("Editorial 44pt").tag(TickerDensity.editorial)
                        }
                        .pickerStyle(.segmented)
                        .labelsHidden()
                        .frame(width: 255)
                    }

                    hairline

                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text("Floating Width")
                                .font(MiniBoxTheme.fontRowTitle)
                            Spacer()
                            Text("\(Int(config.floatingWidthFraction * 100))% of screen")
                                .font(MiniBoxTheme.fontMonoCaption)
                                .foregroundStyle(.secondary)
                        }
                        Slider(
                            value: Binding(
                                get: { config.floatingWidthFraction },
                                set: { newVal in
                                    config.floatingWidthFraction = newVal
                                    onLayoutChanged()
                                }
                            ),
                            in: 0.35...0.98,
                            step: 0.01
                        )
                        .tint(TickerTheme.accent)
                    }

                    hairline

                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text("Corner Radius")
                                .font(MiniBoxTheme.fontRowTitle)
                            Spacer()
                            Text(config.cornerRadius < 1 ? "0 pt · Edge-to-Edge" : "\(Int(config.cornerRadius)) pt\(config.cornerRadius >= 18 ? " · Dynamic Pill" : "")")
                                .font(MiniBoxTheme.fontMonoCaption)
                                .foregroundStyle(.secondary)
                        }
                        Slider(value: $config.cornerRadius, in: 0...22, step: 1)
                            .tint(TickerTheme.accent)
                    }

                    hairline

                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text("Glass Opacity")
                                .font(MiniBoxTheme.fontRowTitle)
                            Spacer()
                            Text("\(Int(config.opacity * 100))%")
                                .font(MiniBoxTheme.fontMonoCaption)
                                .foregroundStyle(.secondary)
                        }
                        Slider(value: $config.opacity, in: 0.25...1.0, step: 0.05)
                            .tint(TickerTheme.accent)
                    }
                }
            }
        }
    }

    // MARK: - Tab 2: Design — Typography & Display

    private var typographyAndDisplaySection: some View {
        VStack(alignment: .leading, spacing: MiniBoxTheme.spaceSM) {
            MiniAppSectionHeader("Typography & Display")

            MiniAppSurface(cornerRadius: MiniBoxTheme.radiusMD, padding: 14, elevated: true) {
                VStack(alignment: .leading, spacing: 14) {
                    HStack(spacing: 12) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Font Style")
                                .font(MiniBoxTheme.fontRowTitle)
                            Text("Choose crisp Apple sans, terminal mono, or editorial serif.")
                                .font(MiniBoxTheme.fontRowSubtitle)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Picker("", selection: $config.fontStyle) {
                            ForEach(TickerFontStyle.allCases) { style in
                                Text(style.displayName).tag(style)
                            }
                        }
                        .pickerStyle(.segmented)
                        .labelsHidden()
                        .frame(width: 255)
                    }

                    hairline

                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text("Font Size")
                                .font(MiniBoxTheme.fontRowTitle)
                            Spacer()
                            Text(String(format: "%.1f pt", config.fontSize))
                                .font(MiniBoxTheme.fontMonoCaption)
                                .foregroundStyle(.secondary)
                        }
                        Slider(value: $config.fontSize, in: 10.5...16.5, step: 0.5)
                            .tint(TickerTheme.accent)
                    }

                    hairline

                    HStack(spacing: 24) {
                        Toggle("Show Source Badges", isOn: $config.showSourceBadges)
                            .toggleStyle(.switch)
                            .controlSize(.small)
                            .font(MiniBoxTheme.fontRowTitle)

                        Toggle("Show Timestamps", isOn: $config.showTimestamps)
                            .toggleStyle(.switch)
                            .controlSize(.small)
                            .font(MiniBoxTheme.fontRowTitle)

                        Spacer()
                    }
                }
            }
        }
    }

    // MARK: - Tab 2: Design — Motion & Reading Mode

    private var motionAndReadingSection: some View {
        VStack(alignment: .leading, spacing: MiniBoxTheme.spaceSM) {
            MiniAppSectionHeader("Motion & Reading Mode")

            MiniAppSurface(cornerRadius: MiniBoxTheme.radiusMD, padding: 14, elevated: true) {
                VStack(alignment: .leading, spacing: 14) {
                    HStack(spacing: 12) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("HUD View Mode")
                                .font(MiniBoxTheme.fontRowTitle)
                            Text("Alterne entre Billboard Strip, AI Inbox Stack interativo ou Calm Pill discreto.")
                                .font(MiniBoxTheme.fontRowSubtitle)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Picker("", selection: Binding(
                            get: { hudModeStore.viewMode },
                            set: { newMode in
                                onSelectViewMode(newMode)
                            }
                        )) {
                            ForEach(TickerHUDViewMode.allCases) { mode in
                                Text(mode.shortLabel).tag(mode)
                            }
                        }
                        .pickerStyle(.segmented)
                        .labelsHidden()
                        .frame(width: 340)
                    }

                    hairline

                    HStack(spacing: 12) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Display Mode")
                                .font(MiniBoxTheme.fontRowTitle)
                            Text("Continuous marquee scroll or distraction-free crossfade rotation.")
                                .font(MiniBoxTheme.fontRowSubtitle)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Picker("", selection: $config.displayMode) {
                            ForEach(TickerDisplayMode.allCases) { mode in
                                Text(mode.displayName).tag(mode)
                            }
                        }
                        .pickerStyle(.segmented)
                        .labelsHidden()
                        .frame(width: 340)
                    }

                    hairline

                    if config.displayMode == .scroll {
                        HStack(spacing: 12) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Direction")
                                    .font(MiniBoxTheme.fontRowTitle)
                                Text("Horizontal scroll direction across the HUD.")
                                    .font(MiniBoxTheme.fontRowSubtitle)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            Picker("", selection: $config.direction) {
                                ForEach(TickerDirection.allCases) { dir in
                                    Text(dir.displayName).tag(dir)
                                }
                            }
                            .pickerStyle(.segmented)
                            .labelsHidden()
                            .frame(width: 230)
                        }

                        hairline

                        HStack(spacing: 12) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Scroll Speed")
                                    .font(MiniBoxTheme.fontRowTitle)
                                Text("Marquee velocity (\(Int(config.speed.pointsPerSecond)) pt/s).")
                                    .font(MiniBoxTheme.fontMonoCaption)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            Picker("", selection: $config.speed) {
                                ForEach(TickerSpeed.allCases) { spd in
                                    Text(spd.displayName).tag(spd)
                                }
                            }
                            .pickerStyle(.segmented)
                            .labelsHidden()
                            .frame(width: 230)
                        }
                    } else {
                        VStack(alignment: .leading, spacing: 6) {
                            HStack {
                                Text("Calm Fade Interval")
                                    .font(MiniBoxTheme.fontRowTitle)
                                Spacer()
                                Text("\(Int(config.calmIntervalSeconds))s per headline")
                                    .font(MiniBoxTheme.fontMonoCaption)
                                    .foregroundStyle(.secondary)
                            }
                            Slider(value: $config.calmIntervalSeconds, in: 3...15, step: 1)
                                .tint(TickerTheme.accent)
                        }
                    }

                    hairline

                    Toggle("Pause motion while hovering pointer over HUD", isOn: $config.pauseOnHover)
                        .toggleStyle(.switch)
                        .controlSize(.small)
                        .font(MiniBoxTheme.fontRowTitle)

                    Toggle("Auto-show HUD on incoming MCP post", isOn: $config.autoShowOnIncoming)
                        .toggleStyle(.switch)
                        .controlSize(.small)
                        .font(MiniBoxTheme.fontRowTitle)

                    Toggle("Auto-dismiss Inspect Popover after responding to an AI card", isOn: $config.autoDismissInspectOnRespond)
                        .toggleStyle(.switch)
                        .controlSize(.small)
                        .font(MiniBoxTheme.fontRowTitle)
                }
            }
        }
    }

    // MARK: - Tab 3: Feeds — Starter Presets

    private var starterPresetsSection: some View {
        VStack(alignment: .leading, spacing: MiniBoxTheme.spaceSM) {
            MiniAppSectionHeader("1-Click Starter Feeds")

            LazyVGrid(
                columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)],
                spacing: 10
            ) {
                ForEach(TickerFeedSubscription.starterPresets) { preset in
                    let alreadyAdded = store.feeds.contains(where: {
                        $0.urlString.lowercased() == preset.urlString.lowercased()
                    })

                    MiniAppSurface(cornerRadius: MiniBoxTheme.radiusMD, padding: 12) {
                        HStack(spacing: 10) {
                            VStack(alignment: .leading, spacing: 3) {
                                HStack(spacing: 6) {
                                    Text(preset.name)
                                        .font(MiniBoxTheme.fontRowTitle)
                                    Text("#\(preset.channel)")
                                        .font(.system(size: 9.5, weight: .semibold, design: .monospaced))
                                        .foregroundStyle(TickerTheme.accent)
                                        .padding(.horizontal, 5.5)
                                        .padding(.vertical, 1)
                                        .background(Capsule().fill(TickerTheme.accent.opacity(0.13)))
                                }

                                Text(preset.urlString)
                                    .font(MiniBoxTheme.fontMonoCaption)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                            }

                            Spacer(minLength: 6)

                            if alreadyAdded {
                                HStack(spacing: 4) {
                                    Image(systemName: "checkmark.circle.fill")
                                        .font(.system(size: 11))
                                    Text("Added")
                                        .font(.system(size: 10.5, weight: .semibold))
                                }
                                .foregroundStyle(MiniBoxTheme.signalGreen)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 4)
                                .background(Capsule().fill(MiniBoxTheme.signalGreen.opacity(0.12)))
                            } else {
                                MiniAppActionButton(
                                    "+ Add",
                                    variant: .secondary,
                                    size: .compact
                                ) {
                                    let added = store.addFeed(preset)
                                    Task { @MainActor in
                                        await feedPoller.refreshFeed(added)
                                    }
                                    ToastHUD.shared.show(
                                        title: "Subscribed · \(added.name)",
                                        subtitle: "Fetching live items into #\(added.channel)…",
                                        symbolName: "dot.radiowaves.up.forward",
                                        accent: TickerTheme.accent
                                    )
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    // MARK: - Tab 3: Feeds — Custom Feed Form

    private var customFeedFormSection: some View {
        let canSubscribe = !draftFeedName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
            isValidFeedURL(draftFeedURL)

        return VStack(alignment: .leading, spacing: MiniBoxTheme.spaceSM) {
            MiniAppSectionHeader("Add Custom RSS / Atom Feed")

            MiniAppSurface(cornerRadius: MiniBoxTheme.radiusMD, padding: 14, elevated: true) {
                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 8) {
                        TextField("Feed Name (e.g. Tech News)", text: $draftFeedName)
                            .textFieldStyle(.roundedBorder)
                            .font(.system(size: 12))
                            .frame(width: 175)

                        TextField("https://example.com/feed.xml", text: $draftFeedURL)
                            .textFieldStyle(.roundedBorder)
                            .font(MiniBoxTheme.fontMonoCaption)
                            .onSubmit {
                                if canSubscribe { submitCustomFeed() }
                            }
                    }

                    HStack(spacing: 10) {
                        HStack(spacing: 4) {
                            Text("CHANNEL")
                                .font(.system(size: 9, weight: .semibold))
                                .foregroundStyle(.secondary)
                            TextField("news", text: $draftFeedChannel)
                                .textFieldStyle(.roundedBorder)
                                .font(.system(size: 11.5, design: .monospaced))
                                .frame(width: 110)
                        }

                        HStack(spacing: 5) {
                            Text("REFRESH")
                                .font(.system(size: 9, weight: .semibold))
                                .foregroundStyle(.secondary)
                            Picker("", selection: $draftFeedRefreshMinutes) {
                                Text("10m").tag(10)
                                Text("15m").tag(15)
                                Text("30m").tag(30)
                                Text("60m").tag(60)
                            }
                            .labelsHidden()
                            .frame(width: 78)
                        }

                        Spacer()

                        MiniAppActionButton(
                            "Subscribe & Fetch",
                            symbolName: "dot.radiowaves.up.forward",
                            variant: .primary,
                            size: .compact,
                            isDisabled: !canSubscribe
                        ) {
                            submitCustomFeed()
                        }
                    }
                }
            }
        }
    }

    // MARK: - Tab 3: Feeds — Subscribed Feeds List

    private var subscribedFeedsSection: some View {
        VStack(alignment: .leading, spacing: MiniBoxTheme.spaceSM) {
            MiniAppSectionHeader("Subscribed Feeds", count: store.feeds.count) {
                HStack(spacing: 8) {
                    if let lastRefresh = feedPoller.lastRefreshAt {
                        Text("Updated \(shortRelativeAge(from: lastRefresh))")
                            .font(MiniBoxTheme.fontMonoCaption)
                            .foregroundStyle(.secondary)
                    }

                    if feedPoller.isRefreshing {
                        HStack(spacing: 5) {
                            ProgressView()
                                .controlSize(.small)
                            Text("Refreshing…")
                                .font(.system(size: 11, weight: .medium))
                                .foregroundStyle(.secondary)
                        }
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(Capsule().fill(MiniBoxTheme.subtleFill))
                    } else {
                        MiniAppActionButton(
                            "Refresh All Feeds",
                            symbolName: "arrow.clockwise",
                            variant: .secondary,
                            size: .compact,
                            isDisabled: store.feeds.isEmpty
                        ) {
                            Task { @MainActor in
                                await feedPoller.refreshAllFeeds()
                            }
                        }
                    }
                }
            }

            if store.feeds.isEmpty {
                MiniAppSurface(cornerRadius: MiniBoxTheme.radiusMD, padding: 18) {
                    HStack(spacing: 12) {
                        Image(systemName: "newspaper")
                            .font(.system(size: 20, weight: .light))
                            .foregroundStyle(TickerTheme.accent.opacity(0.85))
                        VStack(alignment: .leading, spacing: 3) {
                            Text("No RSS or Atom feeds subscribed yet")
                                .font(MiniBoxTheme.fontRowTitle)
                            Text("Pick a 1-click starter preset above or paste any RSS / Atom URL to stream live headlines into your HUD.")
                                .font(MiniBoxTheme.fontRowSubtitle)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                    }
                }
            } else {
                VStack(spacing: 8) {
                    ForEach(store.feeds) { feed in
                        subscribedFeedRow(feed)
                    }
                }
            }
        }
    }

    private func subscribedFeedRow(_ feed: TickerFeedSubscription) -> some View {
        MiniAppSurface(cornerRadius: MiniBoxTheme.radiusMD, padding: 12) {
            HStack(spacing: 10) {
                Toggle("", isOn: Binding(
                    get: { feed.isEnabled },
                    set: { _ in store.toggleFeed(id: feed.id) }
                ))
                .toggleStyle(.switch)
                .controlSize(.small)
                .labelsHidden()

                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Text(feed.name)
                            .font(MiniBoxTheme.fontRowTitle)
                            .foregroundStyle(feed.isEnabled ? .primary : .secondary)

                        Text("#\(feed.channel)")
                            .font(.system(size: 9.5, weight: .semibold, design: .monospaced))
                            .foregroundStyle(TickerTheme.accent)
                            .padding(.horizontal, 5.5)
                            .padding(.vertical, 1)
                            .background(Capsule().fill(TickerTheme.accent.opacity(0.13)))

                        Text("every \(feed.refreshMinutes)m")
                            .font(MiniBoxTheme.fontMonoCaption)
                            .foregroundStyle(.tertiary)
                    }

                    Text(feed.urlString)
                        .font(MiniBoxTheme.fontMonoCaption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)

                    if let error = feed.lastError, !error.isEmpty {
                        HStack(spacing: 4) {
                            Image(systemName: "exclamationmark.triangle.fill")
                                .font(.system(size: 9.5))
                            Text(error)
                                .font(.system(size: 10.5, weight: .medium))
                                .lineLimit(1)
                        }
                        .foregroundStyle(MiniBoxTheme.signalRed)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Capsule().fill(MiniBoxTheme.signalRed.opacity(0.12)))
                    } else if let fetched = feed.lastFetchedAt {
                        HStack(spacing: 5) {
                            Circle()
                                .fill(MiniBoxTheme.signalGreen)
                                .frame(width: 5.5, height: 5.5)
                            Text("\(feed.lastItemCount) items · fetched \(shortRelativeAge(from: fetched))")
                                .font(MiniBoxTheme.fontMonoCaption)
                                .foregroundStyle(.secondary)
                        }
                    } else {
                        Text("Waiting for first fetch…")
                            .font(MiniBoxTheme.fontMonoCaption)
                            .foregroundStyle(.tertiary)
                    }
                }

                Spacer(minLength: 6)

                HStack(spacing: 4) {
                    MiniAppIconButton(
                        symbolName: "arrow.clockwise",
                        help: "Refresh \(feed.name) now",
                        size: 24,
                        isDisabled: feedPoller.isRefreshing
                    ) {
                        Task { @MainActor in
                            await feedPoller.refreshFeed(feed)
                        }
                    }

                    MiniAppIconButton(
                        symbolName: "trash",
                        help: "Remove feed",
                        size: 24,
                        tint: MiniBoxTheme.signalRed
                    ) {
                        store.removeFeed(id: feed.id)
                    }
                }
            }
        }
    }

    // MARK: - Tab 3: Feeds — Channel Mute Controls

    private var channelMuteControlsSection: some View {
        VStack(alignment: .leading, spacing: MiniBoxTheme.spaceSM) {
            MiniAppSectionHeader("Channel Mute Controls", count: store.distinctChannels.count)

            if store.distinctChannels.isEmpty {
                MiniAppSurface(cornerRadius: MiniBoxTheme.radiusMD, padding: 14) {
                    Text("Channels appear here automatically when headlines or RSS feeds arrive.")
                        .font(MiniBoxTheme.fontRowSubtitle)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            } else {
                MiniAppSurface(cornerRadius: MiniBoxTheme.radiusMD, padding: 12) {
                    VStack(spacing: 8) {
                        ForEach(Array(store.distinctChannels.enumerated()), id: \.element) { idx, channel in
                            if idx > 0 {
                                hairline
                            }
                            let isMuted = config.isChannelMuted(channel)
                            HStack(spacing: 10) {
                                Image(systemName: isMuted ? "bell.slash.fill" : "number")
                                    .font(.system(size: 11, weight: .semibold))
                                    .foregroundStyle(isMuted ? MiniBoxTheme.signalAmber : TickerTheme.accent)
                                    .frame(width: 16)

                                Text("#\(channel)")
                                    .font(.system(size: 12, weight: .semibold, design: .monospaced))
                                    .foregroundStyle(isMuted ? .secondary : .primary)

                                Text("\(store.itemCount(inChannel: channel)) items")
                                    .font(MiniBoxTheme.fontMonoCaption)
                                    .foregroundStyle(.secondary)

                                Spacer()

                                Text(isMuted ? "Muted on HUD" : "Visible on HUD")
                                    .font(.system(size: 10.5, weight: .medium))
                                    .foregroundStyle(isMuted ? MiniBoxTheme.signalAmber : .secondary)

                                Toggle("", isOn: Binding(
                                    get: { !isMuted },
                                    set: { showOnHUD in
                                        config.setChannelMuted(channel, muted: !showOnHUD)
                                    }
                                ))
                                .toggleStyle(.switch)
                                .controlSize(.small)
                                .labelsHidden()
                            }
                        }
                    }
                }
            }
        }
    }

    // MARK: - Tab 4: AI Agents Instructions Studio

    @ViewBuilder
    private var agentsTabContent: some View {
        agentPresetsSection
        agentStandingInstructionsSection
        agentUrgencyRulesSection
        agentQuickTestSection
        agentInstructionPacksSection
        agentConnectedToolsSection
        agentLiveActivitySection
    }

    private var agentPresetsSection: some View {
        VStack(alignment: .leading, spacing: MiniBoxTheme.spaceSM) {
            MiniAppSectionHeader("Quick Presets") {
                Text(config.agentInstructions.preset.displayName)
                    .font(.system(size: 10, weight: .semibold, design: .monospaced))
                    .foregroundStyle(TickerTheme.accent)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 2.5)
                    .background(Capsule().fill(TickerTheme.accent.opacity(0.14)))
            }

            LazyVGrid(
                columns: [GridItem(.adaptive(minimum: 155, maximum: 280), spacing: 10)],
                spacing: 10
            ) {
                ForEach(TickerAgentPreset.quickPresets) { preset in
                    let isSelected = config.agentInstructions.preset == preset
                    Button {
                        withAnimation(MiniBoxTheme.hoverAnimation) {
                            config.agentInstructions = TickerAgentInstructions.preset(preset)
                        }
                        ToastHUD.shared.show(
                            title: "\(preset.displayName) Applied",
                            subtitle: "Live MCP instructions & copy packs updated",
                            symbolName: preset.symbolName,
                            accent: TickerTheme.accent
                        )
                    } label: {
                        MiniAppSurface(
                            cornerRadius: MiniBoxTheme.radiusMD,
                            padding: 12,
                            elevated: isSelected,
                            highlighted: isSelected
                        ) {
                            VStack(alignment: .leading, spacing: 6) {
                                HStack(spacing: 7) {
                                    Image(systemName: preset.symbolName)
                                        .font(.system(size: 12, weight: .semibold))
                                        .foregroundStyle(isSelected ? TickerTheme.accent : .secondary)
                                    Text(preset.displayName)
                                        .font(.system(size: 12, weight: .semibold))
                                        .foregroundStyle(.primary)
                                        .lineLimit(1)
                                    Spacer(minLength: 2)
                                    if isSelected {
                                        Image(systemName: "checkmark.circle.fill")
                                            .font(.system(size: 12))
                                            .foregroundStyle(TickerTheme.accent)
                                    }
                                }
                                Text(preset.subtitle)
                                    .font(.system(size: 10.5))
                                    .foregroundStyle(.secondary)
                                    .lineLimit(2)
                                    .fixedSize(horizontal: false, vertical: true)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                            }
                        }
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private var agentStandingInstructionsSection: some View {
        VStack(alignment: .leading, spacing: MiniBoxTheme.spaceSM) {
            MiniAppSectionHeader("Standing AI Instructions") {
                Button {
                    copyText(config.instructionsEndpointURL, toastTitle: "Live Instructions URL Copied")
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "link")
                            .font(.system(size: 9.5, weight: .semibold))
                        Text("GET /api/v1/instructions")
                            .font(MiniBoxTheme.fontMonoCaption)
                    }
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(Capsule().fill(MiniBoxTheme.subtleFill))
                    .overlay(Capsule().strokeBorder(MiniBoxTheme.hairline, lineWidth: 0.7))
                }
                .buttonStyle(.plain)
                .help("Copy live REST endpoint for standing rules")
            }

            MiniAppSurface(cornerRadius: MiniBoxTheme.radiusMD, padding: 14, elevated: true) {
                VStack(alignment: .leading, spacing: 12) {
                    Text("Saved automatically and served live via MCP tool `minibox_agent_instructions` and `GET /api/v1/instructions`.")
                        .font(MiniBoxTheme.fontRowSubtitle)
                        .foregroundStyle(.secondary)

                    instructionEditorField(
                        title: "What I want to hear about",
                        placeholder: "AI launches, build/deploy status, PR reviews needing approval, urgent blockers…",
                        text: customInstructionBinding(\.topicsOfInterest)
                    )

                    instructionEditorField(
                        title: "Urgency rules (Breaking vs Urgent vs Normal)",
                        placeholder: "Use priority='breaking' ONLY for incidents, failed builds, or blocked agents…",
                        text: customInstructionBinding(\.urgentCriteria)
                    )

                    HStack(alignment: .top, spacing: 12) {
                        instructionEditorField(
                            title: "Preferred Channels",
                            placeholder: "agents, deploy, alerts, ai-news, work",
                            text: customInstructionBinding(\.preferredChannels),
                            monospaced: true,
                            minLines: 1
                        )
                        .frame(maxWidth: 230)

                        instructionEditorField(
                            title: "Language & Tone",
                            placeholder: "Concise 1-line headline (<90 chars) in pt-BR or English, rich details…",
                            text: customInstructionBinding(\.languageAndStyle),
                            minLines: 2
                        )
                    }

                    instructionEditorField(
                        title: "Extra Rules",
                        placeholder: "Optional standing rules (e.g. quiet hours, always dismiss resolved alerts by dedupe_key…)",
                        text: customInstructionBinding(\.customNotes),
                        minLines: 2
                    )
                }
            }
        }
    }

    private func instructionEditorField(
        title: String,
        placeholder: String,
        text: Binding<String>,
        monospaced: Bool = false,
        minLines: Int = 2
    ) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.primary.opacity(0.88))

            TextField(placeholder, text: text, axis: .vertical)
                .textFieldStyle(.roundedBorder)
                .font(monospaced ? MiniBoxTheme.fontMonoCaption : .system(size: 12))
                .lineLimit(minLines...4)
        }
    }

    private func customInstructionBinding(_ keyPath: WritableKeyPath<TickerAgentInstructions, String>) -> Binding<String> {
        Binding(
            get: { config.agentInstructions[keyPath: keyPath] },
            set: { newValue in
                var copy = config.agentInstructions
                if copy[keyPath: keyPath] != newValue {
                    copy[keyPath: keyPath] = newValue
                    copy.preset = .custom
                    config.agentInstructions = copy
                }
            }
        )
    }

    // MARK: - Editable Urgency & Message-Type Rules Card

    private var agentUrgencyRulesSection: some View {
        VStack(alignment: .leading, spacing: MiniBoxTheme.spaceSM) {
            MiniAppSectionHeader("Regras de Urgência & Sons por Tipo", count: urgencyStore.rules.count) {
                HStack(spacing: 8) {
                    Toggle("Não Perturbe", isOn: $urgencyStore.dndEnabled)
                        .toggleStyle(.switch)
                        .controlSize(.small)
                        .font(.system(size: 11, weight: .medium))

                    MiniAppActionButton(
                        showNewRuleForm ? "Fechar" : "+ Nova Regra",
                        symbolName: showNewRuleForm ? "xmark" : "plus",
                        variant: .secondary,
                        size: .compact
                    ) {
                        withAnimation(MiniBoxTheme.hoverAnimation) {
                            showNewRuleForm.toggle()
                        }
                    }

                    MiniAppActionButton(
                        "Reset Defaults",
                        symbolName: "arrow.counterclockwise",
                        variant: .ghost,
                        size: .compact
                    ) {
                        urgencyStore.resetDefaults()
                        ToastHUD.shared.show(
                            title: "Regras Restauradas",
                            subtitle: "Padrões de urgência e sons restaurados",
                            symbolName: "arrow.counterclockwise",
                            accent: TickerTheme.accent
                        )
                    }
                }
            }

            if showNewRuleForm {
                newUrgencyRuleForm
                    .transition(.opacity.combined(with: .move(edge: .top)))
            }

            MiniAppSurface(cornerRadius: MiniBoxTheme.radiusMD, padding: 12, elevated: true) {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Regras mais específicas (Template / Tipo / Canal) têm precedência sobre Prioridade. Ative Não Perturbe acima ou no sino do HUD para silenciar tudo.")
                        .font(MiniBoxTheme.fontRowSubtitle)
                        .foregroundStyle(.secondary)

                    ForEach(Array(urgencyStore.rules.enumerated()), id: \.element.id) { idx, rule in
                        if idx > 0 {
                            hairline
                        }
                        urgencyRuleRow(rule)
                    }
                }
            }
        }
    }

    private var newUrgencyRuleForm: some View {
        let canAdd = !draftRuleName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && !draftRuleMatchValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty

        return MiniAppSurface(cornerRadius: MiniBoxTheme.radiusMD, padding: 12, elevated: true, highlighted: true) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 8) {
                    TextField("Nome da regra (ex: Deploys Críticos)", text: $draftRuleName)
                        .textFieldStyle(.roundedBorder)
                        .font(.system(size: 12))

                    Picker("", selection: $draftRuleMatchKind) {
                        ForEach(TickerUrgencyMatchKind.allCases) { kind in
                            Text(kind.displayName).tag(kind)
                        }
                    }
                    .labelsHidden()
                    .frame(width: 112)

                    TextField(draftRuleMatchKind.placeholder, text: $draftRuleMatchValue)
                        .textFieldStyle(.roundedBorder)
                        .font(MiniBoxTheme.fontMonoCaption)
                }

                HStack(spacing: 12) {
                    HStack(spacing: 6) {
                        Text("SOM")
                            .font(.system(size: 9.5, weight: .bold))
                            .foregroundStyle(.secondary)
                        Picker("", selection: $draftRuleSound) {
                            ForEach(TickerSoundChoice.allCases) { choice in
                                Text(choice.displayName).tag(choice)
                            }
                        }
                        .labelsHidden()
                        .frame(width: 118)

                        MiniAppIconButton(
                            symbolName: "play.fill",
                            help: "Testar som",
                            size: 22,
                            tint: TickerTheme.accent,
                            isDisabled: draftRuleSound == .none
                        ) {
                            urgencyStore.playSound(draftRuleSound)
                        }
                    }

                    Toggle("Wake HUD", isOn: $draftRuleWakeHUD)
                        .toggleStyle(.checkbox)
                        .font(.system(size: 11.5))

                    Toggle("Focus", isOn: $draftRulePromoteToFocus)
                        .toggleStyle(.checkbox)
                        .font(.system(size: 11.5))

                    Spacer(minLength: 4)

                    MiniAppActionButton(
                        "Adicionar Regra",
                        symbolName: "checkmark",
                        variant: .primary,
                        size: .compact,
                        isDisabled: !canAdd
                    ) {
                        let created = TickerUrgencyRule(
                            name: draftRuleName,
                            matchKind: draftRuleMatchKind,
                            matchValue: draftRuleMatchValue,
                            sound: draftRuleSound,
                            wakeHUD: draftRuleWakeHUD,
                            promoteToFocus: draftRulePromoteToFocus,
                            isEnabled: true
                        )
                        urgencyStore.addRule(created)
                        draftRuleName = ""
                        draftRuleMatchValue = ""
                        showNewRuleForm = false
                        ToastHUD.shared.show(
                            title: "Regra Adicionada · \(created.name)",
                            subtitle: "\(created.matchKind.displayName): \(created.matchValue)",
                            symbolName: "bell.badge.fill",
                            accent: MiniBoxTheme.signalGreen
                        )
                    }
                }
            }
        }
    }

    private func urgencyRuleRow(_ rule: TickerUrgencyRule) -> some View {
        HStack(spacing: 10) {
            Toggle("", isOn: Binding(
                get: { rule.isEnabled },
                set: { newVal in
                    var updated = rule
                    updated.isEnabled = newVal
                    urgencyStore.updateRule(updated)
                }
            ))
            .toggleStyle(.switch)
            .controlSize(.small)
            .labelsHidden()

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(rule.name)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(rule.isEnabled ? .primary : .secondary)
                        .lineLimit(1)

                    Text("\(rule.matchKind.displayName): \(rule.matchValue)")
                        .font(.system(size: 9.5, weight: .semibold, design: .monospaced))
                        .foregroundStyle(TickerTheme.accent)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 1.5)
                        .background(Capsule().fill(TickerTheme.accent.opacity(0.12)))
                        .lineLimit(1)
                }
            }
            .frame(minWidth: 160, alignment: .leading)

            Spacer(minLength: 6)

            Picker("", selection: Binding(
                get: { rule.sound },
                set: { newSound in
                    var updated = rule
                    updated.sound = newSound
                    urgencyStore.updateRule(updated)
                }
            )) {
                ForEach(TickerSoundChoice.allCases) { choice in
                    Text(choice.displayName).tag(choice)
                }
            }
            .labelsHidden()
            .frame(width: 108)

            Button {
                urgencyStore.playSound(rule.sound)
            } label: {
                HStack(spacing: 3) {
                    Text("Testar")
                        .font(.system(size: 10, weight: .semibold))
                    Image(systemName: "play.fill")
                        .font(.system(size: 8.5, weight: .bold))
                }
                .foregroundStyle(rule.sound == .none ? Color.secondary.opacity(0.5) : TickerTheme.accent)
                .padding(.horizontal, 7)
                .padding(.vertical, 3.5)
                .background(Capsule().fill(MiniBoxTheme.subtleFill))
            }
            .buttonStyle(.plain)
            .disabled(rule.sound == .none)
            .help("Tocar som '\(rule.sound.displayName)'")

            Toggle("Wake", isOn: Binding(
                get: { rule.wakeHUD },
                set: { newVal in
                    var updated = rule
                    updated.wakeHUD = newVal
                    urgencyStore.updateRule(updated)
                }
            ))
            .toggleStyle(.checkbox)
            .font(.system(size: 10.5, weight: .medium))

            Toggle("Focus", isOn: Binding(
                get: { rule.promoteToFocus },
                set: { newVal in
                    var updated = rule
                    updated.promoteToFocus = newVal
                    urgencyStore.updateRule(updated)
                }
            ))
            .toggleStyle(.checkbox)
            .font(.system(size: 10.5, weight: .medium))

            MiniAppIconButton(
                symbolName: "trash",
                help: "Remover regra",
                size: 22,
                tint: MiniBoxTheme.signalRed
            ) {
                urgencyStore.deleteRule(id: rule.id)
            }
        }
        .opacity(rule.isEnabled ? 1.0 : 0.62)
    }

    private var agentQuickTestSection: some View {
        VStack(alignment: .leading, spacing: MiniBoxTheme.spaceSM) {
            MiniAppSectionHeader("Interactive Quick Test") {
                Text("Preview each priority live on the Ticker HUD")
                    .font(MiniBoxTheme.fontRowSubtitle)
                    .foregroundStyle(.secondary)
            }

            MiniAppSurface(cornerRadius: MiniBoxTheme.radiusMD, padding: 12) {
                HStack(spacing: 8) {
                    MiniAppActionButton(
                        "Test Approval Card",
                        symbolName: "checkmark.shield.fill",
                        variant: .primary,
                        size: .compact,
                        accent: MiniBoxTheme.vermilion
                    ) {
                        let compiled = TickerTemplateCompiler.resolve(
                            templateID: "approval",
                            explicitBlocks: [
                                .callout(
                                    id: "deploy-callout",
                                    tone: .warning,
                                    title: "Deploy Production v2.14.0",
                                    body: "Canary em 100% sem erros 5xx. Aguardando sua aprovação para liberar tráfego global."
                                ),
                                .keyValue(
                                    id: "deploy-kv",
                                    title: "Detalhes da Release",
                                    rows: [
                                        TickerKeyValueRow(label: "Branch", value: "main@9f2a4c1", badge: "CI OK"),
                                        TickerKeyValueRow(label: "Latência p99", value: "42ms (-18%)")
                                    ]
                                )
                            ]
                        )
                        let interaction = TickerInteractionState(
                            templateID: compiled.templateID,
                            provenance: "Local Studio · Deploy Agent",
                            ownerPrincipalID: "local",
                            expiresAt: Date().addingTimeInterval(1800),
                            actions: compiled.actions,
                            blocks: compiled.blocks,
                            input: compiled.input
                        )
                        store.post(
                            text: "Aprovação: liberar Deploy Production v2.14.0?",
                            details: "Clique para aprovar, segurar ou rejeitar diretamente pelo Ticker HUD ou Mission Control.",
                            source: "Deploy Agent",
                            channel: "deploys",
                            messageType: "approval",
                            priority: .breaking,
                            dedupeKey: "test-approval-card",
                            interaction: interaction
                        )
                        config.recordMCPActivity(
                            toolName: "studio_test_approval",
                            summary: "[approval] #deploys: Aprovação Deploy v2.14.0",
                            isError: false
                        )
                        if !config.isHUDVisible {
                            onToggleHUD()
                        }
                    }

                    MiniAppActionButton(
                        "Test Breaking Urgent",
                        symbolName: "exclamationmark.octagon.fill",
                        variant: .primary,
                        size: .compact,
                        accent: TickerTheme.breaking
                    ) {
                        postTestHeadline(
                            text: "Action needed: production deploy approval waiting",
                            details: "Canary #412 passed all smoke tests and is blocked waiting for your confirmation to roll out to 100%.",
                            source: "Deploy Agent",
                            channel: "alerts",
                            priority: .breaking,
                            dedupeKey: "test-breaking-alert"
                        )
                    }

                    MiniAppActionButton(
                        "Test Agent Update",
                        symbolName: "checkmark.seal.fill",
                        variant: .secondary,
                        size: .compact,
                        accent: TickerTheme.urgent
                    ) {
                        postTestHeadline(
                            text: "Claude Code finished MiniBox MCP Hub refactor (all tests green)",
                            details: "Updated TickerTool with unified MCP Hub bridging, live standing instructions, and 100% passing Swift Testing suite.",
                            source: "Claude Code",
                            channel: "agents",
                            priority: .urgent,
                            dedupeKey: "test-agent-update"
                        )
                    }

                    MiniAppActionButton(
                        "Test News Item",
                        symbolName: "newspaper.fill",
                        variant: .secondary,
                        size: .compact,
                        accent: TickerTheme.accent
                    ) {
                        postTestHeadline(
                            text: "AI Radar: Swift 6.2 & MCP Streamable HTTP adoption surges on macOS",
                            details: "Local-first desktop agent hubs are replacing fragmented CLI plugins with unified localhost MCP endpoints.",
                            source: "AI Radar",
                            channel: "ai-news",
                            priority: .normal,
                            dedupeKey: "test-news-item"
                        )
                    }

                    Spacer(minLength: 0)
                }
            }
        }
    }

    private var agentInstructionPacksSection: some View {
        let snapshot = currentPackSnapshot
        let activeContent = packContent(for: selectedPackKind, snapshot: snapshot)

        return VStack(alignment: .leading, spacing: MiniBoxTheme.spaceSM) {
            MiniAppSectionHeader("1-Click Copyable Agent Instruction Packs") {
                MiniAppActionButton(
                    "Copy \(selectedPackKind.shortTitle)",
                    symbolName: "doc.on.doc",
                    variant: .primary,
                    size: .compact
                ) {
                    copyText(activeContent, toastTitle: selectedPackKind.toastTitle)
                }
            }

            MiniAppSurface(cornerRadius: MiniBoxTheme.radiusMD, padding: 14, elevated: true) {
                VStack(alignment: .leading, spacing: 12) {
                    // Quick 1-click pack selector + instant copy strip
                    HStack(spacing: 6) {
                        ForEach(AgentPackKind.allCases) { kind in
                            let isSelected = selectedPackKind == kind
                            Button {
                                withAnimation(MiniBoxTheme.hoverAnimation) {
                                    selectedPackKind = kind
                                }
                            } label: {
                                HStack(spacing: 5) {
                                    Image(systemName: kind.symbolName)
                                        .font(.system(size: 10.5, weight: .semibold))
                                    Text(kind.shortTitle)
                                        .font(.system(size: 11.5, weight: isSelected ? .semibold : .medium))
                                        .lineLimit(1)
                                }
                                .foregroundStyle(isSelected ? .white : .primary.opacity(0.84))
                                .padding(.horizontal, 10)
                                .padding(.vertical, 5.5)
                                .background(
                                    RoundedRectangle(cornerRadius: MiniBoxTheme.radiusSM - 1, style: .continuous)
                                        .fill(isSelected ? TickerTheme.accent : MiniBoxTheme.subtleFill)
                                )
                                .overlay(
                                    RoundedRectangle(cornerRadius: MiniBoxTheme.radiusSM - 1, style: .continuous)
                                        .strokeBorder(isSelected ? Color.white.opacity(0.2) : MiniBoxTheme.hairline, lineWidth: 0.75)
                                )
                            }
                            .buttonStyle(.plain)
                        }

                        Spacer(minLength: 0)
                    }

                    // Live formatted preview
                    ScrollView {
                        Text(activeContent)
                            .font(MiniBoxTheme.fontMonoCaption)
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(11)
                    }
                    .frame(minHeight: 140, maxHeight: 230)
                    .background(
                        RoundedRectangle(cornerRadius: MiniBoxTheme.radiusSM, style: .continuous)
                            .fill(MiniBoxTheme.subtleFill)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: MiniBoxTheme.radiusSM, style: .continuous)
                            .strokeBorder(MiniBoxTheme.hairline, lineWidth: 0.7)
                    )

                    // Direct 1-click copy buttons for every pack
                    HStack(spacing: 6) {
                        Text("Quick Copy:")
                            .font(.system(size: 10.5, weight: .semibold))
                            .foregroundStyle(.secondary)

                        ForEach(AgentPackKind.allCases) { kind in
                            MiniAppActionButton(
                                kind.shortTitle,
                                symbolName: "doc.on.doc",
                                variant: .ghost,
                                size: .compact
                            ) {
                                copyText(packContent(for: kind, snapshot: snapshot), toastTitle: kind.toastTitle)
                            }
                        }

                        Spacer(minLength: 0)
                    }
                }
            }
        }
    }

    private func packContent(for kind: AgentPackKind, snapshot: TickerInstructionPackSnapshot) -> String {
        switch kind {
        case .claudeMD:
            return TickerInstructionPackBuilder.claudeMarkdownSnippet(snapshot: snapshot)
        case .universalPrompt:
            return TickerInstructionPackBuilder.universalSystemPrompt(snapshot: snapshot)
        case .curlUrgent:
            return TickerInstructionPackBuilder.curlUrgentExample(snapshot: snapshot)
        case .mcpConfig:
            return TickerInstructionPackBuilder.mcpConfigJSON(snapshot: snapshot)
        }
    }

    private var agentConnectedToolsSection: some View {
        let tools = allHubTools
        return VStack(alignment: .leading, spacing: MiniBoxTheme.spaceSM) {
            MiniAppSectionHeader("Connected MiniBox MCP Hub Tools", count: tools.count) {
                Text(config.mcpEndpointURL)
                    .font(MiniBoxTheme.fontMonoCaption)
                    .foregroundStyle(.secondary)
            }

            MiniAppSurface(cornerRadius: MiniBoxTheme.radiusMD, padding: 12) {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(Array(tools.enumerated()), id: \.element.id) { idx, tool in
                        if idx > 0 {
                            hairline
                        }
                        hubToolRow(tool)
                    }
                }
            }
        }
    }

    private var agentLiveActivitySection: some View {
        VStack(alignment: .leading, spacing: MiniBoxTheme.spaceSM) {
            MiniAppSectionHeader("Live Incoming Agent Activity", count: config.recentMCPActivity.count) {
                if !config.recentMCPActivity.isEmpty {
                    MiniAppActionButton("Clear Log", symbolName: "trash", variant: .ghost, size: .compact) {
                        config.clearMCPActivity()
                    }
                }
            }

            if config.recentMCPActivity.isEmpty {
                MiniAppSurface(cornerRadius: MiniBoxTheme.radiusMD, padding: 14) {
                    HStack(spacing: 10) {
                        Image(systemName: "waveform.path.ecg")
                            .font(.system(size: 16))
                            .foregroundStyle(TickerTheme.accent.opacity(0.8))
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Waiting for agent tool calls")
                                .font(MiniBoxTheme.fontRowTitle)
                            Text("The last 25 calls to \(config.mcpEndpointURL) (Ticker, Prism, Digest, SnapShot, and /api/v1/instructions) appear here live.")
                                .font(MiniBoxTheme.fontRowSubtitle)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                    }
                }
            } else {
                MiniAppSurface(cornerRadius: MiniBoxTheme.radiusMD, padding: 12) {
                    VStack(spacing: 8) {
                        ForEach(Array(config.recentMCPActivity.enumerated()), id: \.element.id) { idx, entry in
                            if idx > 0 {
                                hairline
                            }
                            HStack(alignment: .center, spacing: 10) {
                                Circle()
                                    .fill(entry.isError ? MiniBoxTheme.signalRed : MiniBoxTheme.signalGreen)
                                    .frame(width: 6.5, height: 6.5)

                                Text(entry.toolName)
                                    .font(.system(size: 11, weight: .semibold, design: .monospaced))
                                    .foregroundStyle(entry.isError ? MiniBoxTheme.signalRed : TickerTheme.accent)
                                    .frame(width: 178, alignment: .leading)
                                    .lineLimit(1)

                                Text(entry.summary)
                                    .font(MiniBoxTheme.fontRowSubtitle)
                                    .foregroundStyle(entry.isError ? MiniBoxTheme.signalRed : .primary.opacity(0.86))
                                    .lineLimit(1)
                                    .truncationMode(.tail)

                                Spacer(minLength: 6)

                                Text(shortRelativeAge(from: entry.timestamp))
                                    .font(MiniBoxTheme.fontMonoCaption)
                                    .foregroundStyle(.tertiary)
                            }
                        }
                    }
                }
            }
        }
    }

    private func hubToolRow(_ tool: TickerMCPToolSummary) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Text(tool.ownerAppID.uppercased())
                .font(.system(size: 9, weight: .bold, design: .monospaced))
                .foregroundStyle(ownerAccent(for: tool.ownerAppID))
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .background(Capsule().fill(ownerAccent(for: tool.ownerAppID).opacity(0.14)))
                .frame(width: 72, alignment: .leading)

            Text(tool.name)
                .font(.system(size: 11, weight: .semibold, design: .monospaced))
                .foregroundStyle(TickerTheme.accent)
                .frame(width: 176, alignment: .leading)

            Text(tool.description)
                .font(MiniBoxTheme.fontRowSubtitle)
                .foregroundStyle(.secondary)

            Spacer(minLength: 0)
        }
    }

    private func ownerAccent(for ownerAppID: String) -> Color {
        switch ownerAppID.lowercased() {
        case "ticker": return TickerTheme.accent
        case "prism": return Color(red: 0.44, green: 0.48, blue: 0.94)
        case "digest": return MiniBoxTheme.signalGreen
        case "snapshot": return MiniBoxTheme.vermilion
        default: return MiniBoxTheme.signalAmber
        }
    }

    private func postTestHeadline(
        text: String,
        details: String,
        source: String,
        channel: String,
        priority: TickerPriority,
        dedupeKey: String
    ) {
        store.post(
            text: text,
            details: details,
            source: source,
            channel: channel,
            priority: priority,
            dedupeKey: dedupeKey
        )
        config.recordMCPActivity(
            toolName: "studio_test",
            summary: "[\(priority.rawValue)] #\(channel): \(text)",
            isError: false
        )
        if !config.isHUDVisible {
            onToggleHUD()
        }
        ToastHUD.shared.show(
            title: "\(priority.displayName) Test Sent",
            subtitle: "#\(channel) · \(source)",
            symbolName: "dot.radiowaves.left.and.right",
            accent: priority.accentColor
        )
    }

    // MARK: - Tab 5: MCP Hub & Server

    private var mcpOverviewSection: some View {
        VStack(alignment: .leading, spacing: MiniBoxTheme.spaceSM) {
            MiniAppSectionHeader("Live MCP Board Server") {
                MiniAppActionButton(
                    server.status.isRunning ? "Restart Server" : "Start Server",
                    symbolName: "arrow.clockwise",
                    variant: .secondary,
                    size: .compact
                ) {
                    onRestartServer()
                }
            }

            MiniAppSurface(cornerRadius: MiniBoxTheme.radiusMD, padding: 14, elevated: true) {
                VStack(alignment: .leading, spacing: 12) {
                    HStack(spacing: 10) {
                        Image(systemName: server.status.isRunning ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                            .font(.system(size: 18))
                            .foregroundStyle(server.status.isRunning ? MiniBoxTheme.signalGreen : MiniBoxTheme.signalAmber)

                        VStack(alignment: .leading, spacing: 2) {
                            Text(server.status.summaryText)
                                .font(MiniBoxTheme.fontRowTitle)
                            Text("Streamable HTTP MCP (POST /mcp) + REST webhook (POST /api/items) — \(server.requestCount) total requests")
                                .font(MiniBoxTheme.fontMonoCaption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                    }

                    hairline

                    HStack(spacing: 14) {
                        Toggle("Allow External Network (0.0.0.0)", isOn: Binding(
                            get: { config.allowExternalBind },
                            set: { newVal in
                                config.allowExternalBind = newVal
                                onRestartServer()
                            }
                        ))
                        .toggleStyle(.switch)
                        .controlSize(.small)

                        Toggle("Require Bearer Token", isOn: $config.requireAuthToken)
                            .toggleStyle(.switch)
                            .controlSize(.small)

                        Spacer()
                    }

                    if config.requireAuthToken {
                        HStack(spacing: 8) {
                            Text("TOKEN")
                                .font(.system(size: 9.5, weight: .bold))
                                .foregroundStyle(.secondary)
                            Text(config.authToken)
                                .font(MiniBoxTheme.fontMonoCaption)
                                .textSelection(.enabled)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 4)
                                .background(RoundedRectangle(cornerRadius: 5).fill(MiniBoxTheme.subtleFill))
                            MiniAppActionButton("Copy", symbolName: "doc.on.doc", variant: .secondary, size: .compact) {
                                copyText(config.authToken, toastTitle: "Bearer Token Copied")
                            }
                            MiniAppActionButton("Rotate", symbolName: "arrow.triangle.2.circlepath", variant: .ghost, size: .compact) {
                                config.regenerateToken()
                            }
                        }
                    }
                }
            }
        }
    }

    // MARK: - Tailscale & Outro Laptop (T3 Code) Setup Card

    private var tailscaleServeCommand: String {
        "tailscale serve --bg https / http://127.0.0.1:\(config.mcpPort)"
    }

    private var tailscaleRemoteMCPJSON: String {
        let cleanedHost = tailscaleHostDraft
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "https://", with: "")
            .replacingOccurrences(of: "http://", with: "")
            .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        let host = cleanedHost.isEmpty ? "meu-mac.tailnet.ts.net" : cleanedHost
        // Never embed the legacy full-suite authToken in remote laptop configs;
        // use only a newly minted scoped principal token or an explicit placeholder.
        let token = newlyCreatedPrincipalToken?.rawToken ?? "<COLE_SEU_SCOPED_TOKEN_AQUI>"
        return """
        {
          "mcpServers": {
            "minibox-ticker-remote": {
              "type": "http",
              "url": "https://\(host)/mcp",
              "headers": {
                "Authorization": "Bearer \(token)"
              }
            }
          }
        }
        """
    }

    private var mcpTailscaleSetupSection: some View {
        VStack(alignment: .leading, spacing: MiniBoxTheme.spaceSM) {
            MiniAppSectionHeader("Tailscale & Outro Laptop (T3 Code)") {
                HStack(spacing: 6) {
                    MiniAppActionButton(
                        "Copiar Comando",
                        symbolName: "terminal.fill",
                        variant: .secondary,
                        size: .compact
                    ) {
                        copyText(tailscaleServeCommand, toastTitle: "Comando Tailscale Copiado")
                    }

                    MiniAppActionButton(
                        "Copiar MCP Remoto JSON",
                        symbolName: "doc.on.doc",
                        variant: .primary,
                        size: .compact
                    ) {
                        copyText(tailscaleRemoteMCPJSON, toastTitle: "MCP Remoto JSON Copiado")
                    }
                }
            }

            MiniAppSurface(cornerRadius: MiniBoxTheme.radiusMD, padding: 14, elevated: true) {
                VStack(alignment: .leading, spacing: 11) {
                    Text("Exponha o MiniBox MCP Hub com HTTPS automático via Tailscale Serve para que agentes rodando em outro laptop (T3 Code, Claude Code, Codex) enviem cards interativos direto para este Mac.")
                        .font(MiniBoxTheme.fontRowSubtitle)
                        .foregroundStyle(.secondary)

                    HStack(spacing: 8) {
                        Text("1. RODE NESTE MAC")
                            .font(.system(size: 9.5, weight: .bold, design: .monospaced))
                            .foregroundStyle(.secondary)
                        Spacer()
                        Button {
                            copyText(tailscaleServeCommand, toastTitle: "Comando Tailscale Copiado")
                        } label: {
                            Label("Copiar", systemImage: "doc.on.doc")
                                .font(.system(size: 10.5, weight: .semibold))
                                .foregroundStyle(TickerTheme.accent)
                        }
                        .buttonStyle(.plain)
                    }

                    Text(tailscaleServeCommand)
                        .font(MiniBoxTheme.fontMonoCaption)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(10)
                        .background(RoundedRectangle(cornerRadius: MiniBoxTheme.radiusSM).fill(MiniBoxTheme.subtleFill))

                    HStack(spacing: 8) {
                        Text("2. HOST TAILSCALE")
                            .font(.system(size: 9.5, weight: .bold, design: .monospaced))
                            .foregroundStyle(.secondary)
                        TextField("meu-mac.tailnet.ts.net", text: $tailscaleHostDraft)
                            .textFieldStyle(.roundedBorder)
                            .font(MiniBoxTheme.fontMonoCaption)
                    }

                    Text(tailscaleRemoteMCPJSON)
                        .font(MiniBoxTheme.fontMonoCaption)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(10)
                        .background(RoundedRectangle(cornerRadius: MiniBoxTheme.radiusSM).fill(MiniBoxTheme.subtleFill))
                }
            }
        }
    }

    // MARK: - Scoped Agent Tokens (Principals) Card

    private var mcpScopedPrincipalsSection: some View {
        let canCreate = !draftPrincipalName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty

        return VStack(alignment: .leading, spacing: MiniBoxTheme.spaceSM) {
            MiniAppSectionHeader("Scoped Agent Tokens (Principals)", count: principalStore.principals.count) {
                Text("Keychain-backed · mbtp_*")
                    .font(MiniBoxTheme.fontMonoCaption)
                    .foregroundStyle(.secondary)
            }

            MiniAppSurface(cornerRadius: MiniBoxTheme.radiusMD, padding: 14, elevated: true) {
                VStack(alignment: .leading, spacing: 12) {
                    Text("Crie tokens nomeados com escopo mínimo por agente ou laptop. O segredo completo aparece uma única vez e fica guardado no macOS Keychain.")
                        .font(MiniBoxTheme.fontRowSubtitle)
                        .foregroundStyle(.secondary)

                    HStack(spacing: 8) {
                        TextField("Nome do agente/laptop (ex: MacBook Trabalho T3)", text: $draftPrincipalName)
                            .textFieldStyle(.roundedBorder)
                            .font(.system(size: 12))

                        Picker("", selection: $draftPrincipalScope) {
                            ForEach(TickerPrincipalScope.allCases) { scope in
                                Text(scope.displayName).tag(scope)
                            }
                        }
                        .pickerStyle(.segmented)
                        .labelsHidden()
                        .frame(width: 248)

                        MiniAppActionButton(
                            "Criar Token",
                            symbolName: "key.fill",
                            variant: .primary,
                            size: .compact,
                            isDisabled: !canCreate
                        ) {
                            let created = principalStore.createPrincipal(
                                name: draftPrincipalName,
                                scope: draftPrincipalScope
                            )
                            newlyCreatedPrincipalToken = (name: created.record.name, rawToken: created.rawToken)
                            draftPrincipalName = ""
                            if !config.requireAuthToken {
                                config.requireAuthToken = true
                            }
                            ToastHUD.shared.show(
                                title: "Token Criado · \(created.record.name)",
                                subtitle: "Copie agora — exibido apenas uma vez",
                                symbolName: "key.fill",
                                accent: MiniBoxTheme.signalGreen
                            )
                        }
                    }

                    if let fresh = newlyCreatedPrincipalToken {
                        VStack(alignment: .leading, spacing: 7) {
                            HStack {
                                Image(systemName: "checkmark.seal.fill")
                                    .font(.system(size: 11.5))
                                    .foregroundStyle(MiniBoxTheme.signalGreen)
                                Text("Novo token para \(fresh.name) — copie agora (mostrado apenas 1 vez):")
                                    .font(.system(size: 11, weight: .semibold))
                                Spacer()
                                Button {
                                    newlyCreatedPrincipalToken = nil
                                } label: {
                                    Image(systemName: "xmark")
                                        .font(.system(size: 9.5, weight: .semibold))
                                        .foregroundStyle(.secondary)
                                }
                                .buttonStyle(.plain)
                            }

                            HStack(spacing: 8) {
                                Text(fresh.rawToken)
                                    .font(MiniBoxTheme.fontMonoCaption)
                                    .textSelection(.enabled)
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 5)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .background(RoundedRectangle(cornerRadius: 6).fill(MiniBoxTheme.subtleFill))

                                MiniAppActionButton(
                                    "Copiar Token",
                                    symbolName: "doc.on.doc",
                                    variant: .primary,
                                    size: .compact
                                ) {
                                    copyText(fresh.rawToken, toastTitle: "Scoped Token Copiado")
                                }
                            }
                        }
                        .padding(10)
                        .background(
                            RoundedRectangle(cornerRadius: MiniBoxTheme.radiusSM, style: .continuous)
                                .fill(MiniBoxTheme.signalGreen.opacity(0.09))
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: MiniBoxTheme.radiusSM, style: .continuous)
                                .strokeBorder(MiniBoxTheme.signalGreen.opacity(0.32), lineWidth: 0.8)
                        )
                    }

                    if principalStore.principals.isEmpty {
                        Text("Nenhum principal nomeado criado ainda. O token legado local continua disponível quando 'Require Bearer Token' estiver ativo.")
                            .font(MiniBoxTheme.fontRowSubtitle)
                            .foregroundStyle(.tertiary)
                    } else {
                        VStack(spacing: 8) {
                            ForEach(Array(principalStore.principals.enumerated()), id: \.element.id) { idx, record in
                                if idx > 0 {
                                    hairline
                                }
                                HStack(spacing: 10) {
                                    Image(systemName: "person.badge.key.fill")
                                        .font(.system(size: 12))
                                        .foregroundStyle(record.scope == .fullSuite ? MiniBoxTheme.signalAmber : TickerTheme.accent)

                                    VStack(alignment: .leading, spacing: 2) {
                                        HStack(spacing: 6) {
                                            Text(record.name)
                                                .font(.system(size: 12, weight: .semibold))
                                            Text(record.scope.displayName)
                                                .font(.system(size: 9.5, weight: .semibold))
                                                .foregroundStyle(record.scope == .fullSuite ? MiniBoxTheme.signalAmber : TickerTheme.accent)
                                                .padding(.horizontal, 6)
                                                .padding(.vertical, 1.5)
                                                .background(
                                                    Capsule().fill(
                                                        (record.scope == .fullSuite ? MiniBoxTheme.signalAmber : TickerTheme.accent)
                                                            .opacity(0.13)
                                                    )
                                                )
                                        }
                                        HStack(spacing: 8) {
                                            Text("\(record.tokenPrefix)…")
                                                .font(MiniBoxTheme.fontMonoCaption)
                                                .foregroundStyle(.secondary)
                                            Text("·")
                                                .foregroundStyle(.tertiary)
                                            if let lastUsed = record.lastUsedAt {
                                                Text("Último uso: \(shortRelativeAge(from: lastUsed))")
                                                    .font(MiniBoxTheme.fontMonoCaption)
                                                    .foregroundStyle(.secondary)
                                            } else {
                                                Text("Nunca usado")
                                                    .font(MiniBoxTheme.fontMonoCaption)
                                                    .foregroundStyle(.tertiary)
                                            }
                                        }
                                    }

                                    Spacer(minLength: 6)

                                    MiniAppActionButton(
                                        "Revogar",
                                        symbolName: "xmark.shield",
                                        variant: .ghost,
                                        size: .compact
                                    ) {
                                        principalStore.revokePrincipal(id: record.id)
                                        ToastHUD.shared.show(
                                            title: "Token Revogado",
                                            subtitle: record.name,
                                            symbolName: "xmark.shield.fill",
                                            accent: TickerTheme.breaking
                                        )
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    private var mcpConfigCopySection: some View {
        VStack(alignment: .leading, spacing: MiniBoxTheme.spaceSM) {
            MiniAppSectionHeader("Connect Claude Code, Codex, Cursor, T3 Code & External AIs") {
                HStack(spacing: 6) {
                    MiniAppActionButton("Copy MCP JSON", symbolName: "doc.on.doc", variant: .primary, size: .compact) {
                        copyText(config.mcpClientConfigJSON(), toastTitle: "MCP JSON Config Copied")
                    }
                    MiniAppActionButton("Copy curl", symbolName: "terminal", variant: .secondary, size: .compact) {
                        copyText(config.curlPostExample(), toastTitle: "curl Example Copied")
                    }
                }
            }

            MiniAppSurface(cornerRadius: MiniBoxTheme.radiusMD, padding: 14, elevated: true) {
                VStack(alignment: .leading, spacing: 10) {
                    Text(config.mcpClientConfigJSON())
                        .font(MiniBoxTheme.fontMonoCaption)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(10)
                        .background(RoundedRectangle(cornerRadius: MiniBoxTheme.radiusSM).fill(MiniBoxTheme.subtleFill))

                    Text("Webhook / curl test (supports details, channel & dedupe_key):")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(.secondary)

                    Text(config.curlPostExample())
                        .font(MiniBoxTheme.fontMonoCaption)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(10)
                        .background(RoundedRectangle(cornerRadius: MiniBoxTheme.radiusSM).fill(MiniBoxTheme.subtleFill))
                }
            }
        }
    }

    private var mcpToolsReferenceSection: some View {
        let tools = allHubTools
        return VStack(alignment: .leading, spacing: MiniBoxTheme.spaceSM) {
            MiniAppSectionHeader("Exposed MiniBox MCP Hub Tools", count: tools.count)

            MiniAppSurface(cornerRadius: MiniBoxTheme.radiusMD, padding: 12) {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(Array(tools.enumerated()), id: \.element.id) { idx, tool in
                        if idx > 0 {
                            hairline
                        }
                        hubToolRow(tool)
                    }
                }
            }
        }
    }

    // MARK: - Helpers

    private var hairline: some View {
        Rectangle()
            .fill(MiniBoxTheme.hairline)
            .frame(height: 1)
    }

    private func submitPost() {
        let trimmed = draftText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        let cleanedDetails = draftDetails.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanedChannel = TickerItem.normalizeChannel(draftChannel)
        store.post(
            text: trimmed,
            details: cleanedDetails.isEmpty ? nil : cleanedDetails,
            source: draftSource,
            channel: cleanedChannel,
            priority: draftPriority,
            urlString: draftURL.isEmpty ? nil : draftURL,
            ttlMinutes: draftTTLMinutes > 0 ? draftTTLMinutes : nil,
            pinned: draftPinned
        )
        draftText = ""
        draftDetails = ""
        draftURL = ""
        if !config.isHUDVisible {
            onToggleHUD()
        }
    }

    private func dismissItem(_ item: TickerItem) {
        let snapshot = item
        if selectedItemID == item.id {
            selectedItemID = nil
        }
        guard store.dismiss(id: item.id) else { return }
        ToastHUD.shared.show(
            title: "Headline removida · Ticker",
            subtitle: snapshot.text,
            symbolName: "xmark.circle.fill",
            accent: TickerTheme.accent,
            actionTitle: "Desfazer"
        ) {
            store.restoreItems([snapshot])
        }
    }

    private func clearReadItems() {
        let removed = store.items.filter(\.isRead)
        let count = store.clearRead()
        guard count > 0, !removed.isEmpty else { return }
        if let sel = selectedItemID, removed.contains(where: { $0.id == sel }) {
            selectedItemID = nil
        }
        ToastHUD.shared.show(
            title: count == 1 ? "1 item lido removido" : "\(count) itens lidos removidos",
            subtitle: "Ticker Board",
            symbolName: "checkmark.circle.fill",
            accent: TickerTheme.accent,
            actionTitle: "Desfazer"
        ) {
            store.restoreItems(removed)
        }
    }

    private func clearAllItems() {
        let removed = store.items
        let count = store.clear(keepPinned: false)
        guard count > 0, !removed.isEmpty else { return }
        selectedItemID = nil
        ToastHUD.shared.show(
            title: count == 1 ? "1 headline limpa" : "\(count) headlines limpas",
            subtitle: "Ticker Board",
            symbolName: "trash.fill",
            accent: TickerTheme.breaking,
            actionTitle: "Desfazer"
        ) {
            store.restoreItems(removed)
        }
    }

    private func installKeyMonitor() {
        removeKeyMonitor()
        guard NSApp != nil else { return }
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            handleKeyDown(event)
        }
    }

    private func removeKeyMonitor() {
        if let monitor = keyMonitor {
            NSEvent.removeMonitor(monitor)
            keyMonitor = nil
        }
    }

    private func handleKeyDown(_ event: NSEvent) -> NSEvent? {
        guard let hostWindow = windowBox.window, hostWindow.isKeyWindow else {
            return event
        }
        guard config.activeTab == .board else {
            return event
        }

        let mods = event.modifierFlags.intersection([.command, .shift, .option, .control])
        let keyCode = Int(event.keyCode)

        // Esc clears filter when non-empty
        if keyCode == kVK_Escape, mods.isEmpty {
            if !searchQuery.isEmpty {
                withAnimation(MiniBoxTheme.hoverAnimation) {
                    searchQuery = ""
                }
                return nil
            }
            if selectedChannelFilter != nil {
                selectedChannelFilter = nil
                return nil
            }
        }

        // ↑ / ↓ navigates visible headlines when not editing composer text fields
        if (keyCode == kVK_DownArrow || keyCode == kVK_UpArrow), mods.isEmpty {
            let isEditingOtherText = !isSearchFocused && (hostWindow.firstResponder is NSTextView)
            guard !isEditingOtherText else { return event }
            let items = filteredItems
            guard !items.isEmpty else { return event }
            stepSelection(in: items, delta: keyCode == kVK_DownArrow ? 1 : -1)
            return nil
        }

        // ⌘C copies selected (or top) headline when no inline text selection is active
        if keyCode == kVK_ANSI_C, mods == .command {
            if let textView = hostWindow.firstResponder as? NSTextView,
               textView.selectedRange().length > 0 {
                return event
            }
            let items = filteredItems
            let target = selectedItemID.flatMap { id in items.first(where: { $0.id == id }) } ?? items.first
            if let target {
                copyText(target.text, toastTitle: "Headline Copied")
                return nil
            }
        }

        return event
    }

    private func stepSelection(in items: [TickerItem], delta: Int) {
        guard !items.isEmpty else { return }
        if let currentID = selectedItemID,
           let currentIndex = items.firstIndex(where: { $0.id == currentID }) {
            let nextIndex = ((currentIndex + delta) % items.count + items.count) % items.count
            selectedItemID = items[nextIndex].id
        } else {
            selectedItemID = delta >= 0 ? items.first?.id : items.last?.id
        }
    }

    private func sendItemToDigest(_ item: TickerItem) {
        var parts: [String] = ["[\(item.source) · #\(item.channel)] \(item.text)"]
        if let details = item.details {
            parts.append(details)
        }
        if let urlStr = item.urlString {
            parts.append(urlStr)
        }
        let payload = TextDigestPayload(
            text: parts.joined(separator: "\n\n"),
            sourceName: "Ticker · \(item.source)"
        )
        if MiniBoxHandoff.shared.sendTextForDigest(payload) {
            ToastHUD.shared.show(
                title: "Sent to Digest",
                subtitle: item.text,
                symbolName: "text.book.closed.fill",
                accent: MiniBoxTheme.signalGreen
            )
        } else {
            ToastHUD.shared.show(
                title: "Digest Unavailable",
                subtitle: "Enable the Digest mini-app to queue headlines.",
                symbolName: "exclamationmark.triangle.fill",
                accent: MiniBoxTheme.signalAmber
            )
        }
    }

    private func isValidFeedURL(_ raw: String) -> Bool {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: trimmed),
              let scheme = url.scheme?.lowercased(),
              ["http", "https"].contains(scheme),
              url.host != nil else {
            return false
        }
        return true
    }

    private func submitCustomFeed() {
        let trimmedName = draftFeedName.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedURL = draftFeedURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedName.isEmpty, isValidFeedURL(trimmedURL) else { return }

        let subscription = TickerFeedSubscription(
            name: trimmedName,
            urlString: trimmedURL,
            channel: draftFeedChannel.isEmpty ? "news" : draftFeedChannel,
            refreshMinutes: draftFeedRefreshMinutes
        )
        let added = store.addFeed(subscription)
        draftFeedName = ""
        draftFeedURL = ""

        Task { @MainActor in
            await feedPoller.refreshFeed(added)
        }

        ToastHUD.shared.show(
            title: "Feed Subscribed",
            subtitle: "Fetching \(added.name) into #\(added.channel)…",
            symbolName: "dot.radiowaves.up.forward",
            accent: TickerTheme.accent
        )
    }

    private func shortRelativeAge(from date: Date) -> String {
        let seconds = max(0, Int(Date().timeIntervalSince(date)))
        if seconds < 45 { return "just now" }
        let mins = seconds / 60
        if mins < 60 { return "\(mins)m ago" }
        let hours = mins / 60
        if hours < 24 { return "\(hours)h ago" }
        return "\(hours / 24)d ago"
    }

    private func copyText(_ text: String, toastTitle: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        ToastHUD.shared.show(
            title: toastTitle,
            symbolName: "doc.on.clipboard.fill",
            accent: MiniBoxTheme.signalGreen
        )
    }
}

@MainActor
private final class TickerWeakWindowBox {
    weak var window: NSWindow?
}

private struct TickerWindowObserver: NSViewRepresentable {
    let box: TickerWeakWindowBox

    func makeNSView(context: Context) -> TickerWindowTrackingNSView {
        let view = TickerWindowTrackingNSView()
        view.box = box
        return view
    }

    func updateNSView(_ nsView: TickerWindowTrackingNSView, context: Context) {
        nsView.box = box
        if let window = nsView.window {
            box.window = window
        }
    }
}

private final class TickerWindowTrackingNSView: NSView {
    weak var box: TickerWeakWindowBox?

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        box?.window = window
    }
}
