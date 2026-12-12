import AppKit
import MiniBoxCore
import SnapShotTool
import SwiftUI
import TickerTool

private enum HubDestination: Hashable {
    case tool(String)
    case agentSkills
    case appHoverProfiles
    case contextVault
    case screenshotsLibrary
}

struct LauncherHubView: View {
    @Environment(\.miniboxScale) private var metrics
    let registry: MiniAppRegistry
    let onOpenSettings: () -> Void
    let onOpenCommandPalette: () -> Void
    let onOpenChangelog: () -> Void
    let onPopOutTool: (any MiniApp) -> Void
    var onResetWidgetPosition: () -> Void = {}

    @Bindable private var snapShotStorage = SnapShotStorage.shared
    @Bindable private var updater = MiniBoxUpdater.shared
    @Bindable private var appContextStore = MiniBoxAppContextStore.shared
    @State private var selection: HubDestination = .tool("snapshot")
    @State private var hasScreenPermission = Permissions.hasScreenRecordingPermission
    @State private var hoveredShotID: String?
    @State private var thumbCache: [String: NSImage] = [:]
    @State private var isHoveringSearch = false
    @State private var isHoveringPrefs = false
    @State private var isHoveringPermission = false
    @State private var isHoveringUpdatePill = false
    @State private var isHoveringVersionPill = false

    var body: some View {
        let signals = MiniBoxCalmRadar.shared.collectSignals(allowedAppIDs: Set(registry.enabledApps.map(\.id)))
        let attention = signals.filter { $0.urgency >= .attention }
        HStack(spacing: 0) {
            sidebar(attention: attention)
                .frame(width: min(360, max(202, metrics.space(224) + (metrics.text - 1) * 96)))

            Rectangle()
                .fill(MiniBoxTheme.hairline)
                .frame(width: 1)

            VStack(spacing: 0) {
                if updater.shouldShowBanner {
                    hubUpdateBanner
                    Rectangle()
                        .fill(MiniBoxTheme.hairline)
                        .frame(height: 1)
                }

                HStack {
                    CalmRadarStrip(signals: signals)
                    MiniBoxScaleButton(.hub).padding(.trailing, metrics.space(14))
                }

                Rectangle()
                    .fill(MiniBoxTheme.hairline)
                    .frame(height: 1)

                detailStage
                    .id(selection)
                    .transition(.opacity)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(MiniBoxTheme.canvasBackground)
        }
        .frame(minWidth: 980, minHeight: 640)
        .animation(MiniBoxTheme.stageTransitionAnimation, value: selection)
        .task {
            if TickerRemoteStreamManager.shared.pendingInvite != nil {
                selection = .tool("ticker")
            } else if case .tool(let id) = selection, registry.app(withID: id) == nil, let first = registry.apps.first {
                selection = .tool(first.id)
            }
            hasScreenPermission = await Permissions.checkScreenRecordingAccess()
            snapShotStorage.reload()
        }
        .onReceive(NotificationCenter.default.publisher(for: MiniAppRegistry.selectToolNotification)) { note in
            if let appID = note.object as? String {
                selection = .tool(appID)
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: MiniBoxAppContextStore.openProfilesNotification)) { _ in
            selection = .appHoverProfiles
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            Task {
                hasScreenPermission = await Permissions.checkScreenRecordingAccess()
                snapShotStorage.reload()
            }
        }
    }

    // MARK: - Translucent Native Sidebar

    private func sidebar(attention: [MiniBoxRadarSignal]) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            // Brand header (clears native macOS traffic lights cleanly)
            HStack(spacing: metrics.space(10)) {
                MiniBoxLogoMark(size: 26)
                VStack(alignment: .leading, spacing: metrics.space(2)) {
                    HStack(spacing: metrics.space(6)) {
                        Text("MiniBox")
                            .font(metrics.font(14, weight: .bold))
                            .tracking(-0.3)

                        Button {
                            onOpenChangelog()
                        } label: {
                            HStack(spacing: metrics.space(4)) {
                                if updater.state.availableRelease != nil {
                                    Circle()
                                        .fill(MiniBoxTheme.signalGreen)
                                        .frame(width: 5, height: 5)
                                }
                                Text(updater.currentVersion.displayTag)
                                    .font(metrics.font(9.5, weight: .semibold, design: .monospaced))
                                    .foregroundStyle(
                                        updater.state.availableRelease != nil
                                            ? MiniBoxTheme.signalGreen
                                            : (isHoveringVersionPill ? Color.primary : Color.secondary)
                                    )
                            }
                            .padding(.horizontal, metrics.space(6))
                            .padding(.vertical, metrics.space(2))
                            .background(
                                Capsule(style: .continuous)
                                    .fill(
                                        updater.state.availableRelease != nil
                                            ? MiniBoxTheme.signalGreen.opacity(0.14)
                                            : (isHoveringVersionPill ? MiniBoxTheme.subtleHover : MiniBoxTheme.subtleFill)
                                    )
                            )
                            .overlay(
                                Capsule(style: .continuous)
                                    .strokeBorder(
                                        updater.state.availableRelease != nil
                                            ? MiniBoxTheme.signalGreen.opacity(0.32)
                                            : MiniBoxTheme.hairline,
                                        lineWidth: 0.75
                                    )
                            )
                        }
                        .buttonStyle(.plain)
                        .onHover { hovering in
                            withAnimation(MiniBoxTheme.hoverAnimation) {
                                isHoveringVersionPill = hovering
                            }
                        }
                        .help("MiniBox \(updater.currentVersion.displayTag) — Click to view What's New & Changelog")
                    }

                    Text("\(registry.apps.count) \(registry.apps.count == 1 ? "utility" : "utilities")")
                        .font(metrics.font(10.5, weight: .medium))
                        .foregroundStyle(.secondary)
                }
                Spacer()
            }
            .padding(.top, metrics.space(38))
            .padding(.horizontal, metrics.space(16))
            .padding(.bottom, metrics.space(12))

            // Quick Command Palette trigger (⌘K in Hub, ⌘⇧K system-wide)
            sidebarSearchTrigger
                .padding(.horizontal, metrics.space(10))
                .padding(.bottom, metrics.space(14))

            ScrollView {
                VStack(alignment: .leading, spacing: metrics.space(18)) {
                    // TOOLS Section
                    VStack(alignment: .leading, spacing: metrics.space(3)) {
                        sidebarSectionHeader("Tools")
                        ForEach(registry.apps, id: \.id) { app in
                            sidebarToolRow(app, signal: attention.first { $0.appID == app.id })
                        }
                    }

                    // WORKSPACE OS Section
                    VStack(alignment: .leading, spacing: metrics.space(3)) {
                        sidebarSectionHeader("Workspace OS")
                        SidebarRowButton(
                            title: "Conectar Agentes", symbol: "link",
                            accentTint: MiniBoxTheme.signalAmber, badge: nil, keycap: nil,
                            isSelected: selection == .agentSkills, isDimmed: false
                        ) { selection = .agentSkills }
                        SidebarRowButton(
                            title: "Hover & Apps",
                            symbol: "macwindow.on.rectangle",
                            accentTint: MiniBoxTheme.signalAmber,
                            badge: "\(appContextStore.profiles.count)",
                            keycap: nil,
                            isSelected: selection == .appHoverProfiles,
                            isDimmed: false
                        ) {
                            selection = .appHoverProfiles
                        }
                    }

                    // LIBRARY Section
                    VStack(alignment: .leading, spacing: metrics.space(3)) {
                        sidebarSectionHeader("Library")
                        SidebarRowButton(
                            title: "Skills & Contexto", symbol: "square.stack.3d.up",
                            accentTint: MiniBoxTheme.signalGreen, badge: nil, keycap: nil,
                            isSelected: selection == .contextVault, isDimmed: false
                        ) { selection = .contextVault }
                        SidebarRowButton(
                            title: "Screenshots",
                            symbol: "photo.stack",
                            accentTint: MiniBoxTheme.vermilion,
                            badge: snapShotStorage.items.isEmpty ? nil : "\(snapShotStorage.items.count)",
                            keycap: nil,
                            isSelected: selection == .screenshotsLibrary,
                            isDimmed: false
                        ) {
                            selection = .screenshotsLibrary
                            snapShotStorage.reload()
                        }
                    }
                }
                .padding(.horizontal, metrics.space(10))
            }

            Spacer(minLength: 8)

            Rectangle()
                .fill(MiniBoxTheme.hairline)
                .frame(height: 1)

            // Sidebar footer: update pill + permission indicator + Preferences
            VStack(spacing: metrics.space(6)) {
                if let release = updater.state.availableRelease {
                    Button {
                        updater.downloadAndInstallUpdate()
                    } label: {
                        HStack(spacing: metrics.space(7)) {
                            Image(systemName: "arrow.down.circle.fill")
                                .font(.system(size: metrics.icon(11.5), weight: .semibold))
                                .foregroundStyle(MiniBoxTheme.signalGreen)
                            VStack(alignment: .leading, spacing: metrics.space(1)) {
                                Text("Update \(release.version.displayTag)")
                                    .font(metrics.font(11.5, weight: .semibold))
                                    .foregroundStyle(.primary)
                                Text(sidebarUpdateSubtitle)
                                    .font(metrics.font(10, weight: .medium))
                                    .foregroundStyle(.secondary)
                            }
                            Spacer(minLength: 4)
                            if !updater.state.isBusy {
                                Image(systemName: "arrow.clockwise")
                                    .font(.system(size: metrics.icon(9.5), weight: .semibold))
                                    .foregroundStyle(MiniBoxTheme.signalGreen)
                            }
                        }
                        .padding(.horizontal, metrics.space(10))
                        .padding(.vertical, metrics.space(7))
                        .background(
                            RoundedRectangle(cornerRadius: MiniBoxTheme.radiusSM, style: .continuous)
                                .fill(MiniBoxTheme.signalGreen.opacity(isHoveringUpdatePill ? 0.22 : 0.14))
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: MiniBoxTheme.radiusSM, style: .continuous)
                                .strokeBorder(MiniBoxTheme.signalGreen.opacity(0.30), lineWidth: 0.75)
                        )
                        .contentShape(RoundedRectangle(cornerRadius: MiniBoxTheme.radiusSM, style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .disabled(updater.state.isBusy)
                    .onHover { hovering in
                        withAnimation(MiniBoxTheme.hoverAnimation) {
                            isHoveringUpdatePill = hovering
                        }
                    }
                }

                if !hasScreenPermission {
                    Button {
                        _ = Permissions.requestScreenRecordingPermission()
                        Permissions.openScreenRecordingSettings()
                    } label: {
                        HStack(spacing: metrics.space(7)) {
                            Circle()
                                .fill(MiniBoxTheme.signalAmber)
                                .frame(width: 6.5, height: 6.5)
                            Text("Grant Screen Access")
                                .font(metrics.font(11.5, weight: .medium))
                                .foregroundStyle(.primary)
                            Spacer()
                            Image(systemName: "arrow.up.right")
                                .font(.system(size: metrics.icon(9.5), weight: .semibold))
                                .foregroundStyle(.secondary)
                        }
                        .padding(.horizontal, metrics.space(10))
                        .padding(.vertical, metrics.space(7))
                        .background(
                            RoundedRectangle(cornerRadius: MiniBoxTheme.radiusSM, style: .continuous)
                                .fill(MiniBoxTheme.signalAmber.opacity(isHoveringPermission ? 0.22 : 0.14))
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: MiniBoxTheme.radiusSM, style: .continuous)
                                .strokeBorder(MiniBoxTheme.signalAmber.opacity(0.28), lineWidth: 0.75)
                        )
                        .contentShape(RoundedRectangle(cornerRadius: MiniBoxTheme.radiusSM, style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .onHover { hovering in
                        withAnimation(MiniBoxTheme.hoverAnimation) {
                            isHoveringPermission = hovering
                        }
                    }
                }

                Button {
                    onOpenSettings()
                } label: {
                    HStack(spacing: metrics.space(8)) {
                        Image(systemName: "slider.horizontal.3")
                            .font(.system(size: metrics.icon(12), weight: .medium))
                            .foregroundStyle(isHoveringPrefs ? .primary : .secondary)
                        Text("Preferences")
                            .font(metrics.font(12, weight: .medium))
                            .foregroundStyle(isHoveringPrefs ? Color.primary : Color.primary.opacity(0.86))
                        Spacer()
                        KeycapPill("⌘,", compact: true)
                    }
                    .padding(.horizontal, metrics.space(10))
                    .padding(.vertical, metrics.space(6.5))
                    .background(
                        RoundedRectangle(cornerRadius: MiniBoxTheme.radiusSM, style: .continuous)
                            .fill(isHoveringPrefs ? MiniBoxTheme.subtleHover : Color.clear)
                    )
                    .contentShape(RoundedRectangle(cornerRadius: MiniBoxTheme.radiusSM, style: .continuous))
                }
                .buttonStyle(.plain)
                .onHover { hovering in
                    withAnimation(MiniBoxTheme.hoverAnimation) {
                        isHoveringPrefs = hovering
                    }
                }
            }
            .padding(metrics.space(10))
        }
        .background(VisualEffectBlur(material: .sidebar, blendingMode: .behindWindow))
    }

    private var sidebarSearchTrigger: some View {
        let hotkeyLabel = registry.hotkey(
            forActionID: MiniBoxCommandSearch.openPaletteActionID,
            defaultHotkey: .cmdShiftK
        )?.displayString ?? "⌘⇧K"

        return Button {
            onOpenCommandPalette()
        } label: {
            HStack(spacing: metrics.space(7)) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: metrics.icon(11.5), weight: .semibold))
                    .foregroundStyle(isHoveringSearch ? MiniBoxTheme.vermilion : Color.secondary)

                Text("Search")
                    .font(metrics.font(12, weight: .medium))
                    .foregroundStyle(isHoveringSearch ? Color.primary : Color.secondary)

                Spacer(minLength: 4)

                KeycapPill(hotkeyLabel, compact: true)
            }
            .padding(.horizontal, metrics.space(10))
            .padding(.vertical, metrics.space(6.5))
            .background(
                RoundedRectangle(cornerRadius: MiniBoxTheme.radiusSM, style: .continuous)
                    .fill(isHoveringSearch ? MiniBoxTheme.subtleHover : MiniBoxTheme.subtleFill)
            )
            .overlay(
                RoundedRectangle(cornerRadius: MiniBoxTheme.radiusSM, style: .continuous)
                    .strokeBorder(
                        isHoveringSearch ? MiniBoxTheme.hairlineStrong : MiniBoxTheme.hairline,
                        lineWidth: 0.75
                    )
            )
            .contentShape(RoundedRectangle(cornerRadius: MiniBoxTheme.radiusSM, style: .continuous))
        }
        .buttonStyle(.plain)
        .keyboardShortcut("k", modifiers: .command)
        .onHover { hovering in
            withAnimation(MiniBoxTheme.hoverAnimation) {
                isHoveringSearch = hovering
            }
        }
        .help("Open Command Palette (⌘K in Hub · \(hotkeyLabel) anywhere)")
    }

    private func sidebarSectionHeader(_ title: String) -> some View {
        Text(title)
            .miniBoxSectionLabelStyle()
            .padding(.horizontal, metrics.space(10))
            .padding(.bottom, metrics.space(3))
    }

    private func sidebarToolRow(_ app: any MiniApp, signal: MiniBoxRadarSignal?) -> some View {
        let isSelected = selection == .tool(app.id)
        let isEnabled = registry.isEnabled(app.id)
        let hotkey = isEnabled ? registry.hotkey(for: app)?.displayString : nil
        return SidebarRowButton(
            title: app.name,
            symbol: app.symbolName,
            accentTint: app.accentColor,
            badge: isEnabled ? nil : "Off",
            keycap: hotkey,
            isSelected: isSelected,
            isDimmed: !isEnabled,
            attention: isEnabled ? signal : nil
        ) {
            selection = .tool(app.id)
        }
    }

    // MARK: - Live Update Banner

    private var sidebarUpdateSubtitle: String {
        switch updater.state {
        case .downloading(_, let progress, _, _):
            return "Downloading \(Int((progress * 100).rounded()))%…"
        case .verifying:
            return "Verifying SHA-256…"
        case .installing, .readyToRelaunch:
            return "Installing & relaunching…"
        default:
            return "Click to update & relaunch"
        }
    }

    @ViewBuilder
    private var hubUpdateBanner: some View {
        switch updater.state {
        case .available(let release):
            HStack(spacing: metrics.space(12)) {
                Image(systemName: "arrow.down.circle.fill")
                    .font(.system(size: metrics.icon(15), weight: .semibold))
                    .foregroundStyle(MiniBoxTheme.signalGreen)

                VStack(alignment: .leading, spacing: metrics.space(2)) {
                    HStack(spacing: metrics.space(6)) {
                        Text("MiniBox \(release.version.displayTag) is available")
                            .font(metrics.font(12.5, weight: .semibold))
                        if let size = release.formattedSize {
                            Text(size)
                                .font(metrics.font(10.5, weight: .medium, design: .monospaced))
                                .foregroundStyle(.secondary)
                        }
                    }
                    Text(release.shortSummary)
                        .font(metrics.font(11.5))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }

                Spacer(minLength: 8)

                MiniAppActionButton("Changelog", symbolName: "list.bullet.rectangle", variant: .ghost, size: .compact) {
                    onOpenChangelog()
                }

                MiniAppActionButton(
                    release.canAutoInstall ? "Update & Relaunch" : "Download",
                    symbolName: "arrow.down.circle",
                    variant: .primary,
                    size: .compact
                ) {
                    updater.downloadAndInstallUpdate()
                }

                Button {
                    updater.dismissBannerForCurrentSession()
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: metrics.icon(10), weight: .semibold))
                        .foregroundStyle(.secondary)
                        .frame(width: 22, height: 22)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("Dismiss for now")
            }
            .padding(.horizontal, metrics.space(18))
            .padding(.vertical, metrics.space(10))
            .background(MiniBoxTheme.signalGreen.opacity(0.08))

        case .downloading(let release, let progress, let received, let total):
            HStack(spacing: metrics.space(12)) {
                ProgressView()
                    .controlSize(.small)

                VStack(alignment: .leading, spacing: metrics.space(4)) {
                    HStack {
                        Text("Downloading MiniBox \(release.version.displayTag)…")
                            .font(metrics.font(12, weight: .semibold))
                        Spacer()
                        Text(downloadProgressLabel(progress: progress, received: received, total: total))
                            .font(metrics.font(10.5, weight: .medium, design: .monospaced))
                            .foregroundStyle(.secondary)
                    }
                    ProgressView(value: progress, total: 1.0)
                        .progressViewStyle(.linear)
                        .tint(MiniBoxTheme.signalGreen)
                }

                MiniAppActionButton("Cancel", variant: .ghost, size: .compact) {
                    updater.cancelUpdate()
                }
            }
            .padding(.horizontal, metrics.space(18))
            .padding(.vertical, metrics.space(10))
            .background(MiniBoxTheme.subtleFill)

        case .verifying(let release):
            HStack(spacing: metrics.space(10)) {
                ProgressView()
                    .controlSize(.small)
                Text("Verifying integrity of MiniBox \(release.version.displayTag)…")
                    .font(metrics.font(12, weight: .medium))
                Spacer()
            }
            .padding(.horizontal, metrics.space(18))
            .padding(.vertical, metrics.space(10))
            .background(MiniBoxTheme.subtleFill)

        case .installing(let release), .readyToRelaunch(let release):
            HStack(spacing: metrics.space(10)) {
                ProgressView()
                    .controlSize(.small)
                Text("Installing MiniBox \(release.version.displayTag) and relaunching…")
                    .font(metrics.font(12, weight: .semibold))
                    .foregroundStyle(MiniBoxTheme.signalGreen)
                Spacer()
            }
            .padding(.horizontal, metrics.space(18))
            .padding(.vertical, metrics.space(10))
            .background(MiniBoxTheme.signalGreen.opacity(0.08))

        default:
            EmptyView()
        }
    }

    private func downloadProgressLabel(progress: Double, received: Int64, total: Int64) -> String {
        let pct = Int((progress * 100).rounded())
        let recvStr = ByteCountFormatter.string(fromByteCount: received, countStyle: .file)
        if total > 0 {
            let totalStr = ByteCountFormatter.string(fromByteCount: total, countStyle: .file)
            return "\(pct)% · \(recvStr) / \(totalStr)"
        }
        return recvStr
    }

    // MARK: - Detail Stage

    @ViewBuilder
    private var detailStage: some View {
        switch selection {
        case .agentSkills:
            MiniBoxAgentConnectView {
                TickerConfigStore.shared.activeTab = .mcp
                selection = .tool("ticker")
            }
        case .contextVault:
            MiniBoxContextPanel()
        case .appHoverProfiles:
            MiniBoxAppProfilesView(
                onResetWidgetPosition: onResetWidgetPosition
            )
        case .screenshotsLibrary:
            if let snapShot = registry.app(withID: "snapshot") as? SnapShotMiniApp {
                SnapShotGalleryView(
                    storage: snapShotStorage,
                    embedded: true,
                    onNewCapture: {
                        snapShot.captureRegion()
                    },
                    onReannotate: { item in
                        snapShot.annotateExisting(item)
                    }
                )
            }
        case .tool(let id):
            if let snapShot = registry.app(withID: id) as? SnapShotMiniApp {
                snapShotStage(snapShot)
            } else if let app = registry.app(withID: id) {
                genericMiniAppStage(app)
            } else if let first = registry.apps.first as? SnapShotMiniApp {
                snapShotStage(first)
            } else if let first = registry.apps.first {
                genericMiniAppStage(first)
            }
        }
    }

    // MARK: - SnapShot Studio Stage

    private func snapShotStage(_ app: SnapShotMiniApp) -> some View {
        MiniAppStageContainer(
            title: app.name,
            subtitle: "Freeze any screen region, annotate live, and copy crisp Retina PNGs.",
            statusColor: hasScreenPermission ? MiniBoxTheme.signalGreen : MiniBoxTheme.signalAmber,
            statusHelp: hasScreenPermission
                ? "Screen Recording active"
                : "Screen Recording permission needed",
            accent: MiniBoxTheme.vermilion,
            density: .regular,
            scrollable: true,
            showsHeaderDivider: false
        ) {
            HStack(spacing: metrics.space(8)) {
                MiniAppActionButton("Full Screen", variant: .secondary) {
                    app.captureFullScreen()
                }

                MiniAppActionButton(
                    "Capture",
                    symbolName: "viewfinder",
                    keycap: registry.hotkey(for: app)?.displayString,
                    variant: .primary
                ) {
                    app.captureRegion()
                }
            }
        } content: {
            // Recent Captures Filmstrip
            VStack(alignment: .leading, spacing: MiniBoxTheme.spaceSM) {
                MiniAppSectionHeader(
                    "Recent Captures",
                    count: snapShotStorage.items.isEmpty ? nil : snapShotStorage.items.count
                ) {
                    if !snapShotStorage.items.isEmpty {
                        MiniAppActionButton(
                            "View All",
                            symbolName: "chevron.right",
                            variant: .ghost,
                            size: .compact
                        ) {
                            selection = .screenshotsLibrary
                        }
                    }
                }

                if snapShotStorage.items.isEmpty {
                    emptyRecentFilmstrip(app)
                } else {
                    recentFilmstripGrid(app)
                }
            }

            // Precision Global Shortcuts Table
            VStack(alignment: .leading, spacing: MiniBoxTheme.spaceSM) {
                MiniAppSectionHeader("Global Shortcuts")

                MiniAppSurface(cornerRadius: MiniBoxTheme.radiusMD, elevated: true) {
                    VStack(spacing: 0) {
                        shortcutTableRow(
                            title: "Capture Region & Annotate",
                            subtitle: "Freeze screen, drag corners, draw, hit Enter to copy",
                            symbol: "crop",
                            hotkey: registry.hotkey(for: app),
                            defaultHotkey: app.defaultHotkey,
                            onChange: { registry.setHotkey($0, for: app.id) },
                            onReset: { registry.resetHotkey(for: app.id) }
                        )

                        ForEach(app.additionalShortcuts) { action in
                            Rectangle()
                                .fill(MiniBoxTheme.hairline)
                                .frame(height: 1)
                                .padding(.leading, metrics.space(44))

                            shortcutTableRow(
                                title: action.title,
                                subtitle: action.id == SnapShotMiniApp.pasteLastActionID
                                    ? "Copies newest screenshot and pastes directly into active app"
                                    : "Opens your full screenshot history with search & re-annotate",
                                symbol: action.symbolName,
                                hotkey: registry.hotkey(for: action),
                                defaultHotkey: action.defaultHotkey,
                                onChange: { registry.setHotkey($0, for: action.id) },
                                onReset: { registry.resetHotkey(for: action.id) }
                            )
                        }
                    }
                }
            }
        } footer: {
            HStack(spacing: metrics.space(10)) {
                Image(systemName: "folder")
                    .font(.system(size: metrics.icon(11.5)))
                    .foregroundStyle(.secondary)
                Text(abbreviatedHomePath(snapShotStorage.folderURL.path))
                    .font(metrics.font(11, weight: .medium, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Spacer()

                MiniAppActionButton("Change…", variant: .ghost, size: .compact) {
                    pickScreenshotsFolder()
                }

                MiniAppActionButton(
                    "Open in Finder",
                    symbolName: "arrow.up.right",
                    variant: .secondary,
                    size: .compact
                ) {
                    snapShotStorage.openFolderInFinder()
                }
            }
        }
    }

    private func emptyRecentFilmstrip(_ app: SnapShotMiniApp) -> some View {
        MiniAppSurface(cornerRadius: MiniBoxTheme.radiusMD, padding: 16) {
            HStack(spacing: metrics.space(14)) {
                ZStack {
                    RoundedRectangle(cornerRadius: MiniBoxTheme.radiusSM + 1, style: .continuous)
                        .fill(MiniBoxTheme.subtleFill)
                        .overlay(
                            RoundedRectangle(cornerRadius: MiniBoxTheme.radiusSM + 1, style: .continuous)
                                .strokeBorder(MiniBoxTheme.hairline, lineWidth: 0.75)
                        )
                        .frame(width: metrics.controlHeight(44), height: metrics.controlHeight(44))
                    Image(systemName: "viewfinder")
                        .font(.system(size: metrics.icon(18), weight: .medium))
                        .foregroundStyle(.secondary)
                }
                VStack(alignment: .leading, spacing: metrics.space(4)) {
                    Text("No screenshots captured yet")
                        .font(metrics.font(13, weight: .semibold))
                    HStack(spacing: metrics.space(5)) {
                        Text("Press")
                            .foregroundStyle(.secondary)
                        KeycapPill(registry.hotkey(for: app)?.displayString ?? "⌘⇧X", compact: true)
                        Text("anywhere to take your first capture.")
                            .foregroundStyle(.secondary)
                    }
                    .font(metrics.font(12))
                }
                Spacer()
            }
        }
    }

    private func recentFilmstripGrid(_ app: SnapShotMiniApp) -> some View {
        let recent = Array(snapShotStorage.items.prefix(4))
        return LazyVGrid(
            columns: [GridItem(.adaptive(minimum: 148 * metrics.text), spacing: metrics.space(10))],
            spacing: metrics.space(10)
        ) {
            ForEach(recent) { item in
                let hovering = hoveredShotID == item.id
                VStack(alignment: .leading, spacing: metrics.space(6)) {
                    ZStack(alignment: .topTrailing) {
                        RoundedRectangle(cornerRadius: MiniBoxTheme.radiusSM, style: .continuous)
                            .fill(Color.black.opacity(0.22))

                        if let img = thumbnail(for: item) {
                            Image(nsImage: img)
                                .resizable()
                                .aspectRatio(contentMode: .fill)
                                .frame(minWidth: 0, maxWidth: .infinity, minHeight: 86, maxHeight: 86)
                                .clipped()
                                .clipShape(RoundedRectangle(cornerRadius: MiniBoxTheme.radiusSM, style: .continuous))
                        }

                        if hovering {
                            HStack(spacing: metrics.space(4)) {
                                FilmstripOverlayButton(symbol: "doc.on.doc.fill", help: "Copy to Clipboard") {
                                    copyShot(item)
                                }
                                FilmstripOverlayButton(symbol: "pencil", help: "Annotate Again") {
                                    app.annotateExisting(item)
                                }
                            }
                            .padding(metrics.space(5))
                            .transition(.opacity.combined(with: .scale(scale: 0.94)))
                        }
                    }
                    .frame(height: 86)
                    .overlay(
                        RoundedRectangle(cornerRadius: MiniBoxTheme.radiusSM, style: .continuous)
                            .strokeBorder(
                                hovering ? MiniBoxTheme.vermilion.opacity(0.82) : MiniBoxTheme.hairline,
                                lineWidth: hovering ? 1.5 : 0.8
                            )
                    )
                    .shadow(color: Color.black.opacity(hovering ? 0.16 : 0.04), radius: hovering ? 6 : 2, y: 2)

                    HStack {
                        Text(item.dimensionsLabel)
                            .font(metrics.font(10, weight: .medium, design: .monospaced))
                            .foregroundStyle(.secondary)
                        Spacer()
                        Text(item.createdAt, style: .relative)
                            .font(metrics.font(10))
                            .foregroundStyle(.tertiary)
                            .lineLimit(1)
                    }
                }
                .contentShape(Rectangle())
                .onHover { isOver in
                    withAnimation(MiniBoxTheme.hoverAnimation) {
                        hoveredShotID = isOver ? item.id : (hoveredShotID == item.id ? nil : hoveredShotID)
                    }
                }
                .onTapGesture {
                    copyShot(item)
                }
                .contextMenu {
                    Button("Copy to Clipboard") { copyShot(item) }
                    Button("Annotate Again") { app.annotateExisting(item) }
                    Button("Reveal in Finder") { snapShotStorage.revealInFinder(item) }
                    Divider()
                    Button("Move to Trash", role: .destructive) { snapShotStorage.delete(item) }
                }
            }
        }
    }

    private func shortcutTableRow(
        title: String,
        subtitle: String,
        symbol: String,
        hotkey: HotkeyDescriptor?,
        defaultHotkey: HotkeyDescriptor?,
        onChange: @escaping (HotkeyDescriptor?) -> Void,
        onReset: @escaping () -> Void
    ) -> some View {
        HStack(spacing: metrics.space(12)) {
            Image(systemName: symbol)
                .font(.system(size: metrics.icon(13), weight: .medium))
                .foregroundStyle(.secondary)
                .frame(width: metrics.icon(20))

            VStack(alignment: .leading, spacing: metrics.space(1.5)) {
                Text(title)
                    .font(metrics.font(12.5, weight: .semibold))
                Text(subtitle)
                    .font(metrics.font(.caption))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Spacer(minLength: 10)

            ShortcutRecorderView(
                hotkey: hotkey,
                defaultHotkey: defaultHotkey,
                onChange: onChange,
                onReset: onReset
            )
        }
        .padding(.horizontal, metrics.space(14))
        .padding(.vertical, metrics.space(10))
    }

    // MARK: - Generic First-Class Host Stage for Any Catalog Mini-App

    @ViewBuilder
    private func genericMiniAppStage(_ app: any MiniApp) -> some View {
        if let mainView = app.makeMainView() {
            // Host any windowed mini-app cleanly with a whisper-quiet utility bar
            // so mini-apps using MiniAppStageContainer internally never suffer double headers.
            VStack(spacing: 0) {
                HStack(spacing: metrics.space(10)) {
                    HStack(spacing: metrics.space(6)) {
                        Image(systemName: app.symbolName)
                            .font(.system(size: metrics.icon(11.5), weight: .semibold))
                            .foregroundStyle(app.accentColor)
                        Text(app.category.rawValue)
                            .miniBoxSectionLabelStyle()
                    }

                    Spacer()

                    if let hotkey = registry.hotkey(for: app)?.displayString {
                        KeycapPill(hotkey, compact: true, accent: app.accentColor)
                    }

                    if app.supportsStandaloneWindow {
                        MiniAppActionButton(
                            "Pop Out",
                            symbolName: "macwindow.on.rectangle",
                            variant: .secondary,
                            size: .compact,
                            accent: app.accentColor
                        ) {
                            onPopOutTool(app)
                        }
                    }
                }
                .padding(.horizontal, metrics.space(20))
                .padding(.top, metrics.space(14))
                .padding(.bottom, metrics.space(10))
                .background(MiniBoxTheme.subtleFill.opacity(0.35))

                Rectangle()
                    .fill(MiniBoxTheme.hairline)
                    .frame(height: 1)

                mainView
                    .environment(\.miniAppAccent, app.accentColor)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        } else {
            // Action / overlay mini-app without an inline SwiftUI view gets a complete studio stage.
            MiniAppStageContainer(
                title: app.name,
                subtitle: app.tagline,
                symbolName: app.symbolName,
                statusColor: registry.isEnabled(app.id) ? MiniBoxTheme.signalGreen : MiniBoxTheme.signalAmber,
                statusHelp: registry.isEnabled(app.id) ? "Enabled in MiniBox" : "Disabled in Preferences",
                accent: app.accentColor,
                density: .regular,
                scrollable: true,
                showsHeaderDivider: false
            ) {
                MiniAppActionButton(
                    "Launch \(app.name)",
                    symbolName: app.symbolName,
                    keycap: registry.hotkey(for: app)?.displayString,
                    variant: .primary,
                    accent: app.accentColor,
                    isDisabled: !registry.isEnabled(app.id)
                ) {
                    registry.launch(app.id)
                }
            } content: {
                VStack(alignment: .leading, spacing: MiniBoxTheme.spaceSM) {
                    MiniAppSectionHeader("Global Shortcuts")

                    MiniAppSurface(cornerRadius: MiniBoxTheme.radiusMD, elevated: true) {
                        VStack(spacing: 0) {
                            shortcutTableRow(
                                title: "Launch \(app.name)",
                                subtitle: app.tagline,
                                symbol: app.symbolName,
                                hotkey: registry.hotkey(for: app),
                                defaultHotkey: app.defaultHotkey,
                                onChange: { registry.setHotkey($0, for: app.id) },
                                onReset: { registry.resetHotkey(for: app.id) }
                            )

                            ForEach(app.additionalShortcuts) { action in
                                Rectangle()
                                    .fill(MiniBoxTheme.hairline)
                                    .frame(height: 1)
                                    .padding(.leading, metrics.space(44))

                                shortcutTableRow(
                                    title: action.title,
                                    subtitle: "Trigger \(action.title.lowercased()) from any app",
                                    symbol: action.symbolName,
                                    hotkey: registry.hotkey(for: action),
                                    defaultHotkey: action.defaultHotkey,
                                    onChange: { registry.setHotkey($0, for: action.id) },
                                    onReset: { registry.resetHotkey(for: action.id) }
                                )
                            }
                        }
                    }
                }

                if !app.menuActions.isEmpty {
                    VStack(alignment: .leading, spacing: MiniBoxTheme.spaceSM) {
                        MiniAppSectionHeader("Quick Actions", count: app.menuActions.count)

                        MiniAppSurface(cornerRadius: MiniBoxTheme.radiusMD, elevated: true) {
                            VStack(spacing: 0) {
                                ForEach(Array(app.menuActions.enumerated()), id: \.element.id) { index, menuAction in
                                    if index > 0 {
                                        Rectangle()
                                            .fill(MiniBoxTheme.hairline)
                                            .frame(height: 1)
                                            .padding(.leading, metrics.space(44))
                                    }

                                    HStack(spacing: metrics.space(12)) {
                                        Image(systemName: menuAction.symbolName)
                                            .font(.system(size: metrics.icon(13), weight: .medium))
                                            .foregroundStyle(app.accentColor)
                                            .frame(width: metrics.icon(20))

                                        Text(menuAction.title)
                                            .font(metrics.font(12.5, weight: .semibold))

                                        Spacer()

                                        if let hint = menuAction.shortcutHint {
                                            KeycapPill(hint, compact: true)
                                        }

                                        MiniAppActionButton(
                                            "Run",
                                            variant: .secondary,
                                            size: .compact,
                                            accent: app.accentColor
                                        ) {
                                            menuAction.perform()
                                        }
                                    }
                                    .padding(.horizontal, metrics.space(14))
                                    .padding(.vertical, metrics.space(9))
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    // MARK: - Helpers

    private func thumbnail(for item: SavedScreenshot) -> NSImage? {
        if let cached = thumbCache[item.id] {
            return cached
        }
        if let loaded = snapShotStorage.loadThumbnail(for: item, maxPixelSize: 360) {
            Task { @MainActor in
                thumbCache[item.id] = loaded
            }
            return loaded
        }
        return nil
    }

    private func copyShot(_ item: SavedScreenshot) {
        guard let cg = snapShotStorage.loadCGImage(for: item) else { return }
        ScreenCaptureService.copyToClipboard(cg)
        ToastHUD.shared.show(
            title: "Copied to Clipboard",
            subtitle: item.filename,
            symbolName: "doc.on.clipboard.fill",
            accent: MiniBoxTheme.signalGreen
        )
    }

    private func abbreviatedHomePath(_ path: String) -> String {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        if path.hasPrefix(home) {
            return "~" + path.dropFirst(home.count)
        }
        return path
    }

    private func pickScreenshotsFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.directoryURL = snapShotStorage.folderURL
        if panel.runModal() == .OK, let url = panel.url {
            snapShotStorage.setFolder(url)
            thumbCache.removeAll()
        }
    }
}

// MARK: - Sidebar Row Component

private struct SidebarRowButton: View {
    @Environment(\.miniboxScale) private var metrics
    let title: String
    let symbol: String
    let accentTint: Color
    let badge: String?
    let keycap: String?
    let isSelected: Bool
    let isDimmed: Bool
    var attention: MiniBoxRadarSignal? = nil
    let action: () -> Void

    @State private var isHovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: metrics.space(9)) {
                Image(systemName: symbol)
                    .font(.system(size: metrics.icon(13), weight: isSelected ? .semibold : .medium))
                    .foregroundStyle(
                        isSelected
                            ? accentTint
                            : (isHovering ? accentTint.opacity(0.85) : Color.secondary)
                    )
                    .frame(width: metrics.icon(18))
                    .overlay(alignment: .topTrailing) {
                        if let attention {
                            Circle()
                                .fill(attention.accent)
                                .frame(width: metrics.icon(6), height: metrics.icon(6))
                                .offset(x: 3, y: -2)
                                .help(attention.label)
                                .accessibilityLabel(attention.label)
                        }
                    }

                Text(title)
                    .font(metrics.font(13, weight: isSelected ? .semibold : .regular))
                    .foregroundStyle(
                        isSelected
                            ? Color.primary
                            : Color.primary.opacity(isHovering ? 0.94 : 0.80)
                    )
                    .fixedSize(horizontal: false, vertical: true)

                Spacer(minLength: 4)

                if let badge {
                    Text(badge)
                        .font(metrics.font(10, weight: .medium, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, metrics.space(6))
                        .padding(.vertical, metrics.space(1.5))
                        .background(
                            Capsule(style: .continuous)
                                .fill(Color.primary.opacity(0.08))
                        )
                } else if let keycap {
                    Text(KeycapPill.spacedSymbols(keycap))
                        .font(metrics.font(10, weight: .medium, design: .monospaced))
                        .foregroundStyle(.secondary.opacity(isSelected ? 0.9 : 0.72))
                }
            }
            .padding(.horizontal, metrics.space(10))
            .padding(.vertical, metrics.space(7))
            .background(
                RoundedRectangle(cornerRadius: MiniBoxTheme.radiusSM, style: .continuous)
                    .fill(
                        isSelected
                            ? Color.primary.opacity(0.088)
                            : (isHovering ? Color.primary.opacity(0.045) : Color.clear)
                    )
            )
            .overlay(alignment: .leading) {
                if isSelected {
                    Capsule(style: .continuous)
                        .fill(accentTint)
                        .frame(width: 2.5, height: 14)
                        .padding(.leading, metrics.space(2.5))
                }
            }
            .overlay(
                RoundedRectangle(cornerRadius: MiniBoxTheme.radiusSM, style: .continuous)
                    .strokeBorder(
                        isSelected ? MiniBoxTheme.hairline : Color.clear,
                        lineWidth: 0.75
                    )
            )
            .opacity(isDimmed ? 0.55 : 1.0)
            .contentShape(RoundedRectangle(cornerRadius: MiniBoxTheme.radiusSM, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            withAnimation(MiniBoxTheme.hoverAnimation) {
                isHovering = hovering
            }
        }
    }
}

// MARK: - Filmstrip Overlay Action Button

private struct FilmstripOverlayButton: View {
    @Environment(\.miniboxScale) private var metrics
    let symbol: String
    let help: String
    let action: () -> Void

    @State private var isHovering = false

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: metrics.icon(10), weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 22, height: 22)
                .background(
                    Circle()
                        .fill(isHovering ? MiniBoxTheme.vermilion : Color.black.opacity(0.76))
                )
                .overlay(
                    Circle()
                        .strokeBorder(Color.white.opacity(0.22), lineWidth: 0.75)
                )
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            withAnimation(MiniBoxTheme.hoverAnimation) {
                isHovering = hovering
            }
        }
        .help(help)
    }
}

// MARK: - Hub Calm Radar Strip

private struct CalmRadarStrip: View {
    @Environment(\.miniboxScale) private var metrics
    let signals: [MiniBoxRadarSignal]

    var body: some View {
        // The registry orders by urgency. Keep a live decision ahead of alerts in the same tier.
        let primary = signals.first { $0.id == "ticker.pending-actions" && $0.urgency == .urgent }
            ?? signals.first { $0.urgency >= .attention }
        let overflow = signals.filter { $0.id != primary?.id }
        HStack(spacing: metrics.space(8)) {
            if let primary {
                CalmRadarPill(signal: primary)
            } else {
                allClearPill
            }
            if !overflow.isEmpty {
                Menu {
                    ForEach(overflow) { signal in
                        Button {
                            signal.onTap()
                        } label: {
                            Label(signal.detail.map { "\(signal.label) · \($0)" } ?? signal.label,
                                  systemImage: signal.symbolName)
                        }
                    }
                } label: {
                    Text("+\(overflow.count)")
                        .font(metrics.font(11.5, weight: .semibold)).monospacedDigit()
                        .padding(.horizontal, 9).padding(.vertical, 5)
                        .background(MiniBoxTheme.subtleFill, in: Capsule())
                }
                .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                .accessibilityLabel("Mais \(overflow.count) sinais")
            }
        }
        .padding(.horizontal, metrics.space(14))
        .padding(.vertical, metrics.space(8))
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(MiniBoxTheme.subtleFill.opacity(0.45))
    }

    private var allClearPill: some View {
        HStack(spacing: metrics.space(6)) {
            Circle()
                .fill(MiniBoxTheme.signalGreen)
                .frame(width: 6, height: 6)

            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: metrics.icon(11), weight: .semibold))
                .foregroundStyle(MiniBoxTheme.signalGreen)

            Text("Tudo tranquilo")
                .font(metrics.font(11.5, weight: .medium))
                .foregroundStyle(Color.primary.opacity(0.86))
                .lineLimit(1)
        }
        .padding(.horizontal, metrics.space(10))
        .padding(.vertical, metrics.space(4.5))
        .background(
            Capsule(style: .continuous)
                .fill(MiniBoxTheme.signalGreen.opacity(0.10))
        )
        .overlay(
            Capsule(style: .continuous)
                .strokeBorder(MiniBoxTheme.signalGreen.opacity(0.26), lineWidth: 0.75)
        )
    }
}

private struct CalmRadarPill: View {
    @Environment(\.miniboxScale) private var metrics
    let signal: MiniBoxRadarSignal

    @State private var isHovering = false

    private var isElevated: Bool {
        signal.urgency >= .attention
    }

    var body: some View {
        Button {
            signal.onTap()
        } label: {
            HStack(spacing: metrics.space(6)) {
                Circle()
                    .fill(signal.accent)
                    .frame(width: 6, height: 6)

                Image(systemName: signal.symbolName)
                    .font(.system(size: metrics.icon(10.5), weight: .semibold))
                    .foregroundStyle(signal.accent)

                Text(signal.label)
                    .font(metrics.font(11.5, weight: isElevated ? .semibold : .medium))
                    .foregroundStyle(Color.primary.opacity(isHovering ? 0.98 : 0.88))
                    .lineLimit(1)
                    .layoutPriority(1)

                if let detail = signal.detail, !detail.isEmpty {
                    Text(detail)
                        .font(metrics.font(10.5, weight: .regular))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .frame(maxWidth: 160, alignment: .leading)
                }
            }
            .padding(.horizontal, metrics.space(10))
            .padding(.vertical, metrics.space(4.5))
            .background(
                Capsule(style: .continuous)
                    .fill(pillFill)
            )
            .overlay(
                Capsule(style: .continuous)
                    .strokeBorder(pillBorder, lineWidth: 0.75)
            )
            .contentShape(Capsule(style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            withAnimation(MiniBoxTheme.hoverAnimation) {
                isHovering = hovering
            }
        }
        .help(signal.detail.map { "\(signal.label) — \($0)" } ?? signal.label)
    }

    private var pillFill: Color {
        if isElevated {
            return signal.accent.opacity(isHovering ? 0.20 : 0.12)
        }
        return isHovering ? MiniBoxTheme.subtleHover : MiniBoxTheme.subtleFill
    }

    private var pillBorder: Color {
        if isElevated {
            return signal.accent.opacity(isHovering ? 0.52 : 0.34)
        }
        return isHovering ? MiniBoxTheme.hairlineStrong : MiniBoxTheme.hairline
    }
}
