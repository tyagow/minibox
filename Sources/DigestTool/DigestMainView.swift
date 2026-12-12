import AppKit
import Carbon.HIToolbox
import MiniBoxCore
import SwiftUI

@MainActor
public struct DigestMainView: View {
    @Bindable private var store: DigestStore
    @Bindable private var config: DigestConfigStore
    private let engine: DigestEngine
    private let embedded: Bool
    private let onDropClipboard: @MainActor () -> Void
    private let onDropText: (@MainActor (String, String) -> Void)?
    private let onProcessItem: @MainActor (UUID) -> Void
    private let onGenerateBriefing: @MainActor () -> Void
    private let onOpenInPrism: (@MainActor (DigestItem) -> Void)?
    private let onListenText: (@MainActor (String, String) -> Void)?

    @State private var selectedFilter: DigestQueueFilter = .all
    @State private var searchQuery = ""
    @State private var selectedItemID: UUID?
    @State private var localModelDetected: String?
    @State private var expandedRawItemIDs: Set<UUID> = []
    @State private var showQuickDropBox = false
    @State private var quickDropText = ""
    @State private var quickDropSource = "Manual Drop"
    @State private var keyMonitor: Any?
    @State private var windowBox = DigestWeakWindowBox()
    private enum Input { case search, text, source }
    @FocusState private var focusedInput: Input?
    @State private var revealedSourceID: UUID?

    public init(
        store: DigestStore = .shared,
        config: DigestConfigStore = .shared,
        engine: DigestEngine = .shared,
        embedded: Bool = false,
        onDropClipboard: @escaping @MainActor () -> Void,
        onDropText: (@MainActor (String, String) -> Void)? = nil,
        onProcessItem: @escaping @MainActor (UUID) -> Void,
        onGenerateBriefing: @escaping @MainActor () -> Void,
        onOpenInPrism: (@MainActor (DigestItem) -> Void)? = nil,
        onListenText: (@MainActor (String, String) -> Void)? = nil
    ) {
        self.store = store
        self.config = config
        self.engine = engine
        self.embedded = embedded
        self.onDropClipboard = onDropClipboard
        self.onDropText = onDropText
        self.onProcessItem = onProcessItem
        self.onGenerateBriefing = onGenerateBriefing
        self.onOpenInPrism = onOpenInPrism
        self.onListenText = onListenText
    }

    private var providerIsReady: Bool {
        let profile = config.aiProfile
        if profile.backend.isLocal {
            return localModelDetected != nil
        }
        if profile.backend.requiresAPIKey {
            return profile.resolvedAPIKey() != nil
        }
        return true
    }

    private var statusHelpText: String {
        let profile = config.aiProfile
        if profile.backend.isLocal {
            if let detected = localModelDetected {
                return "\(profile.backend.shortName) ready (\(detected))"
            }
            let fallbackSuffix = MiniBoxAIFallbackStore.shared.isEnabled
                ? " · Auto-fallback active"
                : ""
            return "\(profile.backend.shortName) offline at \(profile.resolvedEndpointURL)\(fallbackSuffix)"
        }
        if profile.backend.requiresAPIKey && profile.resolvedAPIKey() == nil {
            return "\(profile.backend.displayName) — add API key in Settings → AI Providers"
        }
        return "\(profile.badgeLabel)"
    }

    private var tabItems: [MiniAppTabItem<DigestTab>] {
        [
            MiniAppTabItem(
                .queue,
                title: DigestTab.queue.rawValue,
                symbolName: "tray.full.fill",
                badge: store.activeItems.isEmpty ? nil : "\(store.activeItems.count)"
            ),
            MiniAppTabItem(
                .briefing,
                title: DigestTab.briefing.rawValue,
                symbolName: "newspaper.fill",
                badge: store.latestBriefing != nil ? "Ready" : nil
            )
        ]
    }

    public var body: some View {
        Group {
            if embedded {
                VStack(spacing: 0) {
                    ZStack(alignment: .trailing) {
                        MiniAppTabBar(
                            selection: $store.activeTab,
                            items: tabItems,
                            accent: DigestAccent.emeraldTeal,
                            horizontalPadding: 24
                        )

                        HStack(spacing: 5) {
                            Text("Drop silently from any app")
                                .font(.system(size: 11))
                                .foregroundStyle(.secondary)
                            KeycapPill("⌘⇧D", compact: true, accent: DigestAccent.emeraldTeal)
                        }
                        .padding(.trailing, 24)
                    }

                    activeTabBody
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            } else {
                MiniAppStageContainer(
                    title: "Digest",
                    subtitle: "Silent AI reading queue & calm 1-page executive briefing from any app.",
                    symbolName: "tray.full.fill",
                    statusColor: providerIsReady ? MiniBoxTheme.signalGreen : MiniBoxTheme.signalAmber,
                    statusHelp: statusHelpText,
                    accent: DigestAccent.emeraldTeal,
                    density: .regular,
                    scrollable: false,
                    showsHeaderDivider: true
                ) {
                    HStack(spacing: 8) {
                        MiniAppActionButton(
                            "Drop Clipboard",
                            symbolName: "doc.on.clipboard",
                            variant: .secondary,
                            size: .compact
                        ) {
                            onDropClipboard()
                        }

                        MiniAppActionButton(
                            store.isGeneratingBriefing ? "Synthesizing…" : "Generate Briefing",
                            symbolName: "newspaper.fill",
                            variant: .primary,
                            size: .compact,
                            isDisabled: store.activeItems.isEmpty || store.isGeneratingBriefing
                        ) {
                            store.activeTab = .briefing
                            onGenerateBriefing()
                        }
                    }
                } content: {
                    VStack(spacing: 0) {
                        MiniAppTabBar(
                            selection: $store.activeTab,
                            items: tabItems,
                            accent: DigestAccent.emeraldTeal,
                            horizontalPadding: 24
                        )

                        activeTabBody
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                } footer: {
                    footerBar
                }
            }
        }
        .environment(\.miniAppAccent, DigestAccent.emeraldTeal)
        .background(keyboardShortcutsAnchor)
        .onAppear {
            installKeyMonitor()
        }
        .onDisappear {
            removeKeyMonitor()
        }
        .task(id: "\(config.aiProfile.backend.rawValue):\(config.aiProfile.resolvedEndpointURL)") {
            await probeLocalEngineIfNeeded()
        }
    }

    private var visibleQueueItems: [DigestItem] {
        if let revealedSourceID, let item = store.item(withID: revealedSourceID) {
            return [item]
        }
        return store.filteredItems(
            filter: selectedFilter,
            query: searchQuery,
            sortOrder: config.sortOrder
        )
    }

    private var keyboardShortcutsAnchor: some View {
        ZStack {
            DigestWindowObserver(box: windowBox)

            Button("") {
                store.activeTab = .queue
                focusedInput = .search
            }
            .keyboardShortcut("f", modifiers: .command)
            .opacity(0)
            .frame(width: 0, height: 0)
            .accessibilityHidden(true)
        }
    }

    @ViewBuilder
    private var activeTabBody: some View {
        switch store.activeTab {
        case .queue:
            queueTab
        case .briefing:
            briefingTab
        }
    }

    // MARK: - Queue Tab

    private var queueTab: some View {
        VStack(spacing: 0) {
            queueToolbar
                .padding(.horizontal, 24)
                .padding(.vertical, 12)

            if revealedSourceID != nil {
                HStack {
                    Text("Fonte do briefing fora dos filtros atuais")
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button("Voltar aos resultados") { revealedSourceID = nil }
                }
                .font(.caption)
                .padding(.horizontal, 24)
                .padding(.bottom, 8)
            }

            if showQuickDropBox, onDropText != nil {
                quickDropComposer
                    .padding(.horizontal, 24)
                    .padding(.bottom, 12)
            }

            Rectangle()
                .fill(MiniBoxTheme.hairline)
                .frame(height: 1)

            let trimmedQuery = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
            let visibleItems = visibleQueueItems
            if visibleItems.isEmpty {
                if trimmedQuery.isEmpty {
                    emptyQueueState
                } else {
                    emptySearchState
                }
            } else {
                ScrollViewReader { proxy in
                    ScrollView {
                        VStack(alignment: .leading, spacing: 20) {
                            if revealedSourceID == nil && selectedFilter == .all && trimmedQuery.isEmpty && config.sortOrder == .priority {
                                groupedQueueSections(for: visibleItems)
                            } else {
                                let sectionTitle: String = {
                                    if revealedSourceID != nil { return "Fonte do briefing" }
                                    if !trimmedQuery.isEmpty {
                                        return "Search · \(trimmedQuery)"
                                    }
                                    if selectedFilter == .all && config.sortOrder == .newest {
                                        return "Newest First"
                                    }
                                    return selectedFilter.rawValue
                                }()
                                VStack(alignment: .leading, spacing: 10) {
                                    MiniAppSectionHeader(
                                        sectionTitle,
                                        count: visibleItems.count
                                    ) {
                                        if revealedSourceID == nil && selectedFilter == .archived && trimmedQuery.isEmpty {
                                            MiniAppActionButton(
                                                "Clear Archived",
                                                symbolName: "trash",
                                                variant: .destructive,
                                                size: .compact
                                            ) {
                                                clearArchivedWithUndo()
                                            }
                                        }
                                    }

                                    ForEach(visibleItems) { item in
                                        itemCard(item)
                                            .id(item.id)
                                    }
                                }
                            }
                        }
                        .padding(.horizontal, 24)
                        .padding(.vertical, 18)
                    }
                    .onChange(of: selectedItemID, initial: true) { _, newID in
                        guard let newID else { return }
                        withAnimation(.easeOut(duration: 0.14)) {
                            proxy.scrollTo(newID, anchor: .center)
                        }
                    }
                }
            }
        }
        .onChange(of: searchQuery) { revealedSourceID = nil }
        .onChange(of: selectedFilter) { revealedSourceID = nil }
    }

    private var queueToolbar: some View {
        HStack(spacing: 10) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(DigestQueueFilter.allCases) { filter in
                        filterPill(filter)
                    }
                }
            }

            Spacer(minLength: 8)

            queueSearchField
            sortTogglePill

            if onDropText != nil {
                MiniAppActionButton(
                    showQuickDropBox ? "Hide Input" : "Paste Text",
                    symbolName: showQuickDropBox ? "chevron.up" : "plus.square.on.square",
                    variant: .secondary,
                    size: .compact
                ) {
                    withAnimation(.easeInOut(duration: 0.15)) {
                        showQuickDropBox.toggle()
                    }
                }
            }

            if embedded {
                MiniAppActionButton(
                    "Drop Clipboard",
                    symbolName: "doc.on.clipboard",
                    variant: .secondary,
                    size: .compact
                ) {
                    onDropClipboard()
                }

                MiniAppActionButton(
                    store.isGeneratingBriefing ? "Synthesizing…" : "Executive Briefing",
                    symbolName: "newspaper.fill",
                    variant: .primary,
                    size: .compact,
                    isDisabled: store.activeItems.isEmpty || store.isGeneratingBriefing
                ) {
                    store.activeTab = .briefing
                    onGenerateBriefing()
                }
            }
        }
    }

    private var quickDropComposer: some View {
        MiniAppSurface(cornerRadius: MiniBoxTheme.radiusMD, padding: 12, elevated: true) {
            VStack(alignment: .leading, spacing: 8) {
                TextEditor(text: $quickDropText)
                    .focused($focusedInput, equals: .text)
                    .font(.system(size: 12))
                    .scrollContentBackground(.hidden)
                    .padding(8)
                    .frame(minHeight: 74, maxHeight: 120)
                    .background(
                        RoundedRectangle(cornerRadius: MiniBoxTheme.radiusSM, style: .continuous)
                            .fill(MiniBoxTheme.subtleFill)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: MiniBoxTheme.radiusSM, style: .continuous)
                            .strokeBorder(MiniBoxTheme.hairline, lineWidth: 0.75)
                    )

                HStack(spacing: 8) {
                    TextField("Source (e.g. Slack, PR, Email)", text: $quickDropSource)
                        .focused($focusedInput, equals: .source)
                        .textFieldStyle(.roundedBorder)
                        .font(.system(size: 11.5))
                        .frame(width: 190)

                    Spacer()

                    MiniAppActionButton(
                        "Add to Digest Queue",
                        symbolName: "tray.and.arrow.down.fill",
                        variant: .primary,
                        size: .compact,
                        isDisabled: quickDropText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    ) {
                        let text = quickDropText.trimmingCharacters(in: .whitespacesAndNewlines)
                        let src = quickDropSource.trimmingCharacters(in: .whitespacesAndNewlines)
                        onDropText?(text, src.isEmpty ? "Manual Drop" : src)
                        quickDropText = ""
                        showQuickDropBox = false
                    }
                }
            }
        }
    }

    private var queueSearchField: some View {
        HStack(spacing: 5) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundStyle(.tertiary)

            TextField("Search queue", text: $searchQuery)
                .textFieldStyle(.plain)
                .font(.system(size: 11.5))
                .frame(width: 130)
                .focused($focusedInput, equals: .search)
                .onSubmit { focusedInput = nil }
                .onExitCommand {
                    if !searchQuery.isEmpty {
                        withAnimation(MiniBoxTheme.hoverAnimation) {
                            searchQuery = ""
                        }
                    } else {
                        focusedInput = nil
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
                .help("Clear search")
            }
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 4.5)
        .background(
            Capsule(style: .continuous)
                .fill(MiniBoxTheme.subtleFill)
        )
        .overlay(
            Capsule(style: .continuous)
                .strokeBorder(MiniBoxTheme.hairline, lineWidth: 0.8)
        )
    }

    private var sortTogglePill: some View {
        Button {
            withAnimation(MiniBoxTheme.hoverAnimation) {
                config.sortOrder = config.sortOrder == .priority ? .newest : .priority
            }
        } label: {
            HStack(spacing: 5) {
                Image(systemName: config.sortOrder.symbolName)
                    .font(.system(size: 9.5, weight: .semibold))

                Text(config.sortOrder.rawValue)
                    .font(.system(size: 11.5, weight: .medium))
            }
            .foregroundStyle(.secondary)
            .padding(.horizontal, 9.5)
            .padding(.vertical, 4.5)
            .background(
                Capsule(style: .continuous)
                    .fill(MiniBoxTheme.subtleFill)
            )
            .overlay(
                Capsule(style: .continuous)
                    .strokeBorder(MiniBoxTheme.hairline, lineWidth: 0.8)
            )
        }
        .buttonStyle(.plain)
        .help(config.sortOrder.helpText)
    }

    private func filterPill(_ filter: DigestQueueFilter) -> some View {
        let isSelected = selectedFilter == filter
        let count = store.count(for: filter)

        return Button {
            withAnimation(MiniBoxTheme.hoverAnimation) {
                selectedFilter = filter
            }
        } label: {
            HStack(spacing: 5) {
                if let dotColor = priorityColor(for: filter) {
                    Circle()
                        .fill(dotColor)
                        .frame(width: 6, height: 6)
                }

                Text(filter.rawValue)
                    .font(.system(size: 11.5, weight: isSelected ? .semibold : .medium))
                    .foregroundStyle(isSelected ? DigestAccent.emeraldTeal : .secondary)

                if count > 0 {
                    Text("\(count)")
                        .font(MiniBoxTheme.fontMonoCaption)
                        .foregroundStyle(isSelected ? DigestAccent.emeraldTeal : .secondary.opacity(0.8))
                }
            }
            .padding(.horizontal, 9.5)
            .padding(.vertical, 4.5)
            .background(
                Capsule(style: .continuous)
                    .fill(isSelected ? DigestAccent.emeraldTeal.opacity(0.13) : MiniBoxTheme.subtleFill)
            )
            .overlay(
                Capsule(style: .continuous)
                    .strokeBorder(
                        isSelected ? DigestAccent.emeraldTeal.opacity(0.45) : MiniBoxTheme.hairline,
                        lineWidth: 0.8
                    )
            )
        }
        .buttonStyle(.plain)
    }

    private func priorityColor(for filter: DigestQueueFilter) -> Color? {
        switch filter {
        case .actToday: return DigestPriority.actToday.color
        case .decide: return DigestPriority.decide.color
        case .fyi: return DigestPriority.fyi.color
        case .all, .archived: return nil
        }
    }

    @ViewBuilder
    private func groupedQueueSections(for items: [DigestItem]) -> some View {
        ForEach(DigestPriority.allCases) { priority in
            let sectionItems = items.filter { $0.priority == priority }
            if !sectionItems.isEmpty {
                VStack(alignment: .leading, spacing: 10) {
                    MiniAppSectionHeader(priority.displayName, count: sectionItems.count)
                    ForEach(sectionItems) { item in
                        itemCard(item)
                            .id(item.id)
                    }
                }
            }
        }
    }

    private func itemCard(_ item: DigestItem) -> some View {
        let isExpanded = expandedRawItemIDs.contains(item.id)
        let isSelected = selectedItemID == item.id
        let canPrism = onOpenInPrism != nil || MiniBoxHandoff.shared.canOpenInPrism
        let canListen = onListenText != nil || MiniBoxHandoff.shared.canListenAudioBrief

        return MiniAppSurface(
            cornerRadius: MiniBoxTheme.radiusMD,
            padding: 14,
            elevated: true,
            highlighted: isSelected || (item.priority == .actToday && !item.isArchived),
            accent: isSelected ? DigestAccent.emeraldTeal : (item.priority == .actToday ? DigestPriority.actToday.color : DigestAccent.emeraldTeal)
        ) {
            VStack(alignment: .leading, spacing: 10) {
                // Header row: priority dot, title, status, actions
                HStack(alignment: .top, spacing: 10) {
                    Circle()
                        .fill(item.priority.color)
                        .frame(width: 8, height: 8)
                        .padding(.top, 5)

                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 7) {
                            Text(item.displayTitle)
                                .font(.system(size: 13.5, weight: .semibold))
                                .textSelection(.enabled)
                                .lineLimit(2)

                            statusBadge(for: item)
                        }

                        HStack(spacing: 6) {
                            Text(item.priority.displayName.uppercased())
                                .font(.system(size: 9.5, weight: .bold, design: .monospaced))
                                .foregroundStyle(item.priority.color)

                            Text("·")
                                .foregroundStyle(.tertiary)

                            Text(item.sourceName)
                                .font(MiniBoxTheme.fontMonoCaption)
                                .foregroundStyle(.secondary)

                            Text("·")
                                .foregroundStyle(.tertiary)

                            Text("\(item.wordCount) words")
                                .font(MiniBoxTheme.fontMonoCaption)
                                .foregroundStyle(.secondary)

                            Text("·")
                                .foregroundStyle(.tertiary)

                            Text(item.createdAt, style: .relative)
                                .font(.system(size: 10.5))
                                .foregroundStyle(.tertiary)
                        }
                    }

                    Spacer(minLength: 8)

                    HStack(spacing: 5) {
                        if item.status == .failed || item.status == .queued {
                            MiniAppIconButton(
                                symbolName: "arrow.clockwise",
                                help: "Summarize with \(config.aiProfile.backend.shortName)",
                                size: 26,
                                tint: DigestAccent.emeraldTeal
                            ) {
                                onProcessItem(item.id)
                            }
                        }

                        if canPrism {
                            MiniAppIconButton(
                                symbolName: "diamond.fill",
                                help: "Open in Prism Card (chat, diagram, memory)",
                                size: 26,
                                tint: DigestAccent.prismIndigo
                            ) {
                                openInPrism(item)
                            }
                        }

                        if canListen {
                            MiniAppIconButton(
                                symbolName: "waveform",
                                help: "Listen as 30s Audio Brief",
                                size: 26,
                                tint: DigestAccent.audioAmber
                            ) {
                                listen(item)
                            }
                        }

                        MiniAppEntityShareMenu(
                            kind: .text,
                            excludingAppID: "digest",
                            compact: true
                        ) {
                            makeEntity(for: item)
                        }

                        if item.status == .ready {
                            MiniAppIconButton(
                                symbolName: "checkmark.bubble.fill",
                                help: quickCopyHelp(for: item),
                                size: 26,
                                tint: DigestAccent.emeraldTeal
                            ) {
                                copyQuickAction(for: item)
                            }
                        }

                        MiniAppIconButton(
                            symbolName: "doc.on.doc",
                            help: "Copy Summary",
                            size: 26
                        ) {
                            copyToClipboard(item.formattedMarkdown, label: item.displayTitle)
                        }

                        MiniAppIconButton(
                            symbolName: item.isArchived ? "tray.and.arrow.up" : "archivebox",
                            help: item.isArchived ? "Move Back to Queue" : "Archive",
                            size: 26
                        ) {
                            if item.isArchived {
                                store.unarchive(id: item.id)
                            } else {
                                archiveItemWithUndo(item)
                            }
                        }

                        MiniAppIconButton(
                            symbolName: "trash",
                            help: "Delete",
                            size: 26,
                            tint: MiniBoxTheme.signalRed
                        ) {
                            deleteItemWithUndo(item)
                        }
                    }
                }

                // TL;DR
                if !item.tldr.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    Text(item.tldr)
                        .font(.system(size: 12.5))
                        .foregroundStyle(.primary.opacity(0.92))
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                } else if item.status == .processing {
                    HStack(spacing: 8) {
                        ProgressView()
                            .controlSize(.small)
                        Text("Summarizing via \(config.aiProfile.backend.shortName)…")
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                    }
                }

                // Key bullet points
                if !item.keyPoints.isEmpty {
                    VStack(alignment: .leading, spacing: 4.5) {
                        ForEach(Array(item.keyPoints.enumerated()), id: \.offset) { _, point in
                            HStack(alignment: .top, spacing: 7) {
                                Text("•")
                                    .font(.system(size: 12, weight: .bold))
                                    .foregroundStyle(item.priority.color.opacity(0.85))
                                Text(point)
                                    .font(.system(size: 12))
                                    .foregroundStyle(.secondary)
                                    .textSelection(.enabled)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                    }
                    .padding(.leading, 4)
                }

                // Action Required callout
                if let action = item.actionRequired?.trimmingCharacters(in: .whitespacesAndNewlines),
                   !action.isEmpty {
                    HStack(alignment: .top, spacing: 7) {
                        Image(systemName: "arrow.right.circle.fill")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(item.priority.color)
                            .padding(.top, 1)
                        Text(action)
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(.primary)
                            .textSelection(.enabled)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 7)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(
                        RoundedRectangle(cornerRadius: MiniBoxTheme.radiusSM, style: .continuous)
                            .fill(item.priority.color.opacity(0.09))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: MiniBoxTheme.radiusSM, style: .continuous)
                            .strokeBorder(item.priority.color.opacity(0.24), lineWidth: 0.75)
                    )
                }

                // Failure banner
                if item.status == .failed, let errorMessage = item.errorMessage {
                    HStack(spacing: 8) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .font(.system(size: 11))
                            .foregroundStyle(MiniBoxTheme.signalAmber)
                        Text(errorMessage)
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                            .lineLimit(2)
                        Spacer()
                        MiniAppActionButton(
                            "Retry",
                            symbolName: "arrow.clockwise",
                            variant: .secondary,
                            size: .compact
                        ) {
                            onProcessItem(item.id)
                        }
                    }
                }

                // Collapsible original wall of text
                VStack(alignment: .leading, spacing: 6) {
                    Button {
                        toggleOriginal(item)
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: isExpanded ? "chevron.down" : "chevron.right")
                                .font(.system(size: 9.5, weight: .semibold))
                            Text(isExpanded ? "Hide original text" : "View original text")
                                .font(.system(size: 11, weight: .medium))
                        }
                        .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)

                    if isExpanded {
                        Text(item.rawText)
                            .font(.system(size: 11.5, design: .monospaced))
                            .foregroundStyle(.secondary)
                            .textSelection(.enabled)
                            .padding(10)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(
                                RoundedRectangle(cornerRadius: MiniBoxTheme.radiusSM, style: .continuous)
                                    .fill(MiniBoxTheme.subtleFill)
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: MiniBoxTheme.radiusSM, style: .continuous)
                                    .strokeBorder(MiniBoxTheme.hairline, lineWidth: 0.7)
                            )
                    }
                }
            }
        }
        .overlay(
            RoundedRectangle(cornerRadius: MiniBoxTheme.radiusMD, style: .continuous)
                .strokeBorder(
                    isSelected ? DigestAccent.emeraldTeal.opacity(0.62) : Color.clear,
                    lineWidth: 1.25
                )
        )
        .contentShape(RoundedRectangle(cornerRadius: MiniBoxTheme.radiusMD, style: .continuous))
        .onTapGesture {
            focusedInput = nil
            selectedItemID = item.id
        }
    }

    @ViewBuilder
    private func statusBadge(for item: DigestItem) -> some View {
        switch item.status {
        case .ready:
            EmptyView()
        case .queued:
            Text("Queued")
                .font(MiniBoxTheme.fontMonoCaption)
                .foregroundStyle(.secondary)
                .padding(.horizontal, 6)
                .padding(.vertical, 1.5)
                .background(Capsule().fill(MiniBoxTheme.subtleFill))
        case .processing:
            HStack(spacing: 4) {
                ProgressView()
                    .controlSize(.mini)
                Text("Summarizing")
                    .font(MiniBoxTheme.fontMonoCaption)
            }
            .foregroundStyle(DigestAccent.emeraldTeal)
            .padding(.horizontal, 6.5)
            .padding(.vertical, 1.5)
            .background(Capsule().fill(DigestAccent.emeraldTeal.opacity(0.12)))
        case .failed:
            Text("Failed")
                .font(MiniBoxTheme.fontMonoCaption)
                .foregroundStyle(MiniBoxTheme.signalAmber)
                .padding(.horizontal, 6)
                .padding(.vertical, 1.5)
                .background(Capsule().fill(MiniBoxTheme.signalAmber.opacity(0.14)))
        }
    }

    private var emptyQueueState: some View {
        VStack(spacing: 14) {
            Spacer()
            MiniAppSurface(cornerRadius: MiniBoxTheme.radiusLG, padding: 24, elevated: true) {
                VStack(spacing: 12) {
                    ZStack {
                        RoundedRectangle(cornerRadius: MiniBoxTheme.radiusMD, style: .continuous)
                            .fill(DigestAccent.emeraldTeal.opacity(0.12))
                            .frame(width: 48, height: 48)
                        Image(systemName: selectedFilter == .archived ? "archivebox" : "tray.full.fill")
                            .font(.system(size: 20, weight: .semibold))
                            .foregroundStyle(DigestAccent.emeraldTeal)
                    }

                    Text(selectedFilter == .archived ? "No archived items" : "Your Digest queue is calm")
                        .font(.system(size: 14.5, weight: .semibold))

                    if selectedFilter == .archived {
                        Text("Archived items you've finished reading will appear here.")
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                    } else {
                        HStack(spacing: 5) {
                            Text("Select any long AI response or thread and press")
                                .foregroundStyle(.secondary)
                            KeycapPill("⌘⇧D", compact: true, accent: DigestAccent.emeraldTeal)
                            Text("to queue silently.")
                                .foregroundStyle(.secondary)
                        }
                        .font(.system(size: 12))

                        MiniAppActionButton(
                            "Drop Clipboard Now",
                            symbolName: "doc.on.clipboard",
                            variant: .primary,
                            size: .compact
                        ) {
                            onDropClipboard()
                        }
                        .padding(.top, 4)
                    }
                }
                .frame(maxWidth: 440)
            }
            Spacer()
        }
        .padding(24)
    }

    private var emptySearchState: some View {
        VStack(spacing: 14) {
            Spacer()
            MiniAppSurface(cornerRadius: MiniBoxTheme.radiusLG, padding: 24, elevated: true) {
                VStack(spacing: 12) {
                    ZStack {
                        RoundedRectangle(cornerRadius: MiniBoxTheme.radiusMD, style: .continuous)
                            .fill(DigestAccent.emeraldTeal.opacity(0.12))
                            .frame(width: 48, height: 48)
                        Image(systemName: "magnifyingglass")
                            .font(.system(size: 20, weight: .semibold))
                            .foregroundStyle(DigestAccent.emeraldTeal)
                    }

                    Text("No matches for \"\(searchQuery.trimmingCharacters(in: .whitespacesAndNewlines))\"")
                        .font(.system(size: 14.5, weight: .semibold))
                        .lineLimit(2)
                        .multilineTextAlignment(.center)

                    Text("Try a shorter query, or clear the search to see the full queue.")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)

                    MiniAppActionButton(
                        "Clear Search",
                        symbolName: "xmark.circle.fill",
                        variant: .primary,
                        size: .compact
                    ) {
                        withAnimation(MiniBoxTheme.hoverAnimation) {
                            searchQuery = ""
                        }
                    }
                    .padding(.top, 4)
                }
                .frame(maxWidth: 440)
            }
            Spacer()
        }
        .padding(24)
    }

    // MARK: - Executive Briefing Tab

    private func revealSource(_ id: UUID) {
        guard store.item(withID: id) != nil else { return }
        focusedInput = nil
        revealedSourceID = nil
        if !visibleQueueItems.contains(where: { $0.id == id }) {
            revealedSourceID = id
        }
        selectedItemID = id
        store.activeTab = .queue
    }

    private var briefingTab: some View {
        let canListen = onListenText != nil || MiniBoxHandoff.shared.canListenAudioBrief

        return VStack(spacing: 0) {
            HStack(spacing: 10) {
                MiniAppSectionHeader(
                    "1-Page Executive Briefing",
                    count: store.activeItems.count
                )

                if let briefing = store.latestBriefing {
                    MiniAppEntityShareMenu(
                        kind: .text,
                        excludingAppID: "digest",
                        label: "Send To…",
                        compact: false
                    ) {
                        makeBriefingEntity(briefing)
                    }
                }

                if canListen {
                    MiniAppActionButton(
                        "Listen (Audio Brief)",
                        symbolName: "waveform",
                        variant: .secondary,
                        size: .compact,
                        isDisabled: store.latestBriefing == nil
                    ) {
                        if let briefing = store.latestBriefing {
                            if let onListenText {
                                onListenText(briefing.markdown, "Digest Executive Briefing")
                            } else {
                                _ = MiniBoxHandoff.shared.sendTextForAudioBrief(makeBriefingEntity(briefing))
                            }
                        }
                    }
                }

                MiniAppActionButton(
                    "Copy Markdown",
                    symbolName: "doc.on.doc",
                    variant: .secondary,
                    size: .compact,
                    isDisabled: store.latestBriefing == nil
                ) {
                    if let briefing = store.latestBriefing {
                        copyToClipboard(briefing.markdown, label: "Executive Briefing")
                    }
                }

                MiniAppActionButton(
                    store.isGeneratingBriefing ? "Synthesizing…" : "Refresh Briefing",
                    symbolName: "arrow.clockwise",
                    variant: .primary,
                    size: .compact,
                    isDisabled: store.activeItems.isEmpty || store.isGeneratingBriefing
                ) {
                    onGenerateBriefing()
                }
            }
            .padding(.horizontal, 24)
            .padding(.vertical, 12)

            Rectangle()
                .fill(MiniBoxTheme.hairline)
                .frame(height: 1)

            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    if let error = store.briefingError {
                        MiniAppSurface(cornerRadius: MiniBoxTheme.radiusMD, padding: 12) {
                            HStack(spacing: 8) {
                                Image(systemName: "exclamationmark.triangle.fill")
                                    .foregroundStyle(MiniBoxTheme.signalAmber)
                                Text(error)
                                    .font(.system(size: 12))
                                    .foregroundStyle(.secondary)
                                Spacer()
                            }
                        }
                    }

                    if store.isGeneratingBriefing {
                        MiniAppSurface(cornerRadius: MiniBoxTheme.radiusMD, padding: 22, elevated: true) {
                            HStack(spacing: 12) {
                                ProgressView()
                                    .controlSize(.small)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("Synthesizing calm executive briefing…")
                                        .font(.system(size: 13, weight: .semibold))
                                    Text("Reading \(store.activeItems.count) active item(s) via \(config.aiProfile.badgeLabel).")
                                        .font(.system(size: 11.5))
                                        .foregroundStyle(.secondary)
                                }
                                Spacer()
                            }
                        }
                    } else if let briefing = store.latestBriefing {
                        HStack(spacing: 8) {
                            Image(systemName: "clock")
                                .font(.system(size: 11))
                                .foregroundStyle(.secondary)
                            Text("Generated")
                                .foregroundStyle(.secondary)
                            Text(briefing.generatedAt, style: .relative)
                                .foregroundStyle(.secondary)
                            Text("·")
                                .foregroundStyle(.tertiary)
                            Text("Synthesized from \(briefing.itemCount) \(briefing.itemCount == 1 ? "item" : "items")")
                                .foregroundStyle(.secondary)
                            Spacer()
                        }
                        .font(MiniBoxTheme.fontMonoCaption)

                        if briefing.queueChanged(activeItems: store.activeItems) {
                            Button("Fila mudou desde este briefing · Atualizar", action: onGenerateBriefing)
                                .buttonStyle(.link)
                                .font(.caption)
                                .disabled(store.activeItems.isEmpty)
                        }

                        MiniAppSurface(cornerRadius: MiniBoxTheme.radiusMD, padding: 20, elevated: true) {
                            BriefingMarkdownView(briefing: briefing, store: store, reveal: revealSource)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    } else {
                        MiniAppSurface(cornerRadius: MiniBoxTheme.radiusLG, padding: 26, elevated: true) {
                            VStack(spacing: 12) {
                                Image(systemName: "newspaper.fill")
                                    .font(.system(size: 26, weight: .light))
                                    .foregroundStyle(DigestAccent.emeraldTeal)

                                Text("No briefing generated yet")
                                    .font(.system(size: 14.5, weight: .semibold))

                                Text("Batch your queued items into one calm 1-page briefing grouped by Act Today, Decisions Needed, and FYI.")
                                    .font(.system(size: 12))
                                    .foregroundStyle(.secondary)
                                    .multilineTextAlignment(.center)
                                    .frame(maxWidth: 400)

                                MiniAppActionButton(
                                    "Generate Executive Briefing",
                                    symbolName: "newspaper.fill",
                                    variant: .primary,
                                    isDisabled: store.activeItems.isEmpty
                                ) {
                                    onGenerateBriefing()
                                }
                                .padding(.top, 4)
                            }
                            .frame(maxWidth: .infinity)
                        }
                    }
                }
                .padding(24)
            }
        }
    }

    // MARK: - Footer

    private var footerBar: some View {
        HStack(spacing: 10) {
            Circle()
                .fill(providerIsReady ? MiniBoxTheme.signalGreen : MiniBoxTheme.signalAmber)
                .frame(width: 6.5, height: 6.5)

            Text(footerProviderLabel)
                .font(MiniBoxTheme.fontMonoCaption)
                .foregroundStyle(.secondary)

            Text("·")
                .foregroundStyle(.tertiary)

            let activeCount = store.activeItems.count
            let actCount = store.count(for: .actToday)
            Text("\(activeCount) queued\(actCount > 0 ? " · \(actCount) Act Today" : "")")
                .font(MiniBoxTheme.fontMonoCaption)
                .foregroundStyle(.secondary)

            if store.processingCount > 0 {
                HStack(spacing: 5) {
                    ProgressView().controlSize(.mini)
                    Text("Processing \(store.processingCount)…")
                        .font(MiniBoxTheme.fontMonoCaption)
                        .foregroundStyle(DigestAccent.emeraldTeal)
                }
            }

            Spacer()

            HStack(spacing: 5) {
                if store.activeTab == .queue {
                    Text("J/K Navigate · E Archive · ↵ Expand · P Prism · L Listen")
                        .lineLimit(1)
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                } else {
                    Text("Drop anywhere")
                        .font(.system(size: 11))
                        .foregroundStyle(.tertiary)
                    KeycapPill("⌘⇧D", compact: true, accent: DigestAccent.emeraldTeal)
                }
            }
        }
    }

    private var footerProviderLabel: String {
        let profile = config.aiProfile
        if profile.backend.isLocal {
            if localModelDetected != nil {
                return "\(profile.backend.shortName) Local · $0"
            }
            return MiniBoxAIFallbackStore.shared.isEnabled
                ? "\(profile.backend.shortName) offline · Auto-Fallback"
                : "\(profile.backend.shortName) offline"
        }
        return profile.badgeLabel
    }

    // MARK: - Entity Builders & Helpers

    private func makeEntity(for item: DigestItem) -> MiniBoxEntity {
        let body = item.status == .ready ? item.formattedMarkdown : item.rawText
        return MiniBoxEntity.text(
            body,
            title: item.displayTitle,
            details: item.status == .ready ? item.rawText : nil,
            sourceAppID: "digest",
            sourceName: "Digest · \(item.sourceName)"
        )
    }

    private func makeBriefingEntity(_ briefing: ExecutiveBriefing) -> MiniBoxEntity {
        MiniBoxEntity.text(
            briefing.markdown,
            title: "Digest Executive Briefing",
            details: "Synthesized from \(briefing.itemCount) item(s)",
            sourceAppID: "digest",
            sourceName: "Digest"
        )
    }

    private func probeLocalEngineIfNeeded() async {
        guard config.aiProfile.backend.isLocal else {
            localModelDetected = nil
            return
        }
        localModelDetected = await engine.probeSplashModel(endpointURL: config.aiProfile.resolvedEndpointURL)
    }

    private func quickCopyHelp(for item: DigestItem) -> String {
        if let action = item.actionRequired?.trimmingCharacters(in: .whitespacesAndNewlines), !action.isEmpty {
            return "Copy Action"
        }
        return "Copy TL;DR"
    }

    private func copyQuickAction(for item: DigestItem) {
        if let action = item.actionRequired?.trimmingCharacters(in: .whitespacesAndNewlines), !action.isEmpty {
            copyToClipboard(action, label: "Action · \(item.displayTitle)")
        } else {
            let trimmedTLDR = item.tldr.trimmingCharacters(in: .whitespacesAndNewlines)
            copyToClipboard(trimmedTLDR.isEmpty ? item.formattedMarkdown : trimmedTLDR, label: "TL;DR · \(item.displayTitle)")
        }
    }

    private func copyToClipboard(_ text: String, label: String) {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)
        ToastHUD.shared.show(
            title: "Copied to Clipboard",
            subtitle: label,
            symbolName: "doc.on.doc.fill",
            accent: DigestAccent.emeraldTeal
        )
    }

    // MARK: - Undo Actions & Keyboard Ergonomics

    private func openInPrism(_ item: DigestItem) {
        if let onOpenInPrism {
            onOpenInPrism(item)
        } else {
            _ = MiniBoxHandoff.shared.sendTextForPrism(makeEntity(for: item))
        }
    }

    private func listen(_ item: DigestItem) {
        if let onListenText {
            onListenText(item.formattedMarkdown, "Digest · \(item.sourceName)")
        } else {
            _ = MiniBoxHandoff.shared.sendTextForAudioBrief(makeEntity(for: item))
        }
    }

    private func toggleOriginal(_ item: DigestItem) {
        withAnimation(MiniBoxTheme.hoverAnimation) {
            expandedRawItemIDs.formSymmetricDifference([item.id])
        }
    }

    static func selectionAfterArchiving(_ id: UUID, in items: [DigestItem]) -> UUID? {
        guard let index = items.firstIndex(where: { $0.id == id }) else { return nil }
        if index + 1 < items.count { return items[index + 1].id }
        return index > 0 ? items[index - 1].id : nil
    }

    private func archiveItemWithUndo(_ item: DigestItem) {
        let snapshot = item
        if selectedItemID == item.id {
            selectedItemID = Self.selectionAfterArchiving(item.id, in: visibleQueueItems)
        }
        if revealedSourceID == item.id { revealedSourceID = nil }
        store.archive(id: item.id)
        ToastHUD.shared.show(
            title: "Arquivado · Digest",
            subtitle: snapshot.displayTitle,
            symbolName: "archivebox.fill",
            accent: DigestAccent.emeraldTeal,
            actionTitle: "Desfazer"
        ) {
            store.restoreItem(snapshot)
        }
    }

    private func deleteItemWithUndo(_ item: DigestItem) {
        let snapshot = item
        if selectedItemID == item.id {
            selectedItemID = nil
        }
        if revealedSourceID == item.id { revealedSourceID = nil }
        store.delete(id: item.id)
        ToastHUD.shared.show(
            title: "Removido · Digest",
            subtitle: snapshot.displayTitle,
            symbolName: "trash.fill",
            accent: MiniBoxTheme.signalRed,
            actionTitle: "Desfazer"
        ) {
            store.restoreItem(snapshot)
        }
    }

    private func clearArchivedWithUndo() {
        let removed = store.archivedItems
        guard !removed.isEmpty else { return }
        store.clearArchived()
        ToastHUD.shared.show(
            title: removed.count == 1 ? "1 arquivado removido" : "\(removed.count) arquivados removidos",
            subtitle: "Digest",
            symbolName: "trash.fill",
            accent: MiniBoxTheme.signalRed,
            actionTitle: "Desfazer"
        ) {
            for item in removed {
                store.restoreItem(item)
            }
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
        guard store.activeTab == .queue else {
            return event
        }

        let mods = event.modifierFlags.intersection([.command, .shift, .option, .control])
        let keyCode = Int(event.keyCode)

        // SwiftUI focus covers the three Digest inputs. AppKit also owns field editors
        // outside Digest when the queue is embedded in another window.
        guard focusedInput == nil, !(hostWindow.firstResponder is NSText),
              !(hostWindow.firstResponder is NSTextField) else { return event }
        guard mods.isEmpty || (mods == .command && keyCode == kVK_ANSI_C) else { return event }

        if keyCode == kVK_Escape, !searchQuery.isEmpty {
            withAnimation(MiniBoxTheme.hoverAnimation) { searchQuery = "" }
            return nil
        }

        let items = visibleQueueItems
        guard !items.isEmpty else { return event }
        switch keyCode {
        case kVK_DownArrow, kVK_ANSI_J:
            stepSelection(in: items, delta: 1)
        case kVK_UpArrow, kVK_ANSI_K:
            stepSelection(in: items, delta: -1)
        default:
            guard let item = items.first(where: { $0.id == selectedItemID }) else { return event }
            switch keyCode {
            case kVK_ANSI_C where mods == .command:
                copyQuickAction(for: item)
            case kVK_ANSI_E where !item.isArchived:
                guard !event.isARepeat else { return nil }
                archiveItemWithUndo(item)
            case kVK_Return, kVK_ANSI_KeypadEnter:
                if !event.isARepeat { toggleOriginal(item) }
            case kVK_ANSI_P:
                if !event.isARepeat { openInPrism(item) }
            case kVK_ANSI_L:
                if !event.isARepeat { listen(item) }
            default:
                return event
            }
        }
        return nil
    }

    private func stepSelection(in items: [DigestItem], delta: Int) {
        guard !items.isEmpty else { return }
        if let currentID = selectedItemID,
           let currentIndex = items.firstIndex(where: { $0.id == currentID }) {
            let nextIndex = ((currentIndex + delta) % items.count + items.count) % items.count
            selectedItemID = items[nextIndex].id
        } else {
            selectedItemID = delta >= 0 ? items.first?.id : items.last?.id
        }
    }
}

@MainActor
private final class DigestWeakWindowBox {
    weak var window: NSWindow?
}

private struct DigestWindowObserver: NSViewRepresentable {
    let box: DigestWeakWindowBox

    func makeNSView(context: Context) -> DigestWindowTrackingNSView {
        let view = DigestWindowTrackingNSView()
        view.box = box
        return view
    }

    func updateNSView(_ nsView: DigestWindowTrackingNSView, context: Context) {
        nsView.box = box
        if let window = nsView.window {
            box.window = window
        }
    }
}

private final class DigestWindowTrackingNSView: NSView {
    weak var box: DigestWeakWindowBox?

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        box?.window = window
    }
}

// MARK: - Clean Selectable Markdown Renderer for Executive Briefing

private struct BriefingMarkdownView: View {
    let briefing: ExecutiveBriefing
    let store: DigestStore
    let reveal: (UUID) -> Void

    var body: some View {
        let lines = briefing.markdown.components(separatedBy: .newlines)
        VStack(alignment: .leading, spacing: 9) {
            ForEach(Array(lines.enumerated()), id: \.offset) { index, raw in
                let line = raw.trimmingCharacters(in: .whitespaces)
                if !line.isEmpty {
                    renderLine(line).textSelection(.enabled)
                    ForEach(briefing.sourceIDsByLine?[index] ?? [], id: \.self) { id in
                        if let item = store.item(withID: id) {
                            Button { reveal(id) } label: {
                                Label(item.displayTitle, systemImage: item.isArchived ? "archivebox" : "link")
                                    .lineLimit(1)
                                    .font(.caption.weight(.medium))
                                    .padding(.horizontal, 9)
                                    .padding(.vertical, 4)
                                    .background(DigestAccent.emeraldTeal.opacity(0.12), in: Capsule())
                            }
                            .buttonStyle(.plain)
                            .padding(.leading, 18)
                            .help("Ver na fila · \(item.sourceName)")
                        }
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func renderLine(_ line: String) -> some View {
        if line.hasPrefix("## ") {
            let heading = String(line.dropFirst(3))
            HStack(spacing: 8) {
                Circle()
                    .fill(headingColor(for: heading))
                    .frame(width: 7, height: 7)
                Text(heading)
                    .font(.system(size: 14.5, weight: .bold))
                    .foregroundStyle(.primary)
            }
            .padding(.top, 8)
            .padding(.bottom, 2)
        } else if line.hasPrefix("# ") {
            Text(String(line.dropFirst(2)))
                .font(.system(size: 16.5, weight: .bold))
                .padding(.bottom, 4)
        } else if line.hasPrefix("### ") {
            Text(String(line.dropFirst(4)))
                .font(.system(size: 13, weight: .semibold))
                .padding(.top, 4)
        } else if line.hasPrefix("- ") || line.hasPrefix("* ") {
            let bodyText = String(line.dropFirst(2))
            HStack(alignment: .top, spacing: 8) {
                Text("•")
                    .font(.system(size: 12.5, weight: .bold))
                    .foregroundStyle(DigestAccent.emeraldTeal)
                inlineMarkdownText(bodyText)
                    .font(.system(size: 13))
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.leading, 4)
        } else {
            inlineMarkdownText(line)
                .font(.system(size: 13))
                .foregroundStyle(.primary.opacity(0.9))
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func inlineMarkdownText(_ raw: String) -> Text {
        if let attributed = try? AttributedString(
            markdown: raw,
            options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        ) {
            return Text(attributed)
        }
        return Text(raw)
    }

    private func headingColor(for heading: String) -> Color {
        let lower = heading.lowercased()
        if lower.contains("act") {
            return DigestPriority.actToday.color
        }
        if lower.contains("decision") || lower.contains("decide") {
            return DigestPriority.decide.color
        }
        return DigestPriority.fyi.color
    }
}
