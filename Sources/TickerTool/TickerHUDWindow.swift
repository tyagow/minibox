import AppKit
import MiniBoxCore
import Observation
import SwiftUI

// MARK: - Swappable HUD View Modes (Rule R06)

public enum TickerHUDViewMode: String, CaseIterable, Identifiable, Codable, Sendable {
    case strip
    case inboxStack = "inbox_stack"
    case calmPill = "calm_pill"

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .strip: return "Billboard Strip"
        case .inboxStack: return "AI Inbox Stack"
        case .calmPill: return "Calm Pill"
        }
    }

    public var shortLabel: String {
        switch self {
        case .strip: return "Strip"
        case .inboxStack: return "Inbox"
        case .calmPill: return "Pill"
        }
    }

    public var symbolName: String {
        switch self {
        case .strip: return "rectangle.split.3x1"
        case .inboxStack: return "rectangle.stack.fill"
        case .calmPill: return "bell.badge"
        }
    }

    public var next: TickerHUDViewMode {
        switch self {
        case .strip: return .inboxStack
        case .inboxStack: return .calmPill
        case .calmPill: return .strip
        }
    }
}

@MainActor
@Observable
public final class TickerHUDModeStore {
    public static let shared = TickerHUDModeStore()
    public nonisolated static let viewModeKey = "minibox.ticker.hudViewMode"

    public var viewMode: TickerHUDViewMode {
        didSet {
            defaults.set(viewMode.rawValue, forKey: Self.viewModeKey)
        }
    }

    private let defaults: UserDefaults

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        self.viewMode = defaults.string(forKey: Self.viewModeKey)
            .flatMap(TickerHUDViewMode.init(rawValue:)) ?? .strip
    }

    public func cycleMode() {
        viewMode = viewMode.next
    }
}

// MARK: - HUD Controller

@MainActor
@Observable
private final class TickerHUDRuntimeState {
    var isInspectOpen = false
}

@MainActor
public final class TickerHUDController: NSObject, NSWindowDelegate {
    private let store: TickerStore
    private let config: TickerConfigStore
    private let modeStore: TickerHUDModeStore
    private let runtimeState = TickerHUDRuntimeState()

    private var hudPanel: TickerHUDPanel?
    private var quickPostPanel: TickerQuickPostPanel?
    private var inspectPanel: TickerItemInspectPanel?
    private var inspectHostingView: NSHostingView<TickerItemInspectView>?
    private var inspectedItemID: UUID?
    private var inspectAnchorX: CGFloat?
    private var inspectGeneration: UInt64 = 0

    private var globalClickMonitor: Any?
    private var localClickMonitor: Any?
    private var expiryTimer: Timer?

    private var lastAppliedWidthFraction: Double
    private var isApplyingLayout = false

    private static let minFloatingWidth: CGFloat = 360
    private static let magneticSnapThreshold: CGFloat = 24
    private static let inboxStackWidth: CGFloat = 384
    private static let inboxStackMaxHeight: CGFloat = 440
    private static let calmPillWidth: CGFloat = 246
    private static let calmPillHeight: CGFloat = 38

    public init(
        store: TickerStore,
        config: TickerConfigStore,
        modeStore: TickerHUDModeStore = .shared
    ) {
        self.store = store
        self.config = config
        self.modeStore = modeStore
        self.lastAppliedWidthFraction = config.floatingWidthFraction
        super.init()
    }

    public var isVisible: Bool {
        hudPanel?.isVisible ?? false
    }

    public func toggleHUD() {
        if isVisible {
            hideHUD()
        } else {
            showHUD()
        }
    }

    public func showHUD() {
        config.isHUDVisible = true
        store.pruneExpired()
        startExpiryTimer()

        if let existing = hudPanel {
            existing.isFloatingMode = (config.position == .floating)
            applyLayout(to: existing, animate: true)
            existing.orderFrontRegardless()
            return
        }

        lastAppliedWidthFraction = config.floatingWidthFraction
        let initialFrame = computeTargetFrame(for: config.position)
        let panel = TickerHUDPanel(
            contentRect: initialFrame,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.level = .statusBar
        panel.hidesOnDeactivate = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        // Custom smooth 120Hz click-vs-drag tracking in TickerHUDPanel & WindowDragHandleNSView
        // handles dragging cleanly without AppKit non-activating panel drag conflicts.
        panel.isMovableByWindowBackground = false
        panel.isFloatingMode = (config.position == .floating)
        panel.delegate = self
        panel.onInteractiveMoveBegan = { [weak self] in
            self?.dismissInspectPanel()
        }
        panel.onInteractiveMoveEnded = { [weak self] droppedFrame in
            self?.handleInteractiveMoveEnded(droppedFrame)
        }

        let rootView = TickerHUDMarqueeBarView(
            store: store,
            config: config,
            modeStore: modeStore,
            urgencyStore: TickerUrgencyStore.shared,
            runtimeState: runtimeState,
            onSelectItem: { [weak self] item in
                self?.presentInspectPanel(for: item)
            },
            onDismissItem: { [weak self] id in
                guard let self else { return }
                if self.inspectedItemID == id {
                    self.dismissInspectPanel()
                }
                self.store.dismiss(id: id)
            },
            onQuickPost: { [weak self] in self?.presentQuickPost() },
            onOpenMissionControl: { [weak self] in self?.openMissionControl() },
            onHide: { [weak self] in self?.hideHUD() },
            onRequestLayoutRefresh: { [weak self] in
                guard let self, !self.isApplyingLayout else { return }
                self.refreshLayout()
            },
            onBeginEdgeResize: { [weak self] in
                self?.dismissInspectPanel()
                self?.hudPanel?.isResizingEdge = true
            },
            onEndEdgeResize: { [weak self] finalFrame in
                self?.handleEdgeResizeEnded(finalFrame)
            }
        )

        let hosting = NSHostingView(rootView: rootView)
        hosting.sizingOptions = []
        panel.contentView = hosting
        panel.alphaValue = 0
        panel.orderFrontRegardless()

        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.18
            ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
            panel.animator().alphaValue = 1
        }

        self.hudPanel = panel
    }

    public func hideHUD() {
        config.isHUDVisible = false
        stopExpiryTimer()
        dismissInspectPanel()
        guard let panel = hudPanel else { return }
        panel.orderOut(nil)
        panel.close()
        hudPanel = nil
    }

    public func refreshLayout() {
        guard let panel = hudPanel else { return }
        isApplyingLayout = true
        defer { isApplyingLayout = false }

        panel.isFloatingMode = (config.position == .floating)

        // If the user adjusted the floatingWidthFraction slider in Design Studio,
        // apply the new width while preserving their custom floating anchor.
        let fractionChanged = abs(config.floatingWidthFraction - lastAppliedWidthFraction) > 0.001
        if fractionChanged {
            lastAppliedWidthFraction = config.floatingWidthFraction
            if config.position == .floating, config.hasCustomFrame {
                let screen = screenFor(frame: panel.frame) ?? activeScreen() ?? NSScreen.main
                let visible = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
                let newWidth = max(
                    Self.minFloatingWidth,
                    min(visible.width - 16, round(visible.width * CGFloat(config.floatingWidthFraction)))
                )
                let centerX = panel.frame.midX
                let clampedX = min(max(centerX - newWidth / 2, visible.minX + 8), visible.maxX - newWidth - 8)
                let updated = NSRect(
                    x: clampedX,
                    y: panel.frame.origin.y,
                    width: newWidth,
                    height: config.density.barHeight
                )
                config.saveCustomFrame(updated)
            }
        }

        applyLayout(to: panel, animate: true)
        repositionInspectPanelIfNeeded()
    }

    public func resetFloatingPosition() {
        dismissInspectPanel()
        config.clearCustomFrame()
        config.position = .floating
        lastAppliedWidthFraction = config.floatingWidthFraction
        if hudPanel != nil {
            refreshLayout()
        }
    }

    public func presentQuickPost() {
        dismissInspectPanel()

        if let existing = quickPostPanel {
            existing.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return
        }

        let size = NSSize(width: 468, height: 294)
        let screen = activeScreen() ?? NSScreen.main
        let visible = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let origin = NSPoint(
            x: round(visible.midX - size.width / 2),
            y: round(visible.maxY - size.height - 76)
        )

        let panel = TickerQuickPostPanel(
            contentRect: NSRect(origin: origin, size: size),
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.level = .floating
        panel.hidesOnDeactivate = false
        panel.isMovableByWindowBackground = true
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.onEscape = { [weak self] in self?.dismissQuickPost() }

        let view = TickerQuickPostView(
            config: config,
            onPost: { [weak self] text, details, source, channel, priority, url in
                guard let self else { return }
                self.store.post(
                    text: text,
                    details: details.isEmpty ? nil : details,
                    source: source,
                    channel: channel,
                    priority: priority,
                    urlString: url.isEmpty ? nil : url
                )
                self.showHUD()
                self.dismissQuickPost()
                ToastHUD.shared.show(
                    title: "Posted to Ticker",
                    subtitle: text,
                    symbolName: "dot.radiowaves.left.and.right",
                    accent: self.config.accentSwatch.color
                )
            },
            onCancel: { [weak self] in self?.dismissQuickPost() }
        )
        panel.contentView = NSHostingView(rootView: view)
        panel.alphaValue = 0
        panel.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)

        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.14
            ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
            panel.animator().alphaValue = 1
        }
        quickPostPanel = panel
    }

    public func dismissQuickPost() {
        quickPostPanel?.orderOut(nil)
        quickPostPanel?.close()
        quickPostPanel = nil
    }

    private func openMissionControl() {
        config.activeTab = .warRoom
        if !store.pendingActionItems.isEmpty {
            TickerUrgencyStore.shared.requestWarRoomNeedsActionFilter()
        }
        NotificationCenter.default.post(
            name: MiniAppRegistry.selectToolNotification,
            object: "ticker"
        )
        if NSApp != nil {
            NSApp.activate(ignoringOtherApps: true)
            if let hubWindow = NSApp.windows.first(where: { !($0 is NSPanel) }) {
                hubWindow.makeKeyAndOrderFront(nil)
            }
        }
    }

    // MARK: - Item Inspect Popover

    private func presentInspectPanel(for item: TickerItem) {
        // Clicking the already-inspected headline toggles it closed cleanly.
        if inspectedItemID == item.id, inspectPanel?.isVisible == true {
            dismissInspectPanel()
            return
        }

        dismissInspectPanel()

        inspectGeneration &+= 1
        let capturedGeneration = inspectGeneration
        inspectedItemID = item.id
        inspectAnchorX = NSEvent.mouseLocation.x

        let cardWidth = TickerItemInspectView.cardWidth
        let view = TickerItemInspectView(
            itemID: item.id,
            fallbackItem: item,
            store: store,
            config: config,
            onDismissItem: { [weak self] id in
                guard let self else { return }
                self.dismissInspectPanel()
                self.store.dismiss(id: id)
            },
            onActionCommitted: { [weak self] action, _ in
                guard let self else { return }
                self.remeasureInspectPanel()
                guard action.closesCard && self.config.autoDismissInspectOnRespond else { return }
                let targetItemID = item.id
                Task { @MainActor [weak self] in
                    try? await Task.sleep(for: .milliseconds(900))
                    guard let self,
                          self.inspectGeneration == capturedGeneration,
                          self.inspectedItemID == targetItemID else {
                        return
                    }
                    self.dismissInspectPanel()
                }
            },
            onRemeasure: { [weak self] in
                self?.remeasureInspectPanel()
            },
            onClose: { [weak self] in
                self?.dismissInspectPanel()
            }
        )

        let hosting = NSHostingView(rootView: view)
        // Measure the card's natural height at its fixed width, then freeze the hosting view's
        // sizing so the panel frame (bounded to the screen) stays authoritative. When the card is
        // capped, its middle content scrolls while the header and action bar stay pinned.
        let fitting = hosting.fittingSize
        hosting.sizingOptions = []
        let naturalHeight = fitting.height.isFinite ? ceil(fitting.height) : 0
        let cardHeight = min(max(naturalHeight, 180), maxInspectCardHeight())
        let targetFrame = computeInspectFrame(width: cardWidth, height: cardHeight, anchorX: inspectAnchorX)

        let panel = TickerItemInspectPanel(
            contentRect: targetFrame,
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.level = NSWindow.Level(rawValue: NSWindow.Level.statusBar.rawValue + 1)
        panel.hidesOnDeactivate = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.onEscape = { [weak self] in self?.dismissInspectPanel() }
        panel.contentView = hosting
        panel.alphaValue = 0
        panel.makeKeyAndOrderFront(nil)

        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.14
            ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
            panel.animator().alphaValue = 1
        }

        self.inspectPanel = panel
        self.inspectHostingView = hosting
        runtimeState.isInspectOpen = true
        installInspectOutsideClickMonitors()
    }

    public func remeasureInspectPanel() {
        guard let panel = inspectPanel,
              panel.isVisible,
              inspectHostingView != nil else { return }
        DispatchQueue.main.async { [weak self] in
            guard let self,
                  let panel = self.inspectPanel,
                  panel.isVisible,
                  let hosting = self.inspectHostingView else { return }
            hosting.layoutSubtreeIfNeeded()
            let fitting = hosting.fittingSize
            let naturalHeight = fitting.height.isFinite ? ceil(fitting.height) : panel.frame.height
            let targetHeight = min(max(naturalHeight, 180), self.maxInspectCardHeight())
            guard abs(targetHeight - panel.frame.height) > 2 else { return }
            let updated = self.computeInspectFrame(
                width: TickerItemInspectView.cardWidth,
                height: targetHeight,
                anchorX: self.inspectAnchorX
            )
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.16
                ctx.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
                panel.animator().setFrame(updated, display: true)
            }
        }
    }

    private func dismissInspectPanel() {
        inspectGeneration &+= 1
        removeInspectOutsideClickMonitors()
        inspectPanel?.orderOut(nil)
        inspectPanel?.close()
        inspectPanel = nil
        inspectHostingView = nil
        inspectedItemID = nil
        inspectAnchorX = nil
        runtimeState.isInspectOpen = false
    }

    private func repositionInspectPanelIfNeeded() {
        guard let inspect = inspectPanel, inspect.isVisible else { return }
        let updated = computeInspectFrame(
            width: inspect.frame.width,
            height: inspect.frame.height,
            anchorX: inspectAnchorX
        )
        inspect.setFrame(updated, display: true, animate: true)
    }

    /// Tallest the inspect card may be: whichever side of the HUD it will open on, minus the
    /// HUD gap and a comfortable screen-edge margin, and never taller than a calm reading height.
    private func maxInspectCardHeight() -> CGFloat {
        let hudFrame = hudPanel?.frame ?? computeTargetFrame(for: config.position)
        let screen = screenFor(frame: hudFrame) ?? activeScreen() ?? NSScreen.main
        let visible = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)

        let spaceAbove = visible.maxY - hudFrame.maxY
        let spaceBelow = hudFrame.minY - visible.minY
        let usable = (config.position == .bottom) ? spaceAbove : max(spaceAbove, spaceBelow)

        let edgeAllowance: CGFloat = 8 + 20  // HUD spacing + screen-edge margin
        let bounded = min(usable - edgeAllowance, visible.height - 24, 660)
        return max(220, bounded)
    }

    private func computeInspectFrame(width: CGFloat, height: CGFloat, anchorX: CGFloat?) -> NSRect {
        let hudFrame = hudPanel?.frame ?? computeTargetFrame(for: config.position)
        let screen = screenFor(frame: hudFrame) ?? activeScreen() ?? NSScreen.main
        let visible = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)

        let desiredX = (anchorX ?? hudFrame.midX) - width / 2
        let clampedX = min(max(desiredX, visible.minX + 12), visible.maxX - width - 12)

        let spacing: CGFloat = 8
        let spaceBelow = hudFrame.minY - visible.minY
        let showAbove = (config.position == .bottom) || (spaceBelow < height + spacing + 12)

        let desiredY: CGFloat
        if showAbove {
            desiredY = hudFrame.maxY + spacing
        } else {
            desiredY = hudFrame.minY - height - spacing
        }
        let clampedY = min(max(desiredY, visible.minY + 10), visible.maxY - height - 10)

        return NSRect(x: round(clampedX), y: round(clampedY), width: width, height: height)
    }

    private func installInspectOutsideClickMonitors() {
        removeInspectOutsideClickMonitors()

        globalClickMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, let inspect = self.inspectPanel, inspect.isVisible else { return }
                let point = NSEvent.mouseLocation
                if !inspect.frame.contains(point) {
                    self.dismissInspectPanel()
                }
            }
        }

        localClickMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] event in
            MainActor.assumeIsolated {
                guard let self, let inspect = self.inspectPanel, inspect.isVisible else { return }
                if event.window === inspect { return }
                let point = NSEvent.mouseLocation
                if !inspect.frame.contains(point) {
                    // Allow clicking another headline directly on the HUD without double-triggering;
                    // if clicking outside both panels, dismiss immediately.
                    if let hud = self.hudPanel, hud.frame.contains(point) {
                        return
                    }
                    self.dismissInspectPanel()
                }
            }
            return event
        }
    }

    private func removeInspectOutsideClickMonitors() {
        if let globalClickMonitor {
            NSEvent.removeMonitor(globalClickMonitor)
            self.globalClickMonitor = nil
        }
        if let localClickMonitor {
            NSEvent.removeMonitor(localClickMonitor)
            self.localClickMonitor = nil
        }
    }

    // MARK: - Interactive Drag & Resize Persistence

    private func handleInteractiveMoveEnded(_ droppedFrame: NSRect) {
        guard let panel = hudPanel else { return }
        let screen = screenFor(frame: droppedFrame) ?? activeScreen() ?? NSScreen.main
        let visible = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let detachThreshold: CGFloat = 20

        isApplyingLayout = true
        defer { isApplyingLayout = false }

        // If user started dragging from a docked Top/Bottom edge and only nudged slightly, keep docked;
        // if dragged clearly away from the edge, detach smoothly into Free Float!
        if config.position == .top, droppedFrame.maxY >= visible.maxY - detachThreshold {
            config.clearCustomFrame()
            panel.isFloatingMode = false
            applyLayout(to: panel, on: screen, animate: true)
            return
        }

        if config.position == .bottom, droppedFrame.minY <= visible.minY + detachThreshold {
            config.clearCustomFrame()
            panel.isFloatingMode = false
            applyLayout(to: panel, on: screen, animate: true)
            return
        }

        // Free Float stays freely wherever you drop it across any monitor (never snaps back unexpectedly!).
        if modeStore.viewMode != .strip {
            let targetSize = computeCompactModeSize(for: modeStore.viewMode)
            let clampedX = min(max(droppedFrame.origin.x, visible.minX + 8), visible.maxX - targetSize.width - 8)
            let clampedY = min(max(droppedFrame.origin.y, visible.minY + 8), visible.maxY - targetSize.height - 8)
            let clampedFrame = NSRect(
                x: round(clampedX),
                y: round(clampedY),
                width: round(targetSize.width),
                height: round(targetSize.height)
            )
            config.position = .floating
            config.saveCustomFrame(clampedFrame)
            panel.isFloatingMode = true
            if clampedFrame != droppedFrame {
                panel.setFrame(clampedFrame, display: true, animate: true)
            }
            return
        }

        let barHeight = config.density.barHeight
        let clampedWidth = min(max(droppedFrame.width, Self.minFloatingWidth), visible.width - 16)
        let clampedX = min(max(droppedFrame.origin.x, visible.minX + 8), visible.maxX - clampedWidth - 8)
        let clampedY = min(max(droppedFrame.origin.y, visible.minY + 8), visible.maxY - barHeight - 8)
        let clampedFrame = NSRect(
            x: round(clampedX),
            y: round(clampedY),
            width: round(clampedWidth),
            height: barHeight
        )

        config.position = .floating
        config.saveCustomFrame(clampedFrame)
        let fraction = min(max(Double(clampedWidth / max(visible.width, 1)), 0.35), 0.98)
        lastAppliedWidthFraction = fraction
        config.floatingWidthFraction = fraction
        panel.isFloatingMode = true

        if clampedFrame != droppedFrame {
            panel.setFrame(clampedFrame, display: true, animate: true)
        }
    }

    private func handleEdgeResizeEnded(_ finalFrame: NSRect) {
        hudPanel?.isResizingEdge = false
        guard config.position == .floating else { return }
        let screen = screenFor(frame: finalFrame) ?? activeScreen() ?? NSScreen.main
        let visible = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)

        isApplyingLayout = true
        defer { isApplyingLayout = false }

        config.saveCustomFrame(finalFrame)
        let fraction = min(max(Double(finalFrame.width / max(visible.width, 1)), 0.35), 0.98)
        lastAppliedWidthFraction = fraction
        config.floatingWidthFraction = fraction
    }

    // MARK: - Window Geometry

    private func applyLayout(to panel: NSPanel, on preferredScreen: NSScreen? = nil, animate: Bool) {
        let target = computeTargetFrame(for: config.position, on: preferredScreen)
        guard panel.frame != target else { return }
        if animate {
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.22
                ctx.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
                panel.animator().setFrame(target, display: true)
            }
        } else {
            panel.setFrame(target, display: true, animate: false)
        }
    }

    private func computeCompactModeSize(for mode: TickerHUDViewMode) -> NSSize {
        switch mode {
        case .strip:
            return NSSize(width: Self.minFloatingWidth, height: config.density.barHeight)
        case .calmPill:
            return NSSize(width: Self.calmPillWidth, height: Self.calmPillHeight)
        case .inboxStack:
            let visibleItems = store.visibleItems(
                mutedChannels: config.mutedChannels,
                focusFilter: config.focusFilter
            )
            let shownCount = min(visibleItems.count, 5)
            let headerHeight: CGFloat = 40
            let estimatedHeight: CGFloat
            if shownCount == 0 {
                estimatedHeight = 112
            } else {
                let pendingCount = visibleItems.prefix(5).filter(\.hasPendingInteraction).count
                let regularCount = shownCount - pendingCount
                let cardsHeight = CGFloat(pendingCount) * 116 + CGFloat(regularCount) * 76 + CGFloat(max(0, shownCount - 1)) * 8
                estimatedHeight = headerHeight + cardsHeight + 22
            }
            let clampedHeight = min(max(estimatedHeight, 112), Self.inboxStackMaxHeight)
            return NSSize(width: Self.inboxStackWidth, height: clampedHeight)
        }
    }

    private func computeTargetFrame(for position: TickerPosition, on preferredScreen: NSScreen? = nil) -> NSRect {
        let screen: NSScreen?
        if let preferredScreen {
            screen = preferredScreen
        } else if position == .floating, config.hasCustomFrame {
            let savedPoint = NSPoint(
                x: config.customOriginX + max(config.customWidth, Self.minFloatingWidth) / 2,
                y: config.customOriginY + config.density.barHeight / 2
            )
            screen = NSScreen.screens.first(where: { $0.frame.contains(savedPoint) })
                ?? activeScreen()
                ?? NSScreen.main
        } else if let hudPanel {
            screen = screenFor(frame: hudPanel.frame) ?? activeScreen() ?? NSScreen.main
        } else {
            screen = activeScreen() ?? NSScreen.main
        }

        let visible = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)

        if modeStore.viewMode != .strip {
            let size = computeCompactModeSize(for: modeStore.viewMode)
            let width = min(size.width, visible.width - 24)
            let height = min(size.height, visible.height - 24)
            let edgeMargin: CGFloat = 14

            switch position {
            case .top:
                return NSRect(
                    x: round(visible.maxX - width - edgeMargin),
                    y: round(visible.maxY - height - 10),
                    width: round(width),
                    height: round(height)
                )
            case .bottom:
                return NSRect(
                    x: round(visible.maxX - width - edgeMargin),
                    y: round(visible.minY + 10),
                    width: round(width),
                    height: round(height)
                )
            case .floating:
                if config.hasCustomFrame {
                    let x = min(max(CGFloat(config.customOriginX), visible.minX + 8), visible.maxX - width - 8)
                    let y = min(max(CGFloat(config.customOriginY), visible.minY + 8), visible.maxY - height - 8)
                    return NSRect(x: round(x), y: round(y), width: round(width), height: round(height))
                }
                return NSRect(
                    x: round(visible.maxX - width - edgeMargin),
                    y: round(visible.maxY - height - 22),
                    width: round(width),
                    height: round(height)
                )
            }
        }

        let barHeight = config.density.barHeight
        let isFlushStrip = (config.cornerRadius < 1.0)

        switch position {
        case .top:
            let horizontalInset: CGFloat = isFlushStrip ? 0 : 10
            let topInset: CGFloat = isFlushStrip ? 0 : (config.appearanceTheme == .notchRibbon ? 2 : 6)
            return NSRect(
                x: round(visible.minX + horizontalInset),
                y: round(visible.maxY - barHeight - topInset),
                width: round(max(420, visible.width - horizontalInset * 2)),
                height: barHeight
            )

        case .bottom:
            let horizontalInset: CGFloat = isFlushStrip ? 0 : 10
            let bottomInset: CGFloat = isFlushStrip ? 0 : 6
            return NSRect(
                x: round(visible.minX + horizontalInset),
                y: round(visible.minY + bottomInset),
                width: round(max(420, visible.width - horizontalInset * 2)),
                height: barHeight
            )

        case .floating:
            if config.hasCustomFrame, config.customWidth >= Self.minFloatingWidth {
                let width = min(max(CGFloat(config.customWidth), Self.minFloatingWidth), visible.width - 16)
                let x = min(max(CGFloat(config.customOriginX), visible.minX + 8), visible.maxX - width - 8)
                let y = min(max(CGFloat(config.customOriginY), visible.minY + 8), visible.maxY - barHeight - 8)
                return NSRect(x: round(x), y: round(y), width: round(width), height: barHeight)
            } else {
                let fraction = CGFloat(config.floatingWidthFraction)
                let width = min(max(round(visible.width * fraction), Self.minFloatingWidth), visible.width - 24)
                return NSRect(
                    x: round(visible.midX - width / 2),
                    y: round(visible.maxY - barHeight - 64),
                    width: width,
                    height: barHeight
                )
            }
        }
    }

    private func screenFor(frame: NSRect) -> NSScreen? {
        let center = NSPoint(x: frame.midX, y: frame.midY)
        return NSScreen.screens.first(where: { $0.frame.contains(center) })
            ?? NSScreen.screens.first(where: { $0.frame.intersects(frame) })
    }

    private func activeScreen() -> NSScreen? {
        let mouse = NSEvent.mouseLocation
        return NSScreen.screens.first(where: { $0.frame.contains(mouse) }) ?? NSScreen.main
    }

    private func startExpiryTimer() {
        guard expiryTimer == nil else { return }
        expiryTimer = Timer.scheduledTimer(withTimeInterval: 30, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.store.pruneExpired()
            }
        }
    }

    private func stopExpiryTimer() {
        expiryTimer?.invalidate()
        expiryTimer = nil
    }
}

// MARK: - Non-Activating Borderless Panels

private final class TickerHUDPanel: NSPanel {
    var onInteractiveMoveBegan: (() -> Void)?
    var onInteractiveMoveEnded: ((NSRect) -> Void)?
    var isResizingEdge = false
    var isFloatingMode = false

    private static let dragThresholdPt: CGFloat = 4.5
    private static let resizeEdgeMargin: CGFloat = 8

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    override func sendEvent(_ event: NSEvent) {
        // In Free Float mode, dragging anywhere on the bar (> 4.5pt movement) smoothly moves
        // the window at 120Hz without losing headline clicks, × dismiss, or edge resize handles!
        if event.type == .leftMouseDown,
           isFloatingMode,
           !isResizingEdge,
           event.locationInWindow.x > Self.resizeEdgeMargin,
           event.locationInWindow.x < frame.width - Self.resizeEdgeMargin {
            handleFloatingMouseDown(event)
            return
        }
        super.sendEvent(event)
    }

    private func handleFloatingMouseDown(_ downEvent: NSEvent) {
        let startMouse = NSEvent.mouseLocation
        let startOrigin = frame.origin
        var didStartDragging = false
        var upEventToReplay: NSEvent?

        while let nextEvent = nextEvent(matching: [.leftMouseDragged, .leftMouseUp]) {
            if nextEvent.type == .leftMouseUp {
                upEventToReplay = nextEvent
                break
            }

            let currentMouse = NSEvent.mouseLocation
            let dx = currentMouse.x - startMouse.x
            let dy = currentMouse.y - startMouse.y

            if !didStartDragging {
                if hypot(dx, dy) < Self.dragThresholdPt {
                    continue
                }
                didStartDragging = true
                onInteractiveMoveBegan?()
                NSCursor.closedHand.push()
            }

            setFrameOrigin(NSPoint(x: round(startOrigin.x + dx), y: round(startOrigin.y + dy)))
        }

        if didStartDragging {
            NSCursor.pop()
            onInteractiveMoveEnded?(frame)
        } else {
            // Short click (< 4.5pt movement): replay to SwiftUI so buttons, × dismiss & inspect work cleanly
            super.sendEvent(downEvent)
            if let upEventToReplay {
                super.sendEvent(upEventToReplay)
            }
        }
    }

    /// Invoked by the left drag grip handle in any docking mode (Top, Bottom, or Free Float).
    func runDirectDrag(from downEvent: NSEvent) {
        let startMouse = NSEvent.mouseLocation
        let startOrigin = frame.origin
        var moved = false

        onInteractiveMoveBegan?()
        NSCursor.closedHand.push()
        defer { NSCursor.pop() }

        while let nextEvent = nextEvent(matching: [.leftMouseDragged, .leftMouseUp]) {
            if nextEvent.type == .leftMouseUp {
                break
            }
            let currentMouse = NSEvent.mouseLocation
            let dx = currentMouse.x - startMouse.x
            let dy = currentMouse.y - startMouse.y
            if hypot(dx, dy) >= 2 {
                moved = true
            }
            setFrameOrigin(NSPoint(x: round(startOrigin.x + dx), y: round(startOrigin.y + dy)))
        }

        if moved {
            onInteractiveMoveEnded?(frame)
        }
    }
}

private final class TickerQuickPostPanel: NSPanel {
    var onEscape: (() -> Void)?

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    override func cancelOperation(_ sender: Any?) {
        onEscape?()
    }
}

private final class TickerItemInspectPanel: NSPanel {
    var onEscape: (() -> Void)?

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    override func cancelOperation(_ sender: Any?) {
        onEscape?()
    }
}

// MARK: - Apple-Native Theme Palette

private struct TickerHUDPalette {
    let theme: TickerAppearanceTheme
    let opacity: Double
    let accent: Color
    let colorScheme: ColorScheme

    var preferredColorScheme: ColorScheme? {
        theme.preferredColorScheme
    }

    var visualEffectMaterial: NSVisualEffectView.Material {
        switch theme {
        case .obsidianGlass: return .hudWindow
        case .frostedLight: return .menu
        case .adaptiveSystem: return .popover
        case .notchRibbon: return .hudWindow
        case .amberTerminal: return .hudWindow
        }
    }

    var nsAppearance: NSAppearance? {
        switch theme {
        case .obsidianGlass, .notchRibbon, .amberTerminal:
            return NSAppearance(named: .darkAqua)
        case .frostedLight:
            return NSAppearance(named: .aqua)
        case .adaptiveSystem:
            return nil
        }
    }

    var usesVisualEffect: Bool {
        theme != .notchRibbon || opacity < 0.86
    }

    var backdropTint: Color {
        switch theme {
        case .obsidianGlass:
            return Color(red: 0.06, green: 0.07, blue: 0.09).opacity(opacity * 0.62)
        case .frostedLight:
            return Color.white.opacity(opacity * 0.58)
        case .adaptiveSystem:
            let base = (colorScheme == .dark) ? Color(red: 0.09, green: 0.10, blue: 0.12) : Color.white
            return base.opacity(opacity * 0.36)
        case .notchRibbon:
            return Color(red: 0.04, green: 0.04, blue: 0.05).opacity(min(1.0, opacity + 0.14))
        case .amberTerminal:
            return Color(red: 0.08, green: 0.07, blue: 0.06).opacity(opacity * 0.85)
        }
    }

    var cardBackdropTint: Color {
        switch theme {
        case .obsidianGlass:
            return Color(red: 0.06, green: 0.07, blue: 0.09).opacity(min(0.92, max(0.76, opacity)))
        case .frostedLight:
            return Color.white.opacity(min(0.92, max(0.76, opacity)))
        case .adaptiveSystem:
            let base = (colorScheme == .dark) ? Color(red: 0.10, green: 0.11, blue: 0.13) : Color.white
            return base.opacity(0.68)
        case .notchRibbon:
            return Color(red: 0.05, green: 0.05, blue: 0.06).opacity(0.95)
        case .amberTerminal:
            return Color(red: 0.08, green: 0.07, blue: 0.06).opacity(0.93)
        }
    }

    var primaryText: Color {
        switch theme {
        case .obsidianGlass: return Color(white: 0.94)
        case .frostedLight: return Color(white: 0.12)
        case .adaptiveSystem: return .primary
        case .notchRibbon: return Color(white: 0.93)
        case .amberTerminal: return Color(red: 0.95, green: 0.86, blue: 0.70)
        }
    }

    var secondaryText: Color {
        switch theme {
        case .obsidianGlass: return Color(white: 0.66)
        case .frostedLight: return Color(white: 0.38)
        case .adaptiveSystem: return .secondary
        case .notchRibbon: return Color(white: 0.62)
        case .amberTerminal: return Color(red: 0.80, green: 0.70, blue: 0.54)
        }
    }

    var tertiaryText: Color {
        switch theme {
        case .obsidianGlass: return Color(white: 0.46)
        case .frostedLight: return Color(white: 0.52)
        case .adaptiveSystem: return .secondary.opacity(0.72)
        case .notchRibbon: return Color(white: 0.42)
        case .amberTerminal: return Color(red: 0.62, green: 0.54, blue: 0.40)
        }
    }

    var divider: Color {
        switch theme {
        case .obsidianGlass: return Color.white.opacity(0.11)
        case .frostedLight: return Color.black.opacity(0.09)
        case .adaptiveSystem: return Color.primary.opacity(0.11)
        case .notchRibbon: return Color.white.opacity(0.09)
        case .amberTerminal: return Color(red: 0.95, green: 0.86, blue: 0.70).opacity(0.12)
        }
    }

    func borderStroke(hovering: Bool) -> Color {
        switch theme {
        case .obsidianGlass:
            return Color.white.opacity(hovering ? 0.18 : 0.11)
        case .frostedLight:
            return Color.black.opacity(hovering ? 0.15 : 0.10)
        case .adaptiveSystem:
            return Color.primary.opacity(hovering ? 0.18 : 0.11)
        case .notchRibbon:
            return Color.white.opacity(hovering ? 0.14 : 0.08)
        case .amberTerminal:
            return Color(red: 0.95, green: 0.84, blue: 0.62).opacity(hovering ? 0.20 : 0.12)
        }
    }

    var topSpecularHighlight: Color {
        switch theme {
        case .obsidianGlass:
            return Color.white.opacity(0.14)
        case .frostedLight:
            return Color.white.opacity(0.65)
        case .adaptiveSystem:
            return colorScheme == .dark ? Color.white.opacity(0.12) : Color.white.opacity(0.50)
        case .notchRibbon:
            return Color.white.opacity(0.05)
        case .amberTerminal:
            return Color(red: 0.98, green: 0.88, blue: 0.68).opacity(0.10)
        }
    }

    var subtleSurface: Color {
        switch theme {
        case .obsidianGlass: return Color.white.opacity(0.065)
        case .frostedLight: return Color.black.opacity(0.055)
        case .adaptiveSystem: return Color.primary.opacity(0.06)
        case .notchRibbon: return Color.white.opacity(0.06)
        case .amberTerminal: return Color(red: 0.95, green: 0.86, blue: 0.70).opacity(0.07)
        }
    }

    var hoverSurface: Color {
        switch theme {
        case .obsidianGlass: return Color.white.opacity(0.115)
        case .frostedLight: return Color.black.opacity(0.095)
        case .adaptiveSystem: return Color.primary.opacity(0.105)
        case .notchRibbon: return Color.white.opacity(0.11)
        case .amberTerminal: return Color(red: 0.95, green: 0.86, blue: 0.70).opacity(0.13)
        }
    }

    var dismissPillFill: Color {
        switch theme {
        case .obsidianGlass: return Color(red: 0.14, green: 0.15, blue: 0.18).opacity(0.95)
        case .frostedLight: return Color(white: 0.92).opacity(0.95)
        case .adaptiveSystem: return colorScheme == .dark ? Color(white: 0.18).opacity(0.95) : Color(white: 0.92).opacity(0.95)
        case .notchRibbon: return Color(red: 0.11, green: 0.11, blue: 0.13).opacity(0.96)
        case .amberTerminal: return Color(red: 0.16, green: 0.14, blue: 0.11).opacity(0.95)
        }
    }

    var isLight: Bool {
        switch theme {
        case .frostedLight: return true
        case .adaptiveSystem: return colorScheme == .light
        case .obsidianGlass, .notchRibbon, .amberTerminal: return false
        }
    }

    func sourceTint(for item: TickerItem) -> Color {
        switch item.priority {
        case .breaking: return TickerTheme.breaking
        case .urgent: return TickerTheme.urgent
        case .normal: return accent
        }
    }

    /// Bridges the HUD palette into the shared native visual components (KPI tiles, charts, tags)
    /// so they match every theme — Obsidian Glass, Frosted Light, Amber Terminal, and Adaptive.
    var visualStyle: TickerVisualStyle {
        TickerVisualStyle(
            primaryText: primaryText,
            secondaryText: secondaryText,
            tertiaryText: tertiaryText,
            surface: subtleSurface,
            hairline: divider,
            gridline: divider.opacity(0.75)
        )
    }
}

// MARK: - Zero-Mutation 120Hz ProMotion Marquee Clock

/// Reference-type motion clock evaluated purely inside `TimelineView`.
/// Performs ZERO SwiftUI `@State` mutations per frame so ProMotion renders at full 120Hz with zero stutter.
@MainActor
private final class MarqueeClock {
    private var accumulatedDistance: CGFloat = 0
    private var lastResumeDate: Date?
    private var activeSpeed: Double = 58
    private var isPaused = false

    func distance(at date: Date, speed: Double, paused: Bool) -> CGFloat {
        if paused {
            if !isPaused {
                if let resume = lastResumeDate {
                    accumulatedDistance += CGFloat(max(0, date.timeIntervalSince(resume)) * activeSpeed)
                }
                lastResumeDate = nil
                isPaused = true
            }
            return accumulatedDistance
        }

        if isPaused || lastResumeDate == nil {
            isPaused = false
            activeSpeed = speed
            lastResumeDate = date
            return accumulatedDistance
        }

        if abs(speed - activeSpeed) > 0.001 {
            if let resume = lastResumeDate {
                accumulatedDistance += CGFloat(max(0, date.timeIntervalSince(resume)) * activeSpeed)
            }
            activeSpeed = speed
            lastResumeDate = date
        }

        let elapsed = max(0, date.timeIntervalSince(lastResumeDate ?? date))
        return accumulatedDistance + CGFloat(elapsed * activeSpeed)
    }

    func reset() {
        accumulatedDistance = 0
        lastResumeDate = isPaused ? nil : Date()
    }
}

// MARK: - Main HUD Bar View

private struct TickerHUDMarqueeBarView: View {
    @Bindable var store: TickerStore
    @Bindable var config: TickerConfigStore
    @Bindable var modeStore: TickerHUDModeStore
    @Bindable var urgencyStore: TickerUrgencyStore
    var runtimeState: TickerHUDRuntimeState
    let onSelectItem: (TickerItem) -> Void
    let onDismissItem: (UUID) -> Void
    let onQuickPost: () -> Void
    let onOpenMissionControl: () -> Void
    let onHide: () -> Void
    let onRequestLayoutRefresh: () -> Void
    let onBeginEdgeResize: () -> Void
    let onEndEdgeResize: (NSRect) -> Void

    @Environment(\.colorScheme) private var systemColorScheme

    @State private var isHovering = false
    @State private var isManuallyPaused = false
    @State private var trackWidth: CGFloat = 0
    @State private var marqueeClock = MarqueeClock()
    @State private var calmIndex = 0
    @State private var calmGeneration = 0

    private var palette: TickerHUDPalette {
        TickerHUDPalette(
            theme: config.appearanceTheme,
            opacity: config.opacity,
            accent: config.accentSwatch.color,
            colorScheme: systemColorScheme
        )
    }

    private var items: [TickerItem] {
        store.visibleItems(
            mutedChannels: config.mutedChannels,
            focusFilter: config.focusFilter
        )
    }

    private var inboxPrioritizedItems: [TickerItem] {
        let sorted = items.sorted { lhs, rhs in
            if lhs.hasPendingInteraction != rhs.hasPendingInteraction {
                return lhs.hasPendingInteraction
            }
            if lhs.isPinned != rhs.isPinned { return lhs.isPinned }
            if lhs.priority.sortRank != rhs.priority.sortRank {
                return lhs.priority.sortRank < rhs.priority.sortRank
            }
            return lhs.updatedAt > rhs.updatedAt
        }
        return Array(sorted.prefix(5))
    }

    private var pendingActionsCount: Int {
        items.filter(\.hasPendingInteraction).count
    }

    private var unreadAlertsCount: Int {
        items.filter { !$0.isRead && ($0.priority == .breaking || $0.priority == .urgent) }.count
    }

    private var hasBreaking: Bool {
        items.contains(where: { $0.priority == .breaking || $0.hasPendingInteraction })
    }

    private var effectivePaused: Bool {
        isManuallyPaused || (config.pauseOnHover && isHovering) || runtimeState.isInspectOpen
    }

    private var cornerRadius: CGFloat {
        switch modeStore.viewMode {
        case .strip: return CGFloat(config.cornerRadius)
        case .inboxStack: return 15
        case .calmPill: return 19
        }
    }

    private var isSlim: Bool {
        config.density == .slim
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)

        ZStack {
            switch modeStore.viewMode {
            case .strip:
                stripModeBody
            case .inboxStack:
                inboxStackModeBody
            case .calmPill:
                calmPillModeBody
            }

            // Invisible 6pt Left & Right Resize Grabbers (Floating Strip Mode only)
            if modeStore.viewMode == .strip && config.position == .floating {
                HStack(spacing: 0) {
                    EdgeResizeHandle(
                        edge: .leading,
                        minWidth: 360,
                        onBegin: onBeginEdgeResize,
                        onEnd: onEndEdgeResize
                    )
                    .frame(width: 6)
                    .frame(maxHeight: .infinity)

                    Spacer(minLength: 0)

                    EdgeResizeHandle(
                        edge: .trailing,
                        minWidth: 360,
                        onBegin: onBeginEdgeResize,
                        onEnd: onEndEdgeResize
                    )
                    .frame(width: 6)
                    .frame(maxHeight: .infinity)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(
            ZStack {
                if palette.usesVisualEffect {
                    VisualEffectBackdrop(
                        material: palette.visualEffectMaterial,
                        blendingMode: .behindWindow,
                        appearance: palette.nsAppearance
                    )
                }
                modeStore.viewMode == .strip ? palette.backdropTint : palette.cardBackdropTint
            }
        )
        .clipShape(shape)
        .overlay(
            // Subtle 0.5pt top specular inner highlight
            shape
                .strokeBorder(
                    LinearGradient(
                        stops: [
                            .init(color: palette.topSpecularHighlight, location: 0.0),
                            .init(color: Color.clear, location: 0.35),
                            .init(color: Color.clear, location: 1.0)
                        ],
                        startPoint: .top,
                        endPoint: .bottom
                    ),
                    lineWidth: 0.5
                )
        )
        .overlay(
            shape
                .strokeBorder(
                    palette.borderStroke(hovering: isHovering),
                    lineWidth: 0.75
                )
        )
        .preferredColorScheme(palette.preferredColorScheme)
        .onHover { hovering in
            withAnimation(.easeOut(duration: 0.16)) {
                isHovering = hovering
            }
        }
        .onChange(of: items.isEmpty) { _, empty in
            if empty {
                marqueeClock.reset()
                calmIndex = 0
            }
        }
        .onChange(of: items.count) { _, newCount in
            if newCount > 0 && calmIndex >= newCount {
                calmIndex = 0
            }
            if modeStore.viewMode == .inboxStack {
                onRequestLayoutRefresh()
            }
        }
        .onChange(of: pendingActionsCount) { _, _ in
            if modeStore.viewMode == .inboxStack {
                onRequestLayoutRefresh()
            }
        }
        .onChange(of: modeStore.viewMode) { _, _ in onRequestLayoutRefresh() }
        .onChange(of: config.density) { _, _ in onRequestLayoutRefresh() }
        .onChange(of: config.position) { _, _ in onRequestLayoutRefresh() }
        .onChange(of: config.cornerRadius) { _, _ in onRequestLayoutRefresh() }
        .onChange(of: config.floatingWidthFraction) { _, _ in onRequestLayoutRefresh() }
        .onChange(of: config.appearanceTheme) { _, _ in onRequestLayoutRefresh() }
    }

    private var stripModeBody: some View {
        HStack(spacing: 0) {
            // Always-draggable 6-dot grip + subtle status dot
            leadingCluster
                .padding(.leading, isSlim ? 8 : 10)
                .padding(.trailing, isSlim ? 6 : 8)

            Rectangle()
                .fill(palette.divider)
                .frame(width: 1, height: max(12, config.density.barHeight * 0.44))

            // Center viewport: 120Hz Smooth Scroll OR Calm Crossfade
            Group {
                if items.isEmpty {
                    emptyViewport
                } else if config.displayMode == .calmFade {
                    calmFadeViewport
                } else {
                    smoothMarqueeViewport
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            // Minimal Right Controls (fade almost invisible until hovered)
            controlCluster
                .padding(.leading, 4)
                .padding(.trailing, isSlim ? 7 : 9)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: - AI Inbox Stack Mode

    private var inboxStackModeBody: some View {
        let cards = inboxPrioritizedItems
        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 7) {
                DragGripDots(color: palette.tertiaryText.opacity(isHovering ? 0.95 : 0.55))
                    .frame(width: 10, height: 14)
                    .overlay(WindowDragHandleOverlay())
                    .help("Drag AI Inbox Stack")

                Image(systemName: "rectangle.stack.fill")
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(palette.accent)

                Text("AI Inbox")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(palette.primaryText)

                if pendingActionsCount > 0 {
                    Text("\(pendingActionsCount) ação\(pendingActionsCount == 1 ? "" : "es")")
                        .font(.system(size: 9.5, weight: .bold, design: .monospaced))
                        .foregroundStyle(TickerTheme.breaking)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 1.5)
                        .background(Capsule().fill(TickerTheme.breaking.opacity(0.16)))
                } else if !items.isEmpty {
                    Text("\(items.count)")
                        .font(.system(size: 9.5, weight: .semibold, design: .monospaced))
                        .foregroundStyle(palette.secondaryText)
                        .padding(.horizontal, 5.5)
                        .padding(.vertical, 1.5)
                        .background(Capsule().fill(palette.subtleSurface))
                }

                Spacer(minLength: 4)

                dndBellButton(size: 20)
                modeCycleButton(size: 20)
                hudIconButton(symbol: "shield.lefthalf.filled", size: 20, help: "Open Mission Control") {
                    onOpenMissionControl()
                }
                hudIconButton(symbol: "plus", size: 20, help: "Quick Post") {
                    onQuickPost()
                }
                hudIconButton(symbol: "xmark", size: 20, help: "Hide HUD (⌘⇧T)") {
                    onHide()
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 9)

            Rectangle()
                .fill(palette.divider)
                .frame(height: 0.75)

            if cards.isEmpty {
                HStack(spacing: 10) {
                    Image(systemName: "checkmark.seal.fill")
                        .font(.system(size: 16))
                        .foregroundStyle(MiniBoxTheme.signalGreen)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Tudo tranquilo")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(palette.primaryText)
                        Text("Nenhuma ação pendente ou alerta ativo.")
                            .font(.system(size: 10.5))
                            .foregroundStyle(palette.secondaryText)
                    }
                    Spacer()
                }
                .padding(14)
            } else {
                ScrollView(.vertical) {
                    VStack(spacing: 8) {
                        ForEach(cards) { item in
                            inboxStackCard(item)
                        }
                    }
                    .padding(10)
                }
                .scrollBounceBehavior(.basedOnSize)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }

    private func inboxStackCard(_ item: TickerItem) -> some View {
        let shape = RoundedRectangle(cornerRadius: 11, style: .continuous)
        let isActionable = item.hasPendingInteraction
        let tint = isActionable ? TickerTheme.breaking : palette.sourceTint(for: item)

        return VStack(alignment: .leading, spacing: 7) {
            Button {
                onSelectItem(item)
            } label: {
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 5) {
                        if let interaction = item.interaction {
                            Image(systemName: "checkmark.shield.fill")
                                .font(.system(size: 9, weight: .semibold))
                                .foregroundStyle(MiniBoxTheme.signalGreen)
                            Text(interaction.provenance)
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundStyle(palette.primaryText)
                                .lineLimit(1)
                        } else {
                            Text(item.source)
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundStyle(palette.primaryText)
                                .lineLimit(1)
                        }

                        Text("#\(item.channel)")
                            .font(.system(size: 9.5, weight: .medium, design: .monospaced))
                            .foregroundStyle(palette.tertiaryText)
                            .lineLimit(1)

                        if isActionable {
                            Text("ACTION")
                                .font(.system(size: 8, weight: .black, design: .monospaced))
                                .foregroundStyle(.white)
                                .padding(.horizontal, 5)
                                .padding(.vertical, 1.5)
                                .background(Capsule().fill(MiniBoxTheme.vermilion))
                        }

                        Spacer(minLength: 4)

                        Text(item.shortAgeLabel)
                            .font(.system(size: 9.5, design: .monospaced))
                            .foregroundStyle(palette.tertiaryText)
                    }

                    Text(item.text)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(palette.primaryText)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)

                    if let preview = compactPreviewText(for: item) {
                        Text(preview)
                            .font(.system(size: 10.5))
                            .foregroundStyle(palette.secondaryText)
                            .lineLimit(2)
                            .multilineTextAlignment(.leading)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if isActionable, let interaction = item.interaction {
                HStack(spacing: 6) {
                    ForEach(Array(interaction.actions.prefix(3))) { action in
                        Button {
                            if requiresFullInspect(interaction: interaction, action: action) {
                                onSelectItem(item)
                            } else {
                                let result = TickerResponseBroker.shared.commitResponse(
                                    interactionID: interaction.interactionID,
                                    actionID: action.id,
                                    store: store
                                )
                                if case .committed(let resp) = result {
                                    ToastHUD.shared.show(
                                        title: "\(resp.actionLabel) · \(item.source)",
                                        subtitle: item.text,
                                        symbolName: "checkmark.circle.fill",
                                        accent: MiniBoxTheme.signalGreen
                                    )
                                }
                            }
                        } label: {
                            HStack(spacing: 4) {
                                if let symbol = action.symbol {
                                    Image(systemName: symbol)
                                        .font(.system(size: 9.5, weight: .semibold))
                                }
                                Text(action.label)
                                    .font(.system(size: 10.5, weight: .semibold))
                                    .lineLimit(1)
                            }
                            .foregroundStyle(inboxActionForeground(for: action.style))
                            .padding(.horizontal, 9)
                            .padding(.vertical, 4.5)
                            .background(
                                RoundedRectangle(cornerRadius: 7, style: .continuous)
                                    .fill(inboxActionFill(for: action.style))
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: 7, style: .continuous)
                                    .strokeBorder(inboxActionBorder(for: action.style), lineWidth: 0.7)
                            )
                        }
                        .buttonStyle(.plain)
                    }

                    Spacer(minLength: 2)

                    Button {
                        onSelectItem(item)
                    } label: {
                        Image(systemName: "arrow.up.left.and.arrow.down.right")
                            .font(.system(size: 9.5, weight: .semibold))
                            .foregroundStyle(palette.tertiaryText)
                            .frame(width: 22, height: 22)
                            .background(Circle().fill(palette.subtleSurface))
                    }
                    .buttonStyle(.plain)
                    .help("Abrir card completo")
                }
            }
        }
        .padding(.horizontal, 11)
        .padding(.vertical, 9)
        .background(shape.fill(palette.subtleSurface))
        .overlay(
            shape.strokeBorder(
                isActionable ? tint.opacity(0.42) : palette.divider,
                lineWidth: isActionable ? 0.9 : 0.75
            )
        )
    }

    private func requiresFullInspect(interaction: TickerInteractionState, action: TickerCardAction) -> Bool {
        if action.requiresInput || interaction.input != nil {
            return true
        }
        return interaction.blocks.contains { block in
            switch block {
            case .checklist, .choiceGroup, .textInput:
                return true
            case .callout, .keyValue, .codeDiff, .progress:
                return false
            }
        }
    }

    private func compactPreviewText(for item: TickerItem) -> String? {
        if let details = item.details, !details.isEmpty {
            return details
        }
        if let firstBlock = item.interaction?.blocks.first {
            switch firstBlock {
            case .callout(_, _, _, let body):
                return body
            case .progress(_, let label, let value, let detail):
                let safeValue = value.isFinite ? min(max(value, 0.0), 1.0) : 0.0
                let pct = Int((safeValue * 100.0).rounded())
                return "\(label) · \(pct)%\(detail.map { " — \($0)" } ?? "")"
            case .keyValue(_, _, let rows):
                return rows.prefix(2).map { "\($0.label): \($0.value)" }.joined(separator: " · ")
            case .checklist(_, let title, let items):
                return "\(title ?? "Checklist"): \(items.count) itens"
            case .choiceGroup(_, let title, let options, _):
                return "\(title ?? "Escolha"): \(options.map(\.label).joined(separator: " / "))"
            case .codeDiff(_, let title, _, _):
                return "Diff: \(title ?? "Código anexado")"
            case .textInput(_, let label, let placeholder, _, _):
                return label ?? placeholder
            }
        }
        return nil
    }

    private func inboxActionForeground(for actionStyle: TickerActionStyle) -> Color {
        switch actionStyle {
        case .primary: return .white
        case .secondary: return palette.primaryText
        case .destructive: return TickerTheme.breaking
        }
    }

    private func inboxActionFill(for actionStyle: TickerActionStyle) -> Color {
        switch actionStyle {
        case .primary: return MiniBoxTheme.vermilion
        case .secondary: return palette.hoverSurface
        case .destructive: return TickerTheme.breaking.opacity(0.14)
        }
    }

    private func inboxActionBorder(for actionStyle: TickerActionStyle) -> Color {
        switch actionStyle {
        case .primary: return Color.white.opacity(0.18)
        case .secondary: return palette.divider
        case .destructive: return TickerTheme.breaking.opacity(0.36)
        }
    }

    // MARK: - Calm Pill Mode

    private var calmPillModeBody: some View {
        let actions = pendingActionsCount
        let alerts = unreadAlertsCount
        let isQuiet = (actions == 0 && alerts == 0)
        let dotColor: Color = urgencyStore.dndEnabled
            ? .secondary
            : (actions > 0 ? TickerTheme.breaking : (alerts > 0 ? TickerTheme.urgent : MiniBoxTheme.signalGreen))

        let pillText: String = {
            if urgencyStore.dndEnabled {
                return "Não Perturbe"
            }
            if isQuiet {
                return "Tudo tranquilo"
            }
            var parts: [String] = []
            if actions > 0 {
                parts.append(actions == 1 ? "1 ação" : "\(actions) ações")
            }
            if alerts > 0 {
                parts.append(alerts == 1 ? "1 alerta" : "\(alerts) alertas")
            }
            return parts.joined(separator: " · ")
        }()

        return HStack(spacing: 7) {
            DragGripDots(color: palette.tertiaryText.opacity(isHovering ? 0.95 : 0.45))
                .frame(width: 9, height: 12)
                .overlay(WindowDragHandleOverlay())
                .help("Drag Calm Pill")

            Button {
                if !items.isEmpty {
                    withAnimation(.easeOut(duration: 0.16)) {
                        modeStore.viewMode = .inboxStack
                    }
                } else {
                    onOpenMissionControl()
                }
            } label: {
                HStack(spacing: 7) {
                    ZStack {
                        if !isQuiet && !urgencyStore.dndEnabled {
                            Circle()
                                .fill(dotColor.opacity(0.28))
                                .frame(width: 13, height: 13)
                        }
                        Circle()
                            .fill(dotColor)
                            .frame(width: 7, height: 7)
                            .shadow(color: dotColor.opacity(0.6), radius: 3)
                    }

                    Text(pillText)
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(palette.primaryText)
                        .lineLimit(1)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(items.isEmpty ? "Abrir Mission Control" : "Expandir AI Inbox Stack")

            Spacer(minLength: 2)

            dndBellButton(size: 19)
            modeCycleButton(size: 19)
        }
        .padding(.horizontal, 11)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func dndBellButton(size: CGFloat) -> some View {
        Button {
            urgencyStore.dndEnabled.toggle()
            ToastHUD.shared.show(
                title: urgencyStore.dndEnabled ? "Não Perturbe Ativo" : "Notificações Ativas",
                subtitle: urgencyStore.dndEnabled
                    ? "Sons e wake automático do Ticker silenciados"
                    : "Regras de urgência do Ticker reativadas",
                symbolName: urgencyStore.dndEnabled ? "bell.slash.fill" : "bell.fill",
                accent: urgencyStore.dndEnabled ? TickerTheme.urgent : MiniBoxTheme.signalGreen
            )
        } label: {
            Image(systemName: urgencyStore.dndEnabled ? "bell.slash.fill" : "bell.fill")
                .font(.system(size: size * 0.45, weight: .semibold))
                .foregroundStyle(urgencyStore.dndEnabled ? TickerTheme.urgent : palette.secondaryText)
                .frame(width: size, height: size)
                .background(
                    Circle().fill(
                        urgencyStore.dndEnabled
                            ? TickerTheme.urgent.opacity(0.18)
                            : palette.subtleSurface
                    )
                )
        }
        .buttonStyle(.plain)
        .help(urgencyStore.dndEnabled ? "Desativar Não Perturbe (DND)" : "Ativar Não Perturbe (silenciar sons e wake)")
    }

    private func modeCycleButton(size: CGFloat) -> some View {
        Button {
            withAnimation(.easeOut(duration: 0.16)) {
                modeStore.cycleMode()
            }
        } label: {
            Image(systemName: modeStore.viewMode.symbolName)
                .font(.system(size: size * 0.45, weight: .semibold))
                .foregroundStyle(palette.accent)
                .frame(width: size, height: size)
                .background(Circle().fill(palette.accent.opacity(palette.isLight ? 0.14 : 0.18)))
        }
        .buttonStyle(.plain)
        .help("Modo HUD: \(modeStore.viewMode.displayName) — clique para alternar (\(modeStore.viewMode.next.displayName))")
    }

    // MARK: - Left Grip & Refined Status Indicator

    private var leadingCluster: some View {
        HStack(spacing: isSlim ? 6 : 7) {
            // Subtle 6-dot drag grip — always draggable in every dock/float mode
            DragGripDots(color: palette.tertiaryText.opacity(isHovering ? 0.95 : 0.45))
                .frame(width: 10, height: 14)
                .overlay(WindowDragHandleOverlay())
                .help("Drag to move · Snap to top or bottom edge")

            // Refined status indicator dot
            let statusColor: Color = hasBreaking
                ? TickerTheme.breaking
                : (effectivePaused ? TickerTheme.urgent : palette.accent)

            Circle()
                .fill(statusColor)
                .frame(width: isSlim ? 5.5 : 6.5, height: isSlim ? 5.5 : 6.5)
                .shadow(color: statusColor.opacity(hasBreaking ? 0.72 : 0.42), radius: hasBreaking ? 4 : 2.5)

            if !isSlim {
                Text(effectivePaused ? "PAUSED" : (hasBreaking ? "ALERT" : "LIVE"))
                    .font(.system(size: 9, weight: .semibold, design: .monospaced))
                    .tracking(0.85)
                    .foregroundStyle(palette.secondaryText)
            }

            if !items.isEmpty {
                Text("\(items.count)")
                    .font(.system(size: 9, weight: .semibold, design: .monospaced))
                    .foregroundStyle(palette.accent)
                    .padding(.horizontal, 4.5)
                    .padding(.vertical, 1)
                    .background(Capsule().fill(palette.accent.opacity(palette.isLight ? 0.14 : 0.16)))
            }
        }
    }

    // MARK: - Empty / Filtered Viewport

    private var emptyViewport: some View {
        HStack(spacing: 8) {
            if store.activeItems.isEmpty {
                Image(systemName: "dot.radiowaves.left.and.right")
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(palette.accent.opacity(0.8))
                Text("Ticker ready on :\(config.mcpPort)/mcp — post via agent or press +")
                    .font(.system(size: max(11, config.fontSize - 0.5), weight: .regular, design: config.fontStyle.fontDesign))
                    .foregroundStyle(palette.secondaryText)
                    .lineLimit(1)
            } else {
                Image(systemName: "line.3.horizontal.decrease.circle")
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(palette.accent.opacity(0.85))
                Text("No \(config.focusFilter.displayName.lowercased()) items")
                    .font(.system(size: max(11, config.fontSize - 0.5), weight: .medium, design: config.fontStyle.fontDesign))
                    .foregroundStyle(palette.secondaryText)
                    .lineLimit(1)

                Button {
                    config.focusFilter = .all
                } label: {
                    Text("Show All")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(palette.accent)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2)
                        .background(Capsule().fill(palette.accent.opacity(0.14)))
                }
                .buttonStyle(.plain)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 12)
        .frame(maxHeight: .infinity)
    }

    // MARK: - 120Hz ProMotion Smooth Marquee Viewport

    private var smoothMarqueeViewport: some View {
        TimelineView(.animation(paused: effectivePaused || items.isEmpty)) { timeline in
            GeometryReader { geo in
                let gap: CGFloat = 44
                let measuredUnit = trackWidth > 0 ? (trackWidth + gap) : max(geo.size.width, 1)
                let unitWidth = max(measuredUnit, geo.size.width)
                let liveDistance = marqueeClock.distance(
                    at: timeline.date,
                    speed: config.speed.pointsPerSecond,
                    paused: effectivePaused
                )
                let phase = unitWidth > 0
                    ? liveDistance.truncatingRemainder(dividingBy: unitWidth)
                    : 0
                let offsetX: CGFloat = (config.direction == .rightToLeft)
                    ? -phase
                    : (-unitWidth + phase)

                HStack(spacing: 0) {
                    ribbonCopy(measure: true)
                        .frame(minWidth: unitWidth, alignment: .leading)
                    ribbonCopy(measure: false)
                        .frame(minWidth: unitWidth, alignment: .leading)
                }
                .fixedSize(horizontal: true, vertical: false)
                .offset(x: offsetX)
                .frame(width: geo.size.width, height: geo.size.height, alignment: .leading)
                .clipped()
                .mask(
                    LinearGradient(
                        stops: [
                            .init(color: .clear, location: 0.0),
                            .init(color: .black, location: 0.025),
                            .init(color: .black, location: 0.975),
                            .init(color: .clear, location: 1.0)
                        ],
                        startPoint: .leading,
                        endPoint: .trailing
                    )
                )
            }
        }
        .onPreferenceChange(TickerTrackWidthKey.self) { newWidth in
            if newWidth > 0 && abs(newWidth - trackWidth) > 0.5 {
                trackWidth = newWidth
            }
        }
    }

    @ViewBuilder
    private func ribbonCopy(measure: Bool) -> some View {
        HStack(spacing: 20) {
            ForEach(items) { item in
                TickerHeadlineChip(
                    item: item,
                    config: config,
                    palette: palette,
                    isSlim: isSlim,
                    onSelect: { onSelectItem(item) },
                    onDismiss: { onDismissItem(item.id) },
                    onTogglePin: { store.togglePin(id: item.id) },
                    onToggleRead: { store.markRead(id: item.id, isRead: !item.isRead) }
                )

                Circle()
                    .fill(palette.tertiaryText.opacity(0.45))
                    .frame(width: 3, height: 3)
            }
        }
        .padding(.leading, 12)
        .background {
            if measure {
                GeometryReader { contentGeo in
                    Color.clear
                        .preference(key: TickerTrackWidthKey.self, value: contentGeo.size.width)
                }
            }
        }
    }

    // MARK: - Calm Crossfade Mode

    private var calmFadeViewport: some View {
        let safeIndex = items.isEmpty ? 0 : (calmIndex % items.count)
        let currentItem = items.isEmpty ? nil : items[safeIndex]

        return HStack(spacing: 6) {
            if items.count > 1 {
                calmNavButton(symbol: "chevron.left", help: "Previous headline") {
                    stepCalm(by: -1)
                }
                .opacity(isHovering ? 0.85 : 0.0)
            }

            Spacer(minLength: 4)

            if let item = currentItem {
                TickerHeadlineChip(
                    item: item,
                    config: config,
                    palette: palette,
                    isSlim: isSlim,
                    centeredMode: true,
                    onSelect: { onSelectItem(item) },
                    onDismiss: { onDismissItem(item.id) },
                    onTogglePin: { store.togglePin(id: item.id) },
                    onToggleRead: { store.markRead(id: item.id, isRead: !item.isRead) }
                )
                .id(item.id)
                .transition(.tickerCalmBlurFade)
            }

            Spacer(minLength: 4)

            if items.count > 1 {
                if isHovering && !isSlim {
                    Text("\(safeIndex + 1)/\(items.count)")
                        .font(.system(size: 9, weight: .medium, design: .monospaced))
                        .foregroundStyle(palette.tertiaryText)
                        .transition(.opacity)
                }

                calmNavButton(symbol: "chevron.right", help: "Next headline") {
                    stepCalm(by: 1)
                }
                .opacity(isHovering ? 0.85 : 0.0)
            }
        }
        .padding(.horizontal, 8)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .animation(.easeInOut(duration: 0.36), value: currentItem?.id)
        .task(id: calmTaskKey) {
            guard config.displayMode == .calmFade,
                  !effectivePaused,
                  items.count > 1 else { return }
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(config.calmIntervalSeconds))
                guard !Task.isCancelled else { break }
                guard !effectivePaused, items.count > 1 else { break }
                withAnimation(.easeInOut(duration: 0.36)) {
                    calmIndex = (calmIndex + 1) % max(items.count, 1)
                }
            }
        }
    }

    private var calmTaskKey: String {
        "\(config.displayMode.rawValue)-\(effectivePaused)-\(items.count)-\(config.calmIntervalSeconds)-\(calmGeneration)"
    }

    private func stepCalm(by delta: Int) {
        guard !items.isEmpty else { return }
        calmGeneration &+= 1
        withAnimation(.easeInOut(duration: 0.24)) {
            calmIndex = (calmIndex + delta + items.count) % items.count
        }
    }

    private func calmNavButton(symbol: String, help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 9, weight: .semibold))
                .foregroundStyle(palette.secondaryText)
                .frame(width: 18, height: 18)
                .background(Circle().fill(palette.subtleSurface))
        }
        .buttonStyle(.plain)
        .help(help)
    }

    // MARK: - Minimal Right-Side Controls

    private var controlCluster: some View {
        let btnSize: CGFloat = isSlim ? 19 : (config.density == .editorial ? 24 : 21)
        let isFiltered = config.focusFilter != .all

        return HStack(spacing: isSlim ? 3.5 : 4.5) {
            // Focus Filter Pill (ALL / FOCUS / UNREAD)
            Button {
                withAnimation(.easeOut(duration: 0.14)) {
                    config.focusFilter = config.focusFilter.next
                }
            } label: {
                Text(config.focusFilter.shortLabel)
                    .font(.system(size: isSlim ? 8.5 : 9, weight: .semibold, design: .monospaced))
                    .tracking(0.4)
                    .foregroundStyle(isFiltered ? palette.accent : palette.secondaryText)
                    .padding(.horizontal, isSlim ? 5 : 6)
                    .padding(.vertical, isSlim ? 2 : 2.5)
                    .background(
                        Capsule().fill(
                            isFiltered
                                ? palette.accent.opacity(palette.isLight ? 0.16 : 0.20)
                                : palette.subtleSurface
                        )
                    )
            }
            .buttonStyle(.plain)
            .help("Focus filter: \(config.focusFilter.displayName)")

            // 1-Click HUD Mode Switcher (Strip → AI Inbox Stack → Calm Pill)
            modeCycleButton(size: btnSize)

            // 1-Click DND Bell
            dndBellButton(size: btnSize)

            // Pause / Resume
            hudIconButton(
                symbol: isManuallyPaused ? "play.fill" : "pause.fill",
                size: btnSize,
                help: isManuallyPaused ? "Resume ticker" : "Pause ticker"
            ) {
                isManuallyPaused.toggle()
            }

            // Quick Post
            hudIconButton(
                symbol: "plus",
                size: btnSize,
                help: "Quick Post to Ticker"
            ) {
                onQuickPost()
            }

            // Hide HUD
            hudIconButton(
                symbol: "xmark",
                size: btnSize,
                help: "Hide Ticker HUD (⌘⇧T)"
            ) {
                onHide()
            }
        }
        .opacity(isHovering ? 0.95 : 0.22)
    }

    private func hudIconButton(
        symbol: String,
        size: CGFloat,
        help: String,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: size * 0.43, weight: .semibold))
                .foregroundStyle(palette.secondaryText)
                .frame(width: size, height: size)
                .background(Circle().fill(palette.subtleSurface))
        }
        .buttonStyle(.plain)
        .help(help)
    }
}

// MARK: - Individual Headline Chip with Inline 1-Click Dismiss

private struct TickerHeadlineChip: View {
    let item: TickerItem
    let config: TickerConfigStore
    let palette: TickerHUDPalette
    let isSlim: Bool
    var centeredMode: Bool = false
    let onSelect: () -> Void
    let onDismiss: () -> Void
    let onTogglePin: () -> Void
    let onToggleRead: () -> Void

    @State private var isChipHovered = false
    @State private var isDismissHovered = false

    private var chipTint: Color {
        palette.sourceTint(for: item)
    }

    var body: some View {
        ZStack(alignment: .trailing) {
            Button(action: onSelect) {
                HStack(spacing: isSlim ? 5.5 : 6.5) {
                    // Subtle pin icon
                    if item.isPinned {
                        Image(systemName: "pin.fill")
                            .font(.system(size: 8.5, weight: .semibold))
                            .foregroundStyle(palette.accent)
                    }

                    // Glowing ACTION badge for pending interactive AI cards
                    if item.hasPendingInteraction {
                        HStack(spacing: 3.5) {
                            Image(systemName: "bolt.fill")
                                .font(.system(size: 7.5, weight: .bold))
                            Text("ACTION")
                                .font(.system(size: 8, weight: .black, design: .monospaced))
                                .tracking(0.55)
                        }
                        .foregroundStyle(.white)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 1.8)
                        .background(
                            Capsule()
                                .fill(MiniBoxTheme.vermilion)
                                .shadow(color: MiniBoxTheme.vermilion.opacity(0.65), radius: 3.5)
                        )
                    }

                    // Refined breaking / urgent ember dot + muted micro-pill
                    if let badge = item.priority.badgeLabel {
                        HStack(spacing: 4) {
                            Circle()
                                .fill(chipTint)
                                .frame(width: 5, height: 5)
                                .shadow(color: chipTint.opacity(0.65), radius: 2.5)
                            Text(badge)
                                .font(.system(size: 8.5, weight: .bold, design: .monospaced))
                                .tracking(0.55)
                                .foregroundStyle(chipTint)
                        }
                        .padding(.horizontal, 5.5)
                        .padding(.vertical, 1.5)
                        .background(
                            Capsule().fill(chipTint.opacity(palette.isLight ? 0.13 : 0.16))
                        )
                    }

                    // Optional Source Badge
                    if config.showSourceBadges {
                        Text(item.source.uppercased())
                            .font(.system(size: max(8.5, config.fontSize - 3.2), weight: .semibold, design: .monospaced))
                            .tracking(0.45)
                            .foregroundStyle(item.priority == .normal ? palette.accent : chipTint)
                            .padding(.horizontal, 5.5)
                            .padding(.vertical, isSlim ? 1 : 1.5)
                            .background(
                                Capsule().fill(
                                    (item.priority == .normal ? palette.accent : chipTint)
                                        .opacity(palette.isLight ? 0.12 : 0.15)
                                )
                            )
                    }

                    // Headline Typography
                    Text(item.text)
                        .font(
                            .system(
                                size: config.fontSize,
                                weight: item.priority == .breaking ? .semibold : .medium,
                                design: config.fontStyle.fontDesign
                            )
                        )
                        .foregroundStyle(item.isRead ? palette.secondaryText : palette.primaryText)
                        .lineLimit(1)
                        .truncationMode(.tail)

                    if item.url != nil {
                        Image(systemName: "arrow.up.right")
                            .font(.system(size: 8.5, weight: .semibold))
                            .foregroundStyle(palette.tertiaryText)
                    }

                    if config.showTimestamps {
                        Text(item.shortAgeLabel)
                            .font(.system(size: max(8.5, config.fontSize - 3.0), weight: .regular, design: .monospaced))
                            .foregroundStyle(palette.tertiaryText)
                            .opacity(isChipHovered ? 0.0 : 1.0)
                    }
                }
                .padding(.horizontal, 7)
                .padding(.vertical, isSlim ? 2 : 3.5)
                .background(
                    Capsule(style: .continuous)
                        .fill(isChipHovered ? palette.hoverSurface : Color.clear)
                )
                .contentShape(Capsule(style: .continuous))
            }
            .buttonStyle(.plain)

            // Inline 1-Click Dismiss (`×`) — layered cleanly as sibling button so zero marquee jitter or tap conflicts
            if isChipHovered {
                Button(action: onDismiss) {
                    Image(systemName: "xmark")
                        .font(.system(size: 8, weight: .bold))
                        .foregroundStyle(isDismissHovered ? Color.white : palette.secondaryText)
                        .frame(width: isSlim ? 15 : 17, height: isSlim ? 15 : 17)
                        .background(
                            Circle().fill(
                                isDismissHovered
                                    ? TickerTheme.breaking.opacity(0.92)
                                    : palette.dismissPillFill
                            )
                        )
                        .overlay(
                            Circle().strokeBorder(palette.borderStroke(hovering: true), lineWidth: 0.5)
                        )
                }
                .buttonStyle(.plain)
                .padding(.trailing, 4)
                .onHover { hovering in
                    isDismissHovered = hovering
                }
                .help("Dismiss headline")
                .transition(.opacity.combined(with: .scale(scale: 0.85)))
            }
        }
        .onHover { hovering in
            withAnimation(.easeOut(duration: 0.13)) {
                isChipHovered = hovering
            }
        }
        .contextMenu {
            Button("Inspect Headline") {
                onSelect()
            }
            if let url = item.url {
                Button("Open Link") {
                    NSWorkspace.shared.open(url)
                }
            }
            Button("Copy Headline") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(item.text, forType: .string)
            }
            Button(item.isPinned ? "Unpin" : "Pin to Front") {
                onTogglePin()
            }
            Button(item.isRead ? "Mark Unread" : "Mark Read") {
                onToggleRead()
            }
            Divider()
            Button("Dismiss") {
                onDismiss()
            }
        }
    }
}

// MARK: - Rich Floating Inspect Popover Card

private struct TickerItemInspectView: View {
    /// Fixed card width — the controller sizes the floating panel from this.
    static let cardWidth: CGFloat = 520
    private static let horizontalPadding: CGFloat = 20

    let itemID: UUID
    let fallbackItem: TickerItem
    @Bindable var store: TickerStore
    @Bindable var config: TickerConfigStore
    let onDismissItem: (UUID) -> Void
    let onActionCommitted: (TickerCardAction, TickerUserResponse) -> Void
    let onRemeasure: () -> Void
    let onClose: () -> Void

    @Environment(\.colorScheme) private var systemColorScheme
    @State private var isCloseHovered = false
    @State private var isLinkHovered = false
    @State private var isSendHovered = false

    private var liveItem: TickerItem {
        store.items.first(where: { $0.id == itemID }) ?? fallbackItem
    }

    private var palette: TickerHUDPalette {
        TickerHUDPalette(
            theme: config.appearanceTheme,
            opacity: config.opacity,
            accent: config.accentSwatch.color,
            colorScheme: systemColorScheme
        )
    }

    var body: some View {
        let item = liveItem
        let cardShape = RoundedRectangle(cornerRadius: 16, style: .continuous)

        VStack(alignment: .leading, spacing: 0) {
            header(for: item)
                .padding(.horizontal, Self.horizontalPadding)
                .padding(.top, 16)
                .padding(.bottom, 12)

            // Scrolls only when the card is capped by the screen height; otherwise hugs content.
            ScrollView(.vertical) {
                content(for: item)
                    .padding(.horizontal, Self.horizontalPadding)
                    .padding(.top, 2)
                    .padding(.bottom, 18)
            }
            .scrollBounceBehavior(.basedOnSize)

            Rectangle()
                .fill(palette.divider)
                .frame(height: 0.75)

            actionBar(for: item)
                .padding(.horizontal, Self.horizontalPadding)
                .padding(.vertical, 12)
                .background(palette.subtleSurface.opacity(0.55))
        }
        .frame(width: Self.cardWidth)
        .frame(maxHeight: .infinity, alignment: .top)
        .background(
            ZStack {
                VisualEffectBackdrop(
                    material: palette.visualEffectMaterial,
                    blendingMode: .behindWindow,
                    appearance: palette.nsAppearance
                )
                palette.cardBackdropTint
            }
        )
        .clipShape(cardShape)
        .overlay(
            cardShape.strokeBorder(
                LinearGradient(
                    stops: [
                        .init(color: palette.topSpecularHighlight, location: 0.0),
                        .init(color: Color.clear, location: 0.4)
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                ),
                lineWidth: 0.5
            )
        )
        .overlay(
            cardShape.strokeBorder(palette.borderStroke(hovering: true), lineWidth: 0.8)
        )
        .preferredColorScheme(palette.preferredColorScheme)
        .onChange(of: store.items.contains(where: { $0.id == itemID })) { _, stillExists in
            if !stillExists {
                onClose()
            }
        }
        .onAppear {
            if let interactionID = liveItem.interaction?.interactionID {
                TickerResponseBroker.shared.markViewed(interactionID: interactionID, store: store)
            }
        }
        .onChange(of: liveItem.interaction?.interactionID) { _, newID in
            if let newID {
                TickerResponseBroker.shared.markViewed(interactionID: newID, store: store)
            }
            onRemeasure()
        }
    }

    // MARK: Header — source · #channel · status … timestamp ×

    private func header(for item: TickerItem) -> some View {
        HStack(alignment: .center, spacing: 8) {
            if item.priority != .normal {
                Circle()
                    .fill(palette.sourceTint(for: item))
                    .frame(width: 6, height: 6)
                    .help(item.priority.displayName)
            }

            Text(item.source)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(palette.primaryText)
                .lineLimit(1)

            Text("#\(item.channel)")
                .font(.system(size: 11.5, weight: .medium, design: .monospaced))
                .foregroundStyle(palette.secondaryText)
                .lineLimit(1)

            if let status = item.incidentStatus {
                headerBadge(
                    text: status.label,
                    symbol: status.symbolName,
                    color: status.color
                )
            } else if let priorityLabel = item.priority.badgeLabel {
                headerBadge(
                    text: priorityLabel,
                    symbol: nil,
                    color: palette.sourceTint(for: item)
                )
            }

            Spacer(minLength: 10)

            Text(formattedTimestamp(item.updatedAt))
                .font(.system(size: 11, weight: .regular))
                .monospacedDigit()
                .foregroundStyle(palette.tertiaryText)
                .lineLimit(1)
                .fixedSize()

            Button(action: onClose) {
                Image(systemName: "xmark")
                    .font(.system(size: 9.5, weight: .semibold))
                    .foregroundStyle(isCloseHovered ? palette.primaryText : palette.tertiaryText)
                    .frame(width: 24, height: 24)
                    .background(
                        Circle().fill(isCloseHovered ? palette.hoverSurface : Color.clear)
                    )
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .help("Close (Esc)")
            .onHover { hovering in
                withAnimation(.easeOut(duration: 0.12)) { isCloseHovered = hovering }
            }
        }
    }

    private func headerBadge(text: String, symbol: String?, color: Color) -> some View {
        HStack(spacing: 4) {
            if let symbol {
                Image(systemName: symbol)
                    .font(.system(size: 8.5, weight: .bold))
            }
            Text(text)
                .font(.system(size: 9.5, weight: .bold))
                .tracking(0.5)
        }
        .foregroundStyle(color)
        .padding(.horizontal, 7)
        .padding(.vertical, 3)
        .background(Capsule().fill(color.opacity(palette.isLight ? 0.12 : 0.16)))
        .fixedSize()
    }

    // MARK: Body — headline, details, link, visuals

    private func content(for item: TickerItem) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(item.text)
                .font(.system(size: 15, weight: .semibold, design: config.fontStyle.fontDesign))
                .foregroundStyle(palette.primaryText)
                .lineSpacing(3)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .textSelection(.enabled)

            if let details = item.details, !details.isEmpty {
                detailsSurface(details)
            }

            if item.interaction != nil {
                TickerDynamicCardView(
                    item: item,
                    style: palette.visualStyle,
                    compact: false,
                    store: store,
                    onActionCommitted: { action, response in
                        onActionCommitted(action, response)
                    },
                    onHeightChanged: {
                        onRemeasure()
                    }
                )
            }

            if let url = item.url {
                linkPill(url)
            }

            if let visual = item.visual, visual.hasCompactPreviewContent {
                TickerCompactVisualPreview(
                    visual: visual,
                    accent: palette.sourceTint(for: item),
                    style: palette.visualStyle
                )
            }
        }
    }

    private func detailsSurface(_ details: String) -> some View {
        let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
        return ScrollView(.vertical) {
            Text(details)
                .font(.system(size: 12.5, weight: .regular, design: config.fontStyle.fontDesign))
                .foregroundStyle(palette.secondaryText)
                .lineSpacing(3)
                .frame(maxWidth: .infinity, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
                .padding(.horizontal, 14)
                .padding(.vertical, 12)
        }
        .scrollBounceBehavior(.basedOnSize)
        .frame(maxHeight: 160)
        .background(shape.fill(palette.subtleSurface))
        .clipShape(shape)
        .overlay(shape.strokeBorder(palette.divider, lineWidth: 0.75))
    }

    private func linkPill(_ url: URL) -> some View {
        let host = url.host(percentEncoded: false) ?? ""
        var remainder = url.path(percentEncoded: false)
        if let query = url.query(percentEncoded: false), !query.isEmpty {
            remainder += "?\(query)"
        }
        if remainder == "/" { remainder = "" }
        let shape = RoundedRectangle(cornerRadius: 9, style: .continuous)

        return Button {
            NSWorkspace.shared.open(url)
            onClose()
        } label: {
            HStack(spacing: 9) {
                Image(systemName: "link")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(palette.accent)
                    .frame(width: 22, height: 22)
                    .background(
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .fill(palette.accent.opacity(palette.isLight ? 0.12 : 0.16))
                    )

                HStack(spacing: 0) {
                    Text(host.isEmpty ? url.absoluteString : host)
                        .foregroundStyle(palette.primaryText)
                        .lineLimit(1)
                        .layoutPriority(1)
                    if !host.isEmpty, !remainder.isEmpty {
                        Text(remainder)
                            .foregroundStyle(palette.tertiaryText)
                            .lineLimit(1)
                            .truncationMode(.tail)
                    }
                }
                .font(.system(size: 11.5, weight: .medium))

                Spacer(minLength: 10)

                HStack(spacing: 4) {
                    Text("Open")
                        .font(.system(size: 11, weight: .medium))
                    Image(systemName: "arrow.up.right")
                        .font(.system(size: 9, weight: .semibold))
                }
                .foregroundStyle(isLinkHovered ? palette.accent : palette.tertiaryText)
                .fixedSize()
            }
            .padding(.leading, 6)
            .padding(.trailing, 12)
            .padding(.vertical, 6)
            .background(shape.fill(isLinkHovered ? palette.hoverSurface : palette.subtleSurface))
            .overlay(shape.strokeBorder(palette.divider, lineWidth: 0.75))
            .contentShape(shape)
        }
        .buttonStyle(.plain)
        .help(url.absoluteString)
        .onHover { hovering in
            withAnimation(.easeOut(duration: 0.12)) { isLinkHovered = hovering }
        }
        .contextMenu {
            Button("Open Link") {
                NSWorkspace.shared.open(url)
                onClose()
            }
            Button("Copy Link") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(url.absoluteString, forType: .string)
            }
        }
    }

    // MARK: Action Bar — primary handoffs (left) · utilities + dismiss (right)

    private func actionBar(for item: TickerItem) -> some View {
        HStack(spacing: 8) {
            if MiniBoxHandoff.shared.canOpenInPrism {
                Button {
                    sendToPrism(item)
                } label: {
                    pillLabel("Ask Prism", symbol: "diamond.fill")
                }
                .buttonStyle(InspectPillButtonStyle(kind: .primary, palette: palette))
                .help("Explain this headline with Prism")
            } else if let url = item.url {
                Button {
                    NSWorkspace.shared.open(url)
                    onClose()
                } label: {
                    pillLabel("Open Link", symbol: "arrow.up.right")
                }
                .buttonStyle(InspectPillButtonStyle(kind: .primary, palette: palette))
                .help(url.absoluteString)
            }

            sendToMenu(for: item)

            Spacer(minLength: 12)

            HStack(spacing: 2) {
                InspectIconButton(
                    symbol: item.isPinned ? "pin.fill" : "pin",
                    help: item.isPinned ? "Unpin headline" : "Pin to front",
                    isActive: item.isPinned,
                    palette: palette
                ) {
                    store.togglePin(id: item.id)
                }

                InspectIconButton(
                    symbol: item.isRead ? "envelope.open" : "envelope.badge",
                    help: item.isRead ? "Mark as unread" : "Mark as read",
                    isActive: false,
                    palette: palette
                ) {
                    store.markRead(id: item.id, isRead: !item.isRead)
                }

                InspectIconButton(
                    symbol: "doc.on.doc",
                    help: "Copy headline",
                    isActive: false,
                    palette: palette
                ) {
                    copyItem(item)
                }
            }

            Rectangle()
                .fill(palette.divider)
                .frame(width: 0.75, height: 18)
                .padding(.horizontal, 2)

            Button {
                onDismissItem(item.id)
            } label: {
                pillLabel("Dismiss", symbol: "xmark")
            }
            .buttonStyle(InspectPillButtonStyle(kind: .destructive, palette: palette))
            .help("Remove this headline from the Ticker")
        }
    }

    private func pillLabel(_ title: String, symbol: String) -> some View {
        HStack(spacing: 6) {
            Image(systemName: symbol)
                .font(.system(size: 10.5, weight: .semibold))
            Text(title)
                .font(.system(size: 12, weight: .semibold))
        }
        .lineLimit(1)
        .fixedSize()
    }

    /// Calm "Send To…" menu: Audio Brief + Digest (with their native toasts) first, then any
    /// other registered MiniBox entity actions — so handoffs never crowd the action bar.
    private func sendToMenu(for item: TickerItem) -> some View {
        let handoff = MiniBoxHandoff.shared
        let extraActions = handoff.actions(for: .text, excludingAppID: "ticker").filter { action in
            action.id != "prism.open" && action.id != "prism.audiobrief" && action.targetAppID != "digest"
        }
        let shape = RoundedRectangle(cornerRadius: 8, style: .continuous)

        return Menu {
            if handoff.canListenAudioBrief {
                Button {
                    sendToAudioBrief(item)
                } label: {
                    Label("Listen as Audio Brief", systemImage: "waveform")
                }
            }
            Button {
                sendToDigest(item)
            } label: {
                Label("Send to Digest", systemImage: "text.quote")
            }

            if !extraActions.isEmpty {
                Divider()
                ForEach(extraActions) { action in
                    Button {
                        dispatch(action, item: item)
                    } label: {
                        Label(action.title, systemImage: action.symbolName)
                    }
                }
            }

            if let url = item.url {
                Divider()
                Button {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(url.absoluteString, forType: .string)
                } label: {
                    Label("Copy Link", systemImage: "link")
                }
            }
        } label: {
            HStack(spacing: 6) {
                Image(systemName: "square.and.arrow.up")
                    .font(.system(size: 10.5, weight: .semibold))
                Text("Send To…")
                    .font(.system(size: 12, weight: .semibold))
                Image(systemName: "chevron.down")
                    .font(.system(size: 8, weight: .bold))
                    .foregroundStyle(palette.tertiaryText)
            }
            .lineLimit(1)
            .fixedSize()
            .foregroundStyle(palette.primaryText)
            .padding(.horizontal, 12)
            .frame(height: 28)
            .background(shape.fill(isSendHovered ? palette.hoverSurface : palette.subtleSurface))
            .overlay(shape.strokeBorder(palette.divider, lineWidth: 0.75))
            .contentShape(shape)
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .help("Send to another MiniBox app")
        .onHover { hovering in
            withAnimation(.easeOut(duration: 0.12)) { isSendHovered = hovering }
        }
    }

    private func dispatch(_ action: MiniBoxEntityAction, item: TickerItem) {
        let dispatched = MiniBoxHandoff.shared.dispatch(entity: makeEntity(from: item), toActionID: action.id)
        onClose()
        ToastHUD.shared.show(
            title: dispatched ? action.title : "\(action.title) Unavailable",
            subtitle: item.source,
            symbolName: dispatched ? action.symbolName : "exclamationmark.triangle",
            accent: dispatched ? palette.accent : TickerTheme.urgent
        )
    }

    private func makeEntity(from item: TickerItem) -> MiniBoxEntity {
        MiniBoxEntity.text(
            item.text,
            title: item.text,
            details: item.details,
            urlString: item.urlString,
            sourceAppID: "ticker",
            sourceName: "Ticker · \(item.source)"
        )
    }

    private func sendToPrism(_ item: TickerItem) {
        let sent = MiniBoxHandoff.shared.sendTextForPrism(makeEntity(from: item))
        onClose()
        if !sent {
            ToastHUD.shared.show(
                title: "Prism Unavailable",
                subtitle: "Enable Prism in MiniBox Settings",
                symbolName: "exclamationmark.triangle",
                accent: TickerTheme.urgent
            )
        }
    }

    private func sendToAudioBrief(_ item: TickerItem) {
        let sent = MiniBoxHandoff.shared.sendTextForAudioBrief(makeEntity(from: item))
        onClose()
        if !sent {
            ToastHUD.shared.show(
                title: "Audio Brief Unavailable",
                subtitle: "Enable Prism in MiniBox Settings",
                symbolName: "exclamationmark.triangle",
                accent: TickerTheme.urgent
            )
        }
    }

    private func sendToDigest(_ item: TickerItem) {
        var parts = [item.text]
        if let details = item.details, !details.isEmpty {
            parts.append(details)
        }
        if let urlString = item.urlString, !urlString.isEmpty {
            parts.append(urlString)
        }
        let payload = TextDigestPayload(
            text: parts.joined(separator: "\n\n"),
            sourceName: "Ticker · \(item.source)"
        )
        let queued = MiniBoxHandoff.shared.sendTextForDigest(payload)
        onClose()
        ToastHUD.shared.show(
            title: queued ? "Sent to Digest" : "Digest Unavailable",
            subtitle: item.source,
            symbolName: queued ? "text.quote" : "exclamationmark.triangle",
            accent: queued ? palette.accent : TickerTheme.urgent
        )
    }

    private func copyItem(_ item: TickerItem) {
        var text = "[\(item.source)] \(item.text)"
        if let details = item.details, !details.isEmpty {
            text += "\n\(details)"
        }
        if let urlString = item.urlString, !urlString.isEmpty {
            text += "\n\(urlString)"
        }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        ToastHUD.shared.show(
            title: "Copied Headline",
            subtitle: item.source,
            symbolName: "doc.on.clipboard.fill",
            accent: palette.accent
        )
    }

    private func formattedTimestamp(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.dateStyle = .none
        formatter.timeStyle = .short
        return "\(liveItem.shortAgeLabel) · \(formatter.string(from: date))"
    }
}

// MARK: - Inspect Card Controls

/// Rounded pill used by the inspect card's action bar (primary / destructive).
private struct InspectPillButtonStyle: ButtonStyle {
    enum Kind {
        case primary
        case secondary
        case destructive
    }

    let kind: Kind
    let palette: TickerHUDPalette

    func makeBody(configuration: Configuration) -> some View {
        InspectPillButtonBody(configuration: configuration, kind: kind, palette: palette)
    }
}

private struct InspectPillButtonBody: View {
    let configuration: ButtonStyleConfiguration
    let kind: InspectPillButtonStyle.Kind
    let palette: TickerHUDPalette

    @State private var isHovered = false

    private var foreground: Color {
        switch kind {
        case .primary: return .white
        case .secondary: return palette.primaryText
        case .destructive: return isHovered ? TickerTheme.breaking : palette.secondaryText
        }
    }

    private var fill: Color {
        switch kind {
        case .primary:
            return palette.accent.opacity(configuration.isPressed ? 0.78 : (isHovered ? 1.0 : 0.9))
        case .secondary:
            return isHovered ? palette.hoverSurface : palette.subtleSurface
        case .destructive:
            return isHovered
                ? TickerTheme.breaking.opacity(palette.isLight ? 0.11 : 0.17)
                : palette.subtleSurface
        }
    }

    private var stroke: Color {
        switch kind {
        case .primary: return Color.white.opacity(palette.isLight ? 0.22 : 0.14)
        case .secondary: return palette.divider
        case .destructive: return isHovered ? TickerTheme.breaking.opacity(0.32) : palette.divider
        }
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 8, style: .continuous)
        configuration.label
            .foregroundStyle(foreground)
            .padding(.horizontal, 12)
            .frame(height: 28)
            .background(shape.fill(fill))
            .overlay(shape.strokeBorder(stroke, lineWidth: 0.75))
            .contentShape(shape)
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
            .animation(.easeOut(duration: 0.12), value: isHovered)
            .animation(.easeOut(duration: 0.08), value: configuration.isPressed)
            .onHover { hovering in
                isHovered = hovering
            }
    }
}

/// 28×28 hoverable utility icon (Pin, Read/Unread, Copy).
private struct InspectIconButton: View {
    let symbol: String
    let help: String
    let isActive: Bool
    let palette: TickerHUDPalette
    let action: () -> Void

    @State private var isHovered = false

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 7, style: .continuous)
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(
                    isActive ? palette.accent : (isHovered ? palette.primaryText : palette.secondaryText)
                )
                .frame(width: 28, height: 28)
                .background(
                    shape.fill(
                        isActive
                            ? palette.accent.opacity(palette.isLight ? 0.12 : 0.16)
                            : (isHovered ? palette.hoverSurface : Color.clear)
                    )
                )
                .contentShape(shape)
        }
        .buttonStyle(.plain)
        .help(help)
        .onHover { hovering in
            withAnimation(.easeOut(duration: 0.12)) { isHovered = hovering }
        }
    }
}

// MARK: - Quick Post Floating Sheet

private struct TickerQuickPostView: View {
    @Bindable var config: TickerConfigStore
    let onPost: (String, String, String, String, TickerPriority, String) -> Void
    let onCancel: () -> Void

    @Environment(\.colorScheme) private var systemColorScheme
    @FocusState private var headlineFocused: Bool

    @State private var headline = ""
    @State private var details = ""
    @State private var source = "Tiago"
    @State private var channel = "general"
    @State private var priority: TickerPriority = .normal
    @State private var linkURL = ""

    private var palette: TickerHUDPalette {
        TickerHUDPalette(
            theme: config.appearanceTheme,
            opacity: config.opacity,
            accent: config.accentSwatch.color,
            colorScheme: systemColorScheme
        )
    }

    private var canSubmit: Bool {
        !headline.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var body: some View {
        let cardShape = RoundedRectangle(cornerRadius: MiniBoxTheme.radiusLG, style: .continuous)

        VStack(alignment: .leading, spacing: 11) {
            HStack(spacing: 8) {
                Circle()
                    .fill(palette.accent)
                    .frame(width: 7, height: 7)
                    .shadow(color: palette.accent.opacity(0.55), radius: 3)

                Text("Quick Post to Ticker")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(palette.primaryText)

                Spacer()

                Button(action: onCancel) {
                    Image(systemName: "xmark")
                        .font(.system(size: 9.5, weight: .bold))
                        .foregroundStyle(palette.secondaryText)
                        .frame(width: 20, height: 20)
                        .background(Circle().fill(palette.subtleSurface))
                }
                .buttonStyle(.plain)
            }

            // Headline
            TextField("Headline, update, or reminder…", text: $headline)
                .textFieldStyle(.roundedBorder)
                .font(.system(size: 13, design: config.fontStyle.fontDesign))
                .focused($headlineFocused)
                .onSubmit(submitIfValid)

            // Optional Details
            TextField("Optional context or details…", text: $details, axis: .vertical)
                .textFieldStyle(.roundedBorder)
                .font(.system(size: 11.5))
                .lineLimit(2...4)

            // Source, Channel & Priority Row
            HStack(spacing: 8) {
                TextField("Source", text: $source)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: 11.5))
                    .frame(width: 108)

                HStack(spacing: 3) {
                    Text("#")
                        .font(.system(size: 11, weight: .semibold, design: .monospaced))
                        .foregroundStyle(palette.tertiaryText)
                    TextField("channel", text: $channel)
                        .textFieldStyle(.roundedBorder)
                        .font(.system(size: 11.5, design: .monospaced))
                }
                .frame(width: 112)

                Picker("", selection: $priority) {
                    ForEach(TickerPriority.allCases) { p in
                        Text(p.displayName).tag(p)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
            }

            // Optional Link & Submit Row
            HStack(spacing: 8) {
                TextField("Optional https:// link…", text: $linkURL)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: 11.5, design: .monospaced))
                    .onSubmit(submitIfValid)

                Button("Cancel", action: onCancel)
                    .keyboardShortcut(.cancelAction)

                Button("Post") {
                    submitIfValid()
                }
                .buttonStyle(.borderedProminent)
                .tint(palette.accent)
                .keyboardShortcut(.return, modifiers: .command)
                .disabled(!canSubmit)
            }
        }
        .padding(16)
        .frame(width: 468)
        .background(
            ZStack {
                VisualEffectBackdrop(
                    material: palette.visualEffectMaterial,
                    blendingMode: .behindWindow,
                    appearance: palette.nsAppearance
                )
                palette.cardBackdropTint
            }
        )
        .clipShape(cardShape)
        .overlay(
            cardShape.strokeBorder(palette.topSpecularHighlight, lineWidth: 0.5)
        )
        .overlay(
            cardShape.strokeBorder(palette.borderStroke(hovering: true), lineWidth: 0.85)
        )
        .preferredColorScheme(palette.preferredColorScheme)
        .onAppear {
            headlineFocused = true
        }
    }

    private func submitIfValid() {
        let trimmed = headline.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        onPost(
            trimmed,
            details.trimmingCharacters(in: .whitespacesAndNewlines),
            source,
            channel,
            priority,
            linkURL.trimmingCharacters(in: .whitespacesAndNewlines)
        )
    }
}

// MARK: - Drag Grip Visual & Native Window Drag / Resize Helpers

private struct DragGripDots: View {
    let color: Color

    var body: some View {
        VStack(spacing: 2.2) {
            ForEach(0..<3, id: \.self) { _ in
                HStack(spacing: 2.2) {
                    Circle().fill(color).frame(width: 2, height: 2)
                    Circle().fill(color).frame(width: 2, height: 2)
                }
            }
        }
    }
}

/// Transparent native AppKit overlay on the 6-dot grip that always invokes smooth WindowServer dragging.
private struct WindowDragHandleOverlay: NSViewRepresentable {
    func makeNSView(context: Context) -> WindowDragHandleNSView {
        WindowDragHandleNSView()
    }

    func updateNSView(_ nsView: WindowDragHandleNSView, context: Context) {}
}

private final class WindowDragHandleNSView: NSView {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: .openHand)
    }

    override func mouseDown(with event: NSEvent) {
        if let hud = window as? TickerHUDPanel {
            hud.runDirectDrag(from: event)
        } else {
            window?.performDrag(with: event)
        }
    }
}

private enum HorizontalResizeEdge {
    case leading
    case trailing
}

/// Invisible 6pt horizontal edge grabber for smooth live resizing in `.floating` mode.
private struct EdgeResizeHandle: NSViewRepresentable {
    let edge: HorizontalResizeEdge
    let minWidth: CGFloat
    let onBegin: () -> Void
    let onEnd: (NSRect) -> Void

    func makeNSView(context: Context) -> EdgeResizeNSView {
        let view = EdgeResizeNSView(edge: edge, minWidth: minWidth)
        view.onBegin = onBegin
        view.onEnd = onEnd
        return view
    }

    func updateNSView(_ nsView: EdgeResizeNSView, context: Context) {
        nsView.edge = edge
        nsView.minWidth = minWidth
        nsView.onBegin = onBegin
        nsView.onEnd = onEnd
    }
}

private final class EdgeResizeNSView: NSView {
    var edge: HorizontalResizeEdge
    var minWidth: CGFloat
    var onBegin: (() -> Void)?
    var onEnd: ((NSRect) -> Void)?

    init(edge: HorizontalResizeEdge, minWidth: CGFloat) {
        self.edge = edge
        self.minWidth = minWidth
        super.init(frame: .zero)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: .resizeLeftRight)
    }

    override func mouseDown(with event: NSEvent) {
        guard let window else { return }
        onBegin?()

        let startMouseX = NSEvent.mouseLocation.x
        let startFrame = window.frame
        let screen = window.screen ?? NSScreen.main
        let visible = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let maxWidth = max(minWidth, visible.width - 16)

        NSCursor.resizeLeftRight.push()
        defer { NSCursor.pop() }

        var lastFrame = startFrame

        while let nextEvent = window.nextEvent(matching: [.leftMouseDragged, .leftMouseUp]) {
            if nextEvent.type == .leftMouseUp {
                break
            }
            let deltaX = NSEvent.mouseLocation.x - startMouseX
            var nextFrame = startFrame

            switch edge {
            case .leading:
                let proposedWidth = min(max(startFrame.width - deltaX, minWidth), maxWidth)
                let newX = max(visible.minX + 8, startFrame.maxX - proposedWidth)
                let clampedWidth = startFrame.maxX - newX
                nextFrame.origin.x = round(newX)
                nextFrame.size.width = round(clampedWidth)

            case .trailing:
                let maxAvailable = visible.maxX - 8 - startFrame.minX
                let proposedWidth = min(max(startFrame.width + deltaX, minWidth), min(maxWidth, maxAvailable))
                nextFrame.size.width = round(proposedWidth)
            }

            if nextFrame != lastFrame {
                window.setFrame(nextFrame, display: true, animate: false)
                lastFrame = nextFrame
            }
        }

        onEnd?(window.frame)
    }
}

// MARK: - Calm Blur-Fade Transition, Preference Key & Visual Effect Backdrop

private struct BlurFadeModifier: ViewModifier {
    let radius: CGFloat
    let opacity: Double
    let scale: CGFloat

    func body(content: Content) -> some View {
        content
            .blur(radius: radius)
            .opacity(opacity)
            .scaleEffect(scale)
    }
}

private extension AnyTransition {
    static var tickerCalmBlurFade: AnyTransition {
        .modifier(
            active: BlurFadeModifier(radius: 3.5, opacity: 0, scale: 0.985),
            identity: BlurFadeModifier(radius: 0, opacity: 1, scale: 1.0)
        )
    }
}

private struct TickerTrackWidthKey: PreferenceKey {
    static let defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = max(value, nextValue())
    }
}

private struct VisualEffectBackdrop: NSViewRepresentable {
    let material: NSVisualEffectView.Material
    let blendingMode: NSVisualEffectView.BlendingMode
    let appearance: NSAppearance?

    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = material
        view.blendingMode = blendingMode
        view.state = .active
        view.appearance = appearance
        return view
    }

    func updateNSView(_ nsView: NSVisualEffectView, context: Context) {
        nsView.material = material
        nsView.blendingMode = blendingMode
        nsView.appearance = appearance
    }
}
