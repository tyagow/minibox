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

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        super.viewWillMove(toWindow: newWindow)
        if newWindow == nil && isDraggingWindow {
            isDraggingWindow = false
            didMoveBeyondThreshold = false
            NSCursor.pop()
        }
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

    private static let collapsedSize = NSSize(width: 242, height: 62)
    private static let expandedSize = NSSize(width: 316, height: 252)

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
            onStartVoice: { [weak self] in
                self?.openVoiceQuickChat()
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

        guard contextStore.universalWidgetAutoHide && !contextStore.universalWidgetPinned else {
            return
        }

        hoverCollapseTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(280))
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
        withAnimation(.spring(response: 0.24, dampingFraction: 0.88)) {
            state.isExpanded = expanded
        }
        resizeForCurrentState(animated: animated)
    }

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

        let newX = state.expandsLeftward
            ? (currentFrame.maxX - targetSize.width)
            : currentFrame.minX
        let newY = state.expandsUpward
            ? currentFrame.minY
            : (currentFrame.maxY - targetSize.height)

        let clampedOrigin = Self.clampOriginToScreens(NSPoint(x: newX, y: newY), size: targetSize)
        panel.setFrame(NSRect(origin: clampedOrigin, size: targetSize), display: true, animate: false)
    }

    private func openVoiceQuickChat() {
        if !MiniBoxHandoff.shared.openQuickChatVoice() {
            openContextualQuickChat(prompt: nil, title: nil)
        }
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
            let x = state.expandsLeftward ? (savedTopOrigin.x - (size.width - Self.collapsedSize.width)) : savedTopOrigin.x
            let y = state.expandsUpward ? savedTopOrigin.y : (savedTopOrigin.y - (size.height - Self.collapsedSize.height))
            return Self.clampOriginToScreens(NSPoint(x: x, y: y), size: size)
        }
        return defaultOrigin(for: size)
    }

    private func defaultOrigin(for size: NSSize) -> NSPoint {
        let screen = NSScreen.main ?? NSScreen.screens.first
        let visible = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        return NSPoint(x: visible.minX + 18, y: visible.maxY - size.height - 14)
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
                hypot(center.x - lhs.frame.midX, center.y - lhs.frame.midY)
                    < hypot(center.x - rhs.frame.midX, center.y - rhs.frame.midY)
            })
            ?? screens[0]

        let visible = targetScreen.visibleFrame
        let minX = visible.minX + 4
        let maxX = max(minX, visible.maxX - size.width - 4)
        let minY = visible.minY + 4
        let maxY = max(minY, visible.maxY - size.height - 4)
        return NSPoint(x: min(max(origin.x, minX), maxX), y: min(max(origin.y, minY), maxY))
    }
}

// MARK: - Clean, Minimal Orbit Glass View (Zero Clutter)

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
    let onStartVoice: () -> Void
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
        return "MiniBox"
    }

    private var activeAppIcon: NSImage? {
        let path = contextStore.activeProfile?.appPath ?? contextStore.lastExternalAppPath
        let bundle = contextStore.activeProfile?.bundleIdentifier ?? contextStore.lastExternalBundleID
        return MiniBoxAppContextStore.appIcon(forPath: path, bundleIdentifier: bundle)
    }

    private var topUrgentSignal: MiniBoxRadarSignal? {
        _ = radar.revision
        let allowed = Set(registry.enabledApps.map(\.id))
        return radar.collectSignals(allowedAppIDs: allowed).first(where: { $0.urgency >= .attention })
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
        Group {
            if state.isExpanded {
                expandedUnifiedCard
                    .transition(.opacity.combined(with: .scale(scale: 0.97, anchor: state.expandsUpward ? .bottom : .top)))
            } else {
                compactPill
                    .transition(.opacity)
            }
        }
        .padding(11)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: contentAlignment)
        .background(Color.clear)
        .onHover { hovering in
            onHoverChanged(hovering)
        }
    }

    // MARK: - Compact Draggable Pill (1-Click Voice Always Ready)

    private var compactPill: some View {
        HStack(spacing: 8) {
            ZStack {
                if let icon = activeAppIcon {
                    Image(nsImage: icon)
                        .resizable()
                        .interpolation(.high)
                        .frame(width: 17, height: 17)
                        .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
                } else {
                    Image(systemName: "square.grid.2x2.fill")
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.88))
                }

                if topUrgentSignal != nil {
                    Circle()
                        .fill(MiniBoxTheme.signalAmber)
                        .frame(width: 6, height: 6)
                        .offset(x: 7, y: -7)
                }
            }
            .frame(width: 18, height: 18)

            VStack(alignment: .leading, spacing: 0.5) {
                Text(activeAppLabel)
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.94))
                    .lineLimit(1)

                Text(topUrgentSignal?.label ?? (contextStore.activeProfile?.enableDND == true ? "DND ativo" : "MiniBox"))
                    .font(.system(size: 9.5, weight: .medium))
                    .foregroundStyle(topUrgentSignal != nil ? MiniBoxTheme.signalAmber : .white.opacity(0.52))
                    .lineLimit(1)
            }

            Spacer(minLength: 4)

            // Direct 1-click Voice button right on the collapsed pill!
            Button(action: onStartVoice) {
                Image(systemName: "mic.fill")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.92))
                    .frame(width: 26, height: 26)
                    .background(Circle().fill(MiniBoxTheme.vermilion.opacity(0.85)))
            }
            .buttonStyle(.plain)
            .help("Falar com Prism agora (⌥⇧V)")
        }
        .padding(.leading, 11)
        .padding(.trailing, 7)
        .frame(height: 38)
        .background {
            ZStack {
                glassSurface(cornerRadius: 19, highlightAmber: topUrgentSignal != nil)
                MiniBoxUniversalDragHandle(onDragFinished: onDragFinished, onClick: onPillClicked)
            }
        }
        .contentShape(Capsule())
    }

    // MARK: - Single Clean Unified Card on Hover (No Stacked Clutter)

    private var expandedUnifiedCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            // Draggable Header
            HStack(spacing: 8) {
                if let icon = activeAppIcon {
                    Image(nsImage: icon)
                        .resizable()
                        .interpolation(.high)
                        .frame(width: 18, height: 18)
                        .clipShape(RoundedRectangle(cornerRadius: 4.5, style: .continuous))
                } else {
                    Image(systemName: "square.grid.2x2.fill")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.88))
                }

                Text(activeAppLabel)
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.95))
                    .lineLimit(1)

                if let folder = contextStore.activeDefaultWorkspacePath {
                    Text("📁 \(URL(fileURLWithPath: folder).lastPathComponent)")
                        .font(.system(size: 10, weight: .medium, design: .monospaced))
                        .foregroundStyle(Color(red: 0.56, green: 0.84, blue: 1.0))
                        .lineLimit(1)
                }

                Spacer(minLength: 4)

                iconButton(
                    symbol: contextStore.universalWidgetPinned ? "pin.fill" : "pin",
                    tint: contextStore.universalWidgetPinned ? MiniBoxTheme.signalAmber : .white.opacity(0.55),
                    help: contextStore.universalWidgetPinned ? "Desafixar" : "Fixar aberto",
                    action: onTogglePin
                )
                iconButton(
                    symbol: "slider.horizontal.3",
                    tint: .white.opacity(0.72),
                    help: "Perfis por App",
                    action: onConfigureCurrentApp
                )
            }
            .padding(.horizontal, 2)
            .background(MiniBoxUniversalDragHandle(onDragFinished: onDragFinished, onClick: onPillClicked))

            // Optional 1-line alert ONLY when something actually needs attention
            if let urgent = topUrgentSignal {
                Button(action: urgent.onTap) {
                    HStack(spacing: 6) {
                        Circle()
                            .fill(urgent.accent)
                            .frame(width: 6, height: 6)
                        Text(urgent.label)
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(.white.opacity(0.95))
                            .lineLimit(1)
                        Spacer()
                        Image(systemName: "arrow.up.right")
                            .font(.system(size: 9.5, weight: .semibold))
                            .foregroundStyle(.white.opacity(0.5))
                    }
                    .padding(.horizontal, 9)
                    .padding(.vertical, 6)
                    .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(urgent.accent.opacity(0.16)))
                }
                .buttonStyle(.plain)
            }

            // Clean 2×2 Primary Grid with real shortcuts
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 7), GridItem(.flexible(), spacing: 7)], spacing: 7) {
                actionTile(
                    title: "Voz",
                    shortcut: "⌥⇧V",
                    symbol: "mic.fill",
                    accent: MiniBoxTheme.vermilion,
                    emphasized: true,
                    action: onStartVoice
                )

                actionTile(
                    title: "Prism / Pi",
                    shortcut: "⌥⇧Space",
                    symbol: "diamond.fill",
                    accent: Color(red: 0.45, green: 0.65, blue: 1.0),
                    emphasized: false
                ) {
                    onOpenQuickChat(nil, nil)
                }

                actionTile(
                    title: "Ticker",
                    shortcut: "⌘⇧T",
                    symbol: "dot.radiowaves.left.and.right",
                    accent: MiniBoxTheme.signalAmber,
                    emphasized: false
                ) {
                    onLaunchMiniApp("ticker")
                }

                actionTile(
                    title: "SnapShot",
                    shortcut: "⌘⇧X",
                    symbol: "camera.viewfinder",
                    accent: MiniBoxTheme.signalGreen,
                    emphasized: false
                ) {
                    onLaunchMiniApp("snapshot")
                }
            }

            // Minimal footer strip
            HStack(spacing: 6) {
                subtleChip("Resumo ⌘⇧E") {
                    onLaunchMiniApp("prism")
                }
                subtleChip("Digest") {
                    onLaunchMiniApp("digest")
                }
                subtleChip("⌘K", action: onOpenPalette)
                Spacer(minLength: 2)
                subtleChip("Hub", action: onOpenHub)
            }
        }
        .padding(12)
        .background(glassSurface(cornerRadius: 16, highlightAmber: topUrgentSignal != nil))
    }

    // MARK: - Subcomponents

    private func actionTile(
        title: String,
        shortcut: String,
        symbol: String,
        accent: Color,
        emphasized: Bool,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Image(systemName: symbol)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(emphasized ? .white : accent)
                    .frame(width: 24, height: 24)
                    .background(Circle().fill(emphasized ? accent : accent.opacity(0.16)))

                VStack(alignment: .leading, spacing: 1) {
                    Text(title)
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.95))
                        .lineLimit(1)
                    Text(shortcut)
                        .font(.system(size: 9.5, weight: .medium, design: .monospaced))
                        .foregroundStyle(.white.opacity(0.48))
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 8)
            .background(
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .fill(emphasized ? accent.opacity(0.20) : Color.white.opacity(0.06))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .strokeBorder(emphasized ? accent.opacity(0.45) : Color.white.opacity(0.09), lineWidth: 0.75)
            )
        }
        .buttonStyle(.plain)
    }

    private func subtleChip(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(.white.opacity(0.68))
                .padding(.horizontal, 7)
                .padding(.vertical, 3.5)
                .background(Capsule().fill(Color.white.opacity(0.06)))
        }
        .buttonStyle(.plain)
    }

    private func iconButton(symbol: String, tint: Color, help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundStyle(tint)
                .frame(width: 22, height: 22)
                .background(Circle().fill(Color.white.opacity(0.07)))
        }
        .buttonStyle(.plain)
        .help(help)
    }

    private func glassSurface(cornerRadius: CGFloat, highlightAmber: Bool) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        return ZStack {
            VisualEffectBlur(material: .hudWindow, blendingMode: .behindWindow)
            Color(red: 0.06, green: 0.065, blue: 0.085).opacity(0.76)
        }
        .clipShape(shape)
        .overlay(
            shape.strokeBorder(
                highlightAmber ? MiniBoxTheme.signalAmber.opacity(0.48) : Color.white.opacity(0.18),
                lineWidth: 0.8
            )
        )
        .shadow(color: .black.opacity(0.36), radius: 14, y: 7)
    }
}
