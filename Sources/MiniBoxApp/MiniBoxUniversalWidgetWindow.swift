import AppKit
import MiniBoxCore
import Observation
import SwiftUI

// MARK: - Non-Activating Orbit Hover Panel (Zero Space Switching, APPKIT-001 Compliant)

@MainActor
final class MiniBoxUniversalWidgetPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    init(contentRect: NSRect) {
        super.init(
            contentRect: contentRect,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        isFloatingPanel = true
        level = .floating
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        hidesOnDeactivate = false
        isMovable = false
        isMovableByWindowBackground = false
        acceptsMouseMovedEvents = true
        animationBehavior = .none
    }
}

// MARK: - Non-Blocking Native AppKit Drag Handle (120Hz Smooth, Multi-Monitor, Zero Modal Loop)

private final class MiniBoxUniversalDragNSView: NSView {
    var onDragFinished: ((NSPoint) -> Void)?
    var onClick: (() -> Void)?

    private var dragStartMouse: NSPoint = .zero
    private var dragStartOrigin: NSPoint = .zero
    private var didMoveBeyondThreshold = false
    private var isDraggingWindow = false

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: isDraggingWindow ? .closedHand : .openHand)
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool {
        true
    }

    override func mouseDown(with event: NSEvent) {
        guard let window else { return }
        dragStartMouse = NSEvent.mouseLocation
        dragStartOrigin = window.frame.origin
        didMoveBeyondThreshold = false
        isDraggingWindow = true
        NSCursor.closedHand.push()
    }

    override func mouseDragged(with event: NSEvent) {
        guard isDraggingWindow, let window else { return }
        let current = NSEvent.mouseLocation
        let dx = current.x - dragStartMouse.x
        let dy = current.y - dragStartMouse.y
        if !didMoveBeyondThreshold, hypot(dx, dy) > 3.5 {
            didMoveBeyondThreshold = true
        }
        guard didMoveBeyondThreshold else { return }
        let proposed = NSPoint(x: dragStartOrigin.x + dx, y: dragStartOrigin.y + dy)
        let clamped = MiniBoxUniversalWidgetController.clampOriginToScreens(proposed, size: window.frame.size)
        window.setFrameOrigin(clamped)
    }

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        super.viewWillMove(toWindow: newWindow)
        if newWindow == nil && isDraggingWindow {
            isDraggingWindow = false
            didMoveBeyondThreshold = false
            NSCursor.pop()
        }
    }

    override func mouseUp(with event: NSEvent) {
        guard isDraggingWindow else { return }
        isDraggingWindow = false
        NSCursor.pop()
        if didMoveBeyondThreshold, let window {
            onDragFinished?(window.frame.origin)
        } else {
            onClick?()
        }
        didMoveBeyondThreshold = false
    }
}

private struct MiniBoxUniversalDragHandle: NSViewRepresentable {
    let onDragFinished: (NSPoint) -> Void
    let onClick: () -> Void

    func makeNSView(context: Context) -> MiniBoxUniversalDragNSView {
        let view = MiniBoxUniversalDragNSView()
        view.onDragFinished = onDragFinished
        view.onClick = onClick
        return view
    }

    func updateNSView(_ nsView: MiniBoxUniversalDragNSView, context: Context) {
        nsView.onDragFinished = onDragFinished
        nsView.onClick = onClick
    }
}

// MARK: - Universal Hover Widget State & Controller

@MainActor
@Observable
final class MiniBoxUniversalWidgetState {
    var isExpanded = false
    var expandsUpward = false
    var expandsLeftward = false
}

@MainActor
final class MiniBoxUniversalWidgetController {
    private let registry: MiniAppRegistry
    private let contextStore: MiniBoxAppContextStore
    private let state = MiniBoxUniversalWidgetState()

    private let onOpenHub: () -> Void
    private let onOpenPalette: () -> Void
    private let onConfigureCurrentApp: () -> Void

    private var panel: MiniBoxUniversalWidgetPanel?
    private var hoverCollapseTask: Task<Void, Never>?
    private var isPointerInside = false

    private static let collapsedSize = NSSize(width: 268, height: 64)
    private static let expandedSize = NSSize(width: 382, height: 396)
    private static let windowPadding: CGFloat = 14

    init(
        registry: MiniAppRegistry,
        contextStore: MiniBoxAppContextStore = .shared,
        onOpenHub: @escaping () -> Void,
        onOpenPalette: @escaping () -> Void,
        onConfigureCurrentApp: @escaping () -> Void
    ) {
        self.registry = registry
        self.contextStore = contextStore
        self.onOpenHub = onOpenHub
        self.onOpenPalette = onOpenPalette
        self.onConfigureCurrentApp = onConfigureCurrentApp

        contextStore.addObserver(id: "minibox.universal-widget", deliverInitial: false) { [weak self] _ in
            self?.syncVisibilityForContext()
        }
    }

    var isVisible: Bool {
        panel?.isVisible ?? false
    }

    func syncVisibilityForContext() {
        guard NSApp != nil else { return }
        let globallyEnabled = contextStore.universalWidgetEnabled
        let allowedForActiveApp = contextStore.activeProfile?.showUniversalWidget ?? true
        if globallyEnabled && allowedForActiveApp {
            show()
        } else {
            hide()
        }
    }

    func show() {
        guard NSApp != nil else { return }
        let shouldStartExpanded = !contextStore.universalWidgetAutoHide || contextStore.universalWidgetPinned
        state.isExpanded = shouldStartExpanded

        if let panel {
            if !panel.isVisible {
                panel.orderFrontRegardless()
            }
            resizeForCurrentState(animated: false)
            return
        }

        let collapsedAnchor = contextStore.savedWidgetOrigin() ?? defaultOrigin(for: Self.collapsedSize)
        if shouldStartExpanded {
            updateExpansionDirection(forCollapsedOrigin: collapsedAnchor)
        } else {
            state.expandsUpward = false
            state.expandsLeftward = false
        }

        let initialSize = shouldStartExpanded ? Self.expandedSize : Self.collapsedSize
        let origin = resolvedInitialOrigin(for: initialSize)
        let newPanel = MiniBoxUniversalWidgetPanel(
            contentRect: NSRect(origin: origin, size: initialSize)
        )
        let rootView = MiniBoxUniversalWidgetView(
            registry: registry,
            contextStore: contextStore,
            state: state,
            onHoverChanged: { [weak self] hovering in
                self?.handleHoverChanged(hovering)
            },
            onDragFinished: { [weak self] origin in
                self?.persistAnchoredOrigin(from: origin)
            },
            onPillClicked: { [weak self] in
                self?.toggleExpandedManually()
            },
            onTogglePin: { [weak self] in
                self?.togglePin()
            },
            onToggleAutoHide: { [weak self] in
                self?.toggleAutoHide()
            },
            onConfigureCurrentApp: { [weak self] in
                self?.onConfigureCurrentApp()
            },
            onOpenQuickChat: { [weak self] prompt, title in
                self?.openContextualQuickChat(prompt: prompt, title: title)
            },
            onLaunchMiniApp: { [weak self] appID in
                self?.registry.launch(appID)
            },
            onOpenPalette: { [weak self] in
                self?.onOpenPalette()
            },
            onOpenHub: { [weak self] in
                self?.onOpenHub()
            }
        )
        let hosting = NSHostingView(rootView: rootView)
        hosting.wantsLayer = true
        hosting.layer?.backgroundColor = NSColor.clear.cgColor
        newPanel.contentView = hosting
        newPanel.orderFrontRegardless()
        self.panel = newPanel
    }

    func hide() {
        hoverCollapseTask?.cancel()
        hoverCollapseTask = nil
        isPointerInside = false
        panel?.orderOut(nil)
    }

    func toggle() {
        contextStore.universalWidgetEnabled.toggle()
        syncVisibilityForContext()
    }

    func resetPosition() {
        contextStore.clearSavedWidgetOrigin()
        guard let panel else { return }
        let targetOrigin = defaultOrigin(for: panel.frame.size)
        panel.setFrameOrigin(targetOrigin)
        persistAnchoredOrigin(from: targetOrigin)
    }

    // MARK: - Hover & Expansion Lifecycle

    private func handleHoverChanged(_ hovering: Bool) {
        isPointerInside = hovering
        hoverCollapseTask?.cancel()
        hoverCollapseTask = nil

        if hovering {
            if !state.isExpanded {
                setExpanded(true, animated: true)
            }
            return
        }

        // Keep open if pinned or auto-hide is turned off
        guard contextStore.universalWidgetAutoHide && !contextStore.universalWidgetPinned else {
            return
        }

        hoverCollapseTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(300))
            guard !Task.isCancelled, let self, !self.isPointerInside else { return }
            guard self.contextStore.universalWidgetAutoHide && !self.contextStore.universalWidgetPinned else { return }
            self.setExpanded(false, animated: true)
        }
    }

    private func toggleExpandedManually() {
        setExpanded(!state.isExpanded, animated: true)
    }

    private func togglePin() {
        contextStore.universalWidgetPinned.toggle()
        if contextStore.universalWidgetPinned {
            setExpanded(true, animated: true)
        } else if contextStore.universalWidgetAutoHide && !isPointerInside {
            setExpanded(false, animated: true)
        }
    }

    private func toggleAutoHide() {
        contextStore.universalWidgetAutoHide.toggle()
        if !contextStore.universalWidgetAutoHide {
            setExpanded(true, animated: true)
        } else if !contextStore.universalWidgetPinned && !isPointerInside {
            setExpanded(false, animated: true)
        }
    }

    private func setExpanded(_ expanded: Bool, animated: Bool) {
        guard state.isExpanded != expanded else { return }
        if expanded {
            updateExpansionDirection()
        }
        withAnimation(.spring(response: 0.28, dampingFraction: 0.86)) {
            state.isExpanded = expanded
        }
        resizeForCurrentState(animated: animated)
    }

    /// Decides whether the expanded spatial canvas blooms downward/upward and rightward/leftward
    /// once at expansion time, locking both anchors through the matching collapse so hovering near
    /// the screen midpoint produces zero horizontal or vertical drift.
    private func updateExpansionDirection() {
        guard let panel else { return }
        updateExpansionDirection(forCollapsedOrigin: panel.frame.origin)
    }

    private func updateExpansionDirection(forCollapsedOrigin collapsedOrigin: NSPoint) {
        let screen = panel?.screen
            ?? NSScreen.screens.first(where: { $0.frame.contains(collapsedOrigin) })
            ?? NSScreen.main
            ?? NSScreen.screens.first
        guard let visible = screen?.visibleFrame else {
            state.expandsUpward = false
            state.expandsLeftward = false
            return
        }
        let spaceBelow = collapsedOrigin.y - visible.minY
        let neededHeightGrowth = Self.expandedSize.height - Self.collapsedSize.height
        state.expandsUpward = spaceBelow < (neededHeightGrowth + 24)

        let spaceRight = visible.maxX - collapsedOrigin.x
        state.expandsLeftward = spaceRight < (Self.expandedSize.width + 16)
    }

    private func resizeForCurrentState(animated: Bool) {
        guard let panel else { return }
        let currentFrame = panel.frame
        let targetSize = state.isExpanded ? Self.expandedSize : Self.collapsedSize
        guard abs(currentFrame.width - targetSize.width) > 0.5
            || abs(currentFrame.height - targetSize.height) > 0.5 else {
            return
        }

        // Anchor X consistently using the locked expandsLeftward direction for both expand and collapse.
        let newX = state.expandsLeftward
            ? (currentFrame.maxX - targetSize.width)
            : currentFrame.minX

        // Anchor Y so the pill capsule stays physically under the user's pointer!
        let newY: CGFloat
        if state.expandsUpward {
            // Pill sits at the bottom of the panel -> keep minY anchored
            newY = currentFrame.minY
        } else {
            // Pill sits at the top of the panel -> keep maxY anchored
            newY = currentFrame.maxY - targetSize.height
        }

        let clampedOrigin = Self.clampOriginToScreens(NSPoint(x: newX, y: newY), size: targetSize)
        let targetFrame = NSRect(origin: clampedOrigin, size: targetSize)
        panel.setFrame(targetFrame, display: true, animate: false)
    }

    private func openContextualQuickChat(prompt: String?, title: String?) {
        let workspacePath = contextStore.activeDefaultWorkspacePath
        if let openWithContext = MiniBoxHandoff.shared.onOpenQuickChatWithContext {
            openWithContext(prompt ?? "", title, workspacePath)
        } else {
            registry.launch("prism")
        }
    }

    // MARK: - Multi-Monitor Geometry Helpers

    private func resolvedInitialOrigin(for size: NSSize) -> NSPoint {
        if let savedTopOrigin = contextStore.savedWidgetOrigin() {
            // savedWidgetOrigin stores the anchor point (origin of collapsed pill frame)
            let x = state.expandsLeftward ? (savedTopOrigin.x - (size.width - Self.collapsedSize.width)) : savedTopOrigin.x
            let y = state.expandsUpward ? savedTopOrigin.y : (savedTopOrigin.y - (size.height - Self.collapsedSize.height))
            return Self.clampOriginToScreens(NSPoint(x: x, y: y), size: size)
        }
        return defaultOrigin(for: size)
    }

    private func defaultOrigin(for size: NSSize) -> NSPoint {
        let screen = NSScreen.main ?? NSScreen.screens.first
        let visible = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let x = visible.minX + 18
        let y = visible.maxY - size.height - 14
        return NSPoint(x: x, y: y)
    }

    private func persistAnchoredOrigin(from origin: NSPoint) {
        guard let panel else {
            contextStore.saveWidgetOrigin(origin)
            return
        }
        let anchorX = state.expandsLeftward
            ? (origin.x + panel.frame.width - Self.collapsedSize.width)
            : origin.x
        let anchorY = state.expandsUpward
            ? origin.y
            : (origin.y + panel.frame.height - Self.collapsedSize.height)
        contextStore.saveWidgetOrigin(NSPoint(x: anchorX, y: anchorY))
    }

    static func clampOriginToScreens(_ origin: NSPoint, size: NSSize) -> NSPoint {
        let screens = NSScreen.screens
        guard !screens.isEmpty else { return origin }
        let center = NSPoint(x: origin.x + size.width / 2, y: origin.y + size.height / 2)
        let targetScreen = screens.first(where: { $0.frame.contains(center) })
            ?? screens.min(by: { lhs, rhs in
                let dl = hypot(center.x - lhs.frame.midX, center.y - lhs.frame.midY)
                let dr = hypot(center.x - rhs.frame.midX, center.y - rhs.frame.midY)
                return dl < dr
            })
            ?? screens[0]

        let visible = targetScreen.visibleFrame
        let minX = visible.minX + 4
        let maxX = max(minX, visible.maxX - size.width - 4)
        let minY = visible.minY + 4
        let maxY = max(minY, visible.maxY - size.height - 4)

        return NSPoint(
            x: min(max(origin.x, minX), maxX),
            y: min(max(origin.y, minY), maxY)
        )
    }
}

// MARK: - Spatial Orbit Glass View

private struct MiniBoxUniversalWidgetView: View {
    let registry: MiniAppRegistry
    @Bindable var contextStore: MiniBoxAppContextStore
    @Bindable var state: MiniBoxUniversalWidgetState

    let onHoverChanged: (Bool) -> Void
    let onDragFinished: (NSPoint) -> Void
    let onPillClicked: () -> Void
    let onTogglePin: () -> Void
    let onToggleAutoHide: () -> Void
    let onConfigureCurrentApp: () -> Void
    let onOpenQuickChat: (String?, String?) -> Void
    let onLaunchMiniApp: (String) -> Void
    let onOpenPalette: () -> Void
    let onOpenHub: () -> Void

    @Bindable private var radar = MiniBoxCalmRadar.shared

    private var activeAppLabel: String {
        if let profile = contextStore.activeProfile {
            return profile.appName
        }
        if !contextStore.lastExternalAppName.isEmpty {
            return contextStore.lastExternalAppName
        }
        return "Desktop"
    }

    private var activeAppIcon: NSImage? {
        let path = contextStore.activeProfile?.appPath ?? contextStore.lastExternalAppPath
        let bundle = contextStore.activeProfile?.bundleIdentifier ?? contextStore.lastExternalBundleID
        return MiniBoxAppContextStore.appIcon(forPath: path, bundleIdentifier: bundle)
    }

    private var liveSignals: [MiniBoxRadarSignal] {
        _ = radar.revision
        let allowed = Set(registry.enabledApps.map(\.id))
        return radar.collectSignals(allowedAppIDs: allowed)
    }

    private var topUrgentSignal: MiniBoxRadarSignal? {
        liveSignals.first(where: { $0.urgency >= .attention })
    }

    private var contentAlignment: Alignment {
        switch (state.expandsUpward, state.expandsLeftward) {
        case (false, false): return .topLeading
        case (false, true): return .topTrailing
        case (true, false): return .bottomLeading
        case (true, true): return .bottomTrailing
        }
    }

    var body: some View {
        VStack(alignment: state.expandsLeftward ? .trailing : .leading, spacing: 8) {
            if state.expandsUpward {
                if state.isExpanded {
                    expandedSpatialIslands
                        .transition(.opacity.combined(with: .scale(scale: 0.96, anchor: state.expandsLeftward ? .bottomTrailing : .bottomLeading)))
                }
                compactHeaderPill
            } else {
                compactHeaderPill
                if state.isExpanded {
                    expandedSpatialIslands
                        .transition(.opacity.combined(with: .scale(scale: 0.96, anchor: state.expandsLeftward ? .topTrailing : .topLeading)))
                }
            }
            Spacer(minLength: 0)
        }
        .padding(12)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: contentAlignment)
        .background(Color.clear)
        .onHover { hovering in
            onHoverChanged(hovering)
        }
    }

    // MARK: - Compact Draggable Orbit Pill (Always Visible & Smoothly Movable)

    private var compactHeaderPill: some View {
        HStack(spacing: 8) {
            // Left: Live status / active app icon
            ZStack {
                if let icon = activeAppIcon {
                    Image(nsImage: icon)
                        .resizable()
                        .interpolation(.high)
                        .frame(width: 18, height: 18)
                        .clipShape(RoundedRectangle(cornerRadius: 4.5, style: .continuous))
                } else {
                    Image(systemName: contextStore.activeProfile?.symbolName ?? "square.grid.2x2.fill")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(Color.white.opacity(0.9))
                }

                if topUrgentSignal != nil {
                    Circle()
                        .fill(MiniBoxTheme.signalAmber)
                        .frame(width: 6.5, height: 6.5)
                        .overlay(Circle().stroke(Color.black.opacity(0.6), lineWidth: 1))
                        .offset(x: 7, y: -7)
                }
            }
            .frame(width: 20, height: 20)

            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 5) {
                    Text(activeAppLabel)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(Color.white.opacity(0.95))
                        .lineLimit(1)

                    if contextStore.activeProfile?.enableDND == true {
                        Text("DND")
                            .font(.system(size: 8.5, weight: .bold, design: .monospaced))
                            .foregroundStyle(Color(red: 0.80, green: 0.72, blue: 1.0))
                            .padding(.horizontal, 4.5)
                            .padding(.vertical, 1)
                            .background(Capsule().fill(Color.purple.opacity(0.28)))
                    }
                }

                Text(pillSubtitle)
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(topUrgentSignal != nil ? MiniBoxTheme.signalAmber : Color.white.opacity(0.58))
                    .lineLimit(1)
            }

            Spacer(minLength: 4)

            if state.isExpanded {
                HStack(spacing: 4) {
                    miniHeaderIconButton(
                        symbol: contextStore.universalWidgetPinned ? "pin.fill" : "pin",
                        tint: contextStore.universalWidgetPinned ? MiniBoxTheme.signalAmber : Color.white.opacity(0.62),
                        help: contextStore.universalWidgetPinned ? "Desafixar widget" : "Fixar widget aberto",
                        action: onTogglePin
                    )
                    miniHeaderIconButton(
                        symbol: "slider.horizontal.3",
                        tint: Color.white.opacity(0.76),
                        help: "Configurar perfil de \(activeAppLabel)",
                        action: onConfigureCurrentApp
                    )
                }
            } else {
                Image(systemName: "chevron.down")
                    .font(.system(size: 9.5, weight: .semibold))
                    .foregroundStyle(Color.white.opacity(0.45))
                    .padding(.trailing, 2)
            }
        }
        .padding(.horizontal, 12)
        .frame(height: 40)
        .background {
            ZStack {
                orbitGlassFill(cornerRadius: 20, highlightAccent: topUrgentSignal != nil)
                MiniBoxUniversalDragHandle(
                    onDragFinished: onDragFinished,
                    onClick: onPillClicked
                )
            }
        }
        .contentShape(Capsule())
    }

    private var pillSubtitle: String {
        if let urgent = topUrgentSignal {
            return urgent.label
        }
        if let profile = contextStore.activeProfile {
            return profile.ruleSummary
        }
        return "MiniBox · Passe o mouse"
    }

    // MARK: - Expanded Spatial Orbit Islands

    private var expandedSpatialIslands: some View {
        VStack(alignment: .leading, spacing: 8) {
            // Island 1: Active App Context Card (Workspace / Quick Prompt / Configure)
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 6) {
                    Text(contextStore.activeProfile != nil ? "PERFIL ATIVO" : "SEM PERFIL PARA ESTE APP")
                        .font(.system(size: 9.5, weight: .bold, design: .monospaced))
                        .foregroundStyle(Color.white.opacity(0.46))

                    Spacer()

                    if let profile = contextStore.activeProfile, !profile.focusChannels.isEmpty {
                        Text(profile.focusChannels.prefix(2).map { "#\($0)" }.joined(separator: " "))
                            .font(.system(size: 10, weight: .medium, design: .monospaced))
                            .foregroundStyle(Color(red: 0.56, green: 0.84, blue: 1.0))
                            .lineLimit(1)
                    }
                }

                if let profile = contextStore.activeProfile {
                    if let folderPath = contextStore.activeDefaultWorkspacePath {
                        let folderName = URL(fileURLWithPath: folderPath).lastPathComponent
                        Button {
                            onOpenQuickChat(profile.quickPromptHint, "Pi · \(profile.appName)")
                        } label: {
                            HStack(spacing: 8) {
                                Image(systemName: "bolt.fill")
                                    .font(.system(size: 11, weight: .bold))
                                    .foregroundStyle(Color(red: 0.45, green: 0.78, blue: 1.0))
                                VStack(alignment: .leading, spacing: 1) {
                                    Text("Abrir ⚡ Pi em 📁 \(folderName)")
                                        .font(.system(size: 11.5, weight: .semibold))
                                        .foregroundStyle(Color.white.opacity(0.95))
                                        .lineLimit(1)
                                    if let hint = profile.quickPromptHint {
                                        Text(hint)
                                            .font(.system(size: 10.5))
                                            .foregroundStyle(Color.white.opacity(0.62))
                                            .lineLimit(1)
                                    }
                                }
                                Spacer(minLength: 4)
                                Image(systemName: "arrow.up.right")
                                    .font(.system(size: 10, weight: .semibold))
                                    .foregroundStyle(Color.white.opacity(0.55))
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 8)
                            .background(
                                RoundedRectangle(cornerRadius: 11, style: .continuous)
                                    .fill(Color.white.opacity(0.08))
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: 11, style: .continuous)
                                    .strokeBorder(Color.white.opacity(0.14), lineWidth: 0.75)
                            )
                        }
                        .buttonStyle(.plain)
                    } else if let hint = profile.quickPromptHint {
                        Button {
                            onOpenQuickChat(hint, "Pi · \(profile.appName)")
                        } label: {
                            HStack(spacing: 8) {
                                Image(systemName: "sparkles")
                                    .font(.system(size: 11, weight: .semibold))
                                    .foregroundStyle(Color(red: 0.58, green: 0.76, blue: 1.0))
                                Text(hint)
                                    .font(.system(size: 11.5, weight: .medium))
                                    .foregroundStyle(Color.white.opacity(0.90))
                                    .lineLimit(2)
                                    .multilineTextAlignment(.leading)
                                Spacer(minLength: 4)
                                Image(systemName: "arrow.up.right")
                                    .font(.system(size: 10, weight: .semibold))
                                    .foregroundStyle(Color.white.opacity(0.5))
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 8)
                            .background(
                                RoundedRectangle(cornerRadius: 11, style: .continuous)
                                    .fill(Color.white.opacity(0.07))
                            )
                        }
                        .buttonStyle(.plain)
                    }
                } else {
                    Button {
                        onConfigureCurrentApp()
                    } label: {
                        HStack(spacing: 7) {
                            Image(systemName: "plus.circle.fill")
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(MiniBoxTheme.signalAmber)
                            Text("Criar regra de Hover para \(activeAppLabel)")
                                .font(.system(size: 11.5, weight: .semibold))
                                .foregroundStyle(Color.white.opacity(0.92))
                                .lineLimit(1)
                            Spacer()
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 8)
                        .background(
                            RoundedRectangle(cornerRadius: 11, style: .continuous)
                                .fill(Color.white.opacity(0.07))
                        )
                    }
                    .buttonStyle(.plain)
                }

                // Live Calm Radar signals (e.g., pending Ticker 2-way actions)
                if !liveSignals.isEmpty {
                    VStack(spacing: 5) {
                        ForEach(liveSignals.prefix(2)) { signal in
                            Button {
                                signal.onTap()
                            } label: {
                                HStack(spacing: 7) {
                                    Image(systemName: signal.symbolName)
                                        .font(.system(size: 11, weight: .semibold))
                                        .foregroundStyle(signal.accent)
                                    Text(signal.label)
                                        .font(.system(size: 11.5, weight: .semibold))
                                        .foregroundStyle(Color.white.opacity(0.94))
                                        .lineLimit(1)
                                    if let detail = signal.detail, !detail.isEmpty {
                                        Text("· \(detail)")
                                            .font(.system(size: 10.5))
                                            .foregroundStyle(Color.white.opacity(0.52))
                                            .lineLimit(1)
                                    }
                                    Spacer()
                                }
                                .padding(.horizontal, 9)
                                .padding(.vertical, 6)
                                .background(
                                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                                        .fill(signal.accent.opacity(0.14))
                                )
                                .overlay(
                                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                                        .strokeBorder(signal.accent.opacity(0.28), lineWidth: 0.75)
                                )
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
            .padding(12)
            .background(orbitGlassFill(cornerRadius: 16, highlightAccent: false))

            // Island 2: Instant Mini-App Spatial Launchpad
            HStack(spacing: 6) {
                spatialActionTile(
                    title: "Ticker",
                    symbol: "dot.radiowaves.left.and.right",
                    accent: MiniBoxTheme.signalAmber
                ) {
                    onLaunchMiniApp("ticker")
                }

                spatialActionTile(
                    title: "⚡ Pi",
                    symbol: "bolt.circle.fill",
                    accent: Color(red: 0.42, green: 0.62, blue: 1.0)
                ) {
                    onOpenQuickChat(nil, nil)
                }

                spatialActionTile(
                    title: "SnapShot",
                    symbol: "camera.viewfinder",
                    accent: MiniBoxTheme.vermilion
                ) {
                    onLaunchMiniApp("snapshot")
                }

                spatialActionTile(
                    title: "Digest",
                    symbol: "tray.full.fill",
                    accent: MiniBoxTheme.signalGreen
                ) {
                    onLaunchMiniApp("digest")
                }
            }
            .padding(8)
            .background(orbitGlassFill(cornerRadius: 16, highlightAccent: false))

            // Island 3: Calm Footer Controls
            HStack(spacing: 6) {
                footerChip(
                    title: contextStore.universalWidgetAutoHide ? "Auto-Hide ON" : "Sempre Aberto",
                    symbol: contextStore.universalWidgetAutoHide ? "eye.slash" : "eye",
                    isActive: contextStore.universalWidgetAutoHide,
                    action: onToggleAutoHide
                )

                footerChip(
                    title: "⌘K",
                    symbol: "magnifyingglass",
                    isActive: false,
                    action: onOpenPalette
                )

                footerChip(
                    title: "Perfis",
                    symbol: "app.badge.checkmark",
                    isActive: contextStore.activeProfile != nil,
                    action: onConfigureCurrentApp
                )

                Spacer(minLength: 2)

                footerChip(
                    title: "Hub",
                    symbol: "square.grid.2x2",
                    isActive: false,
                    action: onOpenHub
                )
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .background(orbitGlassFill(cornerRadius: 14, highlightAccent: false))
        }
    }

    // MARK: - Subcomponents

    private func spatialActionTile(
        title: String,
        symbol: String,
        accent: Color,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            VStack(spacing: 5) {
                Image(systemName: symbol)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(accent)
                Text(title)
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(Color.white.opacity(0.90))
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 9)
            .background(
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .fill(Color.white.opacity(0.06))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .strokeBorder(Color.white.opacity(0.11), lineWidth: 0.7)
            )
        }
        .buttonStyle(.plain)
    }

    private func footerChip(
        title: String,
        symbol: String,
        isActive: Bool,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Image(systemName: symbol)
                    .font(.system(size: 9.5, weight: .semibold))
                Text(title)
                    .font(.system(size: 10, weight: .semibold))
                    .lineLimit(1)
            }
            .foregroundStyle(isActive ? Color.white : Color.white.opacity(0.72))
            .padding(.horizontal, 7.5)
            .padding(.vertical, 4)
            .background(
                Capsule(style: .continuous)
                    .fill(isActive ? Color.white.opacity(0.16) : Color.white.opacity(0.06))
            )
        }
        .buttonStyle(.plain)
    }

    private func miniHeaderIconButton(
        symbol: String,
        tint: Color,
        help: String,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(tint)
                .frame(width: 24, height: 24)
                .background(Circle().fill(Color.white.opacity(0.08)))
        }
        .buttonStyle(.plain)
        .help(help)
    }

    private func orbitGlassFill(cornerRadius: CGFloat, highlightAccent: Bool) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        return ZStack {
            VisualEffectBlur(material: .hudWindow, blendingMode: .behindWindow)
            Color(red: 0.055, green: 0.06, blue: 0.085).opacity(0.74)
            LinearGradient(
                colors: [
                    Color.white.opacity(0.09),
                    Color.white.opacity(0.015),
                    (highlightAccent ? MiniBoxTheme.signalAmber : Color.blue).opacity(0.06)
                ],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
        }
        .clipShape(shape)
        .overlay(
            shape.strokeBorder(
                LinearGradient(
                    colors: [
                        highlightAccent ? MiniBoxTheme.signalAmber.opacity(0.55) : Color.white.opacity(0.30),
                        Color.white.opacity(0.10),
                        Color.white.opacity(0.05)
                    ],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                ),
                lineWidth: highlightAccent ? 1.0 : 0.8
            )
        )
        .shadow(color: Color.black.opacity(0.36), radius: 14, y: 7)
        .shadow(color: Color.black.opacity(0.18), radius: 3, y: 1)
    }
}
